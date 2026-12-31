import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/app/routes.dart';
import 'package:koban/data/database.dart';
import 'package:koban/data/trip_repository.dart';
import 'package:koban/data/user_error.dart';
import 'package:koban/rules/payment_rules.dart';
import 'package:koban/rules/periods.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/ui/kit.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import 'subscriptions_test.dart' show openPage, settle, tapText;

Decimal dec(String s) => Decimal.parse(s);

/// Day 4 of the Bandung trip.
final tripDay = DateTime(2026, 12, 21, 12);

Future<String> bandung(AppServices s) => s.trips.save(
  name: 'Bandung',
  startDay: '2026-12-18',
  endDay: '2026-12-22',
  rates: {'IDR': dec('3700'), 'SGD': dec('3.185')},
);

/// A notification as the capture engine reads it. Gives the id of the card, or null for a duplicate.
Future<String?> capture(
  AppServices s,
  String text, {
  DateTime? at,
  String app = 'id.ovo',
}) {
  final match = PaymentRules.match(app, text) as Matched;
  return s.pending.capture(
    parsed: match.expense,
    format: match.format,
    rawText: text,
    sourcePackage: app,
    notificationPostTime: (at ?? tripDay).millisecondsSinceEpoch,
    notificationKey: null,
  );
}

Future<void> pay(
  AppServices s,
  String shop,
  String amount,
  DateTime at, {
  String? tripId,
  String currency = 'MYR',
}) => s.expenses.addManualExpense(
  amount: dec(amount),
  merchant: shop,
  postTime: at.millisecondsSinceEpoch,
  categoryId: 'food',
  type: TransactionType.withdraw,
  tripId: tripId,
  currency: currency,
);

Future<List<Expense>> payments(AppServices s) =>
    s.db.select(s.db.expenses).get();

Future<Decimal> decemberTotal(AppServices s) {
  final (start, end) = PeriodCalculator.rangeForMonth(2026, 11);
  return s.expenses.watchTotalForRange(start, end).first;
}

/// Saves the card on screen and waits for the end of the Undo window.
Future<void> saveCard(WidgetTester tester) async {
  await tapText(tester, 'Save payment');
  await tester.pump(const Duration(seconds: 7));
  await settle(tester);
}

void main() {
  testWidgets('a rupiah card asks for a trip, and saves after it starts', (
    tester,
  ) async {
    final s = await testServices(now: tripDay);
    await capture(s, 'Pembayaran Rp 22.200 ke Es Cendol berhasil');
    await openPage(tester, s, openCheckPayments);

    expect(find.text('22.200'), findsOneWidget);
    await tapText(tester, 'Save payment');
    expect(find.text('This payment needs an exchange rate.'), findsOneWidget);
    expect(await payments(s), isEmpty);
    // The message goes away before the next tap.
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);

    await tapText(tester, 'Start a trip');
    await tester.enterText(find.byType(TextField).at(0), 'Bandung');
    await tester.pump();
    expect(find.text('Type the rate for Indonesian rupiah.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(1), '3700');
    await tester.pump();
    expect(
      find.text('Rp 100.000 is about RM 27.03. You can change it later.'),
      findsOneWidget,
    );
    await tapText(tester, 'Start trip');

    final trip = (await s.trips.getAll()).single;
    expect((trip.startDay, trip.endDay), ('2026-12-21', '2026-12-25'));
    expect(find.text('About RM 6.00 at RM 1 = Rp 3.700'), findsOneWidget);
    expect(
      find.text('In the trip. Not in your December total or budgets.'),
      findsOneWidget,
    );
    await saveCard(tester);

    final e = (await payments(s)).single;
    expect((e.amount, e.currency, e.tripId), (dec('22200'), 'IDR', trip.id));
    expect(await decemberTotal(s), Decimal.zero);
  });

  testWidgets('a rupiah card that counts in the month is saved in ringgit', (
    tester,
  ) async {
    final s = await testServices(now: tripDay);
    await bandung(s);
    await capture(s, 'Pembayaran Rp 22.200 ke Es Cendol berhasil');
    await openPage(tester, s, openCheckPayments);
    await tapText(tester, 'December');
    expect(find.text('In December, not in the trip.'), findsOneWidget);
    await saveCard(tester);

    final e = (await payments(s)).single;
    expect((e.amount, e.currency, e.tripId), (dec('6.00'), 'MYR', null));
    expect(await decemberTotal(s), dec('6.00'));
  });

  test('on a trip, spending goes into it, and money received and subscriptions stay in the month', () async {
    final s = await testServices(now: tripDay);
    final id = await bandung(s);
    for (final month in [9, 10, 11]) {
      await pay(s, 'Spotify', '17.90', DateTime(2026, month, 21, 8));
    }
    await s.subscriptions.track(
      (await s.subscriptions.getSuggestions()).single,
    );
    for (final text in [
      'You paid RM 40.00 to GRAB.',
      'You paid RM 17.90 to Spotify.',
      'You received RM 5.00 from ALI.',
    ]) {
      await capture(s, text);
    }
    final ids = [for (final p in await s.pending.watchWaiting().first) p.id];
    s.paymentChecks
      ..holdAll(ids, save: true)
      ..flushHold();
    await s.paymentChecks.idle;

    final tripOf = {
      for (final e in await payments(s))
        if (e.notificationPostTime == tripDay.millisecondsSinceEpoch)
          e.amount: e.tripId,
    };
    expect(tripOf, {dec('40'): id, dec('17.90'): null, dec('5'): null});
    expect(await decemberTotal(s), dec('17.90'));
  });

  test('two shops with the same rupiah price are two payments', () async {
    final s = await testServices(now: tripDay);
    const first = 'Pembayaran Rp 5.000 ke Parkir Satu berhasil';
    expect(await capture(s, first), isA<String>());
    expect(await capture(s, first), null);
    expect(
      await capture(s, 'Pembayaran Rp 5.000 ke Parkir Dua berhasil'),
      isA<String>(),
    );
  });

  test('the wallet and the bank report one foreign payment', () async {
    final s = await testServices(now: tripDay);
    expect(
      await capture(
        s,
        'THB120.00 with Maybank Visa',
        app: 'com.google.android.apps.walletnfcrel',
      ),
      isA<String>(),
    );
    expect(
      await capture(
        s,
        'You spent THB 120.00 at 7-ELEVEN',
        at: tripDay.add(const Duration(minutes: 1)),
        app: 'com.maybank2u.life',
      ),
      isNull,
    );
  });

  test('two foreign cards changed to ringgit are both saved', () async {
    final s = await testServices(now: tripDay);
    await bandung(s);
    for (final shop in ['Es Cendol', 'Batagor']) {
      await capture(s, 'Pembayaran Rp 22.200 ke $shop berhasil');
    }
    final cards = await s.db.select(s.db.pendingPayments).get();
    for (final c in cards) {
      await s.paymentChecks.update(
        c.copyWith(amount: dec('6.00'), currency: 'MYR'),
      );
    }
    s.paymentChecks.holdAll([for (final c in cards) c.id], save: true);
    s.paymentChecks.flushHold();
    await s.paymentChecks.idle;
    expect(
      {for (final e in await payments(s)) (e.merchant, e.amount, e.currency)},
      {('Es Cendol', dec('6.00'), 'MYR'), ('Batagor', dec('6.00'), 'MYR')},
    );
  });

  testWidgets('a look at the ringgit amount of a card keeps the foreign one', (
    tester,
  ) async {
    final s = await testServices(now: tripDay);
    await bandung(s);
    await capture(s, 'Pembayaran Rp 22.200 ke Es Cendol berhasil');
    await openPage(tester, s, openCheckPayments);
    Future<PendingPayment> card() =>
        s.db.select(s.db.pendingPayments).getSingle();

    await tapText(tester, 'RM');
    expect(find.text('6.00'), findsOneWidget);
    await tapText(tester, 'Rp');
    expect(find.text('22.200'), findsOneWidget);
    expect((await card()).amount, dec('22200'));

    // The bank charged another ringgit amount: a look at the rupiah keeps that too.
    await tapText(tester, 'RM');
    await tester.enterText(find.byType(TextField).first, '615');
    await settle(tester);
    await tapText(tester, 'Rp');
    expect(find.text('22.200'), findsOneWidget);
    await tapText(tester, 'RM');
    expect(find.text('6.15'), findsOneWidget);
    expect(
      ((await card()).amount, (await card()).currency),
      (dec('6.15'), 'MYR'),
    );
  });

  testWidgets('the payment page keeps the amount when the currency changes', (
    tester,
  ) async {
    final s = await testServices(now: tripDay);
    final id = await bandung(s);
    await pay(s, 'Grab', '12.50', tripDay, tripId: id);
    await pay(s, 'Ampera', '74000', tripDay, tripId: id, currency: 'IDR');
    final [grab, ampera] = await payments(s);

    await openPage(tester, s, (c) => openPaymentEdit(c, grab.id));
    await tapText(tester, 'Rp');
    expect(find.text('13'), findsOneWidget);
    await tapText(tester, 'RM');
    expect(find.text('12.50'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await openPage(tester, s, (c) => openPaymentEdit(c, ampera.id));
    await tapText(tester, 'RM');
    expect(find.text('20.00'), findsOneWidget);
    await tapText(tester, 'Rp');
    expect(find.text('74.000'), findsOneWidget);
  });

  test('budgets leave the trip out', () async {
    final s = await testServices(now: tripDay);
    final id = await bandung(s);
    await s.budgets.setLimit('food', dec('100'));
    await pay(s, 'Kedai Ali', '30', DateTime(2026, 12, 3));
    await pay(s, 'Ampera', '74000', tripDay, tripId: id, currency: 'IDR');
    expect((await s.budgets.getMonth()).totalSpent, dec('30'));
  });

  testWidgets('a new payment on the trip starts in rupiah', (tester) async {
    final s = await testServices(now: tripDay);
    final id = await bandung(s);
    await openPage(tester, s, openPaymentNew);
    await tester.enterText(find.byType(TextField).first, '22200');
    await tester.pump();
    expect(find.text('22.200'), findsOneWidget);
    expect(find.text('About RM 6.00 at RM 1 = Rp 3.700'), findsOneWidget);
    // A split is in ringgit only.
    expect(find.text('Split with friends'), findsNothing);
    await tapText(tester, 'Save payment');
    final e = (await payments(s)).single;
    expect((e.amount, e.currency, e.tripId), (dec('22200'), 'IDR', id));
  });

  testWidgets('an edit takes a rupiah payment out of the trip in ringgit', (
    tester,
  ) async {
    final s = await testServices(now: tripDay);
    final id = await bandung(s);
    await pay(s, 'Ampera', '74000', tripDay, tripId: id, currency: 'IDR');
    final e = (await payments(s)).single;
    await openPage(tester, s, (c) => openPaymentEdit(c, e.id));
    expect(find.text('74.000'), findsOneWidget);
    await tapText(tester, 'December');
    expect(find.text('20.00'), findsOneWidget);
    await tapText(tester, 'Save payment');
    final after = (await payments(s)).single;
    expect(
      (after.amount, after.currency, after.tripId),
      (dec('20.00'), 'MYR', null),
    );
  });

  Future<AppServices> withSpending(DateTime now) async {
    final s = await testServices(now: now);
    final id = await bandung(s);
    await pay(s, 'Kedai Ali', '12.50', DateTime(2026, 12, 17, 12));
    await pay(s, 'Ampera', '74000', tripDay, tripId: id, currency: 'IDR');
    await pay(s, 'Grab', '40', DateTime(2026, 12, 20, 9), tripId: id);
    return s;
  }

  Future<void> pumpTall(WidgetTester tester, AppServices s) async {
    tester.view.physicalSize = const Size(411, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpKoban(tester, s);
    await settle(tester);
  }

  testWidgets('Home shows the trip on its days', (tester) async {
    await pumpTall(tester, await withSpending(tripDay));
    expect(find.text('Spent on Bandung trip'), findsOneWidget);
    expect(find.text('Day 4 of 5'), findsOneWidget);
    // Rp 74.000 is RM 20.00.
    expect(find.text('RM 60.00'), findsWidgets);
    expect(find.text('Rp 74.000 and RM 40.00'), findsOneWidget);
    expect(find.text('A day'), findsOneWidget);
    expect(find.text('RM 15.00'), findsOneWidget);
    expect(find.text('Without the trip'), findsOneWidget);
    expect(find.text('RM 12.50'), findsOneWidget);
    expect(find.text('Latest on the trip'), findsOneWidget);
    expect(find.text('Spent this month'), findsNothing);
  });

  testWidgets('after the trip Home is normal and Activity has the trip', (
    tester,
  ) async {
    final s = await withSpending(DateTime(2026, 12, 23, 12));
    await pumpTall(tester, s);
    expect(find.text('Spent this month'), findsOneWidget);
    expect(find.textContaining('trip'), findsNothing);

    await tapText(tester, 'Activity');
    // The first one is the Day, Month, All switch.
    await tester.tap(find.text('Month').first);
    await settle(tester);
    final row = find.widgetWithText(KobanRow, 'Bandung trip');
    expect(
      find.descendant(
        of: row,
        matching: find.text('RM 60.00', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(find.text('Ampera'), findsNothing);
    await tester.tap(row);
    await settle(tester);
    expect(find.text('Ampera'), findsOneWidget);
    expect(find.text('RM 1 = Rp 3.700'), findsOneWidget);
  });

  testWidgets('a new rate changes the total, and a delete moves the payments', (
    tester,
  ) async {
    final s = await withSpending(tripDay);
    final id = (await s.trips.getAll()).single.id;
    await openPage(tester, s, (c) => openTrip(c, id));
    expect(find.text('RM 60.00'), findsWidgets);
    await tapText(tester, 'RM 1 = Rp 3.700');
    await tester.enterText(find.byType(TextField).at(1), '1850');
    await tester.pump();
    await tapText(tester, 'Save trip');
    expect(find.text('RM 80.00'), findsWidgets);

    await tester.tap(find.byTooltip('Edit trip'));
    await settle(tester);
    await tester.tap(find.byTooltip('Delete trip'));
    await settle(tester);
    await tapText(tester, 'Delete trip');
    expect(await s.trips.getAll(), isEmpty);
    // The trip page closed too.
    expect(find.text('Open'), findsOneWidget);
    expect(await decemberTotal(s), dec('92.50'));
    expect({for (final e in await payments(s)) e.currency}, {'MYR'});
  });

  test('two trips cannot share a day', () async {
    final s = await testServices(now: tripDay);
    await bandung(s);
    expect(
      TripRepository.blocker(
        await s.trips.getAll(),
        startDay: '2026-12-22',
        endDay: '2026-12-24',
      ),
      'These days overlap with Bandung.',
    );
    expect(
      TripRepository.blocker(
        await s.trips.getAll(),
        startDay: '2026-12-23',
        endDay: '2026-12-24',
      ),
      null,
    );
  });

  testWidgets('a payment on the trip can be in its other currency', (
    tester,
  ) async {
    final s = await testServices(now: tripDay);
    final id = await bandung(s);
    await openPage(tester, s, openPaymentNew);
    await tapText(tester, 'SGD');
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.pump();
    expect(find.text('About RM 31.85 at SGD 1 = RM 3.185'), findsOneWidget);
    await tapText(tester, 'Save payment');
    await pay(s, 'Ampera', '74000', tripDay, tripId: id, currency: 'IDR');
    final trip = TripSummary(
      (await s.trips.getAll()).single,
      await payments(s),
    );
    expect(trip.paid, {'SGD': dec('10.00'), 'IDR': dec('74000')});
    expect(trip.total, dec('51.85'));
  });

  testWidgets('a trip gets a currency from the picker', (tester) async {
    final s = await testServices(now: tripDay);
    await openPage(tester, s, openTripForm);
    await tester.enterText(find.byType(TextField).first, 'Bangkok');
    await tester.pump();
    await tapText(tester, 'Add currency');
    await tester.enterText(find.byType(TextField).last, 'baht');
    await settle(tester);
    await tapText(tester, 'Thai baht');
    await tester.enterText(find.byType(TextField).last, '0.13');
    await tester.pump();
    expect(
      find.text(
        'THB 100.00 is about RM 769.23. This rate looks upside down. '
        'Did you mean 7.69?',
      ),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField).last, '7,62');
    await tester.pump();
    expect(
      find.text('THB 100.00 is about RM 13.12. You can change it later.'),
      findsOneWidget,
    );
    await tapText(tester, 'Start trip');
    expect((await s.trips.getAll()).single.rates, {'THB': dec('7.62')});
  });

  testWidgets(
    'a foreign card with no trip is saved with a typed ringgit amount',
    (tester) async {
      final s = await testServices(now: tripDay);
      await capture(s, r'You spent US$9.99 at STEAM');
      await openPage(tester, s, openCheckPayments);
      await tapText(tester, 'RM');
      expect(find.text('Type an amount above 0'), findsOneWidget);
      await tapText(tester, 'Save payment');
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(await payments(s), isEmpty);
      await tester.enterText(find.byType(TextField).first, '4215');
      await settle(tester);
      await saveCard(tester);
      final e = (await payments(s)).single;
      expect((e.amount, e.currency, e.tripId), (dec('42.15'), 'MYR', null));
    },
  );

  test('a trip keeps the rates that its payments need', () async {
    final s = await testServices(now: tripDay);
    final id = await bandung(s);
    await pay(s, 'Ampera', '74000', tripDay, tripId: id, currency: 'IDR');
    await expectLater(
      s.trips.save(
        id: id,
        name: 'Bandung',
        startDay: '2026-12-18',
        endDay: '2026-12-22',
        rates: {'SGD': dec('3.185')},
      ),
      throwsA(
        isA<KobanUserError>().having(
          (e) => e.message,
          'message',
          'This trip has payments in Indonesian rupiah, so it needs that rate.',
        ),
      ),
    );
  });
}
