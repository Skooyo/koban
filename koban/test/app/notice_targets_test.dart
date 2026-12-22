import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/app/home_shell.dart';
import 'package:koban/app/notice_sync.dart';
import 'package:koban/app/open_target.dart';
import 'package:koban/data/activity_selection.dart';
import 'package:koban/data/settings_store.dart';
import 'package:koban/rules/periods.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/screens/check/check_payments_screen.dart';
import 'package:koban/screens/payment/payment_screen.dart';
import 'package:koban/screens/person/person_screen.dart';

import '../screens/check_payments_view_model_test.dart' show addCard, maybank;
import '../screens/subscriptions_test.dart' show settle;
import '../support/harness.dart';
import 'auto_open_test.dart' show all, friend, start;

void main() {
  late FakeChannel open;

  /// The app with nothing due, on the Home tab.
  Future<AppServices> app(WidgetTester tester) async {
    final s = await friend(access: true, chosen: true, cards: 0, done: true);
    open = FakeChannel(OpenTargets.channelName, {});
    await start(tester, s);
    await tester.pumpAndSettle();
    return s;
  }

  /// A tap on a notification while the app runs.
  Future<void> tap(WidgetTester tester, String target) async {
    open.answers['takeTarget'] = target;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      OpenTargets.channelName,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('target')),
      (_) {},
    );
    open.answers.remove('takeTarget');
    await tester.pumpAndSettle();
  }

  KobanTab tab(WidgetTester tester) => tester
      .state<HomeShellState>(find.byType(HomeShell, skipOffstage: false))
      .tab;

  testWidgets(
    'a tap on a payment opens Check payments with that payment first, '
    'in one page',
    (tester) async {
      final s = await app(tester);
      await addCard(
        s,
        order: 1,
        amount: '15.00',
        merchant: 'KEDAI SATU',
        rawText: 'a',
      );
      final second = await addCard(
        s,
        order: 2,
        amount: '8.00',
        merchant: 'KEDAI DUA',
        rawText: 'b',
      );
      await tap(tester, 'check:');
      expect(find.text('KEDAI SATU').hitTestable(), findsOneWidget);
      await tap(tester, 'check:$second');
      expect(find.text('KEDAI DUA').hitTestable(), findsOneWidget);
      expect(all(CheckPaymentsScreen), findsOneWidget);
    },
  );

  testWidgets('a tap on a dropped payment brings its card back', (
    tester,
  ) async {
    final s = await app(tester);
    const text =
        'Successful payment of RM 15.00 to RESTORAN CONTOH. REF: QR123456.';
    final time = DateTime(2026, 11, 13, 11).millisecondsSinceEpoch;
    await tap(tester, 'restore:${jsonEncode([maybank, time, text])}');
    expect(all(CheckPaymentsScreen), findsOneWidget);
    final card = (await s.db.observePending().get()).single;
    expect(
      (card.merchant, card.notificationPostTime),
      ('RESTORAN CONTOH', time),
    );
  });

  testWidgets('a saved payment, a person, the people and a week open their '
      'pages, and Send reminder shares the debts', (tester) async {
    final s = await app(tester);
    final ali = await s.people.addPerson('Ali');
    await s.people.addOwedToMe(
      ali,
      'Teh',
      Decimal.parse('30'),
      DateTime(2026, 11, 2, 12).millisecondsSinceEpoch,
    );
    final saved = await s.expenses.addManualExpense(
      amount: Decimal.parse('12.50'),
      merchant: 'Grab',
      postTime: DateTime(2026, 11, 3, 12).millisecondsSinceEpoch,
      categoryId: 'food',
      notes: null,
      type: TransactionType.withdraw,
    );
    await tap(tester, 'payment:${saved.id}');
    expect(
      tester.widget<PaymentScreen>(find.byType(PaymentScreen)).expenseId,
      saved.id,
    );

    await tap(tester, 'people:');
    expect(all(PaymentScreen), findsNothing);
    expect(tab(tester), KobanTab.people);

    final monday = DateTime(2026, 11, 2).millisecondsSinceEpoch;
    await tap(tester, 'spending:2026-11/$monday');
    expect(tab(tester), KobanTab.activity);
    expect(
      s.activitySelection.value,
      Selection(month: const YearMonth(2026, 11), weekStart: monday),
    );
    await tap(tester, 'spending:2026-10');
    expect(
      s.activitySelection.value,
      const Selection(month: YearMonth(2026, 10)),
    );

    final device = FakeChannel(deviceChannelName, {});
    await tap(tester, 'person:$ali');
    expect(all(PersonScreen), findsOneWidget);
    expect([
      for (final c in device.calls)
        if (c.method == 'shareText') c,
    ], isEmpty);
    // The page reads the QR file on real time.
    await tester.runAsync(() async {
      await tap(tester, 'remind:$ali');
      for (var i = 0; i < 100; i++) {
        if (device.calls.any((c) => c.method == 'shareText')) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    final sent = device.calls.singleWhere((c) => c.method == 'shareText');
    expect(
      (sent.arguments as Map)['text'],
      'Hi Ali, you owe me RM 30.00:\n'
      '• Teh, 2 Nov: RM 30.00\n'
      '(from Koban)',
    );
  });

  testWidgets('the phone gets the waiting payments and the evening hour, and '
      'no alarm when every evening message is off', (tester) async {
    final device = FakeChannel(deviceChannelName, {});
    final s = await testServices(device: device);
    final sync = NoticeSync(
      waiting: s.pending.watchWaiting(),
      settings: s.settings,
      device: s.device,
    )..start();
    addTearDown(sync.dispose);
    List<Object?> sent(String method, String key) => [
      for (final c in device.calls)
        if (c.method == method) (c.arguments as Map)[key],
    ];

    await settle(tester);
    expect(sent('scheduleEvening', 'hour'), [21]);
    expect(sent('setWaiting', 'ids'), [<String>[]]);

    final id = await addCard(
      s,
      order: 1,
      amount: '1.00',
      merchant: 'A',
      rawText: 'a',
    );
    await settle(tester);
    expect(sent('setWaiting', 'ids').last, [id]);

    await s.settings.setEveningHour(19);
    expect(sent('scheduleEvening', 'hour').last, 19);
    for (final a in KobanAlert.values.where((a) => a.isEvening)) {
      await s.settings.setAlert(a, false);
    }
    expect(sent('scheduleEvening', 'hour').last, isNull);
  });
}
