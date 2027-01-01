import 'package:intl/intl.dart';

abstract final class AppDateFormatters {
  /// Sortable SQLite key: `2026-11-22`
  static final DateFormat _dbKey = DateFormat('yyyy-MM-dd');

  /// Create Diary AppBar header: `Sun, 22 Nov, 2026`
  static final DateFormat _headerDate = DateFormat('EEE, d MMM, yyyy');

  /// Timeline / subtitle date: `22 Nov 2026`
  static final DateFormat _shortDate = DateFormat('d MMM yyyy');

  /// 24-hour clock for timeline stays & moments: `09:22 AM`
  static final DateFormat _clock24 = DateFormat.Hm();

  static String dbKey(DateTime date) => _dbKey.format(date);
  static String headerDate(DateTime date) => _headerDate.format(date);
  static String shortDate(DateTime date) => _shortDate.format(date);
  static String clock(DateTime date) => _clock24.format(date);
}