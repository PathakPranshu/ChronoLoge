import 'dart:async';

import 'package:chronologe/core/themes/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:record/record.dart';

import '../../../../../core/services/media_encryption_service.dart';
import '../../../../../core/services/voice_memo_service.dart';
import '../../../data/models/create_diary_models.dart';
import 'audio_waveform_view.dart';

class VoiceMemoRecorderSheet extends ConsumerStatefulWidget {
  const VoiceMemoRecorderSheet({super.key});

  static Future<RecordedVoiceMemo?> show(BuildContext context) {
    return showModalBottomSheet<RecordedVoiceMemo>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      builder: (_) => const VoiceMemoRecorderSheet(),
    );
  }

  @override
  ConsumerState<VoiceMemoRecorderSheet> createState() =>
      _VoiceMemoRecorderSheetState();
}

class _VoiceMemoRecorderSheetState
    extends ConsumerState<VoiceMemoRecorderSheet> {
  static const int _visibleBars = 44;
  static const int _savedWaveformBars = 40;
  static const int _maxDurationMs = 5 * 60 * 1000; // 5-minute safety cap

  late final VoiceMemoRecorderService _recorderService;
  final AudioPlayer _previewPlayer = AudioPlayer();
  final Stopwatch _stopwatch = Stopwatch();

  // Starts with (0.0) so unrecorded slots stay empty.
  List<double> _liveLevels = List<double>.filled(_visibleBars, 0.0);
  final List<double> _recordedSamples = <double>[];
  List<double> _previewWaveform = const <double>[];

  Timer? _clockTimer;
  StreamSubscription<Amplitude>? _ampSub;
  StreamSubscription<Duration>? _previewPosSub;
  StreamSubscription<Duration?>? _previewDurSub;
  StreamSubscription<PlayerState>? _previewStateSub;

  bool _isInitializing = true;
  bool _isPaused = false;
  bool _isTransitioning = false;
  bool _isSaving = false;
  bool _isPreviewReady = false;
  bool _isPreviewPlaying = false;
  int _elapsedMs = 0;
  int _previewPositionMs = 0;
  int _previewDurationMs = 0;
  String? _errorMessage;
  String _selectedLanguage = 'en';

  @override
  void initState() {
    super.initState();
    _recorderService = VoiceMemoRecorderService(
      mediaEncryption: ref.read(mediaEncryptionServiceProvider),
    );
    _bindPreviewStreams();
    _beginRecording();
  }

  void _bindPreviewStreams() {
    _previewPosSub = _previewPlayer.positionStream.listen((pos) {
      if (!mounted || !_isPaused) return;
      setState(() => _previewPositionMs = pos.inMilliseconds);
    });

    _previewDurSub = _previewPlayer.durationStream.listen((dur) {
      if (!mounted || dur == null) return;
      setState(() => _previewDurationMs = dur.inMilliseconds);
    });

    _previewStateSub = _previewPlayer.playerStateStream.listen((playerState) {
      if (!mounted) return;
      if (playerState.processingState == ProcessingState.completed) {
        unawaited(_resetPreviewToStart());
        return;
      }
      if (_isPreviewPlaying != playerState.playing) {
        setState(() => _isPreviewPlaying = playerState.playing);
      }
    });
  }

  Future<void> _resetPreviewToStart() async {
    try {
      await _previewPlayer.pause();
      await _previewPlayer.seek(Duration.zero);
    } catch (_) {
    }
    if (mounted) {
      setState(() {
        _isPreviewPlaying = false;
        _previewPositionMs = 0;
      });
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _ampSub?.cancel();
    _previewPosSub?.cancel();
    _previewDurSub?.cancel();
    _previewStateSub?.cancel();
    unawaited(_disposeResources());
    super.dispose();
  }

  Future<void> _disposeResources() async {
    try {
      await _previewPlayer.stop();
      await _previewPlayer.dispose();
    } catch (_) {
    }
    await _recorderService.dispose();
  }

  Future<void> _beginRecording() async {
    try {
      final started = await _recorderService.startRecording();
      if (!mounted) return;

      if (!started) {
        setState(() {
          _isInitializing = false;
          _errorMessage =
              'Microphone permission is required to record a voice memo.';
        });
        return;
      }

      _stopwatch.start();
      _clockTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted || _isPaused) return;
        final elapsed = _stopwatch.elapsedMilliseconds;
        setState(() => _elapsedMs = elapsed);
        if (elapsed >= _maxDurationMs && !_isSaving) {
          unawaited(_saveRecording());
        }
      });

      _ampSub = _recorderService.amplitudeStream.listen((amp) {
        if (!mounted || _isPaused || _isSaving || _isTransitioning) return;
        final normalized = WaveformSampler.normalizeDb(amp.current);
        _recordedSamples.add(normalized);
        setState(() {
          _liveLevels = [..._liveLevels.skip(1), normalized];
        });
      });

      setState(() => _isInitializing = false);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _errorMessage = 'Could not start microphone recording.';
      });
    }
  }

  Future<void> _togglePause() async {
    if (_isSaving || _isInitializing || _isTransitioning) return;

    setState(() => _isTransitioning = true);

    try {
      if (_isPaused) {
        // Resume recording: break down preview playback and start next segment.
        await _previewPlayer.stop();
        await _recorderService.resumeRecording();
        _stopwatch.start();

        if (!mounted) return;
        setState(() {
          _isPaused = false;
          _isTransitioning = false;
          _isPreviewReady = false;
          _isPreviewPlaying = false;
          _previewPositionMs = 0;
        });
      } else {
        // Pause recording: finalize current segment and prepare preview audio.
        _stopwatch.stop();
        final snapshotWaveform = WaveformSampler.downsample(
          _recordedSamples,
          targetCount: _savedWaveformBars,
        );

        setState(() {
          _isPaused = true;
          _isPreviewReady = false;
          _isPreviewPlaying = false;
          _previewPositionMs = 0;
          _previewDurationMs = _elapsedMs;
          _previewWaveform = snapshotWaveform;
        });

        final previewPath = await _recorderService.pauseAndBuildPreview();
        if (!mounted) return;

        if (previewPath != null) {
          final detected = await _previewPlayer.setFilePath(previewPath);
          if (!mounted) return;
          setState(() {
            _isPreviewReady = true;
            _isTransitioning = false;
            if (detected != null && detected.inMilliseconds > 0) {
              _previewDurationMs = detected.inMilliseconds;
            }
          });
        } else {
          setState(() => _isTransitioning = false);
        }
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _isTransitioning = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Could not switch recording state. Please try again.'),
          ),
        );
    }
  }

  Future<void> _togglePreviewPlayback() async {
    if (!_isPaused || !_isPreviewReady || _isTransitioning || _isSaving) return;
    if (_previewPlayer.playing) {
      await _previewPlayer.pause();
    } else {
      await _previewPlayer.play();
    }
  }

  Future<void> _seekPreview(double progress) async {
    if (!_isPaused || !_isPreviewReady || _previewDurationMs <= 0) return;
    final targetMs = (_previewDurationMs * progress.clamp(0.0, 1.0)).round();
    await _previewPlayer.seek(Duration(milliseconds: targetMs));
    if (mounted) {
      setState(() => _previewPositionMs = targetMs);
    }
  }

  Future<void> _cancelRecording() async {
    if (_isSaving) return;
    _clockTimer?.cancel();
    _ampSub?.cancel();
    _stopwatch.stop();
    try {
      await _previewPlayer.stop();
    } catch (_) {
      // Ignore preview stop errors on cancel.
    }
    await _recorderService.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _saveRecording() async {
    if (_isSaving || _isInitializing || _isTransitioning) return;

    final durationMs = _stopwatch.elapsedMilliseconds;
    if (durationMs < 500) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Recording is too short to save.')),
        );
      return;
    }

    setState(() => _isSaving = true);
    _clockTimer?.cancel();
    _ampSub?.cancel();
    _stopwatch.stop();

    try {
      await _previewPlayer.stop();
      final encryptedPath = await _recorderService.stopAndEncrypt();
      if (!mounted) return;

      if (encryptedPath == null) {
        setState(() {
          _isSaving = false;
          _errorMessage = 'No audio was captured. Please try again.';
        });
        return;
      }

      final waveform = WaveformSampler.downsample(
        _recordedSamples,
        targetCount: _savedWaveformBars,
      );

      Navigator.of(context).pop(
        RecordedVoiceMemo(
          encryptedPath: encryptedPath,
          durationMs: durationMs,
          transcriptLanguage: _selectedLanguage,
          waveform: waveform,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = 'Failed to encrypt and save voice memo.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final langLabel =
        TranscriptLanguagePresets.codes[_selectedLanguage] ??
        _selectedLanguage.toUpperCase();

    final previewProgress = (_isPaused && _previewDurationMs > 0)
        ? (_previewPositionMs / _previewDurationMs).clamp(0.0, 1.0)
        : 0.0;

    final displayedMs =
        (_isPaused && (_isPreviewPlaying || _previewPositionMs > 0))
        ? _previewPositionMs
        : _elapsedMs;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_cancelRecording());
      },
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: _errorMessage != null
                          ? colors.outline
                          : (_isPaused ? colors.tertiary : colors.error),
                      shape: _isPaused ? BoxShape.rectangle : BoxShape.circle,
                      borderRadius: _isPaused
                          ? BorderRadius.circular(1)
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _isSaving
                        ? 'Encrypting memo...'
                        : (_isPaused
                              ? (_isPreviewPlaying ? 'Playing Preview' : 'Paused')
                              : 'Recording Voice Memo'),
                    style: textTheme.titleMedium?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  PopupMenuButton<String>(
                    tooltip: 'Transcript language',
                    initialValue: _selectedLanguage,
                    onSelected: (lang) =>
                        setState(() => _selectedLanguage = lang),
                    itemBuilder: (_) => TranscriptLanguagePresets.codes.entries
                        .map(
                          (e) => PopupMenuItem<String>(
                            value: e.key,
                            child: Text('${e.value} (${e.key})'),
                          ),
                        )
                        .toList(growable: false),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      child: Text(
                        'Lang: $langLabel',
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              if (_errorMessage != null) ...[
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(color: colors.error),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ] else ...[
                Text(
                  _isPaused && (_isPreviewPlaying || _previewPositionMs > 0)
                      ? '${_formatClock(displayedMs)} / ${_formatClock(_elapsedMs)}'
                      : _formatClock(displayedMs),
                  style: textTheme.displaySmall?.copyWith(
                    color: colors.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 18),

                Row(
                  children: [
                    if (_isPaused) ...[
                      Material(
                        color: colors.primaryContainer.withValues(alpha: 0.8),
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _isPreviewReady && !_isTransitioning
                              ? _togglePreviewPlayback
                              : null,
                          child: SizedBox(
                            width: 36,
                            height: 36,
                            child: Center(
                              child: _isTransitioning && !_isPreviewReady
                                  ? SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: colors.primary,
                                      ),
                                    )
                                  : Icon(
                                      _isPreviewPlaying
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      color: colors.onPrimaryContainer,
                                      size: 24,
                                    ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: _isPaused
                          ? AudioWaveformView(
                              samples: _previewWaveform,
                              height: 48,
                              isLive: false,
                              progress: previewProgress,
                              activeColor: colors.primary,
                              inactiveColor: colors.outlineVariant,
                              onSeek: _isPreviewReady ? _seekPreview : null,
                            )
                          : AudioWaveformView(
                              samples: _liveLevels,
                              height: 48,
                              isLive: true,
                              fadeLeadingEdge: true,
                              activeColor: colors.primary,
                              inactiveColor: colors.outlineVariant,
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton.filled(
                      tooltip: 'Discard recording',
                      iconSize: 26,
                      padding: const EdgeInsets.all(14),
                      style: IconButton.styleFrom(
                        backgroundColor: colors.error,
                      ),
                      onPressed: _isSaving ? null : _cancelRecording,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: colors.onError,
                      ),
                    ),

                    IconButton.filledTonal(
                      tooltip: _isPaused ? 'Resume' : 'Pause',
                      iconSize: 28,
                      padding: _isPaused
                          ? const EdgeInsets.all(4)
                          : const EdgeInsets.all(16),
                      style: CustomTheme.bouncyButtonStyle().merge(
                        IconButton.styleFrom(
                          backgroundColor: colors.inverseSurface.withValues(
                            alpha: 0.2,
                          ),
                          foregroundColor: colors.inverseSurface,
                        ),
                      ),
                      onPressed:
                          _isSaving || _isInitializing || _isTransitioning
                          ? null
                          : _togglePause,
                      icon: _isPaused
                          ? const Icon(
                              Icons.circle,
                              size: 52,
                              color: Colors.red,
                            )
                          : const Icon(Icons.pause_rounded),
                    ),

                    IconButton.filled(
                      tooltip: 'Save encrypted voice memo',
                      iconSize: 24,
                      padding: const EdgeInsets.all(12),
                      onPressed:
                          _isSaving || _isInitializing || _isTransitioning
                          ? null
                          : _saveRecording,
                      icon: _isSaving
                          ? SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: colors.onPrimary,
                              ),
                            )
                          : const Icon(Icons.check_rounded),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _formatClock(int ms) {
    final totalSeconds = ms ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}