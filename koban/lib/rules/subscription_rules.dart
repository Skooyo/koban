import 'package:decimal/decimal.dart';

import 'amount_formatter.dart';
import 'periods.dart';

/// How often a subscription charges.
enum SubscriptionPeriod {
  monthly(
    'MONTHLY',
    minGapDays: 26,
    maxGapDays: 35,
    lookbackMonths: 13,
    months: 1,
  ),
  yearly(
    'YEARLY',
    minGapDays: 355,
    maxGapDays: 375,
    lookbackMonths: 25,
    months: 12,
  );

  const SubscriptionPeriod(
    this.dbName, {
    required this.minGapDays,
    required this.maxGapDays,
    required this.lookbackMonths,
    required this.months,
  });

  /// The name the database stores.
  final String dbName;

  /// The days between two charges of one run, both ends included.
  final int minGapDays;
  final int maxGapDays;

  /// Detection ignores charges older than this many months. A yearly charge needs two
  /// charges in the window, so its window is 25 months and not the 13 of a monthly one.
  final int lookbackMonths;

  /// The calendar months from one charge to the next.
  final int months;

  static SubscriptionPeriod fromDbName(String name) => values.firstWhere(
    (e) => e.dbName == name,
    orElse: () => throw ArgumentError('Unknown SubscriptionPeriod: $name'),
  );

  /// The day count that fits this period.
  bool fitsGap(int days) => days >= minGapDays && days <= maxGapDays;

  /// The time of the next charge after one at [timeMs]: the same day and time of day,
  /// one period later in Malaysia time. A day past the end of the month moves to the last day.
  int nextChargeAfter(int timeMs) =>
      SubscriptionRules.addMonths(timeMs, months);
}

/// Where a subscription row came from.
enum SubscriptionKind {
  /// Found from payments: repeated charges of one shop.
  charges('CHARGES'),

  /// Typed in by hand: a free trial.
  trial('TRIAL');

  const SubscriptionKind(this.dbName);

  /// The name the database stores.
  final String dbName;

  static SubscriptionKind fromDbName(String name) => values.firstWhere(
    (e) => e.dbName == name,
    orElse: () => throw ArgumentError('Unknown SubscriptionKind: $name'),
  );
}

/// What the owner decided about a subscription.
enum SubscriptionState {
  tracking('TRACKING'),
  ignored('IGNORED'),
  cancelled('CANCELLED');

  const SubscriptionState(this.dbName);

  /// The name the database stores.
  final String dbName;

  static SubscriptionState fromDbName(String name) => values.firstWhere(
    (e) => e.dbName == name,
    orElse: () => throw ArgumentError('Unknown SubscriptionState: $name'),
  );
}

/// One payment of money out to a shop.
class Charge {
  const Charge({
    required this.merchantKey,
    required this.displayName,
    required this.amount,
    required this.currency,
    required this.timeMs,
  });

  /// The shop key (trimmed, lower case).
  final String merchantKey;

  /// The shop name as the payment shows it.
  final String displayName;

  /// The amount that counts for the owner.
  final Decimal amount;
  final String currency;

  /// When the payment happened, in ms since the epoch.
  final int timeMs;
}

/// A shop that charges on a steady schedule and that has no decision yet.
class SubscriptionCandidate {
  /// [charges] is the run of charges, newest first. It has at least one charge.
  SubscriptionCandidate({
    required this.merchantKey,
    required this.displayName,
    required this.currency,
    required this.period,
    required List<Charge> charges,
  }) : charges = List.unmodifiable(charges),
       assert(charges.isNotEmpty);

  final String merchantKey;

  /// The shop name of the newest charge.
  final String displayName;
  final String currency;
  final SubscriptionPeriod period;

  /// The charges of the run, newest first.
  final List<Charge> charges;

  Decimal get latestAmount => charges.first.amount;

  /// The expected time of the next charge.
  int get nextChargeAt => period.nextChargeAfter(charges.first.timeMs);

  /// The sum of the run.
  Decimal get paidSoFar => SubscriptionRules.sum(charges);
}

/// The rules that find subscriptions in payments. Pure: no database, no clock.
abstract final class SubscriptionRules {
  /// The most that an amount of a run may differ from the newest amount: 20%.
  /// Card exchange rates move the RM amount a little.
  static final _tolerance = Decimal.fromInt(5);

  /// The shops that look like subscriptions, ordered by next charge.
  ///
  /// [charges] is money out only (no refunds, no dismissed payments). A shop is a candidate when
  /// its most recent run has at least 2 charges, each gap fits the period and each amount is
  /// within 20% of the newest amount. A charge that breaks the spacing ends the run.
  /// Charges older than [SubscriptionPeriod.lookbackMonths] before [nowMs] do not count.
  static List<SubscriptionCandidate> detect(
    Iterable<Charge> charges, {
    required int nowMs,
  }) {
    final groups = <(String, String), List<Charge>>{};
    for (final c in charges) {
      if (c.amount <= Decimal.zero) continue;
      (groups[(c.merchantKey, c.currency)] ??= []).add(c);
    }
    final found = <SubscriptionCandidate>[];
    for (final MapEntry(key: (key, currency), value: group) in groups.entries) {
      for (final period in SubscriptionPeriod.values) {
        final since = addMonths(nowMs, -period.lookbackMonths);
        final run = latestRun(
          group.where((c) => c.timeMs >= since),
          period,
          checkAmounts: true,
        );
        if (run.length < 2) continue;
        found.add(
          SubscriptionCandidate(
            merchantKey: key,
            displayName: run.first.displayName,
            currency: currency,
            period: period,
            charges: run,
          ),
        );
        break;
      }
    }
    return found..sort((a, b) {
      final byDate = a.nextChargeAt.compareTo(b.nextChargeAt);
      return byDate != 0 ? byDate : a.merchantKey.compareTo(b.merchantKey);
    });
  }

  /// The newest run of [charges] (one shop, one currency) for [period], newest first.
  /// Empty when [charges] is empty. One charge is a run of one.
  /// With [checkAmounts], an amount more than 20% away from the newest ends the run.
  /// A subscription the owner already tracks passes false: a price rise must not hide its history.
  static List<Charge> latestRun(
    Iterable<Charge> charges,
    SubscriptionPeriod period, {
    required bool checkAmounts,
  }) {
    final sorted = charges.toList()
      ..sort((a, b) => b.timeMs.compareTo(a.timeMs));
    if (sorted.isEmpty) return const [];
    final run = [sorted.first];
    for (final c in sorted.skip(1)) {
      if (!period.fitsGap(daysBetween(c.timeMs, run.last.timeMs))) break;
      if (checkAmounts && !_closeTo(c.amount, run.first.amount)) break;
      run.add(c);
    }
    return run;
  }

  /// The cost per month. A yearly amount is divided by 12 and rounded to 2 decimals, half up.
  /// The sum of rounded values can differ from the exact sum by a few sen.
  static Decimal monthlyCost(Decimal amount, SubscriptionPeriod period) =>
      switch (period) {
        SubscriptionPeriod.monthly => amount,
        SubscriptionPeriod.yearly => AmountFormatter.toMoney(
          (amount / Decimal.fromInt(12)).toDecimal(
            scaleOnInfinitePrecision: 10,
          ),
        ),
      };

  /// True from [remindDaysBefore] days before the day of [nextChargeAt] until that day, in Malaysia time.
  /// A charge that is already late is not due soon: the screen shows it as late.
  static bool isDueSoon(int nowMs, int nextChargeAt, int remindDaysBefore) {
    final days = daysBetween(nowMs, nextChargeAt);
    return days >= 0 && days <= remindDaysBefore;
  }

  /// The charges after [cancelledAt], in the order of [charges].
  static List<Charge> chargedAfterCancel(
    int cancelledAt,
    Iterable<Charge> charges,
  ) => [
    for (final c in charges)
      if (c.timeMs > cancelledAt) c,
  ];

  static Decimal sum(Iterable<Charge> charges) =>
      charges.fold(Decimal.zero, (total, c) => total + c.amount);

  /// [timeMs] plus [months] calendar months in Malaysia time. The time of day stays.
  /// A day that the new month does not have moves to the last day of that month.
  static int addMonths(int timeMs, int months) {
    final day = _malaysiaDay(timeMs);
    final target = YearMonth(day.year, day.month).plusMonths(months);
    final lastDay = DateTime.utc(target.year, target.month + 1, 0).day;
    final newDay = DateTime.utc(
      target.year,
      target.month,
      day.day < lastDay ? day.day : lastDay,
    );
    final timeOfDay = timeMs - GroupPeriodMath.malaysiaDayStartMs(day);
    return GroupPeriodMath.malaysiaDayStartMs(newDay) + timeOfDay;
  }

  /// [timeMs] plus [days] days. Malaysia has no daylight saving, so a day is 24 hours.
  static int addDays(int timeMs, int days) =>
      timeMs + days * Duration.millisecondsPerDay;

  static DateTime _malaysiaDay(int ms) => GroupPeriodMath.malaysiaDay(
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
  );

  /// Calendar days in Malaysia time from [fromMs] to [toMs]. Negative when [toMs] is earlier.
  static int daysBetween(int fromMs, int toMs) =>
      _malaysiaDay(toMs).difference(_malaysiaDay(fromMs)).inDays;

  /// [amount] is within 20% of [latest]: |amount - latest| <= latest / 5, with no division.
  static bool _closeTo(Decimal amount, Decimal latest) =>
      (amount - latest).abs() * _tolerance <= latest;
}
