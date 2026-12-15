import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/capture/capture_worker.dart';
import 'package:koban/capture/charge_alerts.dart';
import 'package:koban/capture/payment_apps.dart';
import 'package:koban/data/database.dart';
import 'package:koban/data/open_database.dart';
import 'package:koban/data/pending_payment_repository.dart';
import 'package:koban/device/device_control.dart';
import 'package:koban/rules/subscription_reminders.dart';
import 'package:koban/rules/subscription_rules.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../support/harness.dart' show FakeChannel, deviceChannelName;
import 'capture_worker_test.dart' show P, T, maybank, row;
import 'fake_capture_host.dart';

const chatGptText = 'Successful payment of RM 89.40 to ChatGPT. REF: QR123456.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late KobanDatabase db;
  late FakeCaptureHost host;
  late FakeChannel device;
  late CaptureWorker worker;

  Future<void> subscription(SubscriptionState state, {int? cancelledAt}) => db
      .into(db.subscriptions)
      .insert(
        SubscriptionsCompanion.insert(
          id: 'sub1',
          kind: SubscriptionKind.charges,
          merchantKey: const Value('chatgpt'),
          name: 'ChatGPT',
          state: state,
          cancelledAt: Value(cancelledAt),
          period: SubscriptionPeriod.monthly,
          createdAt: 0,
        ),
      );

  List<Map<Object?, Object?>> alerts() => [
    for (final c in device.calls)
      if (c.method == 'showSubscriptionAlert')
        c.arguments as Map<Object?, Object?>,
  ];

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = SharedPreferencesAsync();
    await prefs.setStringList('payment_app_allowlist', [maybank]);
    db = KobanDatabase(NativeDatabase.memory(setup: configureConnection));
    host = FakeCaptureHost();
    device = FakeChannel(deviceChannelName, {});
    worker = CaptureWorker(
      host: host,
      payments: PendingPaymentRepository(db, now: () => T),
      paymentApps: PaymentApps(prefs, host),
      alerts: ChargeAlerts(
        db: db,
        device: DeviceControl(),
        now: () => DateTime.fromMillisecondsSinceEpoch(T),
      ),
    );
  });
  tearDown(() => db.close());

  test('a charge after the cancel alerts once, and a second drain does not '
      'alert again', () async {
    await subscription(SubscriptionState.cancelled, cancelledAt: P - 1000);
    host.queue.add(row(1, maybank, chatGptText, key: 'k1'));
    await worker.drain();

    final paymentId = (await db.select(db.pendingPayments).getSingle()).id;
    expect(alerts(), [
      {
        'id': SubscriptionReminders.stableId('charge:$paymentId'),
        'title': 'ChatGPT charged you RM 89.40',
        'text':
            'You marked it as cancelled on 1 Nov. '
            'Check your ChatGPT account, then ask for a refund.',
        'subscriptionId': 'sub1',
      },
    ]);

    // The same notification comes again, as after a crash before the queue row was removed.
    host.queue.add(row(2, maybank, chatGptText, key: 'k1'));
    await worker.drain();
    expect(host.finished.last.$2, 'SKIPPED_DUPLICATE');
    expect(alerts(), hasLength(1));
  });

  test('a charge before the cancel gives no alert', () async {
    await subscription(SubscriptionState.cancelled, cancelledAt: P + 1000);
    host.queue.add(row(1, maybank, chatGptText, key: 'k1'));
    await worker.drain();
    expect(host.finished.single.$2, 'WAITING');
    expect(alerts(), isEmpty);
  });

  test('a subscription that is still tracked gives no alert', () async {
    await subscription(SubscriptionState.tracking);
    host.queue.add(row(1, maybank, chatGptText, key: 'k1'));
    await worker.drain();
    expect(host.finished.single.$2, 'WAITING');
    expect(alerts(), isEmpty);
  });

  test('a failed alert never stops the card', () async {
    await subscription(SubscriptionState.cancelled, cancelledAt: P - 1000);
    // No channel handler: the call throws MissingPluginException.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(deviceChannelName), null);
    host.queue.add(row(1, maybank, chatGptText, key: 'k1'));
    await worker.drain();
    expect(host.finished.single.$2, 'WAITING');
    expect(await db.select(db.pendingPayments).get(), hasLength(1));
  });
}
