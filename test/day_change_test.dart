import 'package:chronologe/core/database/database_providers.dart';
import 'package:chronologe/core/database/diary_database.dart';
import 'package:chronologe/core/utils/display_helpers.dart';
import 'package:chronologe/features/entries/viewmodels/diary_view_model.dart';
import 'package:chronologe/features/entries/viewmodels/trash_view_model.dart';
import 'package:chronologe/features/settings/models/app_settings.dart';
import 'package:chronologe/features/settings/viewmodels/settings_view_model.dart';
import 'package:chronologe/features/today/viewmodels/today_view_model.dart';
import 'package:chronologe/features/today/views/today_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the fake Today page is showing, and what it was asked to save.
class _Diary {
  String today = '2026-12-31';
  int loads = 0;
  final saved = <({String date, String title})>[];
}

class _Today extends TodayViewModel {
  _Today(this.diary);
  final _Diary diary;

  @override
  Future<TodayState> build() async {
    diary.loads++;
    return TodayState(
      dateKey: diary.today,
      dateLabel: diary.today,
      title: '',
      text: '',
      mood: '',
      imageLocations: const [],
      voiceMemoLocations: const [],
      timelineItems: const [],
      isAutomaticMode: false,
    );
  }

  @override
  Future<void> saveManualContent({
    required String title,
    required String text,
    required String dateKey,
    String? richText,
  }) async {
    diary.saved.add((date: dateKey, title: title));
  }
}

class _Settings extends SettingsViewModel {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

class _Database extends Fake implements DiaryDatabase {
  @override
  Future<void> deleteEntry(String date) async {}
  @override
  Future<void> restoreEntry(String date) async {}
  @override
  Future<List<String>> deleteExpiredTrash() async => [];
  @override
  Future<List<DiaryEntryMap>> getTrashedEntriesNewestFirst() async => [];
  @override
  Future<List<DiaryEntryMap>> getTimelineItems(
    String date, {
    int? itemId,
  }) async => [];
}

void main() {
  testWidgets('unsaved text stays on its own day when midnight passes', (
    tester,
  ) async {
    final diary = _Diary();
    final container = ProviderContainer(
      overrides: [
        todayViewModelProvider.overrideWith(() => _Today(diary)),
        settingsViewModelProvider.overrideWith(_Settings.new),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates:
              q.FlutterQuillLocalizations.localizationsDelegates,
          home: TodayPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'New Year’s Eve');

    // Midnight, before the autosave has run.
    diary.today = '2027-01-01';
    container.read(todayViewModelProvider.notifier).refreshIfNewDay();
    await tester.pumpAndSettle();

    expect(diary.saved, [(date: '2026-12-31', title: 'New Year’s Eve')]);
    expect(find.text('New Year’s Eve'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(diary.saved, hasLength(1)); // Nothing is saved to the new day.
  });

  test('Today reloads when it is moved to Trash or restored', () async {
    final diary = _Diary();
    final container = ProviderContainer(
      overrides: [
        todayViewModelProvider.overrideWith(() => _Today(diary)),
        settingsViewModelProvider.overrideWith(_Settings.new),
        diaryDatabaseProvider.overrideWithValue(_Database()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(todayViewModelProvider, (_, _) {});
    await container.read(todayViewModelProvider.future);
    final trash = container.read(trashViewModelProvider.notifier);
    final today = formatDateKey(DateTime.now());

    await refreshTodayAfter(container, () => trash.restore('2026-01-05'));
    expect(diary.loads, 1); // Another day doesn't matter to Today.
    await refreshTodayAfter(container, () => trash.restore(today));
    expect(diary.loads, 2);
    await refreshTodayAfter(
      container,
      container.read(diaryViewModelProvider(today).notifier).moveToTrash,
    );
    expect(diary.loads, 3);
  });
}

Future<void> refreshTodayAfter(
  ProviderContainer container,
  Future<void> Function() action,
) async {
  await action();
  await container.read(todayViewModelProvider.future);
}
