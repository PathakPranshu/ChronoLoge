import 'package:flutter/material.dart';

class AudioWaveformView extends StatefulWidget {
  const AudioWaveformView({
    super.key,
    required this.samples,
    required this.activeColor,
    required this.inactiveColor,
    this.progress = 0.0,
    this.height = 32,
    this.isLive = false,
    this.fadeLeadingEdge = false,
    this.onSeek,
  });

  final List<double> samples;
  final Color activeColor;
  final Color inactiveColor;
  final double progress;
  final double height;
  final bool isLive;
  final bool fadeLeadingEdge;
  final ValueChanged<double>? onSeek;

  @override
  State<AudioWaveformView> createState() => _AudioWaveformViewState();
}

class _AudioWaveformViewState extends State<AudioWaveformView> {
  double? _dragProgress;

  double _fractionForDx(double dx, double maxWidth) {
    if (maxWidth <= 0) return 0;
    return (dx / maxWidth).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final effectiveProgress = _dragProgress ?? widget.progress;

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final painter = CustomPaint(
            painter: _AudioWaveformPainter(
              samples: widget.samples,
              activeColor: widget.activeColor,
              inactiveColor: widget.inactiveColor,
              progress: effectiveProgress,
              isLive: widget.isLive,
              fadeLeadingEdge: widget.fadeLeadingEdge,
            ),
          );

          final onSeek = widget.onSeek;
          if (onSeek == null || widget.isLive) return painter;

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              onSeek(
                _fractionForDx(details.localPosition.dx, constraints.maxWidth),
              );
            },
            onHorizontalDragStart: (details) {
              setState(() {
                _dragProgress = _fractionForDx(
                  details.localPosition.dx,
                  constraints.maxWidth,
                );
              });
            },
            onHorizontalDragUpdate: (details) {
              setState(() {
                _dragProgress = _fractionForDx(
                  details.localPosition.dx,
                  constraints.maxWidth,
                );
              });
            },
            onHorizontalDragEnd: (_) {
              final target = _dragProgress;
              setState(() => _dragProgress = null);
              if (target != null) onSeek(target);
            },
            onHorizontalDragCancel: () {
              setState(() => _dragProgress = null);
            },
            child: painter,
          );
        },
      ),
    );
  }
}

class _AudioWaveformPainter extends CustomPainter {
  const _AudioWaveformPainter({
    required this.samples,
    required this.activeColor,
    required this.inactiveColor,
    required this.progress,
    required this.isLive,
    required this.fadeLeadingEdge,
  });

  final List<double> samples;
  final Color activeColor;
  final Color inactiveColor;
  final double progress;
  final bool isLive;
  final bool fadeLeadingEdge;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty || size.width <= 0 || size.height <= 0) return;

    final count = samples.length;
    final slotWidth = size.width / count;
    final barWidth = (slotWidth * 0.54).clamp(1.8, 3.6);
    final radius = Radius.circular(barWidth / 2);

    final activePaint = Paint()..color = activeColor;
    final inactivePaint = Paint()..color = inactiveColor;

    for (var i = 0; i < count; i++) {
      final rawLevel = samples[i];

      if (rawLevel <= 0) continue;

      final level = rawLevel.clamp(0.10, 1.0);
      final barHeight = (level * size.height).clamp(barWidth, size.height);
      final left = i * slotWidth + (slotWidth - barWidth) / 2;
      final top = (size.height - barHeight) / 2;

      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, barWidth, barHeight),
        radius,
      );

      if (isLive) {
        if (fadeLeadingEdge && i < 5) {
          final alpha = (i + 1) / 6;
          canvas.drawRRect(
            rect,
            Paint()..color = activeColor.withValues(alpha: alpha),
          );
        } else {
          canvas.drawRRect(rect, activePaint);
        }
      } else {
        final barCenterFraction = (i + 0.5) / count;
        final isPlayed = progress > 0 && barCenterFraction <= progress;
        canvas.drawRRect(rect, isPlayed ? activePaint : inactivePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AudioWaveformPainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.progress != progress ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.isLive != isLive;
  }
}
