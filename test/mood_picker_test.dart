import 'package:chronologe/core/widgets/mood_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the mood button is the same round size as icon buttons', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              MoodPicker(selectedMood: '', onSelected: (_) {}),
              IconButton.filledTonal(
                tooltip: 'Record voice memo',
                onPressed: () {},
                icon: const Icon(Icons.mic_none_rounded),
              ),
            ],
          ),
        ),
      ),
    );

    final mood = tester.getSize(find.byTooltip('Choose mood'));
    final voice = tester.getSize(find.byTooltip('Record voice memo'));
    expect(mood, voice);
    expect(mood.width, mood.height);
  });
}
