import 'package:chronologe/core/services/neighbourhood.dart';
import 'package:chronologe/core/services/photo_prompt.dart';
import 'package:flutter_test/flutter_test.dart';

Neighbourhood _place(String name, [String description = '']) => Neighbourhood(
  name: name,
  level: NeighbourhoodLevel.landmark,
  description: description,
);

const _area = Neighbourhood(
  name: 'Indiranagar',
  level: NeighbourhoodLevel.neighbourhood,
);

final _noon = DateTime(2027, 1, 2, 12);

/// Minutes after arriving until the prompt, or null for none.
int? _wait({
  Neighbourhood? name,
  DateTime? arrivedAt,
  DateTime? lastVisit,
  bool saved = false,
  int askedToday = 0,
  DateTime? lastAsked,
  bool demo = false,
}) {
  final arrived = arrivedAt ?? _noon;
  return photoPromptTime(
    arrivedAt: arrived,
    lastVisit: lastVisit,
    name: name,
    isSavedPlace: saved,
    askedToday: askedToday,
    lastAsked: lastAsked,
    demo: demo,
  )?.difference(arrived).inMinutes;
}

void main() {
  final cafe = _place('Third Wave Coffee', 'Coffee shop');

  test(
    'a new place is asked about after 10 minutes, an unnamed one after 30',
    () {
      expect(_wait(name: cafe), 10);
      expect(_wait(name: _area), 30);
      expect(_wait(), 30);
    },
  );

  test('a place visited before only counts again after a month away', () {
    DateTime daysAgo(int days) => _noon.subtract(Duration(days: days));
    expect(_wait(name: cafe, lastVisit: daysAgo(1)), isNull);
    expect(_wait(name: cafe, lastVisit: daysAgo(29)), isNull);
    expect(_wait(name: cafe, lastVisit: daysAgo(31)), 30);
  });

  test('home, work and errands are never asked about', () {
    expect(_wait(name: cafe, saved: true), isNull);
    expect(_wait(name: _place('Manipal Hospital')), isNull);
    expect(_wait(name: _place('Smile Care', 'Dental clinic')), isNull);
    // Only the kind of place counts, not a review that mentions one.
    expect(
      _wait(name: _place('Toit', 'Lively brewpub with parking next door')),
      10,
    );
  });

  test('prompts stay an hour apart, at most four a day and not at night', () {
    final recent = _noon.subtract(const Duration(minutes: 20));
    expect(_wait(name: cafe, lastAsked: recent), 40);
    expect(_wait(name: cafe, askedToday: 3), 10);
    expect(_wait(name: cafe, askedToday: 4), isNull);
    expect(_wait(name: cafe, arrivedAt: DateTime(2027, 1, 2, 22, 55)), isNull);
    expect(_wait(name: cafe, arrivedAt: DateTime(2027, 1, 2, 5)), isNull);
  });

  test('demo mode asks at every new place right away', () {
    expect(_wait(demo: true, askedToday: 9, lastAsked: _noon), 0);
    expect(_wait(demo: true, name: cafe, lastVisit: _noon), isNull);
    expect(_wait(demo: true, saved: true), isNull);
  });
}
