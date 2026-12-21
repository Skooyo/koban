import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';

import '../rules/currencies.dart';
import '../rules/merchant_normalizer.dart';
import '../rules/subscription_rules.dart';
import '../rules/types.dart';
import 'category_repository.dart';
import 'database.dart';
import 'ids.dart';
import 'summaries.dart';
import 'user_error.dart';
import 'watch.dart';

/// The choice "the month" for a payment that could count in a trip. A trip is chosen by its id.
const monthChoice = '';

/// How long after its last day a trip still shows as a choice, for a charge that comes late.
const _lateDays = 14;

/// "2026-12-18" for the phone date of [t].
String dayKey(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-'
    '${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

String _dayKeyOfMs(int ms) => dayKey(DateTime.fromMillisecondsSinceEpoch(ms));

/// The date of a [dayKey], as a UTC date, so day counts are exact.
DateTime dayOfKey(String key) => DateTime.parse('${key}T00:00:00Z');

extension TripRules on Trip {
  /// True when the owner can pay in [currency] on the trip: ringgit, or a currency with a rate.
  bool takes(String currency) =>
      currency == 'MYR' || rates.containsKey(currency);

  /// "Bandung trip". A name that says trip already stays as it is.
  String get title => name.toLowerCase().endsWith('trip') ? name : '$name trip';

  /// True when the phone date of [ms] is one of the days of the trip.
  bool covers(int ms) {
    final day = _dayKeyOfMs(ms);
    return startDay.compareTo(day) <= 0 && day.compareTo(endDay) <= 0;
  }

  int get dayCount =>
      dayOfKey(endDay).difference(dayOfKey(startDay)).inDays + 1;

  /// 1 on the first day of the trip.
  int dayNumber(DateTime now) =>
      dayOfKey(dayKey(now)).difference(dayOfKey(startDay)).inDays + 1;

  /// [amount] in ringgit, at the rate of the trip.
  Decimal toRinggit(Decimal amount, String currency) {
    if (currency == 'MYR') return amount;
    final rate = rates[currency]!;
    return (rateIsPerUnit(currency)
            ? amount * rate
            : (amount / rate).toDecimal(scaleOnInfinitePrecision: 6))
        .round(scale: 2);
  }
}

/// Where a payment counts. [trip] null means the month.
/// [rateTrip] is the trip whose rate turns a foreign payment into ringgit.
class TripPlace {
  const TripPlace(this.trip, [this.rateTrip]);

  final Trip? trip;
  final Trip? rateTrip;

  /// True when Koban cannot save the payment: it is in a foreign currency with no rate.
  bool blocks(String currency) => currency != 'MYR' && rateTrip == null;
}

extension TripChoices on List<Trip> {
  Trip? _byId(String? id) => where((t) => t.id == id).firstOrNull;

  /// The trip of the phone date of [ms]. Trips never overlap, so there is at most one.
  Trip? covering(int ms) => where((t) => t.covers(ms)).firstOrNull;

  /// The trips that a payment of [postTime] can go into: the trip of its date, the trip it is in,
  /// and a trip that is coming up, is on, or ended a short time ago.
  /// A foreign payment needs a trip with a rate for it.
  List<Trip> choicesFor(
    int postTime, {
    required DateTime now,
    String? current,
    String currency = 'MYR',
  }) {
    final recent = dayKey(DateTime(now.year, now.month, now.day - _lateDays));
    return [
      for (final t in this)
        if (t.takes(currency) &&
            (t.id == current ||
                t.covers(postTime) ||
                t.endDay.compareTo(recent) >= 0))
          t,
    ]..sort(
      // The trip of the date first. The rest keep their order by date.
      (a, b) => a.covers(postTime)
          ? -1
          : b.covers(postTime)
          ? 1
          : b.startDay.compareTo(a.startDay),
    );
  }

  /// Where a payment counts. [choice] is what the owner picked: a trip id, [monthChoice],
  /// or null for no pick. With no pick, a payment made on a day of a trip goes into the trip.
  /// Money received in ringgit and a subscription charge stay in the month.
  TripPlace placeOf({
    required int postTime,
    required TransactionType type,
    required String currency,
    required bool isSubscription,
    String? choice,
  }) {
    final byDate = covering(postTime);
    if (currency != 'MYR') {
      final trip = [
        _byId(choice),
        byDate,
      ].nonNulls.where((t) => t.takes(currency)).firstOrNull;
      return TripPlace(choice == monthChoice ? null : trip, trip);
    }
    if (choice != null) return TripPlace(_byId(choice));
    final stays = type == TransactionType.receive || isSubscription;
    return TripPlace(stays ? null : byDate);
  }
}

/// Adds up money by its currency.
Map<String, Decimal> sumByCurrency(Iterable<(String, Decimal)> amounts) {
  final sums = <String, Decimal>{};
  for (final (currency, v) in amounts) {
    sums.update(currency, (sum) => sum + v, ifAbsent: () => v);
  }
  return sums;
}

/// A trip with its payments, newest first. Every total is in ringgit.
class TripSummary {
  TripSummary(this.trip, this.expenses, [this._categories = const {}]);

  final Trip trip;
  final List<Expense> expenses;
  final Map<String, Category> _categories;

  Map<String, String> get categoryNames => {
    for (final c in _categories.values) c.id: c.name,
  };

  /// The same trip with only the payments from [start] up to [end].
  TripSummary between(int start, int end) => TripSummary(trip, [
    for (final e in expenses)
      if (e.notificationPostTime >= start && e.notificationPostTime < end) e,
  ], _categories);

  /// What [e] counts for, in ringgit.
  Decimal ringgitOf(Expense e) =>
      trip.toRinggit(e.countedAmount ?? e.amount, e.currency);

  Iterable<Expense> get _spent =>
      expenses.where((e) => e.transactionType == TransactionType.withdraw);

  Decimal _sum(Iterable<Expense> list, Decimal Function(Expense) value) =>
      list.fold(Decimal.zero, (sum, e) => sum + value(e));

  late final Decimal total = _sum(_spent, ringgitOf);

  /// What was spent in each currency, in that currency.
  late final Map<String, Decimal> paid = sumByCurrency(
    _spent.map((e) => (e.currency, e.countedAmount ?? e.amount)),
  );

  /// [paid] without ringgit.
  Map<String, Decimal> get paidAbroad => {...paid}..remove('MYR');

  late final Decimal received = _sum(
    expenses.where(
      (e) =>
          e.transactionType == TransactionType.receive &&
          // A repayment counts as zero.
          e.countedAmount == null,
    ),
    ringgitOf,
  );

  /// Spent by category, biggest first.
  late final List<CategoryBreakdown> breakdown = () {
    final byId = <String?, List<Expense>>{};
    for (final e in _spent) {
      (byId[e.categoryId] ??= []).add(e);
    }
    return [
      for (final MapEntry(:key, :value) in byId.entries)
        CategoryBreakdown(
          categoryId: key,
          name: _categories[key]?.name ?? CategoryRepository.uncategorizedName,
          colorHex:
              _categories[key]?.colorHex ??
              CategoryRepository.uncategorizedColor,
          total: _sum(value, ringgitOf),
          count: value.length,
          fraction: total > Decimal.zero
              ? (_sum(value, ringgitOf) / total).toDouble()
              : 0,
        ),
    ]..sort((a, b) => b.total.compareTo(a.total));
  }();
}

/// The trips of the owner. The payments of a trip stay out of the month total and the budgets.
class TripRepository {
  TripRepository(this._db);

  final KobanDatabase _db;

  Future<List<Trip>> getAll() => _db.allTrips().get();

  /// The trips, latest first.
  Stream<List<Trip>> watchAll() => _db.allTrips().watch();

  /// The trips with their payments, latest trip first.
  // ponytail: reads every trip payment at each change. Fine for a personal log.
  Stream<List<TripSummary>> watchSummaries() =>
      watchTables(_db, {_db.trips, _db.expenses, _db.categories}, () async {
        final byTrip = <String, List<Expense>>{};
        for (final e in await _db.tripExpenses().get()) {
          (byTrip[e.tripId!] ??= []).add(e);
        }
        final categories = {
          for (final c in await _db.allCategories().get()) c.id: c,
        };
        return [
          for (final t in await getAll())
            TripSummary(t, byTrip[t.id] ?? const [], categories),
        ];
      });

  /// Where the waiting payment [p] goes when it is saved. See [TripChoices.placeOf].
  Future<TripPlace> placeOfPending(PendingPayment p, String? choice) async {
    final key = MerchantNormalizer.key(p.merchant);
    final row = key == null
        ? null
        : await _db.subscriptionByMerchantKey(key).getSingleOrNull();
    return (await getAll()).placeOf(
      postTime: p.notificationPostTime,
      type: p.transactionType,
      currency: p.currency,
      isSubscription: row != null && row.state != SubscriptionState.ignored,
      choice: choice,
    );
  }

  /// Why the trip cannot be saved, or null when it can.
  static String? blocker(
    List<Trip> trips, {
    String? id,
    required String startDay,
    required String endDay,
  }) {
    if (endDay.compareTo(startDay) < 0) {
      return 'The last day is before the first day.';
    }
    for (final t in trips) {
      if (t.id != id &&
          t.startDay.compareTo(endDay) <= 0 &&
          startDay.compareTo(t.endDay) <= 0) {
        return 'These days overlap with ${t.name}.';
      }
    }
    return null;
  }

  /// Adds a trip, or changes the trip [id]. Returns the id.
  /// Payments that are already saved stay where they are.
  Future<String> save({
    String? id,
    required String name,
    required String startDay,
    required String endDay,
    required Map<String, Decimal> rates,
  }) => _db.transaction(() async {
    final why = blocker(
      await getAll(),
      id: id,
      startDay: startDay,
      endDay: endDay,
    );
    if (why != null) throw KobanUserError(why);
    if (id != null) {
      for (final e in await _db.expensesOfTrip(id).get()) {
        if (e.currency == 'MYR' || rates.containsKey(e.currency)) continue;
        throw KobanUserError(
          'This trip has payments in ${currencyName(e.currency)}, so it needs '
          'that rate.',
        );
      }
    }
    final trip = Trip(
      id: id ?? newId(),
      name: name.trim(),
      startDay: startDay,
      endDay: endDay,
      rates: rates,
    );
    await _db.into(_db.trips).insert(trip, mode: InsertMode.insertOrReplace);
    return trip.id;
  });

  /// Deletes the trip. Its payments move to their months, and foreign amounts become ringgit at its rates.
  Future<void> delete(String id) => _db.transaction(() async {
    final trip = (await getAll())._byId(id);
    if (trip == null) return;
    for (final e in await _db.expensesOfTrip(id).get()) {
      await _db
          .update(_db.expenses)
          .replace(
            e.copyWith(
              amount: trip.toRinggit(e.amount, e.currency),
              currency: 'MYR',
              tripId: const Value(null),
            ),
          );
    }
    await _db.deleteTripRow(id);
  });
}
