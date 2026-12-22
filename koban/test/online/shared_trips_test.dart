import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/data/database.dart';
import 'package:koban/data/shared_trip.dart';
import 'package:koban/data/user_error.dart';
import 'package:koban/online/shared_trips.dart';
import 'package:koban/rules/trip_shares.dart';
import 'package:koban/rules/types.dart';

import '../support/fake_backend.dart';
import '../support/harness.dart';

Decimal dec(String s) => Decimal.parse(s);

/// The shared trip functions of the server, in memory. The SQL itself is checked apart from this:
/// here it only has to remember the trips, so that two phones can talk to each other.
class FakeTripServer {
  final trips = <String, Map<String, Object?>>{};
  final requests = <String, List<String>>{};
  var offline = false;
  final calls = <String>[];

  Map<String, Object?> _view(String user, Map<String, Object?> t) {
    final people = (t['people']! as List).cast<Map<String, Object?>>();
    return {
      ...t,
      'is_owner': t['owner'] == user,
      'me': people.firstWhere((p) => p['user'] == user)['id'],
      'people': [
        for (final p in people)
          {'id': p['id'], 'name': p['name'], 'member': p['user'] != null},
      ],
      'costs': (t['costs']! as Map).values.toList(),
      'requests': [
        if (t['owner'] == user)
          for (final u in requests[t['id']] ?? const <String>[])
            {'user_id': u, 'name': u},
      ],
    };
  }

  Object? _call(String user, String fn, Map<String, Object?> a) {
    final trip = trips[a['p_trip'] ?? a['p_id']];
    List<Map<String, Object?>> people() =>
        (trip!['people']! as List).cast<Map<String, Object?>>();
    Map<String, Object?> costs(Map<String, Object?> t) =>
        t['costs']! as Map<String, Object?>;
    switch (fn) {
      case 'read_trips':
        return [
          for (final t in trips.values)
            if ((t['people']! as List).any((p) => (p as Map)['user'] == user))
              _view(user, t),
        ];
      case 'save_shared_trip':
        trips[a['p_id']! as String] = {
          'owner': user,
          'code': 'TRP-ABC234',
          'people': <Map<String, Object?>>[
            {'id': 'p-$user', 'name': user, 'user': user},
          ],
          'costs': <String, Object?>{},
          ...?trip,
          'id': a['p_id'],
          'name': a['p_name'],
          'start_day': a['p_start'],
          'end_day': a['p_end'],
          'rates': a['p_rates'],
        };
      case 'join_trip':
        final t = trips.values.where((t) => t['code'] == a['p_code']);
        if (t.isEmpty) return 'unknown';
        (requests[t.single['id']! as String] ??= []).add(user);
      case 'answer_trip_request':
        requests[trip!['id']]!.remove(a['p_user']);
        people().add({
          'id': 'p-${a['p_user']}',
          'name': a['p_user'],
          'user': a['p_user'],
        });
      case 'add_trip_person':
        people().add({'id': 'p-${a['p_name']}', 'name': a['p_name']});
      case 'remove_trip_person':
        for (final t in trips.values) {
          for (final p in (t['people']! as List).cast<Map<String, Object?>>()) {
            if (p['id'] == a['p_person']) p['user'] = null;
          }
        }
      case 'save_trip_cost':
        costs(trip!)[a['p_id']! as String] = {
          'id': a['p_id'],
          'title': a['p_title'],
          'amount': a['p_amount'],
          'currency': a['p_currency'],
          'paid_by': a['p_paid_by'],
          'people': a['p_people'],
          'is_payback': a['p_is_payback'],
          'paid_at': DateTime.parse(a['p_paid_at']! as String)
              .millisecondsSinceEpoch,
          'changed_by': 'p-$user',
        };
      case 'delete_trip_cost':
        for (final t in trips.values) {
          costs(t).remove(a['p_id']);
        }
      default:
        fail('unexpected function $fn');
    }
    return 'ok';
  }

  http.Client client(String user) => MockClient((r) async {
    if (offline) throw http.ClientException('offline');
    http.Response json(Object? o) => http.Response.bytes(
      utf8.encode(jsonEncode(o)),
      200,
      headers: {'content-type': 'application/json'},
      request: r,
    );
    if (r.url.path == '/auth/v1/token') {
      return json({
        'access_token': fakeJwt(sub: user, exp: 4102444800),
        'token_type': 'bearer',
        'expires_in': 3600,
        'expires_at': 4102444800,
        'refresh_token': 'r',
        'user': {
          'id': user,
          'aud': 'authenticated',
          'app_metadata': <String, Object?>{},
          'user_metadata': <String, Object?>{},
          'created_at': '2026-11-01T00:00:00Z',
        },
      });
    }
    final fn = r.url.pathSegments.last;
    calls.add('$user $fn');
    final args = r.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(r.body) as Map<String, Object?>;
    return json(_call(user, fn, args));
  });
}

final tripDay = DateTime(2026, 12, 21, 12);

Future<AppServices> phoneOf(FakeTripServer server, String user) async {
  final s = await testServices(
    now: tripDay,
    http: server.client(user),
    secrets: {
      'device_token': 'token',
      'group_session': jsonEncode({
        'access_token': fakeJwt(sub: user, exp: 1),
        'refresh_token': 'r',
        'expires_at': 1,
        'user_id': user,
      }),
    },
  );
  addTearDown(() async {
    s.online.session.dispose();
    await s.online.dispose();
  });
  await s.online.session.restore();
  return s;
}

Future<String> bandung(AppServices s, {String name = 'Bandung'}) =>
    s.trips.save(
      name: name,
      startDay: '2026-12-18',
      endDay: '2026-12-22',
      rates: {'IDR': dec('3700')},
    );

Future<String> pay(
  AppServices s,
  String shop,
  String amount,
  String tripId, {
  String currency = 'MYR',
}) async => (await s.expenses.addManualExpense(
  amount: dec(amount),
  merchant: shop,
  postTime: tripDay.millisecondsSinceEpoch,
  categoryId: 'food',
  type: TransactionType.withdraw,
  tripId: tripId,
  currency: currency,
)).id;

Future<Expense?> payment(AppServices s, String id) => s.expenses.getById(id);

Future<Decimal> tripTotal(AppServices s) async =>
    (await s.trips.watchSummaries().first).single.total;

/// Ali shares a trip, and Vin is on it.
Future<(FakeTripServer, AppServices ali, AppServices vin, String id)>
sharedTrip() async {
  final server = FakeTripServer();
  final ali = await phoneOf(server, 'Ali');
  final vin = await phoneOf(server, 'Vin');
  final id = await bandung(ali);
  expect(
    await ali.sharedTrips.share((await ali.trips.getAll()).single),
    isNull,
  );
  expect(await vin.sharedTrips.join('TRP-ABC234'), isNull);
  await ali.sharedTrips.sync();
  final request = (await ali.sharedTrips.byId(id))!.requests.single;
  expect(await ali.sharedTrips.answer(id, request, approve: true), isNull);
  await vin.sharedTrips.sync();
  return (server, ali, vin, id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Two phones have two databases.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('only a shared payment reaches the friend, each phone counts its own share, and paying back settles it', () async {
    final (_, ali, vin, id) = await sharedTrip();
    expect((await vin.trips.getAll()).single.name, 'Bandung');

    final dinner = await pay(ali, 'Sate', '90.00', id);
    await pay(ali, 'My snacks', '7.00', id);
    await ali.sharedTrips.sharePayments(id, [(await payment(ali, dinner))!]);
    await ali.sharedTrips.sync();
    await vin.sharedTrips.sync();

    expect((await payment(ali, dinner))!.amount, dec('90'));
    expect(await tripTotal(ali), dec('52'), reason: 'half of 90, and 7');
    final his = (await vin.db.select(vin.db.expenses).get()).single;
    expect((his.merchant, his.amount), ('Sate', dec('45')));
    expect(await tripTotal(vin), dec('45'));

    final t = (await vin.sharedTrips.byId(id))!;
    expect(t.transfers, [(from: 'p-Vin', to: 'p-Ali', amount: dec('45'))]);
    final undo = await vin.sharedTrips.markPaid(id, t.transfers.single);
    await vin.sharedTrips.sync();
    await ali.sharedTrips.sync();
    expect((await ali.sharedTrips.byId(id))!.transfers, isEmpty);
    expect(
      await tripTotal(vin),
      dec('45'),
      reason: 'paying back is not spending',
    );

    await undo.undo();
    await vin.sharedTrips.sync();
    await ali.sharedTrips.sync();
    expect((await ali.sharedTrips.byId(id))!.transfers, hasLength(1));
  });

  test(
    'a friend can change and delete a cost, and the payment of the payer stays',
    () async {
      final (_, ali, vin, id) = await sharedTrip();
      final dinner = await pay(ali, 'Sate', '90.00', id);
      await ali.sharedTrips.sharePayments(id, [(await payment(ali, dinner))!]);
      await ali.sharedTrips.sync();
      await vin.sharedTrips.sync();

      final (_, cost) = (await vin.sharedTrips.findCost(dinner))!;
      await vin.expenses.setCategory(dinner, 'transport');
      await vin.sharedTrips.saveCost(
        id,
        SharedCost(
          id: cost.id,
          title: cost.title,
          amount: cost.amount,
          currency: cost.currency,
          paidBy: cost.paidBy,
          people: const ['p-Ali'],
          paidAt: cost.paidAt,
        ),
      );
      expect(await payment(vin, dinner), isNull, reason: 'no share any more');
      await vin.sharedTrips.sync();
      await ali.sharedTrips.sync();
      expect((await payment(ali, dinner))!.countedAmount, dec('90'));
      final changed = (await ali.sharedTrips.byId(id))!;
      expect(changed.nameOf(changed.costs.single.changedBy), 'Vin');

      final undo = await vin.sharedTrips.deleteCost(
        id,
        (await vin.sharedTrips.byId(id))!.costs.single,
      );
      await vin.sharedTrips.sync();
      await ali.sharedTrips.sync();
      final kept = (await payment(ali, dinner))!;
      expect((kept.amount, kept.countedAmount), (dec('90'), null));
      await undo.undo();
      await vin.sharedTrips.sync();
      await ali.sharedTrips.sync();
      expect((await payment(ali, dinner))!.countedAmount, dec('90'));
    },
  );

  test('a cost added offline counts at once and goes out later', () async {
    final (server, ali, vin, id) = await sharedTrip();
    server.offline = true;
    await vin.sharedTrips.saveCost(
      id,
      SharedCost(
        id: 'c1',
        title: 'Grab',
        amount: dec('74000'),
        currency: 'IDR',
        paidBy: 'p-Vin',
        people: const ['p-Ali', 'p-Vin'],
        paidAt: tripDay.millisecondsSinceEpoch,
      ),
    );
    expect(await vin.sharedTrips.sync(), isNotNull);
    expect(await tripTotal(vin), dec('10'), reason: 'half of Rp 74.000');
    expect((await vin.sharedTrips.byId(id))!.balances, {
      'p-Ali': dec('-10'),
      'p-Vin': dec('10'),
    });

    server.offline = false;
    expect(await vin.sharedTrips.sync(), isNull);
    await ali.sharedTrips.sync();
    expect(await tripTotal(ali), dec('10'));
    expect(await vin.db.allOutbox().get(), isEmpty);
  });

  test(
    'a person with an own trip on the same days picks the shared one',
    () async {
      final server = FakeTripServer();
      final ali = await phoneOf(server, 'Ali');
      final vin = await phoneOf(server, 'Vin');
      final own = await bandung(vin, name: 'Java');
      final lunch = await pay(vin, 'Bakso', '37000', own, currency: 'IDR');
      final id = await bandung(ali);
      await ali.sharedTrips.share((await ali.trips.getAll()).single);
      await vin.sharedTrips.join('TRP-ABC234');
      await ali.sharedTrips.sync();
      await ali.sharedTrips.answer(
        id,
        (await ali.sharedTrips.byId(id))!.requests.single,
        approve: true,
      );
      await vin.sharedTrips.sync();

      final shared = (await vin.sharedTrips.byId(id))!;
      final trips = await vin.trips.getAll();
      expect(trips.single.id, own, reason: 'nothing changes before the choice');
      expect(SharedTrips.clashOf(shared, trips)!.name, 'Java');
      await vin.sharedTrips.useShared(id);
      expect((await vin.trips.getAll()).single.id, id);
      expect((await payment(vin, lunch))!.tripId, id);
      expect((await vin.sharedTrips.byId(id))!.costs, isEmpty);
    },
  );

  test('after leaving, the trip and the own share stay on the phone', () async {
    final (_, ali, vin, id) = await sharedTrip();
    final dinner = await pay(ali, 'Sate', '90.00', id);
    await ali.sharedTrips.sharePayments(id, [(await payment(ali, dinner))!]);
    await ali.sharedTrips.sync();
    await vin.sharedTrips.sync();

    await expectLater(
      vin.sharedTrips.saveTrip(
        id: id,
        name: 'Bali',
        startDay: '2026-12-18',
        endDay: '2026-12-22',
        rates: const {},
      ),
      throwsA(
        isA<KobanUserError>().having(
          (e) => e.message,
          'message',
          'Only the trip owner can change the trip.',
        ),
      ),
    );
    final before = (await vin.sharedTrips.byId(id))!;
    expect(await vin.sharedTrips.leave(before), isNull);
    expect(await vin.sharedTrips.byId(id), isNull);
    expect(await tripTotal(vin), dec('45'));
    await ali.sharedTrips.sync();
    expect((await ali.sharedTrips.byId(id))!.balances['p-Vin'], dec('-45'));
  });

  test('shares are exact to the cent and debts settle in few payments', () {
    expect(evenShares(dec('100'), ['a', 'b', 'c']), {
      'a': dec('33.34'),
      'b': dec('33.33'),
      'c': dec('33.33'),
    });
    // You owe Aaron 30 and Aaron owes Vin 30: you pay Vin.
    expect(settleUp({'you': dec('-30'), 'aaron': dec('0'), 'vin': dec('30')}), [
      (from: 'you', to: 'vin', amount: dec('30')),
    ]);
    // Equal balances pair up first, so four people need two payments and not three.
    final four = settleUp({
      'a': dec('-50'),
      'b': dec('-20'),
      'c': dec('50'),
      'd': dec('20'),
    });
    expect(four, [
      (from: 'a', to: 'c', amount: dec('50')),
      (from: 'b', to: 'd', amount: dec('20')),
    ]);
    expect(settleUp({'a': dec('-70'), 'b': dec('40'), 'c': dec('30')}), [
      (from: 'a', to: 'b', amount: dec('40')),
      (from: 'a', to: 'c', amount: dec('30')),
    ]);
  });
}
