import 'package:chronologe/core/models/timeline_item.dart';
import 'package:chronologe/core/utils/display_helpers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('distances and speeds follow the chosen unit', () {
    expect(formatDistance(4200, useMiles: false), '4.2 km');
    expect(formatDistance(4200, useMiles: true), '2.6 mi');
    expect(formatSpeed(42, useMiles: false), '42 km/h');
    expect(formatSpeed(42, useMiles: true), '26 mph');
  });

  test('saved temperatures are shown in the chosen unit', () {
    const text = 'Weather changed from 24°C to -5°C';
    expect(withTemperatureUnit(text, useFahrenheit: false), text);
    expect(
      withTemperatureUnit(text, useFahrenheit: true),
      'Weather changed from 75°F to 23°F',
    );
    // A note written while °F was chosen has °F in its label.
    expect(
      withTemperatureUnit('Cloudy, 75°F', useFahrenheit: true),
      'Cloudy, 75°F',
    );
    expect(
      withTemperatureUnit('Cloudy, 75°F', useFahrenheit: false),
      'Cloudy, 24°C',
    );
  });

  test('the timeline converts recorded weather but never the user’s words', () {
    TimelineItem item(String source) => TimelineItem.fromRow({
      'id': 1,
      'entry_date': '2026-12-01',
      'occurred_at': DateTime(2026, 12, 1, 9).toUtc().toIso8601String(),
      'text_data': 'It was 30°C',
      'weather_label': 'Clear, 30°C',
      'source': source,
    }, useFahrenheit: true);

    expect(item('automatic').text, 'It was 86°F');
    expect(item('snippet').text, 'It was 30°C');
    expect(item('snippet').weatherLabel, 'Clear, 86°F');
  });
}
