import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/capture/capture_worker.dart';
import 'package:koban/capture/payment_notices.dart';
import 'package:koban/data/settings_store.dart';
import 'package:koban/rules/types.dart';

import '../support/harness.dart';
import 'capture_worker_test.dart' show maybank, qrText, row;
import 'fake_capture_host.dart';

/// The notices that the phone got, newest last, and the last list of waiting payments.
extension on FakeChannel {
  List<Map<Object?, Object?>> get notices => [
    for (final c in calls)
      if (c.method == 'showNotice') c.arguments as Map<Object?, Object?>,
  ];

  Object? get waiting =>
      (calls.lastWhere((c) => c.method == 'setWaiting').arguments
          as Map)['ids'];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 11, 13, 12);
  final justNow = now.millisecondsSinceEpoch - 5000;
  late AppServices s;
  late FakeCaptureHost host;
  late FakeChannel device;
  late CaptureWorker worker;

  setUp(() async {
    device = FakeChannel(deviceChannelName, {'notificationsAllowed': true});
    s = await testServices(
      now: now,
      device: device,
      prefs: {
        'payment_app_allowlist': [maybank],
        'budget_alerts_sent': <String>[],
      },
    );
    host = s.captureHost as FakeCaptureHost;
    worker = CaptureWorker(
      host: host,
      payments: s.pending,
      paymentApps: s.paymentApps,
      notices: PaymentNotices(
        db: s.db,
        settings: s.settings,
        device: s.device,
        host: host,
        now: s.now,
      ),
    );
  });

  Future<String> payNow() async {
    host.queue.add(row(1, maybank, qrText, postTime: justNow, key: 'k1'));
    await worker.drain();
    return (await s.db.observePending().get()).single.id;
  }

  Future<void> press(String task) async {
    host.tasks.add(task);
    await worker.drain();
    expect(host.tasks, isEmpty);
  }

  test('a payment from a known shop asks with Save, and Save puts it in the '
      'month with its budget alert', () async {
    await s.merchants.saveMapping('Restoran Contoh', 'food');
    await s.budgets.setLimit('food', Decimal.parse('18'));
    final id = await payNow();
    expect(device.notices.single, {
      'channel': 'PAYMENT',
      'tag': 'payment:$id',
      'title': 'RESTORAN CONTOH, RM 15.00',
      'lines': ['Save it in Food & Dining?'],
      'target': 'check:$id',
      'lockTitle': 'A payment to check',
      'buttons': [
        {'label': 'Save', 'target': null, 'task': 'save:$id'},
        {'label': 'Change', 'target': 'check:$id', 'task': null},
        {'label': 'Not a payment', 'target': null, 'task': 'drop:$id'},
      ],
      'silent': true,
      'goneAfterMs': 0,
    });
    expect(device.waiting, [id]);

    await press('save:$id');
    final saved = (await s.expenses.watchAllActive().first).single;
    expect(
      (saved.merchant, saved.amount, saved.categoryId),
      ('RESTORAN CONTOH', Decimal.parse('15.00'), 'food'),
    );
    final result = device.notices.last;
    expect(result['tag'], 'payment:$id');
    expect(result['title'], 'Saved: RESTORAN CONTOH, RM 15.00');
    expect(result['lines'], ['In Food & Dining. Tap to change it.']);
    expect(result['target'], 'payment:${saved.id}');
    expect(result['goneAfterMs'], 60000);
    expect(device.waiting, isEmpty);
    expect(
      [
        for (final MethodCall(:method, :arguments) in device.calls)
          if (method == 'showBudgetAlert') (arguments as Map)['text'],
      ],
      ['RM 15.00 of RM 18.00 this month. RM 3.00 left.'],
    );
  });

  test('a payment from a new shop asks for a category with no Save button, '
      'and Not a payment can be taken back', () async {
    final id = await payNow();
    expect(device.notices.single['lines'], ['Which category is it?']);
    expect(
      [for (final b in device.notices.single['buttons']! as List) b['label']],
      ['Check', 'Not a payment'],
    );

    await press('drop:$id');
    expect(await s.expenses.watchAllActive().first, isEmpty);
    expect(device.waiting, isEmpty);
    final result = device.notices.last;
    expect(result['title'], 'Not a payment: RESTORAN CONTOH, RM 15.00');
    final target = result['target']! as String;
    expect(target.substring(0, 8), 'restore:');
    expect(jsonDecode(target.substring(8)), [maybank, justNow, qrText]);
  });

  test('an unclear direction and a missing rate say what is missing', () async {
    host.queue.addAll([
      row(
        1,
        maybank,
        'Transaction of RM 9.00 at KEDAI CONTOH',
        postTime: justNow,
      ),
      row(
        2,
        maybank,
        'You have paid SGD 20.00 to KOPI CONTOH',
        postTime: justNow,
      ),
    ]);
    await worker.drain();
    final cards = await s.db.observePending().get();
    expect(
      [for (final c in cards) (c.currency, c.directionUnclear)],
      [('MYR', true), ('SGD', false)],
    );
    expect(
      [for (final n in device.notices) n['lines']],
      [
        ['Did you spend or receive it?'],
        ['It needs an exchange rate.'],
      ],
    );
  });

  test('no question comes for an old payment or with the switch off, and the '
      'phone still gets the waiting payments', () async {
    host.queue.add(
      row(
        1,
        maybank,
        qrText,
        postTime: now.millisecondsSinceEpoch - 16 * 60000,
      ),
    );
    await worker.drain();
    expect(device.notices, isEmpty);
    expect(device.waiting, hasLength(1));

    // The app changes the switch through its own settings, as it does while this engine runs.
    await s.settings.setAlert(KobanAlert.eachPayment, false);
    host.queue.add(
      row(
        2,
        maybank,
        'Successful payment of RM 8.00 to KOPI CONTOH. REF: 123456Q.',
        postTime: justNow,
      ),
    );
    await worker.drain();
    expect(device.notices, isEmpty);
    expect(device.waiting, hasLength(2));
  });

  test(
    'a button for a payment that the app already saved does nothing',
    () async {
      await s.merchants.saveMapping('Restoran Contoh', 'food');
      final id = await payNow();
      expect(await s.paymentChecks.commitNow(id, save: true), isNotNull);
      await press('drop:$id');
      expect(device.notices, hasLength(1));
      expect(device.waiting, isEmpty);
      expect(
        (await s.expenses.watchAllActive().first).single.transactionType,
        TransactionType.withdraw,
      );
    },
  );

  test('the evening alarm shows the waiting payments, and a late one is '
      'dropped', () async {
    await payNow();
    await press('evening:${now.millisecondsSinceEpoch - 4 * 3600000}');
    expect(device.notices, hasLength(1));
    await press('evening:${now.millisecondsSinceEpoch - 60000}');
    expect(device.notices.last['title'], '1 payment to check');
    expect(device.notices.last['channel'], 'CHECK');
    expect(device.notices.last['silent'], false);
  });
}
