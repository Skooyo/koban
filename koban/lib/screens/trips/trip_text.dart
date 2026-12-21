import 'package:decimal/decimal.dart';
import 'package:intl/intl.dart';

import '../../data/database.dart';
import '../../data/trip_repository.dart';
import '../../rules/amount_formatter.dart';
import '../../ui/money.dart';

final _day = DateFormat('d', 'en_US');
final _dayMonth = DateFormat('d MMM', 'en_US');
final _dayMonthYear = DateFormat('d MMM yyyy', 'en_US');

/// "18 – 22 Dec" or "30 Dec – 3 Jan", with the year when the trip did not end in the year of [now].
String tripDates(Trip t, DateTime now) {
  final a = dayOfKey(t.startDay);
  final b = dayOfKey(t.endDay);
  final end = b.year == now.year ? _dayMonth : _dayMonthYear;
  if (a == b) return end.format(b);
  final start = a.year == b.year && a.month == b.month ? _day : _dayMonth;
  return '${start.format(a)} – ${end.format(b)}';
}

/// "Day 4 of 5" while the trip is on, "Starts in 3 days" before it, "5 days" after it.
String tripProgress(Trip t, DateTime now) {
  final n = t.dayNumber(now);
  if (n < 1) return n == 0 ? 'Starts tomorrow' : 'Starts in ${1 - n} days';
  if (n <= t.dayCount) return 'Day $n of ${t.dayCount}';
  return t.dayCount == 1 ? '1 day' : '${t.dayCount} days';
}

/// "Rp 2.090.500 and RM 395.00": an amount in each currency. A zero part is left out.
String rupiahAndRinggit(Decimal rupiah, Decimal ringgit) => [
  if (rupiah.sign > 0) AmountFormatter.withSymbol(rupiah, 'IDR'),
  if (ringgit.sign > 0) rm(ringgit),
].join(' and ');

/// "RM 1 = Rp 3.700".
String rateText(Decimal rate) =>
    'RM 1 = ${AmountFormatter.withSymbol(rate, 'IDR')}';

/// "About RM 6.00 at RM 1 = Rp 3.700".
String aboutRinggit(Decimal rupiah, Trip trip) =>
    'About ${rm(trip.toRinggit(rupiah, 'IDR'))} at ${rateText(trip.rupiahRate!)}';
