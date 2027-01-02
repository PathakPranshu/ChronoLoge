import 'package:chronologe/core/routing/routes.dart';
import 'package:chronologe/core/utils/gradient_rotation_matrix.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/utils/large_button.dart';
import '../../data/models/diary_mood.dart';
import '../../shared/widgets/mood_face_icon.dart';
import '../viewmodels/mood_selector_viewmodel.dart';

class MoodSelectorScreen extends ConsumerStatefulWidget {
  const MoodSelectorScreen({
    super.key,
    this.initialMood = DiaryMood.neutral,
    this.title = 'Create New Diary',
    this.confirmLabel = 'Proceed',
    this.editDate,
    this.onMoodConfirmed,
  });

  final DiaryMood initialMood;
  final String title;
  final String confirmLabel;

  final String? editDate;

  /// Custom handler for Create Diary flow.
  /// If omitted, the screen pops and returns the selected [DiaryMood].
  final ValueChanged<DiaryMood>? onMoodConfirmed;

  @override
  ConsumerState<MoodSelectorScreen> createState() => _MoodSelectorScreenState();
}

class _MoodSelectorScreenState extends ConsumerState<MoodSelectorScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(moodSelectorViewModelProvider.notifier)
          .initialize(widget.initialMood);
    });
  }

  /// Platform Specific Haptic Feedback for [mood] Changes
  void _triggerMoodHaptics() {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      HapticFeedback.selectionClick();
    } else {
      HapticFeedback.vibrate();
    }
  }

  void _onSelectMood(DiaryMood mood) {
    final current = ref.read(moodSelectorViewModelProvider).selectedMood;
    if (current == mood) return;
    _triggerMoodHaptics();
    ref.read(moodSelectorViewModelProvider.notifier).selectMood(mood);
  }

  void _onHorizontalSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 200) return;

    final delta = velocity < 0 ? 1 : -1;
    final changed = ref
        .read(moodSelectorViewModelProvider.notifier)
        .stepMood(delta);
    if (changed) {
      _triggerMoodHaptics();
    }
  }

  Future<void> _onConfirm() async {
    final state = ref.read(moodSelectorViewModelProvider);
    final selectedMood = state.selectedMood;

    if (widget.editDate != null) {
      final saved = await ref
          .read(moodSelectorViewModelProvider.notifier)
          .saveMoodForDate(widget.editDate!);
      if (!saved || !mounted) return;
    }

    if (widget.onMoodConfirmed != null) {
      widget.onMoodConfirmed!(selectedMood);
      context.push(Routes.createDiary);
    } else if (mounted) {
      context.pop(selectedMood);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    final state = ref.watch(moodSelectorViewModelProvider);
    final selectedMood = state.selectedMood;
    final activeMoodColors = selectedMood.colorsOf(context);

    ref.listen<MoodSelectorState>(moodSelectorViewModelProvider, (prev, next) {
      if (next.errorMessage != null &&
          next.errorMessage != prev?.errorMessage) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(next.errorMessage!)));
      }
    });

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
      ),
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: colors.surface,
          gradient: RadialGradient(
            center: const Alignment(0.0, 0.02),
            radius: 0.35,
            colors: [
              Color.alphaBlend(
                colors.surface.withValues(alpha: 0.2),
                activeMoodColors.glowColor.withValues(alpha: 0.95),
              ),
              colors.surface.withAlpha(80),
            ],
            stops: const [0.0, 1],
            transform: const GradientRotationMatrix(),
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Column(
              children: [
                const SizedBox(height: 32),
                Text(
                  "How's Your Mood?",
                  textAlign: TextAlign.center,
                  style: textTheme.displaySmall?.copyWith(
                    color: colors.onSurface,
                  ),
                ),

                const Spacer(),

                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragEnd: _onHorizontalSwipe,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 240),
                        switchInCurve: Curves.easeOutBack,
                        switchOutCurve: Curves.easeIn,
                        transitionBuilder: (child, animation) {
                          return FadeTransition(
                            opacity: animation,
                            child: ScaleTransition(
                              scale: Tween<double>(
                                begin: 0.78,
                                end: 1.0,
                              ).animate(animation),
                              child: child,
                            ),
                          );
                        },
                        child: Row(
                          key: ValueKey(selectedMood),
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            MoodFaceIcon(
                              mood: selectedMood,
                              size: 164,
                              showCircle: true,
                              iconPadding: const EdgeInsets.all(32),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 28),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: Text(
                          selectedMood.feelingPhrase,
                          key: ValueKey(selectedMood.feelingPhrase),
                          style: textTheme.headlineMedium?.copyWith(
                            color: theme.brightness == Brightness.light
                                ? activeMoodColors.iconColor
                                : activeMoodColors.backgroundColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const Spacer(),

                _MoodPillBar(
                  selectedMood: selectedMood,
                  enabled: !state.isSaving,
                  onSelect: _onSelectMood,
                ),

                const SizedBox(height: 36),

                Row(
                  children: [
                    Expanded(
                      child: LargeButton(
                        onPressed: state.isSaving ? null : _onConfirm,
                        child: state.isSaving
                            ? const SizedBox(
                                height: 24,
                                width: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(widget.confirmLabel),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MoodPillBar extends StatelessWidget {
  const _MoodPillBar({
    required this.selectedMood,
    required this.enabled,
    required this.onSelect,
  });

  final DiaryMood selectedMood;
  final bool enabled;
  final ValueChanged<DiaryMood> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: isDark
            ? colors.surfaceContainerLow.withValues(alpha: 0.85)
            : colors.surfaceContainerLowest.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: isDark ? 0.3 : 0.6),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.06),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: DiaryMood.values
            .map((mood) {
              final isSelected = mood == selectedMood;
              final moodColors = mood.colorsOf(context);
              final iconColor = isSelected
                  ? moodColors.backgroundColor
                  : colors.onSurfaceVariant.withValues(alpha: 0.65);

              return Expanded(
                child: Semantics(
                  button: true,
                  selected: isSelected,
                  label: mood.label,
                  child: Tooltip(
                    message: mood.label,
                    excludeFromSemantics: true,
                    preferBelow: false,
                    child: InkResponse(
                      onTap: enabled ? () => onSelect(mood) : null,
                      radius: 26,
                      child: SizedBox(
                        height: 48,
                        child: Center(
                          child: AnimatedScale(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOut,
                            scale: isSelected ? 1.15 : 1.0,
                            child: MoodFaceIcon(
                              mood: mood,
                              size: 28,
                              showCircle: false,
                              usePillIcon: true,
                              iconColorOverride: iconColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            })
            .toList(growable: false),
      ),
    );
  }
}
