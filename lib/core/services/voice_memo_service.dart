import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'media_encryption_service.dart';

class RecordedVoiceMemo {
  const RecordedVoiceMemo({
    required this.encryptedPath,
    required this.durationMs,
    required this.transcriptLanguage,
    required this.waveform,
  });

  final String encryptedPath;
  final int durationMs;
  final String transcriptLanguage;
  final List<double> waveform;
}

abstract final class WaveformSampler {
  /// Maps raw microphone dBFS (-52..0) onto 0.10..1.0 using a perceptual
  /// curve so normal speech produces clear, expressive peaks.
  static double normalizeDb(double dbfs) {
    if (!dbfs.isFinite || dbfs <= -52.0) return 0.10;
    final linear = ((dbfs + 52.0) / 52.0).clamp(0.0, 1.0);
    final curved = math.pow(linear, 0.72).toDouble();
    return (0.10 + curved * 0.90).clamp(0.10, 1.0);
  }

  /// Downsamples arbitrary-length amplitude history into [targetCount] bars
  /// using peak-per-bucket sampling and gentle peak normalization.
  static List<double> downsample(
    List<double> rawSamples, {
    int targetCount = 40,
  }) {
    if (rawSamples.isEmpty) {
      return List<double>.filled(targetCount, 0.16);
    }

    final buckets = List<double>.filled(targetCount, 0.10);
    if (rawSamples.length <= targetCount) {
      for (var i = 0; i < targetCount; i++) {
        final idx = ((i / targetCount) * rawSamples.length)
            .floor()
            .clamp(0, rawSamples.length - 1);
        buckets[i] = rawSamples[idx];
      }
    } else {
      final step = rawSamples.length / targetCount;
      for (var i = 0; i < targetCount; i++) {
        final start = (i * step).floor();
        final end = ((i + 1) * step).ceil().clamp(start + 1, rawSamples.length);
        var peak = 0.10;
        for (var j = start; j < end; j++) {
          if (rawSamples[j] > peak) peak = rawSamples[j];
        }
        buckets[i] = peak;
      }
    }

    final maxVal = buckets.reduce(math.max);
    if (maxVal > 0.22 && maxVal < 0.95) {
      final gain = 0.95 / maxVal;
      for (var i = 0; i < buckets.length; i++) {
        buckets[i] = (((buckets[i] - 0.10) * gain) + 0.10).clamp(0.10, 1.0);
      }
    }

    return buckets
        .map((v) => double.parse(v.toStringAsFixed(2)))
        .toList(growable: false);
  }
}

class VoiceMemoRecorderService {
  VoiceMemoRecorderService({
    required MediaEncryptionService mediaEncryption,
    AudioRecorder? recorder,
  }) : _mediaEncryption = mediaEncryption,
       _recorder = recorder ?? AudioRecorder();

  static const int _sampleRate = 16000;
  static const int _numChannels = 1;

  final MediaEncryptionService _mediaEncryption;
  final AudioRecorder _recorder;

  final List<String> _segmentPaths = <String>[];
  String? _activeSegmentPath;
  String? _previewPath;

  Stream<Amplitude> get amplitudeStream =>
      _recorder.onAmplitudeChanged(const Duration(milliseconds: 60));

  Future<bool> hasPermission() => _recorder.hasPermission();

  /// Starts a fresh recording session (or a new segment after resume).
  Future<bool> startRecording() async {
    final allowed = await _recorder.hasPermission();
    if (!allowed) return false;

    await _startNewSegment();
    return true;
  }

  /// Finalizes the active segment and merges all recorded segments into a
  /// single playable WAV file for pause-time review.
  Future<String?> pauseAndBuildPreview() async {
    await _finalizeActiveSegment();
    if (_segmentPaths.isEmpty) return null;

    await _deletePreviewFile();
    final tempDir = await getTemporaryDirectory();
    final ts = DateTime.now().toUtc().microsecondsSinceEpoch;
    final previewPath = path.join(tempDir.path, 'chronologe_preview_$ts.wav');

    final merged = await _mergeWavSegments(_segmentPaths, previewPath);
    if (merged == null) return null;

    _previewPath = merged.path;
    return _previewPath;
  }

  /// Deletes the temporary preview file and starts recording the next segment.
  Future<void> resumeRecording() async {
    await _deletePreviewFile();
    await _startNewSegment();
  }

  /// Finalizes any active segment, merges all segments into one WAV file,
  /// encrypts it at rest, and wipes all plaintext temporary files.
  Future<String?> stopAndEncrypt() async {
    await _finalizeActiveSegment();
    await _deletePreviewFile();

    if (_segmentPaths.isEmpty) return null;

    final tempDir = await getTemporaryDirectory();
    final ts = DateTime.now().toUtc().microsecondsSinceEpoch;
    final mergedPath = path.join(tempDir.path, 'chronologe_final_$ts.wav');

    File? mergedFile;
    try {
      mergedFile = await _mergeWavSegments(_segmentPaths, mergedPath);
      if (mergedFile == null || await mergedFile.length() == 0) {
        await _cleanupAllTempFiles();
        return null;
      }

      final encryptedPath = await _mediaEncryption.encryptFile(
        sourceFile: mergedFile,
        category: MediaCategory.voiceMemo,
        deleteSource: true,
      );
      await _cleanupAllTempFiles();
      return encryptedPath;
    } catch (_) {
      if (mergedFile != null) await _safeDelete(mergedFile);
      await _cleanupAllTempFiles();
      rethrow;
    }
  }

  /// Aborts recording and deletes all temporary segment and preview files.
  Future<void> cancel() async {
    try {
      if (await _recorder.isRecording() || await _recorder.isPaused()) {
        await _recorder.cancel();
      }
    } catch (_) {
      // Fall through to temp-file cleanup.
    }
    await _cleanupAllTempFiles();
  }

  Future<void> dispose() async {
    await cancel();
    await _recorder.dispose();
  }

  Future<void> _startNewSegment() async {
    final tempDir = await getTemporaryDirectory();
    final ts = DateTime.now().toUtc().microsecondsSinceEpoch;
    final segPath = path.join(
      tempDir.path,
      'chronologe_seg_${_segmentPaths.length}_$ts.wav',
    );
    _activeSegmentPath = segPath;

    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: _sampleRate,
        numChannels: _numChannels,
      ),
      path: segPath,
    );
  }

  Future<void> _finalizeActiveSegment() async {
    final activePath = _activeSegmentPath;
    if (activePath == null) return;
    _activeSegmentPath = null;

    String? stoppedPath;
    try {
      if (await _recorder.isRecording() || await _recorder.isPaused()) {
        stoppedPath = await _recorder.stop();
      }
    } catch (_) {
      stoppedPath = activePath;
    }

    final resolvedPath = stoppedPath ?? activePath;
    final file = File(resolvedPath);
    if (await file.exists() && await file.length() > 44) {
      _segmentPaths.add(resolvedPath);
    } else {
      await _safeDelete(file);
    }
  }

  /// Merges one or more platform WAV files into a canonical 44-byte RIFF PCM
  /// WAV file, stripping any platform-specific metadata/FLLR chunks.
  Future<File?> _mergeWavSegments(
    List<String> segmentPaths,
    String outputPath,
  ) async {
    final pcmChunks = <Uint8List>[];
    int totalPcmBytes = 0;
    int sampleRate = _sampleRate;
    int numChannels = _numChannels;
    int bitsPerSample = 16;

    for (final segPath in segmentPaths) {
      final file = File(segPath);
      if (!await file.exists()) continue;

      final bytes = await file.readAsBytes();
      final parsed = _parseWav(bytes);
      if (parsed == null || parsed.pcmData.isEmpty) continue;

      if (pcmChunks.isEmpty) {
        sampleRate = parsed.sampleRate;
        numChannels = parsed.numChannels;
        bitsPerSample = parsed.bitsPerSample;
      }
      pcmChunks.add(parsed.pcmData);
      totalPcmBytes += parsed.pcmData.length;
    }

    if (totalPcmBytes == 0) return null;

    final header = _buildWavHeader(
      dataLength: totalPcmBytes,
      sampleRate: sampleRate,
      numChannels: numChannels,
      bitsPerSample: bitsPerSample,
    );

    final outFile = File(outputPath);
    final sink = outFile.openWrite();
    sink.add(header);
    for (final chunk in pcmChunks) {
      sink.add(chunk);
    }
    await sink.flush();
    await sink.close();
    return outFile;
  }

  _ParsedWav? _parseWav(Uint8List bytes) {
    if (bytes.length < 44) return null;
    if (String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' ||
        String.fromCharCodes(bytes.sublist(8, 12)) != 'WAVE') {
      return null;
    }

    int sampleRate = _sampleRate;
    int numChannels = _numChannels;
    int bitsPerSample = 16;
    Uint8List? pcmData;

    int offset = 12;
    while (offset + 8 <= bytes.length) {
      final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkSize = ByteData.sublistView(
        bytes,
        offset + 4,
        offset + 8,
      ).getUint32(0, Endian.little);
      final dataStart = offset + 8;
      final dataEnd = math.min(dataStart + chunkSize, bytes.length);

      if (chunkId == 'fmt ' && dataEnd - dataStart >= 16) {
        final fmt = ByteData.sublistView(bytes, dataStart, dataEnd);
        numChannels = fmt.getUint16(2, Endian.little);
        sampleRate = fmt.getUint32(4, Endian.little);
        bitsPerSample = fmt.getUint16(14, Endian.little);
      } else if (chunkId == 'data') {
        pcmData = bytes.sublist(dataStart, dataEnd);
        break;
      }

      offset = dataStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (pcmData == null) return null;
    return _ParsedWav(
      sampleRate: sampleRate,
      numChannels: numChannels,
      bitsPerSample: bitsPerSample,
      pcmData: pcmData,
    );
  }

  Uint8List _buildWavHeader({
    required int dataLength,
    required int sampleRate,
    required int numChannels,
    required int bitsPerSample,
  }) {
    final byteRate = sampleRate * numChannels * (bitsPerSample ~/ 8);
    final blockAlign = numChannels * (bitsPerSample ~/ 8);
    final header = ByteData(44);

    void writeAscii(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        header.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    header.setUint32(4, 36 + dataLength, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    header.setUint32(16, 16, Endian.little); // PCM chunk size
    header.setUint16(20, 1, Endian.little); // PCM audio format
    header.setUint16(22, numChannels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, bitsPerSample, Endian.little);
    writeAscii(36, 'data');
    header.setUint32(40, dataLength, Endian.little);

    return header.buffer.asUint8List();
  }

  Future<void> _deletePreviewFile() async {
    final preview = _previewPath;
    _previewPath = null;
    if (preview != null) {
      await _safeDelete(File(preview));
    }
  }

  Future<void> _cleanupAllTempFiles() async {
    final active = _activeSegmentPath;
    _activeSegmentPath = null;
    if (active != null) await _safeDelete(File(active));

    await _deletePreviewFile();

    final segments = List<String>.from(_segmentPaths);
    _segmentPaths.clear();
    for (final seg in segments) {
      await _safeDelete(File(seg));
    }
  }

  Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore cleanup race conditions.
    }
  }
}

class _ParsedWav {
  const _ParsedWav({
    required this.sampleRate,
    required this.numChannels,
    required this.bitsPerSample,
    required this.pcmData,
  });

  final int sampleRate;
  final int numChannels;
  final int bitsPerSample;
  final Uint8List pcmData;
}

class VoiceMemoPlaybackState {
  const VoiceMemoPlaybackState({
    this.activeFilePath,
    this.isLoading = false,
    this.isPlaying = false,
    this.positionMs = 0,
    this.durationMs = 0,
    this.errorMessage,
  });

  final String? activeFilePath;
  final bool isLoading;
  final bool isPlaying;
  final int positionMs;
  final int durationMs;
  final String? errorMessage;

  double get progress {
    if (durationMs <= 0) return 0;
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  bool isActive(String filePath) => activeFilePath == filePath;
}

/// Manages single-active encrypted voice memo playback with strict temp-file
/// cleanup on completion, switch, stop, or dispose.
class VoiceMemoPlayerController extends ChangeNotifier {
  VoiceMemoPlayerController({
    required this._mediaEncryption,
    AudioPlayer? player,
  }) : _player = player ?? AudioPlayer() {
    _positionSub = _player.positionStream.listen((pos) {
      if (_state.activeFilePath == null) return;
      _updateState(
        VoiceMemoPlaybackState(
          activeFilePath: _state.activeFilePath,
          isLoading: _state.isLoading,
          isPlaying: _state.isPlaying,
          positionMs: pos.inMilliseconds,
          durationMs: _state.durationMs,
        ),
      );
    });

    _durationSub = _player.durationStream.listen((dur) {
      if (_state.activeFilePath == null || dur == null) return;
      _updateState(
        VoiceMemoPlaybackState(
          activeFilePath: _state.activeFilePath,
          isLoading: _state.isLoading,
          isPlaying: _state.isPlaying,
          positionMs: _state.positionMs,
          durationMs: dur.inMilliseconds,
        ),
      );
    });

    _playerStateSub = _player.playerStateStream.listen((playerState) {
      if (_state.activeFilePath == null) return;
      if (playerState.processingState == ProcessingState.completed) {
        unawaited(stopAndCleanup());
        return;
      }

      _updateState(
        VoiceMemoPlaybackState(
          activeFilePath: _state.activeFilePath,
          isLoading:
              playerState.processingState == ProcessingState.loading ||
              playerState.processingState == ProcessingState.buffering,
          isPlaying: playerState.playing,
          positionMs: _state.positionMs,
          durationMs: _state.durationMs,
        ),
      );
    });
  }

  final MediaEncryptionService _mediaEncryption;
  final AudioPlayer _player;

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _playerStateSub;

  VoiceMemoPlaybackState _state = const VoiceMemoPlaybackState();
  File? _activeTempFile;
  bool _disposed = false;

  VoiceMemoPlaybackState get state => _state;

  Future<void> togglePlayback({
    required String encryptedPath,
    int? fallbackDurationMs,
    double? initialProgress,
  }) async {
    if (_disposed) return;

    if (_state.activeFilePath == encryptedPath && !_state.isLoading) {
      if (initialProgress != null && _state.durationMs > 0) {
        final targetMs = (_state.durationMs * initialProgress.clamp(0.0, 1.0))
            .round();
        await _player.seek(Duration(milliseconds: targetMs));
        if (!_player.playing) await _player.play();
        return;
      }

      if (_player.playing) {
        await _player.pause();
      } else {
        await _player.play();
      }
      return;
    }

    await stopAndCleanup();
    if (_disposed) return;

    _updateState(
      VoiceMemoPlaybackState(
        activeFilePath: encryptedPath,
        isLoading: true,
        durationMs: fallbackDurationMs ?? 0,
      ),
    );

    try {
      final rawTempFile = await _mediaEncryption.decryptToTempFile(
        encryptedPath,
        extension: '.wav',
      );
      if (_disposed) {
        await _mediaEncryption.deleteTempFile(rawTempFile);
        return;
      }

      final tempFile = await _ensureMatchingExtension(rawTempFile);
      _activeTempFile = tempFile;

      final detectedDuration = await _player.setFilePath(tempFile.path);
      if (_disposed) {
        await stopAndCleanup();
        return;
      }

      final resolvedDurationMs =
          detectedDuration?.inMilliseconds ?? (fallbackDurationMs ?? 0);
      var startPosMs = 0;
      if (initialProgress != null && resolvedDurationMs > 0) {
        startPosMs = (resolvedDurationMs * initialProgress.clamp(0.0, 1.0))
            .round();
        await _player.seek(Duration(milliseconds: startPosMs));
      }

      _updateState(
        VoiceMemoPlaybackState(
          activeFilePath: encryptedPath,
          isLoading: false,
          isPlaying: true,
          positionMs: startPosMs,
          durationMs: resolvedDurationMs,
        ),
      );

      await _player.play();
    } catch (_) {
      await stopAndCleanup(
        errorMessage: 'Could not play this voice memo. Please try again.',
      );
    }
  }

  Future<void> seekToProgress({
    required String encryptedPath,
    required double progress,
    int? fallbackDurationMs,
  }) {
    return togglePlayback(
      encryptedPath: encryptedPath,
      fallbackDurationMs: fallbackDurationMs,
      initialProgress: progress,
    );
  }

  Future<File> _ensureMatchingExtension(File file) async {
    final raf = await file.open();
    try {
      final header = await raf.read(4);
      final isWav =
          header.length == 4 &&
          header[0] == 0x52 && // R
          header[1] == 0x49 && // I
          header[2] == 0x46 && // F
          header[3] == 0x46; // F
      if (isWav) return file;
    } finally {
      await raf.close();
    }

    final m4aPath = file.path.replaceFirst(RegExp(r'\.wav$'), '.m4a');
    return file.rename(m4aPath);
  }

  /// Stops playback and immediately deletes the decrypted temporary audio file.
  Future<void> stopAndCleanup({String? errorMessage}) async {
    final tempFile = _activeTempFile;
    _activeTempFile = null;

    try {
      await _player.stop();
    } catch (_) {
      // Continue to temp-file cleanup.
    }

    if (tempFile != null) {
      try {
        await _mediaEncryption.deleteTempFile(tempFile);
      } catch (_) {
        // Startup sweep in main.dart remains as a safety net.
      }
    }

    if (!_disposed) {
      _updateState(VoiceMemoPlaybackState(errorMessage: errorMessage));
    }
  }

  void _updateState(VoiceMemoPlaybackState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _positionSub?.cancel();
    _durationSub?.cancel();
    _playerStateSub?.cancel();

    final tempFile = _activeTempFile;
    _activeTempFile = null;
    unawaited(_disposeAsync(tempFile));
    super.dispose();
  }

  Future<void> _disposeAsync(File? tempFile) async {
    try {
      await _player.stop();
      await _player.dispose();
    } catch (_) {
      // Ignore disposal errors.
    }
    if (tempFile != null) {
      try {
        await _mediaEncryption.deleteTempFile(tempFile);
      } catch (_) {
        // Ignore cleanup errors.
      }
    }
  }
}