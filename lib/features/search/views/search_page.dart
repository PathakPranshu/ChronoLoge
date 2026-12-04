import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../../../core/widgets/diary_entry_tile.dart';
import '../../../core/utils/display_helpers.dart';
import '../../entries/viewmodels/entries_view_model.dart';
import '../../entries/views/diary_view_page.dart';
import '../viewmodels/search_view_model.dart';

/// Searches dates, titles, diary text, moods, and timeline text.
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});
  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _search(String value) {
    setState(() => _query = value.trim());
    ref.read(searchViewModelProvider.notifier).search(value);
  }

  void _pick(String value) {
    _controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    _search(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final browsing = _query.isEmpty;
    final results = browsing
        ? ref
              .watch(entriesViewModelProvider)
              .whenData((days) => days.entries.take(5).toList())
        : ref.watch(searchViewModelProvider);
    return SafeArea(
      child: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              AppSpacing.xl,
              AppSpacing.xl,
              0,
            ),
            sliver: SliverList.list(
              children: [
                const PageHeading('Search'),
                const SizedBox(height: AppSpacing.xl),
                SearchBar(
                  controller: _controller,
                  hintText: 'Places, dates, words or moods',
                  leading: Icon(
                    Icons.search_rounded,
                    color: theme.colorScheme.primary,
                  ),
                  trailing: [
                    if (_controller.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear search',
                        onPressed: () => _pick(''),
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                  onChanged: _search,
                ),
                if (browsing) ...[
                  const SizedBox(height: AppSpacing.xxl),
                  Text('Find by mood', style: theme.textTheme.titleLarge),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: 7,
                    runSpacing: 2,
                    children: [
                      for (final mood in [
                        'Great',
                        'Happy',
                        'Calm',
                        'Tired',
                        'Sad',
                        'Stressed',
                      ])
                        ActionChip(
                          label: Text('${moodEmoji(mood)}  $mood'),
                          onPressed: () => _pick(mood),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: AppSpacing.xxl),
                Text(
                  browsing ? 'Recent entries' : 'Results',
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: AppSpacing.md),
              ],
            ),
          ),
          ...results.when(
            loading: () => [
              const SliverToBoxAdapter(
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
            error: (_, _) => [
              SliverToBoxAdapter(
                child: Center(
                  child: TextButton(
                    onPressed: () {
                      if (browsing) {
                        ref.invalidate(entriesViewModelProvider);
                      } else {
                        _search(_query);
                      }
                    },
                    child: const Text('Try again'),
                  ),
                ),
              ),
            ],
            data: (entries) => [
              if (entries.isEmpty)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xl,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Text(
                      browsing
                          ? 'Your saved diary days will appear here.'
                          : 'No entries match “$_query”.',
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xl,
                    0,
                    AppSpacing.xl,
                    AppSpacing.xxl,
                  ),
                  sliver: SliverList.builder(
                    itemCount: entries.length,
                    itemBuilder: (_, index) {
                      final entry = entries[index];
                      final date = DateTime.tryParse(
                        entry['date'] as String? ?? '',
                      );
                      return DiaryEntryTile(
                        entry: entry,
                        onTap: date == null
                            ? null
                            : () {
                                FocusManager.instance.primaryFocus?.unfocus();
                                Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => DiaryViewPage(date: date),
                                  ),
                                );
                              },
                      );
                    },
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
