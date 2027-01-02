import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_providers.dart';
import '../viewmodels/voice_memo_view_model.dart';
import '../../../core/themes/app_tokens.dart';

/// Opens the recorder and returns the saved audio path, or null on cancel.
Future<String?> showVoiceMemoDialog(
  BuildContext context, {
  required String dateKey,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _VoiceMemoDialog(dateKey: dateKey),
  );
}

// Owns the recorder view model for as long as the popup is open.
class _VoiceMemoDialog extends ConsumerStatefulWidget {
  const _VoiceMemoDialog({required this.dateKey});

  final String dateKey;

  @override
  ConsumerState<_VoiceMemoDialog> createState() => _VoiceMemoDialogState();
}

class _VoiceMemoDialogState extends ConsumerState<_VoiceMemoDialog> {
  late final VoiceMemoViewModel _viewModel;
  bool _isClosing = false;

  @override
  void initState() {
    super.initState();
    _viewModel = VoiceMemoViewModel(
      dateKey: widget.dateKey,
      account: ref.read(accountProvider)!,
    )..addListener(_onChanged);
  }

  @override
  void dispose() {
    _viewModel.removeListener(_onChanged);
    _viewModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_discard());
      },
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxxl),
        child: SizedBox(
          width: 340,
          height: 360,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.xxl),
                child: Column(
                  children: [
                    Text(
                      'Voice memo',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Expanded(
                      child: Center(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          layoutBuilder: (currentChild, previousChildren) =>
                              Stack(
                                alignment: Alignment.center,
                                children: [...previousChildren, ?currentChild],
                              ),
                          child: _buildStage(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton(
                  tooltip: 'Discard voice memo',
                  onPressed: _isClosing ? null : _discard,
                  icon: Icon(Icons.close_rounded, color: colors.primary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStage() {
    final colors = Theme.of(context).colorScheme;
    final stage = _viewModel.stage;
    final paused = stage == VoiceMemoStage.paused;
    return switch (stage) {
      VoiceMemoStage.ready => _RecorderStage(
        key: ValueKey(stage),
        icon: Icons.mic_none_rounded,
        iconColor: colors.onPrimaryContainer,
        badgeColor: colors.primaryContainer,
        time: _formatTimer(Duration.zero),
        controls: [
          IconButton.filled(
            tooltip: 'Start recording',
            onPressed: _viewModel.start,
            iconSize: 30,
            padding: const EdgeInsets.all(AppSpacing.xl),
            icon: const Icon(Icons.play_arrow_rounded),
          ),
        ],
      ),
      VoiceMemoStage.preparing || VoiceMemoStage.stopping => Column(
        key: ValueKey(stage),
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: AppSpacing.lg),
          Text(
            stage == VoiceMemoStage.preparing
                ? 'Preparing microphone...'
                : 'Preparing your preview...',
          ),
        ],
      ),
      // One key for both, so pausing changes the icon without a new page.
      VoiceMemoStage.recording || VoiceMemoStage.paused => _RecorderStage(
        key: const ValueKey('recording'),
        icon: paused ? Icons.mic_off_outlined : Icons.mic_rounded,
        iconColor: paused ? colors.onSurfaceVariant : colors.error,
        badgeColor: paused
            ? colors.surfaceContainerHighest
            : colors.errorContainer,
        time: _formatTimer(_viewModel.elapsed),
        status: paused ? 'Paused' : 'Recording...',
        controls: [
          _RoundControl(
            icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            tooltip: paused ? 'Resume recording' : 'Pause recording',
            onPressed: _viewModel.pauseOrResume,
          ),
          _RoundControl(
            icon: Icons.stop_rounded,
            tooltip: 'Stop recording',
            onPressed: _viewModel.stop,
            color: colors.errorContainer,
            iconColor: colors.onErrorContainer,
          ),
        ],
      ),
      VoiceMemoStage.preview => _RecorderStage(
        key: ValueKey(stage),
        icon: Icons.graphic_eq_rounded,
        iconColor: colors.onPrimaryContainer,
        badgeColor: colors.primaryContainer,
        time: _formatTimer(_viewModel.elapsed, showTenths: false),
        status: 'Ready to add',
        controls: [
          _RoundControl(
            icon: _viewModel.isPlaying
                ? Icons.pause_rounded
                : Icons.replay_rounded,
            tooltip: _viewModel.isPlaying
                ? 'Pause replay'
                : 'Replay voice memo',
            onPressed: _viewModel.replay,
          ),
          _RoundControl(
            icon: Icons.add_rounded,
            tooltip: 'Add voice memo',
            onPressed: _add,
            color: colors.primary,
            iconColor: colors.onPrimary,
          ),
        ],
      ),
      VoiceMemoStage.error => Column(
        key: ValueKey(stage),
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.mic_off_outlined, size: 52),
          const SizedBox(height: AppSpacing.lg),
          Text(
            _viewModel.errorMessage ?? 'The microphone is unavailable.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.xl),
          FilledButton.tonal(onPressed: _discard, child: const Text('Close')),
        ],
      ),
    };
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _discard() async {
    if (_isClosing) return;
    setState(() => _isClosing = true);
    await _viewModel.close(keepRecording: false);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _add() async {
    if (_isClosing) return;
    final recordedPath = _viewModel.recordedPath;
    if (recordedPath == null) return;

    setState(() => _isClosing = true);
    await _viewModel.close(keepRecording: true);
    if (mounted) Navigator.pop(context, recordedPath);
  }
}

/// What every step of the recorder shows: a round icon, the time and the
/// buttons for that step.
class _RecorderStage extends StatelessWidget {
  const _RecorderStage({
    required this.icon,
    required this.iconColor,
    required this.badgeColor,
    required this.time,
    required this.controls,
    this.status,
    super.key,
  });

  final IconData icon;
  final Color iconColor;
  final Color badgeColor;
  final String time;
  final List<Widget> controls;
  final String? status;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 82,
          height: 82,
          decoration: BoxDecoration(color: badgeColor, shape: BoxShape.circle),
          child: Icon(icon, color: iconColor, size: 40),
        ),
        const SizedBox(height: AppSpacing.xl),
        Text(
          time,
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w600,
            // Digits of equal width, so the running timer doesn't wobble.
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (status case final status?) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(status),
        ],
        const SizedBox(height: AppSpacing.xxl),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: AppSpacing.xxxl,
          children: controls,
        ),
      ],
    );
  }
}

class _RoundControl extends StatelessWidget {
  const _RoundControl({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
    this.iconColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color? color;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
    tooltip: tooltip,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      backgroundColor: color,
      foregroundColor: iconColor,
    ),
    iconSize: 28,
    padding: const EdgeInsets.all(AppSpacing.lg),
    icon: Icon(icon),
  );
}

String _formatTimer(Duration duration, {bool showTenths = true}) {
  final minutes = duration.inMinutes.toString().padLeft(2, '0');
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  if (!showTenths) return '$minutes:$seconds';
  final tenths = (duration.inMilliseconds % 1000) ~/ 100;
  return '$minutes:$seconds.$tenths';
}
