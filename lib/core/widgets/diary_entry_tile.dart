import 'package:flutter/material.dart';

import '../database/diary_database.dart';
import '../utils/display_helpers.dart';
import 'encrypted_media_image.dart';
import '../themes/app_tokens.dart';

/// One diary day in a list: its photo or date, title and first lines. Used by
/// Entries and Search.
class DiaryEntryTile extends StatelessWidget {
  const DiaryEntryTile({required this.entry, this.onTap, super.key});

  final DiaryEntryMap entry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final title = entry['title'] as String? ?? '';
    final text = entry['text_data'] as String? ?? '';
    final mood = entry['mood'] as String? ?? '';
    final date = entry['date'] as String? ?? '';

    final day = DateTime.tryParse(date);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dateLabel = day == null
        ? date
        : MaterialLocalizations.of(context).formatMediumDate(day);
    final photos = (entry['images_loc'] as List?)?.whereType<String>();
    final cover = photos?.firstOrNull;
    final subtitle = [
      if (title.isNotEmpty) dateLabel,
      if (mood.isNotEmpty) '${moodEmoji(mood) ?? ''} $mood',
    ].join('  ·  ');
    return Card(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Row(
            children: [
              if (cover != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 52,
                    height: 60,
                    child: EncryptedMediaImage(filePath: cover),
                  ),
                )
              else
                Container(
                  width: 52,
                  constraints: const BoxConstraints(minHeight: 60),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (day != null) ...[
                        Text(
                          const [
                            'JAN',
                            'FEB',
                            'MAR',
                            'APR',
                            'MAY',
                            'JUN',
                            'JUL',
                            'AUG',
                            'SEP',
                            'OCT',
                            'NOV',
                            'DEC',
                          ][day.month - 1],
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.primary,
                            letterSpacing: 1.1,
                          ),
                        ),
                        Text('${day.day}', style: theme.textTheme.titleLarge),
                      ] else
                        const Icon(Icons.book_outlined),
                    ],
                  ),
                ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.isEmpty ? dateLabel : title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    if (text.isNotEmpty)
                      Text(
                        text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: colors.onSurfaceVariant,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
