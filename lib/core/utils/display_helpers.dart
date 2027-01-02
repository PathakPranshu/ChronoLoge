/// Turns a date into the format used by the database: 2026-10-09.
String formatDateKey(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// The heading for a calendar month: October 2026.
String formatMonth(DateTime date) => '${_months[date.month - 1]} ${date.year}';

/// Turns a date into a friendly heading such as 9th October 2026.
String formatFriendlyDate(DateTime date) =>
    '${date.day}${_ordinalSuffix(date.day)} ${formatMonth(date)}';

/// Formats a clock time using either 24-hour or 12-hour display.
String formatClockTime(DateTime time, {required bool use24Hour}) {
  final minute = time.minute.toString().padLeft(2, '0');
  if (use24Hour) {
    final hour = time.hour.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
  final period = time.hour < 12 ? 'am' : 'pm';
  return '$hour:$minute $period';
}

const _kmPerMile = 1.609344;

/// A distance in the user's unit: 4.2 km, or 2.6 mi.
String formatDistance(double metres, {required bool useMiles}) {
  final km = metres / 1000;
  return useMiles
      ? '${(km / _kmPerMile).toStringAsFixed(1)} mi'
      : '${km.toStringAsFixed(1)} km';
}

/// A speed in the user's unit: 42 km/h, or 26 mph.
String formatSpeed(double kmh, {required bool useMiles}) =>
    useMiles ? '${(kmh / _kmPerMile).round()} mph' : '${kmh.round()} km/h';

/// Shows every temperature in a saved text ("Weather changed from 24°C to
/// 27°C") in the user's unit. The diary itself always stores °C; only notes
/// written while °F was chosen have °F in their weather label.
String withTemperatureUnit(String text, {required bool useFahrenheit}) =>
    text.replaceAllMapped(RegExp(r'(-?\d+)°([CF])'), (match) {
      if ((match[2] == 'F') == useFahrenheit) return match[0]!;
      final degrees = int.parse(match[1]!);
      return useFahrenheit
          ? '${(degrees * 9 / 5 + 32).round()}°F'
          : '${((degrees - 32) * 5 / 9).round()}°C';
    });

/// Every mood the user can pick. The name is saved; the emoji is only shown.
const moodEmojis = {
  'Great': '😄',
  'Happy': '😊',
  'Calm': '😌',
  'Tired': '😴',
  'Sad': '😔',
  'Stressed': '😣',
};

/// Returns the emoji used for a saved mood, or null for no mood.
String? moodEmoji(String mood) => moodEmojis[mood];

String _ordinalSuffix(int day) {
  if (day >= 11 && day <= 13) return 'th';
  if (day % 10 == 1) return 'st';
  if (day % 10 == 2) return 'nd';
  if (day % 10 == 3) return 'rd';
  return 'th';
}

/// Leaves raw GPS fixes out of the labels shown to the user.
String namedLocationLabel(String location) {
  final label = location.trim();
  return RegExp(r'^[+-]?\d+(?:\.\d+)?,\s*[+-]?\d+(?:\.\d+)?$').hasMatch(label)
      ? ''
      : label;
}
