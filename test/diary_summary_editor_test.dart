import 'dart:async';

import 'package:chronologe/core/services/automatic_diary_summary_service.dart';
import 'package:chronologe/features/entries/viewmodels/diary_entry_view_model.dart';
import 'package:chronologe/features/entries/views/diary_entry_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('fills an editable draft without saving it', (tester) async {
    final viewModel = _TestDiaryEntryViewModel();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          diaryEntryViewModelProvider(viewModel.dateKey)
              .overrideWith(() => viewModel),
        ],
        child: MaterialApp(
          localizationsDelegates:
              q.FlutterQuillLocalizations.localizationsDelegates,
          home: DiaryEntryPage(date: DateTime(2026, 11, 29), embedded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final generate = find.text('Generate AI summary');
    await tester.tap(generate);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(viewModel.requests, 0);
    expect(find.text('My original entry'), findsOneWidget);

    await tester.tap(generate);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate draft'));
    await tester.pump();
    expect(find.text('Generating…'), findsOneWidget);
    final saveButton = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Save entry',
    );
    expect(tester.widget<IconButton>(saveButton).onPressed, isNull);

    viewModel.result.complete((
      title: 'Museum afternoon',
      summary: 'I visited the museum.',
    ));
    await tester.pumpAndSettle();
    expect(find.text('Museum afternoon'), findsOneWidget);
    expect(
      tester
          .widget<q.QuillEditor>(find.byType(q.QuillEditor))
          .controller
          .document
          .toPlainText()
          .trim(),
      'I visited the museum.',
    );
    expect(viewModel.saves, 0);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).readOnly,
      isFalse,
    );
  });
}

class _TestDiaryEntryViewModel extends DiaryEntryViewModel {
  _TestDiaryEntryViewModel() : super('2026-11-29');

  final result = Completer<DiarySummaryDraft?>();
  int requests = 0;
  int saves = 0;

  @override
  Future<DiaryEntryState> build() async => const DiaryEntryState(
    dateKey: '2026-11-29',
    dateLabel: '29th November 2026',
    title: 'My original entry',
    text: 'An existing diary entry.',
    mood: '',
    imageLocations: [],
    voiceMemoLocations: [],
  );

  @override
  Future<DiarySummaryDraft?> generateSummary() {
    requests++;
    return result.future;
  }

  @override
  Future<void> save({
    required String title,
    required String text,
    String? richText,
  }) async {
    saves++;
  }
}
