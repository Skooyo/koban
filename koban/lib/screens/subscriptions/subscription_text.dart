import 'package:decimal/decimal.dart';

import '../../data/subscription_repository.dart';
import '../../rules/amount_formatter.dart';
import '../../rules/subscription_rules.dart';
import '../../ui/date_labels.dart';

/// "RM 12.50", or "USD 12.50" for another currency.
String moneyIn(Decimal amount, String currency) =>
    '${AmountFormatter.currencySymbol(currency)} ${AmountFormatter.formatGrouped(amount)}';

/// "a month" or "a year".
String perPeriod(SubscriptionPeriod period) => switch (period) {
  SubscriptionPeriod.monthly => 'a month',
  SubscriptionPeriod.yearly => 'a year',
};

/// "3 days before", "1 day before" or "On the day".
String remindText(int days) => switch (days) {
  0 => 'On the day',
  1 => '1 day before',
  _ => '$days days before',
};

/// How soon a charge comes, for a row: "Today", "Tomorrow" or "In 3 days".
String dueText(int days) => switch (days) {
  0 => 'Today',
  1 => 'Tomorrow',
  _ => 'In $days days',
};

/// What a row says about the next charge of [sub]. [warn] is true when it is due soon or late.
/// A charge that is past its date and has not come is late: it never shows a future date.
({String? text, bool warn}) nextChargeNote(TrackedCharges sub, int nowMs) {
  final next = sub.nextChargeAt;
  if (next == null) return (text: 'No payments found', warn: true);
  final days = SubscriptionRules.daysBetween(nowMs, next);
  if (days < 0) return (text: 'No charge seen yet', warn: true);
  final soon = SubscriptionRules.isDueSoon(nowMs, next, sub.remindDaysBefore);
  return (text: soon ? dueText(days) : null, warn: soon);
}

/// The money paid and for how long: "RM 267.90 in 3 months".
String paidSoFarText(
  Decimal paid,
  String currency,
  int charges,
  SubscriptionPeriod period,
) {
  final unit = period == SubscriptionPeriod.monthly ? 'month' : 'year';
  return '${moneyIn(paid, currency)} in $charges $unit${charges == 1 ? '' : 's'}';
}

/// "Expected 15 Jan, no charge seen yet" for a late charge, else "About 15 Jan".
String nextChargeText(int nextChargeAt, int nowMs, DateTime now) {
  final late = SubscriptionRules.daysBetween(nowMs, nextChargeAt) < 0;
  final date = shortDateLabel(nextChargeAt, now);
  return late ? 'Expected $date, no charge seen yet' : 'About $date';
}
