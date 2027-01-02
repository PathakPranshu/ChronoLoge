import 'neighbourhood.dart';

/// How long a stop has to last before "add a photo?" is worth asking.
const photoPromptWait = Duration(minutes: 10);

const _longWait = Duration(minutes: 30);
const _gap = Duration(hours: 1);
const _maxPerDay = 4;

// Errands, and places where being asked for a photo would be unwelcome.
final _unsuitable = RegExp(
  r'\b(hospital|clinic|doctor|dentist|dental|pharmacy|drugstore|medical|'
  r'funeral|cemetery|police|courthouse|bank|atm|gas station|petrol|fuel|'
  r'parking|bus stop|bus station)\b',
  caseSensitive: false,
);

// A short description is Google's kind of place ("Dental clinic"); a longer
// one is a review that may just mention the parking.
bool _isUnsuitable(Neighbourhood place) =>
    _unsuitable.hasMatch(place.name) ||
    (place.description.split(' ').length <= 3 &&
        _unsuitable.hasMatch(place.description));

/// When to suggest adding a photo of a stop, or null for never.
///
/// It asks at places that are new to the user, or that they haven't been to
/// for a month: after 10 minutes at a new place Google can name, otherwise
/// after 30. At most 4 a day, an hour apart, and not at night. Demo mode asks
/// at every new place straight away.
DateTime? photoPromptTime({
  required DateTime arrivedAt,
  required DateTime? lastVisit,
  required Neighbourhood? name,
  required bool isSavedPlace,
  required int askedToday,
  required DateTime? lastAsked,
  bool demo = false,
}) {
  if (isSavedPlace || (name != null && _isUnsuitable(name))) return null;
  final isNew = lastVisit == null;
  if (demo) return isNew ? arrivedAt : null;
  if (askedToday >= _maxPerDay) return null;
  if (!isNew && arrivedAt.difference(lastVisit) < const Duration(days: 30)) {
    return null;
  }
  final knownPlace = isNew && (name?.isLandmark ?? false);
  var time = arrivedAt.add(knownPlace ? photoPromptWait : _longWait);
  final next = lastAsked?.add(_gap);
  if (next != null && next.isAfter(time)) time = next;
  final hour = time.toLocal().hour;
  return hour < 7 || hour >= 23 ? null : time;
}
