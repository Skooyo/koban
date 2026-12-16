import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/app/open_target.dart';
import 'package:koban/app/routes.dart';
import 'package:koban/rules/subscription_rules.dart';
import 'package:koban/screens/check/check_payments_screen.dart';
import 'package:koban/screens/subscriptions/subscription_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../app/auto_open_test.dart' show all, friend, start;
import '../support/harness.dart';
import 'subscriptions_test.dart'
    show at, chatGpt, openPage, services, settle, tapText, track;

FakeChannel device({required bool allowed}) => FakeChannel(deviceChannelName, {
  'notificationsAllowed': allowed,
  'requestNotificationPermission': false,
});

int count(FakeChannel d, String method) =>
    d.calls.where((c) => c.method == method).length;

void main() {
  group('the notification permission', () {
    testWidgets('Track it asks when notifications are off, and tracks anyway', (
      tester,
    ) async {
      final d = device(allowed: false);
      final s = await services(device: d);
      await chatGpt(s);
      await openPage(tester, s, openCheckPayments);
      await tapText(tester, 'Track it');
      expect(count(d, 'requestNotificationPermission'), 1);
      expect(
        (await s.subscriptions.getTracked()).single.state,
        SubscriptionState.tracking,
      );
    });

    testWidgets('Track it does not ask when notifications are on', (
      tester,
    ) async {
      final d = device(allowed: true);
      final s = await services(device: d);
      await chatGpt(s);
      await openPage(tester, s, openCheckPayments);
      await tapText(tester, 'Track it');
      expect(count(d, 'requestNotificationPermission'), 0);
    });

    testWidgets('saving a free trial asks when notifications are off', (
      tester,
    ) async {
      final d = device(allowed: false);
      final s = await services(device: d);
      await openPage(tester, s, openSubscriptions);
      await tapText(tester, 'Add free trial');
      await tester.enterText(
        find.widgetWithText(TextField, 'What is it?'),
        'Canva Pro',
      );
      await tester.pump();
      await tapText(tester, 'Save trial');
      expect(count(d, 'requestNotificationPermission'), 1);
      expect(await s.subscriptions.getTracked(), hasLength(1));
    });
  });

  group('the Remind me row', () {
    testWidgets('says the notifications are off and opens their settings', (
      tester,
    ) async {
      final d = device(allowed: false);
      final s = await services(device: d);
      await chatGpt(s);
      final id = await track(s, 'openai chatgpt');
      await openPage(tester, s, (c) => openSubscription(c, id));
      await settle(tester);
      expect(find.text('3 days before'), findsNothing);
      await tapText(tester, 'Off: notifications are off for Koban');
      expect(count(d, 'openAppNotificationSettings'), 1);
    });

    testWidgets('shows the days when the notifications are on', (tester) async {
      final s = await services(device: device(allowed: true));
      await chatGpt(s);
      final id = await track(s, 'openai chatgpt');
      await openPage(tester, s, (c) => openSubscription(c, id));
      await settle(tester);
      expect(find.text('3 days before'), findsOneWidget);
      expect(find.textContaining('Off:'), findsNothing);
    });
  });

  group('a tap on a notification', () {
    Future<String> aTrial(AppServices s) async => s.subscriptions.addTrial(
      name: 'Canva Pro',
      trialEndsAt: at(2026, 11, 20),
      period: SubscriptionPeriod.monthly,
    );

    testWidgets('opens the subscription when the app starts, before the '
        'page that is due', (tester) async {
      // A waiting payment would open Check payments, if the tap did not come first.
      final s = await friend(access: true, chosen: true, cards: 1);
      final id = await aTrial(s);
      FakeChannel(OpenTargets.channelName, {'takeTarget': 'subscription:$id'});
      await start(tester, s);
      await tester.pumpAndSettle();
      expect(all(SubscriptionScreen), findsOneWidget);
      expect(find.text('Canva Pro'), findsOneWidget);
      expect(all(CheckPaymentsScreen), findsNothing);
    });

    testWidgets('opens the subscription when the app already runs', (
      tester,
    ) async {
      final s = await friend(access: true, chosen: true, cards: 0);
      final id = await aTrial(s);
      final open = FakeChannel(OpenTargets.channelName, {});
      await start(tester, s);
      await tester.pumpAndSettle();
      expect(all(SubscriptionScreen), findsNothing);

      // Android keeps the target and tells Dart, which takes it.
      open.answers['takeTarget'] = 'subscription:$id';
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        OpenTargets.channelName,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('target'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(all(SubscriptionScreen), findsOneWidget);
      expect(find.text('Canva Pro'), findsOneWidget);
    });
  });
}
