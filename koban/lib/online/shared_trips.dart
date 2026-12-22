import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

import '../data/database.dart';
import '../data/ids.dart';
import '../data/merchant_category_repository.dart';
import '../data/shared_trip.dart';
import '../data/trip_repository.dart';
import '../data/undoable.dart';
import '../data/user_error.dart';
import '../data/watch.dart';
import '../rules/trip_shares.dart';
import '../rules/types.dart';
import 'group_repository.dart';
import 'online_services.dart';

/// The trips that this person shares with friends. The phone keeps a copy, so a shared trip also
/// works offline: a changed cost waits in the outbox until the server has it.
///
/// Each shared cost that this person has a share in is also a payment on this phone, with the same
/// id. So every total, the Activity tab and the backup work as for any payment. Only the share counts.
class SharedTrips {
  SharedTrips({
    required this._db,
    required this._online,
    required this._trips,
    required this._merchants,
    required this._now,
  });

  final KobanDatabase _db;
  final OnlineServices _online;

  /// Read only when it is needed: the first read starts the Supabase client.
  GroupRepository get _groups => _online.groups;
  final TripRepository _trips;
  final MerchantCategoryRepository _merchants;
  final DateTime Function() _now;

  /// The source of a payment that Koban made for a cost that a friend paid.
  static const friendSource = 'shared-trip';

  /// The source of a payment that Koban made for a shared cost that this person paid.
  static const mineSource = 'shared-trip-mine';

  final _problem = ValueNotifier<String?>(null);

  /// Why a changed cost did not reach the trip. Null when all is well.
  ValueListenable<String?> get problem => _problem;

  // ---- Reads ----

  /// The shared trips with the changes of this phone in them.
  Future<List<SharedTrip>> getAll() async {
    final waiting = await _db.allOutbox().get();
    return [
      for (final row in await _db.allTripCopies().get())
        _withOutbox(jsonDecode(row.data) as Map<String, Object?>, waiting),
    ];
  }

  Stream<List<SharedTrip>> watchAll() =>
      watchTables(_db, {_db.tripCopies, _db.tripOutbox}, getAll);

  Future<SharedTrip?> byId(String tripId) async =>
      (await getAll()).where((t) => t.id == tripId).firstOrNull;

  /// The shared trip that has the cost [id]. A payment of this phone has the id of its cost.
  Future<(SharedTrip, SharedCost)?> findCost(String id) async {
    for (final t in await getAll()) {
      for (final c in t.costs) {
        if (c.id == id) return (t, c);
      }
    }
    return null;
  }

  static SharedTrip _withOutbox(
    Map<String, Object?> json,
    List<TripOutboxData> outbox,
  ) {
    final trip = SharedTrip.fromJson(json);
    final waiting = {
      for (final o in outbox)
        if (o.tripId == trip.id) o.costId: o.data,
    };
    if (waiting.isEmpty) return trip;
    final costs = [
      for (final c in trip.costs)
        if (!waiting.containsKey(c.id)) c,
      for (final data in waiting.values)
        if (data != null)
          SharedCost.fromJson(jsonDecode(data) as Map<String, Object?>),
    ]..sort((a, b) => b.paidAt.compareTo(a.paidAt));
    return SharedTrip.fromJson(json, costs: costs);
  }

  // ---- The trip and its people. These need the internet. Each gives an error text, or null. ----

  /// Shares [trip], after a sign-in when it is needed.
  Future<String?> share(Trip trip) => _signedIn(() => _saveOnServer(trip));

  /// Sends the changed name, days and rates of a shared trip.
  Future<String?> _saveOnServer(Trip trip) => _action('save_shared_trip', {
    'p_id': trip.id,
    'p_name': trip.name,
    'p_start': trip.startDay,
    'p_end': trip.endDay,
    'p_rates': {
      for (final MapEntry(:key, :value) in trip.rates.entries) key: '$value',
    },
  });

  /// Changes a trip. A shared trip changes on the server first, and only its owner can do it.
  /// A problem gives a [KobanUserError].
  Future<void> saveTrip({
    required String id,
    required String name,
    required String startDay,
    required String endDay,
    required Map<String, Decimal> rates,
  }) async {
    final shared = await byId(id);
    if (shared != null) {
      if (!shared.isOwner) {
        throw const KobanUserError('Only the trip owner can change the trip.');
      }
      final error = await _saveOnServer(
        Trip(
          id: id,
          name: name.trim(),
          startDay: startDay,
          endDay: endDay,
          rates: rates,
        ),
      );
      if (error != null) throw KobanUserError(error);
    }
    await _trips.save(
      id: id,
      name: name,
      startDay: startDay,
      endDay: endDay,
      rates: rates,
    );
  }

  /// Asks to join the trip with [code].
  Future<String?> join(String code) =>
      _signedIn(() => _action('join_trip', {'p_code': code}));

  Future<String?> answer(
    String tripId,
    TripRequest request, {
    required bool approve,
  }) => _action('answer_trip_request', {
    'p_trip': tripId,
    'p_user': request.userId,
    'p_approve': approve,
  });

  /// Adds a person who does not use Koban.
  Future<String?> addPerson(String tripId, String name) =>
      _action('add_trip_person', {'p_trip': tripId, 'p_name': name});

  Future<String?> removePerson(String personId) =>
      _action('remove_trip_person', {'p_person': personId});

  /// Leaves the trip. The trip and its payments stay on this phone, not shared any more.
  Future<String?> leave(SharedTrip trip) => removePerson(trip.me);

  /// Deletes the trip for everyone. The other phones keep it as their own trip.
  Future<String?> stopSharing(SharedTrip trip) =>
      _action('delete_shared_trip', {'p_trip': trip.id});

  Future<String?> _signedIn(Future<String?> Function() work) async {
    if (!_groups.signedIn) {
      final error = await _groups.signIn();
      if (error != null) return error;
      if (!_groups.signedIn) return 'Sign in with Google to share a trip.';
    }
    return work();
  }

  Future<String?> _action(String fn, Map<String, Object?> args) async {
    final String status;
    try {
      // The changed costs go first: a person with a cost stays on the trip as a name.
      await _push();
      status = '${await _groups.callServer(fn, args)}';
      await _pull();
    } catch (e) {
      return _groups.errorText(e);
    }
    return _message(status);
  }

  static String? _message(String status) => switch (status) {
    'ok' || 'declined' => null,
    'no_account' => 'Shared trips need online access. Enter your invite code in Settings first.',
    'not_owner' => 'Only the trip owner can do this.',
    'not_member' || 'gone' => 'You are not on this trip any more.',
    'rate_in_use' =>
      'A shared cost uses a currency that you removed. Keep its rate.',
    'too_many_trips' => 'You are on 20 shared trips. Leave one first.',
    'too_many_requests' =>
      'You have asked to join many trips. Wait for an answer first.',
    'unknown' => 'No trip has this code. Check it with your friend.',
    'already' => 'You are on this trip already.',
    'full' => 'This trip is full.',
    'expired' => 'This request is too old. Ask your friend to send it again.',
    'has_costs' => 'This person has shared costs. Change those first.',
    'bad_name' => 'Type a name of 1 to 30 characters.',
    'no_rate' =>
      'The trip has no rate for that currency. The trip owner can add it.',
    _ => 'Koban could not save that. Check it and try again.',
  };

  // ---- Costs. These also work offline. ----

  /// Adds or changes [cost]. A payment of this phone with the same id follows it.
  Future<void> saveCost(String tripId, SharedCost cost) async {
    await _db.transaction(() async {
      final trip = (await byId(tripId))!;
      await _put(trip, cost);
      final own = await _db.expenseById(cost.id).getSingleOrNull();
      if (own != null && !_isMade(own)) {
        await _db
            .update(_db.expenses)
            .replace(
              own.copyWith(
                merchant: Value(cost.title),
                amount: cost.amount,
                currency: cost.currency,
              ),
            );
      }
      await _applyChange(trip);
    });
    unawaited(sync());
  }

  /// Shares payments of this phone with everyone on the trip.
  Future<void> sharePayments(String tripId, List<Expense> payments) async {
    await _db.transaction(() async {
      final trip = (await byId(tripId))!;
      for (final e in payments) {
        await _put(
          trip,
          SharedCost(
            id: e.id,
            title: _title(e.merchant),
            amount: e.amount,
            currency: e.currency,
            paidBy: trip.me,
            people: [for (final p in trip.people) p.id],
            paidAt: e.notificationPostTime,
          ),
        );
      }
      await _applyChange(trip);
    });
    unawaited(sync());
  }

  /// The server takes 60 characters at most.
  static String _title(String? merchant) {
    final s = merchant?.trim() ?? '';
    if (s.isEmpty) return 'Payment';
    return s.length > 60 ? s.substring(0, 60).trim() : s;
  }

  /// Notes that [t] was paid. Undo takes it back.
  Future<Undoable> markPaid(String tripId, Transfer t) async {
    final id = newId();
    await saveCost(
      tripId,
      SharedCost(
        id: id,
        title: 'Paid back',
        amount: t.amount,
        currency: 'MYR',
        paidBy: t.from,
        people: [t.to],
        isPayback: true,
        paidAt: _now().millisecondsSinceEpoch,
      ),
    );
    return Undoable(undo: () => _remove(tripId, id));
  }

  /// Takes the cost off the trip for everyone. A payment of this phone stays, and counts in full again.
  Future<Undoable> deleteCost(String tripId, SharedCost cost) async {
    final made = await _db.expenseById(cost.id).getSingleOrNull();
    await _remove(tripId, cost.id);
    return Undoable(
      undo: () async {
        // The category comes back with it.
        if (made != null && _isMade(made)) {
          await _db
              .into(_db.expenses)
              .insert(made, mode: InsertMode.insertOrReplace);
        }
        await saveCost(tripId, cost);
      },
    );
  }

  Future<void> _remove(String tripId, String costId) async {
    await _db.transaction(() async {
      final trip = await byId(tripId);
      if (trip == null) return;
      await _db
          .into(_db.tripOutbox)
          .insert(
            TripOutboxData(costId: costId, tripId: tripId),
            mode: InsertMode.insertOrReplace,
          );
      await _applyChange(trip);
    });
    unawaited(sync());
  }

  Future<void> _put(SharedTrip trip, SharedCost cost) => _db
      .into(_db.tripOutbox)
      .insert(
        TripOutboxData(
          costId: cost.id,
          tripId: trip.id,
          data: jsonEncode({...cost.toJson(), 'changed_by': trip.me}),
        ),
        mode: InsertMode.insertOrReplace,
      );

  Future<void> _applyChange(SharedTrip before) async =>
      _apply(before, (await byId(before.id))!);

  // ---- Sync ----

  Future<String?>? _syncing;
  var _again = false;

  /// Sends the changes of this phone and reads the trips again. One at a time: a call during a
  /// sync starts one more after it. Gives an error text, or null.
  Future<String?> sync() {
    if (_syncing != null) {
      _again = true;
      return _syncing!;
    }
    return _syncing = _syncAll().whenComplete(() => _syncing = null);
  }

  Future<String?> _syncAll() async {
    String? error;
    do {
      _again = false;
      error = null;
      if (!_groups.signedIn) return null;
      try {
        await _push();
        await _pull();
      } catch (e) {
        // Offline: the changes stay in the outbox for the next sync.
        error = _groups.errorText(e);
      }
    } while (_again && error == null);
    return error;
  }

  Future<void> _push() async {
    final rows = await _db.allOutbox().get();
    if (rows.isNotEmpty) _problem.value = null;
    for (final o in rows) {
      final String status;
      if (o.data case final data?) {
        final c = SharedCost.fromJson(jsonDecode(data) as Map<String, Object?>);
        status =
            '${await _groups.callServer('save_trip_cost', {'p_trip': o.tripId, 'p_id': c.id, 'p_title': c.title, 'p_amount': c.amount.toStringAsFixed(2), 'p_currency': c.currency, 'p_paid_by': c.paidBy, 'p_people': c.people, 'p_is_payback': c.isPayback, 'p_paid_at': DateTime.fromMillisecondsSinceEpoch(c.paidAt).toUtc().toIso8601String()})}';
      } else {
        status =
            '${await _groups.callServer('delete_trip_cost', {'p_id': o.costId})}';
        // A cost that the server never had is gone too.
      }
      if (status != 'ok' && o.data != null) _problem.value = _message(status);
      // A change made during the call stays for the next one.
      await _db.customUpdate(
        'DELETE FROM trip_outbox WHERE costId = ? AND data IS ?',
        variables: [Variable(o.costId), Variable<String>(o.data)],
        updates: {_db.tripOutbox},
      );
    }
  }

  Future<void> _pull() async {
    final list = (await _groups.callServer('read_trips'))! as List<Object?>;
    await _db.transaction(() async {
      final before = {for (final t in await getAll()) t.id: t};
      final kept = <String>{};
      for (final json in list.cast<Map<String, Object?>>()) {
        final id = json['id']! as String;
        kept.add(id);
        await _db
            .into(_db.tripCopies)
            .insert(
              TripCopy(tripId: id, data: jsonEncode(json)),
              mode: InsertMode.insertOrReplace,
            );
        await _apply(before[id], (await byId(id))!);
      }
      for (final id in before.keys) {
        if (kept.contains(id)) continue;
        // No longer on it. The trip and its payments stay here as this person's own.
        await (_db.delete(
          _db.tripCopies,
        )..where((t) => t.tripId.equals(id))).go();
        await (_db.delete(
          _db.tripOutbox,
        )..where((t) => t.tripId.equals(id))).go();
      }
    });
  }

  // ---- The payments of this phone ----

  static bool _isMade(Expense e) =>
      e.sourcePackage == friendSource || e.sourcePackage == mineSource;

  /// The trip of this phone that has the same days as a shared trip that is not on this phone yet.
  static Trip? clashOf(SharedTrip shared, List<Trip> trips) =>
      trips.any((t) => t.id == shared.id)
      ? null
      : trips
            .where(
              (t) =>
                  t.startDay.compareTo(shared.endDay) <= 0 &&
                  shared.startDay.compareTo(t.endDay) <= 0,
            )
            .firstOrNull;

  /// Puts the payments of this person's own trips on the same days into the shared trip [id],
  /// and deletes those own trips.
  Future<void> useShared(String id) => _db.transaction(() async {
    final shared = (await byId(id))!;
    final sharedIds = {for (final t in await getAll()) t.id};
    var rates = shared.rates;
    while (true) {
      final own = clashOf(shared, await _trips.getAll());
      if (own == null) break;
      if (sharedIds.contains(own.id)) {
        throw KobanUserError(
          'You share ${own.title} on the same days. Leave that one first.',
        );
      }
      rates = {...own.rates, ...rates};
      await _db.customUpdate(
        'UPDATE expenses SET tripId = ? WHERE tripId = ?',
        variables: [Variable(id), Variable(own.id)],
        updates: {_db.expenses},
      );
      await _db.deleteTripRow(own.id);
    }
    await _db.into(_db.trips).insert(shared.asTrip.copyWith(rates: rates));
    await _apply(null, shared);
  });

  /// Brings the trip and the payments of this phone in line with [now].
  /// [before] is the trip as this phone had it.
  Future<void> _apply(SharedTrip? before, SharedTrip now) async {
    final trips = await _trips.getAll();
    final local = trips.where((t) => t.id == now.id).firstOrNull;
    // The person decides first: see [useShared].
    if (local == null && clashOf(now, trips) != null) return;
    final clash = TripRepository.blocker(
      trips,
      id: now.id,
      startDay: now.startDay,
      endDay: now.endDay,
    );
    final next = now.asTrip.copyWith(
      // Trips never overlap, so new days that run into another trip do not come in.
      startDay: clash == null ? null : local?.startDay,
      endDay: clash == null ? null : local?.endDay,
      // A payment of this phone can need a rate that the shared trip does not have.
      rates: {...?local?.rates, ...now.rates},
    );
    if (next != local) {
      await _db.into(_db.trips).insert(next, mode: InsertMode.insertOrReplace);
    }

    final ids = {for (final c in now.costs) c.id};
    for (final c in before?.costs ?? const <SharedCost>[]) {
      if (!ids.contains(c.id)) await _release(c.id);
    }
    for (final c in now.costs) {
      if (!c.isPayback) await _applyCost(now, c);
    }
  }

  Future<void> _release(String id) async {
    final e = await _db.expenseById(id).getSingleOrNull();
    if (e == null) return;
    if (_isMade(e)) {
      await (_db.delete(_db.expenses)..where((t) => t.id.equals(id))).go();
    } else {
      await _db
          .update(_db.expenses)
          .replace(e.copyWith(countedAmount: const Value(null)));
    }
  }

  Future<void> _applyCost(SharedTrip trip, SharedCost c) async {
    final share = c.shareOf(trip.me);
    final mine = c.paidBy == trip.me;
    final e = await _db.expenseById(c.id).getSingleOrNull();
    if (e != null && !_isMade(e)) {
      final next = e.copyWith(countedAmount: Value(share));
      if (next != e) await _db.update(_db.expenses).replace(next);
      return;
    }
    if (!mine && share == Decimal.zero) {
      if (e != null) await _release(c.id);
      return;
    }
    final next = Expense(
      id: c.id,
      amount: mine ? c.amount : share,
      countedAmount: mine ? share : null,
      currency: c.currency,
      merchant: c.title,
      rawNotificationText: '',
      sourcePackage: mine ? mineSource : friendSource,
      notificationPostTime: c.paidAt,
      createdAt: e?.createdAt ?? _now().millisecondsSinceEpoch,
      dedupKey: 'shared:${c.id}',
      status: ExpenseStatus.edited,
      confidence: ParseConfidence.high,
      categoryId: e == null
          ? await _merchants.categoryIdForMerchant(c.title)
          : e.categoryId,
      notes: e?.notes,
      transactionType: TransactionType.withdraw,
      privateToGroups: false,
      tripId: trip.id,
    );
    if (next != e) {
      await _db
          .into(_db.expenses)
          .insert(next, mode: InsertMode.insertOrReplace);
    }
  }
}
