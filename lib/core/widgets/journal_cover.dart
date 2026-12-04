import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../themes/app_tokens.dart';

/// The cover of a diary day. The engraved compass is decorative and works offline.
class JournalCover extends StatelessWidget {
  const JournalCover({
    required this.caption,
    required this.title,
    this.detail,
    this.detailIcon = Icons.cloud_outlined,
    this.footer,
    this.background,
    super.key,
  });

  final String caption;
  final String title;
  final String? detail;
  final IconData detailIcon;
  final Widget? footer;

  /// A photo of the place behind the text; the engraved compass otherwise.
  final ImageProvider? background;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = Color.alphaBlend(
      theme.colorScheme.primary.withValues(alpha: .18),
      const Color(0xff182e31),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: ColoredBox(
        color: ink,
        child: Stack(
          children: [
            if (background case final image?) ...[
              Positioned.fill(
                child: Image(
                  image: ResizeImage(image, width: 900),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      const CustomPaint(painter: _AtlasEngraving()),
                ),
              ),
              // Darkens the photo so the white text stays readable.
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x8c000000), Color(0xcc000000)],
                    ),
                  ),
                ),
              ),
            ] else
              const Positioned.fill(
                child: CustomPaint(painter: _AtlasEngraving()),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                AppSpacing.xl,
                AppSpacing.xl,
                AppSpacing.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    caption.toUpperCase(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: const Color(0xffdeebe2),
                      letterSpacing: 1.8,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Padding(
                    padding: const EdgeInsets.only(right: 62),
                    child: Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineLarge?.copyWith(
                        color: Colors.white,
                        height: 1.08,
                      ),
                    ),
                  ),
                  if (detail case final text? when text.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        Icon(
                          detailIcon,
                          size: 17,
                          color: const Color(0xffdeebe2),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            text,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (footer != null) ...[
                    const SizedBox(height: AppSpacing.lg),
                    const Divider(color: Colors.white24),
                    const SizedBox(height: AppSpacing.sm),
                    DefaultTextStyle(
                      style: theme.textTheme.labelLarge!.copyWith(
                        color: Colors.white,
                      ),
                      child: IconTheme(
                        data: const IconThemeData(
                          color: Colors.white,
                          size: 16,
                        ),
                        child: footer!,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AtlasEngraving extends CustomPainter {
  const _AtlasEngraving();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width - 43, size.height * .36);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .85;
    line.shader = const LinearGradient(
      colors: [Colors.transparent, Color(0x536bb7a6)],
    ).createShader(Offset.zero & size);
    for (var ring = 0; ring < 24; ring++) {
      final radius = 48.0 + ring * 7;
      final path = Path();
      for (var step = 0; step <= 96; step++) {
        final a = step * math.pi / 48;
        final contour =
            radius *
            (1 + .13 * math.sin(3 * a + ring * .075) + .10 * math.cos(5 * a));
        final x = center.dx + contour * math.cos(a) * 1.35;
        final y = center.dy + contour * math.sin(a);
        if (step == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path..close(), line);
    }
    final brass = Paint()
      ..color = const Color(0xffc8d9ba)
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, 21, brass);
    canvas.drawCircle(center, 24, brass..color = const Color(0x77c8d9ba));
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(.38);
    final needle = Path()
      ..moveTo(0, -18)
      ..lineTo(6, 4)
      ..lineTo(0, 1)
      ..close();
    brass
      ..style = PaintingStyle.fill
      ..color = const Color(0xffe9efd9);
    canvas.drawPath(needle, brass);
    canvas.rotate(math.pi);
    canvas.drawPath(needle, brass..color = const Color(0xff78a897));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AtlasEngraving oldDelegate) => false;
}

/// A consistent, accessible switch between the different views of a diary.
class JournalTabs extends StatelessWidget implements PreferredSizeWidget {
  const JournalTabs(this.tabs, {this.controller, super.key});

  final List<(IconData, String)> tabs;
  final TabController? controller;

  @override
  Size get preferredSize => const Size.fromHeight(52);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(15),
      ),
      child: TabBar(
        controller: controller,
        padding: const EdgeInsets.all(AppSpacing.xs),
        dividerHeight: 0,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [
            BoxShadow(
              color: Color(0x16000000),
              blurRadius: 4,
              offset: Offset(0, 1),
            ),
          ],
        ),
        labelPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
        labelColor: colors.primary,
        unselectedLabelColor: colors.onSurfaceVariant,
        tabs: [
          for (final (icon, label) in tabs)
            Tab(
              height: 44,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
