import 'package:intl/intl.dart';

import '../rules/periods.dart';

DateTime _local(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String? _todayOrYesterday(DateTime day, DateTime now) {
  if (_sameDay(day, now)) return 'Today';
  if (_sameDay(day, DateTime(now.year, now.month, now.day - 1))) {
    return 'Yesterday';
  }
  return null;
}

/// "Today", "Yesterday", or "Mon, 12 Oct".
String dateLabel(int ms, DateTime now) {
  final day = _local(ms);
  return _todayOrYesterday(day, now) ??
      DateFormat('EEE, d MMM', 'en_US').format(day);
}

/// "Wed, 11 Nov, 20:15".
String dateTimeLabel(int ms) =>
    DateFormat('EEE, d MMM, HH:mm', 'en_US').format(_local(ms));

/// The heading of one day in a list. It adds the year when the year is not this year.
String dayHeaderLabel(int ms, DateTime now) {
  final day = _local(ms);
  return _todayOrYesterday(day, now) ??
      DateFormat(
        day.year == now.year ? 'EEE, d MMM' : 'EEE, d MMM yyyy',
        'en_US',
      ).format(day);
}

/// The date of [ms] in Malaysia, as a UTC date at 00:00. Subscriptions count days in Malaysia time.
DateTime _malaysiaDate(int ms) => GroupPeriodMath.malaysiaDay(
  DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
);

/// "15 Jan", or "15 Jan 2027" when the year is not that of [now]. The date is the Malaysia date.
String shortDateLabel(int ms, DateTime now) {
  final day = _malaysiaDate(ms);
  return DateFormat(
    day.year == now.year ? 'd MMM' : 'd MMM yyyy',
    'en_US',
  ).format(day);
}

/// The day number and the month of [ms] in Malaysia: "18" and "Dec".
(String, String) dayAndMonth(int ms) {
  final day = _malaysiaDate(ms);
  return ('${day.day}', DateFormat('MMM', 'en_US').format(day));
}

/// "Tue, 22 Dec" for the Malaysia date of [ms].
String weekdayDateLabel(int ms) =>
    DateFormat('EEE, d MMM', 'en_US').format(_malaysiaDate(ms));
