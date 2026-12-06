import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../viewmodels/trash_viewmodel.dart';

enum _TrashTab { all, media, location, diary }

enum _TrashItemType { diary, media }

class _TrashItem {
  const _TrashItem({
    required this.type,
    required this.id,
    required this.deletedAt,
    required this.diaryDate,
    required this.title,
    this.subtitle,
    this.imageLocation,
    this.images = const [],
  });

  final _TrashItemType type;
  final String id;
  final String deletedAt;
  final String diaryDate;
  final String title;
  final String? subtitle;
  final String? imageLocation;
  final List<String> images;
}

class TrashScreen extends ConsumerStatefulWidget {
  const TrashScreen({super.key});

  @override
  ConsumerState<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends ConsumerState<TrashScreen> {
  _TrashTab _selectedTab = _TrashTab.all;

  static const _retentionDays = 30;
  static const _footerText =
      'Items in Trash are automatically deleted after 30 days.';

  String _formatDate(String value) {
    final date = DateTime.tryParse(value);

    if (date == null) return value;

    return '${date.day.toString().padLeft(2, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.year}';
  }

  DateTime? _parseDeletionDate(String value) {
    return DateTime.tryParse(value)?.toUtc();
  }

  String _retentionLabel(String deletedAt) {
    final deleted = _parseDeletionDate(deletedAt);

    if (deleted == null) return 'Retention unavailable';

    final elapsedDays = DateTime.now().toUtc().difference(deleted).inDays;
    final remaining = (_retentionDays - elapsedDays).clamp(0, _retentionDays);

    return '$remaining ${remaining == 1 ? 'day' : 'days'} left';
  }

  String _mediaName(String? location) {
    if (location == null || location.trim().isEmpty) {
      return 'Deleted photo';
    }

    final parts = location.split(RegExp(r'[/\\]'));
    final name = parts.isEmpty ? '' : parts.last;

    return name.isEmpty ? 'Deleted photo' : name;
  }

  List<_TrashItem> _buildItems(TrashState state) {
    final items = <_TrashItem>[];

    for (final entry in state.diaryEntries) {
      final date = entry['date']?.toString() ?? '';
      final deletedAt = entry['deleted_at']?.toString() ?? '';

      if (date.isEmpty || deletedAt.isEmpty) continue;

      final title = entry['title']?.toString().trim() ?? '';
      final text = entry['text_data']?.toString().trim() ?? '';
      final images = entry['images_loc'];

      items.add(
        _TrashItem(
          type: _TrashItemType.diary,
          id: date,
          deletedAt: deletedAt,
          diaryDate: date,
          title: title.isEmpty ? 'Untitled diary' : title,
          subtitle: text.isEmpty ? 'Diary entry' : text,
          images: images is List
              ? images.map((image) => image.toString()).toList()
              : const [],
        ),
      );
    }

    for (final media in state.mediaItems) {
      final id = media['id'];
      final date = media['entry_date']?.toString() ?? '';
      final deletedAt = media['deleted_at']?.toString() ?? '';
      final location = media['image_location']?.toString();

      if (id == null || date.isEmpty || deletedAt.isEmpty) continue;

      items.add(
        _TrashItem(
          type: _TrashItemType.media,
          id: id.toString(),
          deletedAt: deletedAt,
          diaryDate: date,
          title: _mediaName(location),
          subtitle: 'Photo',
          imageLocation: location,
        ),
      );
    }

    items.sort((a, b) {
      final first = _parseDeletionDate(a.deletedAt);
      final second = _parseDeletionDate(b.deletedAt);

      if (first == null && second == null) return 0;
      if (first == null) return 1;
      if (second == null) return -1;

      return second.compareTo(first);
    });

    return items;
  }

  List<_TrashItem> _filterItems(List<_TrashItem> items) {
    switch (_selectedTab) {
      case _TrashTab.all:
        return items;
      case _TrashTab.media:
        return items
            .where((item) => item.type == _TrashItemType.media)
            .toList();
      case _TrashTab.diary:
        return items
            .where((item) => item.type == _TrashItemType.diary)
            .toList();
      case _TrashTab.location:
        return [];
    }
  }

  Map<String, List<_TrashItem>> _groupItems(List<_TrashItem> items) {
    final groups = <String, List<_TrashItem>>{};

    for (final item in items) {
      final label = _retentionLabel(item.deletedAt);
      groups.putIfAbsent(label, () => []).add(item);
    }

    return groups;
  }

  String _tabLabel(_TrashTab tab) {
    switch (tab) {
      case _TrashTab.all:
        return 'All';
      case _TrashTab.media:
        return 'Media';
      case _TrashTab.location:
        return 'Location';
      case _TrashTab.diary:
        return 'Diary';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    final scaffoldColor = Color.alphaBlend(
      colors.surfaceTint.withValues(alpha: 0.1),
      colors.surfaceContainer,
    );

    final trashState = ref.watch(trashViewModelProvider);

    return Scaffold(
      backgroundColor: scaffoldColor,
      appBar: AppBar(
        backgroundColor: scaffoldColor,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          'Trash',
          style: textTheme.displaySmall?.copyWith(color: colors.onSurface),
        ),
      ),
      body: Material(
        color: colors.surface,
        clipBehavior: Clip.antiAlias,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Column(
          children: [
            _buildTabs(colors, textTheme),
            Expanded(
              child: trashState.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, stackTrace) => _buildError(colors, textTheme),
                data: (state) {
                  if (_selectedTab == _TrashTab.location) {
                    return _buildLocationEmpty(colors, textTheme);
                  }

                  final items = _filterItems(_buildItems(state));

                  if (items.isEmpty) {
                    return _buildEmpty(colors, textTheme);
                  }

                  return _buildItemList(items, colors, textTheme);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
              child: Text(
                _footerText,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabs(ColorScheme colors, TextTheme textTheme) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Row(
            children: _TrashTab.values.map((tab) {
              final selected = tab == _selectedTab;

              return Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(() => _selectedTab = tab);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      children: [
                        Text(
                          _tabLabel(tab),
                          style: textTheme.labelLarge?.copyWith(
                            color: selected
                                ? colors.primary
                                : colors.onSurfaceVariant,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 8),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: selected ? 28 : 0,
                          height: 3,
                          decoration: BoxDecoration(
                            color: colors.primary,
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        Divider(height: 1, color: colors.outlineVariant.withValues(alpha: 0.4)),
      ],
    );
  }

  Widget _buildItemList(
    List<_TrashItem> items,
    ColorScheme colors,
    TextTheme textTheme,
  ) {
    final groups = _groupItems(items);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
      children: [
        for (final group in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 12, top: 8),
            child: Text(
              group.key,
              style: textTheme.titleSmall?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          for (final item in group.value) ...[
            _buildItemCard(item, colors, textTheme),
            const SizedBox(height: 10),
          ],
        ],
      ],
    );
  }

  Widget _buildItemCard(
    _TrashItem item,
    ColorScheme colors,
    TextTheme textTheme,
  ) {
    final isDiary = item.type == _TrashItemType.diary;

    return Material(
      color: colors.surfaceContainerLowest,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: InkWell(
        onTap: () => _showItemActions(item),
        onLongPress: () => _showItemActions(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              _buildLeading(item, colors),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Diary date: ${_formatDate(item.diaryDate)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (isDiary && item.images.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        '${item.images.length} attached '
                        '${item.images.length == 1 ? 'photo' : 'photos'}',
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.more_horiz_rounded,
                color: colors.onSurfaceVariant,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLeading(_TrashItem item, ColorScheme colors) {
    final isDiary = item.type == _TrashItemType.diary;

    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: isDiary
            ? colors.primaryContainer.withValues(alpha: 0.55)
            : colors.secondaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        isDiary ? Icons.notes_rounded : Icons.image_outlined,
        color: isDiary
            ? colors.onPrimaryContainer
            : colors.onSecondaryContainer,
        size: 23,
      ),
    );
  }

  Widget _buildEmpty(ColorScheme colors, TextTheme textTheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.delete_outline_rounded,
              size: 52,
              color: colors.onSurfaceVariant.withValues(alpha: 0.65),
            ),
            const SizedBox(height: 16),
            Text(
              'Your Trash is empty',
              style: textTheme.titleMedium?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Deleted items will appear here.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationEmpty(ColorScheme colors, TextTheme textTheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.location_off_outlined,
              size: 48,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              'Location history unavailable',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Location history is not supported yet.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(ColorScheme colors, TextTheme textTheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 40, color: colors.error),
            const SizedBox(height: 12),
            Text('Unable to load Trash.', style: textTheme.titleMedium),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                ref.read(trashViewModelProvider.notifier).refresh();
              },
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showItemActions(_TrashItem item) async {
    if (!mounted) return;

    final colors = Theme.of(context).colorScheme;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: colors.surfaceContainerLow,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  'Deleted: ${_formatDate(item.deletedAt)}',
                  style: Theme.of(sheetContext).textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
                const SizedBox(height: 20),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.restore_rounded, color: colors.primary),
                  title: const Text('Restore'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _restoreItem(item);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.delete_forever_outlined,
                    color: colors.error,
                  ),
                  title: Text(
                    'Delete Permanently',
                    style: TextStyle(color: colors.error),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _confirmPermanentDelete(item);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _restoreItem(_TrashItem item) async {
    final viewModel = ref.read(trashViewModelProvider.notifier);

    final success = item.type == _TrashItemType.diary
        ? await viewModel.restoreDiary(item.id)
        : await viewModel.restoreMedia(int.parse(item.id));

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? 'Item restored successfully.'
              : 'Could not restore this item.',
        ),
      ),
    );
  }

  Future<void> _confirmPermanentDelete(_TrashItem item) async {
    final colors = Theme.of(context).colorScheme;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete permanently?'),
          content: Text(
            'Are you sure you want to permanently delete '
            '"${item.title}"? This action cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    final viewModel = ref.read(trashViewModelProvider.notifier);

    final success = item.type == _TrashItemType.diary
        ? await viewModel.permanentlyDeleteDiary(item.id)
        : await viewModel.permanentlyDeleteMedia(int.parse(item.id));

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success ? 'Item permanently deleted.' : 'Could not delete this item.',
        ),
      ),
    );
  }
}
