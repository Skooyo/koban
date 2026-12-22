import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/subscription_reminder_sync.dart';
import 'package:koban/data/settings_store.dart';

import '../screens/subscriptions_test.dart'
    show at, chatGpt, services, settle, track;
import '../support/harness.dart';

void main() {
  testWidgets('the phone gets the plan when a subscription is tracked, '
      'cancelled, tracked again and when a reminder passes', (tester) async {
    final device = FakeChannel(deviceChannelName, {});
    final s = await services(device: device);
    var clock = DateTime.fromMillisecondsSinceEpoch(at(2026, 11, 13));
    final sync = SubscriptionReminderSync(
      tracked: s.subscriptions.watchTracked(),
      device: s.device,
      now: () => clock,
      alerts: s.settings.alerts,
    )..start();
    addTearDown(sync.dispose);

    List<Object?> sent() => [
      for (final c in device.calls)
        if (c.method == 'scheduleSubscriptionReminders') c.arguments as List,
    ];

    // Once at start, with an empty plan.
    await settle(tester);
    expect(sent(), [<Object?>[]]);

    // Payments alone change nothing, and the unchanged plan is not sent again.
    await chatGpt(s);
    await settle(tester);
    expect(sent(), hasLength(1));

    final id = await track(s, 'openai chatgpt');
    await settle(tester);
    expect(sent(), hasLength(2));
    expect(sent().last, [
      {
        'id': isA<int>(),
        'atMs': at(2026, 11, 22) - const Duration(hours: 3).inMilliseconds,
        'title': 'OpenAI ChatGPT renews in 3 days',
        'text':
            "About RM 89 on 25 Nov. Cancel before then if you don't use it.",
        'subscriptionId': id,
      },
    ]);

    await s.subscriptions.markCancelled(id, clock.millisecondsSinceEpoch);
    await settle(tester);
    expect(sent(), hasLength(3));
    expect(sent().last, isEmpty);

    await s.subscriptions.markActive(id);
    await settle(tester);
    expect(sent(), hasLength(4));
    expect(sent().last, hasLength(1));

    // The reminder time of 22 Nov passes while the app is away. It sends nothing until the app
    // comes to the front, and then it sends the new plan.
    clock = DateTime.fromMillisecondsSinceEpoch(at(2026, 11, 23));
    await settle(tester);
    expect(sent(), hasLength(4));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(sent(), hasLength(5));
    expect(sent().last, isEmpty);

    // Turned off in Settings, the phone gets an empty plan. On again brings the plan back.
    clock = DateTime.fromMillisecondsSinceEpoch(at(2026, 11, 13));
    await sync.replan();
    expect(sent().last, hasLength(1));
    await s.settings.setAlert(KobanAlert.subscriptions, false);
    await settle(tester);
    expect(sent().last, isEmpty);
    await s.settings.setAlert(KobanAlert.subscriptions, true);
    await settle(tester);
    expect(sent().last, hasLength(1));
  });
}
