import 'dart:convert';

import 'package:chronologe/core/models/journal_document.dart';
import 'package:chronologe/core/widgets/journal_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('news sources in a generated summary become links', () {
    const news =
        'Sources: [bbc.com](https://bbc.com/a?b=1), [x.org](https://x.org)';
    final editor = JournalController()
      ..load('I [really] walked.\n\n$news', null);
    addTearDown(editor.dispose);
    expect(editor.text, 'I [really] walked.\n\nSources: bbc.com, x.org');
    expect(
      editor.linkAt(editor.text.indexOf('bbc') + 2),
      'https://bbc.com/a?b=1',
    );
    expect(editor.linkAt(3), isNull);
    expect(editor.linkAt(editor.text.length), isNull);
    // Saving and opening the entry again keeps them.
    final reopened = JournalController()..load(editor.text, editor.json);
    addTearDown(reopened.dispose);
    expect(
      reopened.linkAt(reopened.text.indexOf('x.org') + 2),
      'https://x.org',
    );
  });
  test(
    'a formatted legacy entry and inline photo reopen after a path change',
    () {
      final editor = JournalController()..load('First. Last.', null);
      addTearDown(editor.dispose);
      editor.updateSelection(
        const TextSelection(baseOffset: 0, extentOffset: 5),
        q.ChangeSource.local,
      );
      editor.formatSelection(const q.FontAttribute('Spectral'));
      editor.formatSelection(q.Attribute.bold);
      editor.updateSelection(
        const TextSelection.collapsed(offset: 6),
        q.ChangeSource.local,
      );
      editor.insertPhotos(['original.enc']);
      final stored = mapJournalImages(editor.json, [
        {'id': 8, 'location': 'original.enc', 'type': 'image'},
      ], forStorage: true)!;
      expect(stored, contains('"image":"8"'));
      expect(stored, isNot(contains('original.enc')));
      final restored = mapJournalImages(stored, [
        {'id': 8, 'location': 'restored.enc', 'type': 'image'},
      ], forStorage: false);
      final reopened = JournalController()..load(editor.text, restored);
      addTearDown(reopened.dispose);
      expect(reopened.json, contains('restored.enc'));
      expect(reopened.json, contains('"bold":true'));
      expect(reopened.json, contains('Spectral'));
      final ops = jsonDecode(reopened.json) as List;
      final imageIndex = ops.indexWhere((op) => op['insert'] is Map);
      expect(imageIndex, greaterThan(0));
      expect(ops.sublist(imageIndex + 1).toString(), contains('Last.'));
      reopened.removePhoto('restored.enc');
      expect(reopened.json, isNot(contains('restored.enc')));
      expect(reopened.text, contains('First.'));
    },
  );
  test(
    'image-only entries can be saved and foreign media cannot be resolved',
    () {
      final editor = JournalController()..insertPhotos(['a']);
      addTearDown(editor.dispose);
      final stored = mapJournalImages(editor.json, [
        {'id': 1, 'location': 'a', 'type': 'image'},
      ], forStorage: true);
      expect(stored, isNotNull);
      expect(mapJournalImages(stored, [], forStorage: false), isNull);
      expect(
        mapJournalImages(stored, [
          {'id': 1, 'location': 'audio', 'type': 'voice_memo'},
        ], forStorage: false),
        isNull,
      );
    },
  );
}
