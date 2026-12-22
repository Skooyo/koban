import 'package:decimal/decimal.dart';

import '../rules/trip_shares.dart';
import 'database.dart';
import 'trip_repository.dart';

/// A person on a shared trip. A person who is not a [member] has only a name.
class TripPerson {
  const TripPerson(this.id, this.name, {required this.member});

  final String id;
  final String name;
  final bool member;
}

/// A cost that the trip shares, or money that one person paid back to another ([isPayback]).
/// A payment of this phone and its shared cost have the same id.
class SharedCost {
  const SharedCost({
    required this.id,
    required this.title,
    required this.amount,
    required this.currency,
    required this.paidBy,
    required this.people,
    required this.paidAt,
    this.isPayback = false,
    this.changedBy,
  });

  SharedCost.fromJson(Map<String, Object?> j)
    : id = j['id']! as String,
      title = j['title']! as String,
      amount = Decimal.parse(j['amount']! as String),
      currency = j['currency']! as String,
      paidBy = j['paid_by']! as String,
      people = (j['people']! as List).cast<String>(),
      isPayback = j['is_payback']! as bool,
      paidAt = j['paid_at']! as int,
      changedBy = j['changed_by'] as String?;

  final String id;
  final String title;
  final Decimal amount;
  final String currency;

  /// The id of the person who paid.
  final String paidBy;

  /// The ids of the people who share it evenly.
  final List<String> people;
  final bool isPayback;
  final int paidAt;

  /// The id of the person who added it or changed it last.
  final String? changedBy;

  /// The share of [person] in [currency].
  Decimal shareOf(String person) =>
      evenShares(amount, people)[person] ?? Decimal.zero;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'amount': amount.toStringAsFixed(2),
    'currency': currency,
    'paid_by': paidBy,
    // The order of the server, so the odd cents do not move after the sync.
    'people': [...people]..sort(),
    'is_payback': isPayback,
    'paid_at': paidAt,
    'changed_by': changedBy,
  };
}

/// A person who asked to join a trip.
typedef TripRequest = ({String userId, String name});

/// A trip that other people see too.
class SharedTrip {
  SharedTrip.fromJson(Map<String, Object?> j, {List<SharedCost>? costs})
    : id = j['id']! as String,
      name = j['name']! as String,
      startDay = j['start_day']! as String,
      endDay = j['end_day']! as String,
      rates = {
        for (final MapEntry(:key, :value)
            in (j['rates']! as Map<String, Object?>).entries)
          key: Decimal.parse(value! as String),
      },
      code = j['code']! as String,
      isOwner = j['is_owner']! as bool,
      me = j['me']! as String,
      people = [
        for (final p in (j['people']! as List).cast<Map<String, Object?>>())
          TripPerson(
            p['id']! as String,
            p['name']! as String,
            member: p['member']! as bool,
          ),
      ],
      requests = [
        for (final r in (j['requests']! as List).cast<Map<String, Object?>>())
          (userId: r['user_id']! as String, name: r['name']! as String),
      ],
      costs =
          costs ??
          [
            for (final c in (j['costs']! as List).cast<Map<String, Object?>>())
              SharedCost.fromJson(c),
          ];

  final String id;
  final String name;
  final String startDay;
  final String endDay;
  final Map<String, Decimal> rates;
  final String code;
  final bool isOwner;

  /// The id of the owner of this phone on the trip.
  final String me;
  final List<TripPerson> people;

  /// Who waits for the answer of the trip owner. Empty on the other phones.
  final List<TripRequest> requests;

  /// The newest first.
  final List<SharedCost> costs;

  /// "You", or the name of the person [id].
  String nameOf(String? id) => id == me
      ? 'You'
      : people.where((p) => p.id == id).firstOrNull?.name ?? 'Someone';

  Trip get asTrip => Trip(
    id: id,
    name: name,
    startDay: startDay,
    endDay: endDay,
    rates: rates,
  );

  /// What each person gets back (above zero) or owes (below zero), in ringgit at the rates of the trip.
  Map<String, Decimal> get balances {
    final sums = {for (final p in people) p.id: Decimal.zero};
    void add(String id, Decimal v) =>
        sums.update(id, (sum) => sum + v, ifAbsent: () => v);
    final trip = asTrip;
    for (final c in costs) {
      final ringgit = trip.toRinggit(c.amount, c.currency);
      add(c.paidBy, ringgit);
      for (final MapEntry(:key, :value) in evenShares(
        ringgit,
        c.people,
      ).entries) {
        add(key, -value);
      }
    }
    return sums;
  }

  List<Transfer> get transfers => settleUp(balances);
}
