import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/app/budget_alerts.dart';
import 'package:koban/app/home_shell.dart';
import 'package:koban/app/open_target.dart';
import 'package:koban/app/routes.dart';
import 'package:koban/data/activity_selection.dart';
import 'package:koban/data/budget_repository.dart';
import 'package:koban/data/settings_store.dart';
import 'package:koban/rules/periods.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/screens/settings/settings_screen.dart';

import '../screens/subscriptions_test.dart' show at, pay, services, settle;
import '../support/harness.dart';
import 'auto_open_test.dart' show all, friend, start;

Decimal d(String s) => Decimal.parse(s);

void main() {
  /// Starts the alerts as the app does. [now] is the clock of the budgets.
  void run(AppServices s, {DateTime Function()? now}) {
    final alerts = BudgetAlerts(
      months: (now == null ? s.budgets : BudgetRepository(s.db, now: now))
          .watchMonth(),
      settings: s.settings,
      device: s.device,
    )..start();
    addTearDown(alerts.dispose);
  }

  List<(String, String)> shown(FakeChannel device) => [
    for (final c in device.calls)
      if (c.method == 'showBudgetAlert')
        (
          (c.arguments as Map)['title'] as String,
          (c.arguments as Map)['text'] as String,
        ),
  ];

  testWidgets('a category alerts once at 80% and once at 100% in a month', (
    tester,
  ) async {
    final device = FakeChannel(deviceChannelName, {
      'notificationsAllowed': true,
    });
    final s = await services(device: device);
    var clock = DateTime.fromMillisecondsSinceEpoch(at(2026, 11, 13));
    await s.budgets.setLimit('food', d('100'));
    run(s, now: () => clock);
    await settle(tester);

    await pay(s, 'Kedai', '79.99', at(2026, 11, 3));
    await settle(tester);
    expect(shown(device), isEmpty);

    await pay(s, 'Kedai', '0.01', at(2026, 11, 4));
    await settle(tester);
    expect(shown(device), [
      (
        'Food & Dining is near its limit',
        'RM 80.00 of RM 100.00 this month. RM 20.00 left.',
      ),
    ]);

    await pay(s, 'Kedai', '5.00', at(2026, 11, 5));
    await settle(tester);
    expect(shown(device), hasLength(1));

    await pay(s, 'Kedai', '27.50', at(2026, 11, 6));
    await settle(tester);
    expect(shown(device), hasLength(2));
    expect(shown(device).last, (
      'Food & Dining is over its limit',
      'RM 112.50 of RM 100.00 this month. RM 12.50 over.',
    ));

    await pay(s, 'Kedai', '10.00', at(2026, 11, 7));
    await settle(tester);
    expect(shown(device), hasLength(2));

    // A new month starts again. One payment straight to the limit gives one alert.
    clock = DateTime.fromMillisecondsSinceEpoch(at(2026, 12, 2));
    await pay(s, 'Kedai', '100.00', at(2026, 12, 2));
    await settle(tester);
    expect(shown(device), hasLength(3));
    expect(shown(device).last, (
      'Food & Dining reached its limit',
      'RM 100.00 of RM 100.00 this month.',
    ));
  });

  testWidgets('budgets reached before the first start stay quiet, and an alert '
      'waits while notifications are off', (tester) async {
    final device = FakeChannel(deviceChannelName, {
      'notificationsAllowed': false,
    });
    final s = await services(device: device);
    await s.budgets.setLimit('food', d('10'));
    await pay(s, 'Kedai', '50.00', at(2026, 11, 3));
    run(s);
    await settle(tester);

    // Reached now, but Android blocks it.
    await s.budgets.setLimit('food', d('1000'));
    await s.budgets.setLimit('transport', d('20'));
    final id = await s.expenses.addManualExpense(
      amount: d('18.00'),
      merchant: 'Grab',
      postTime: at(2026, 11, 4),
      categoryId: 'transport',
      notes: null,
      type: TransactionType.withdraw,
    );
    expect(id, isNotNull);
    await settle(tester);
    expect(shown(device), isEmpty);

    device.answers['notificationsAllowed'] = true;
    await pay(s, 'Kedai', '1.00', at(2026, 11, 5));
    await settle(tester);
    expect(shown(device), [
      (
        'Transport is near its limit',
        'RM 18.00 of RM 20.00 this month. RM 2.00 left.',
      ),
    ]);
  });

  testWidgets('with Budget limits off no alert shows, and turning it on brings '
      'no old alert', (tester) async {
    final device = FakeChannel(deviceChannelName, {
      'notificationsAllowed': true,
    });
    final s = await services(device: device);
    await s.budgets.setLimit('food', d('100'));
    await s.settings.setAlert(KobanAlert.budgets, false);
    run(s);
    await settle(tester);
    await pay(s, 'Kedai', '85.00', at(2026, 11, 3));
    await settle(tester);
    await s.settings.setAlert(KobanAlert.budgets, true);
    await pay(s, 'Kedai', '1.00', at(2026, 11, 4));
    await settle(tester);
    expect(shown(device), isEmpty);

    await pay(s, 'Kedai', '14.00', at(2026, 11, 5));
    await settle(tester);
    expect(shown(device).single.$1, 'Food & Dining reached its limit');
  });

  testWidgets(
    'a tap opens this month in Activity with the category, over any page',
    (tester) async {
      final s = await friend(access: true, chosen: true, cards: 0, done: true);
      final open = FakeChannel(OpenTargets.channelName, {});
      await start(tester, s);
      await tester.pumpAndSettle();
      s.activitySelection.show(const YearMonth(2026, 9));
      openSettings(tester.element(all(HomeShell))).ignore();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);

      open.answers['takeTarget'] = 'budget:food';
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        OpenTargets.channelName,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('target'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(all(SettingsScreen), findsNothing);
      expect(
        tester.state<HomeShellState>(find.byType(HomeShell)).tab,
        KobanTab.activity,
      );
      expect(
        s.activitySelection.value,
        const Selection(month: YearMonth(2026, 11), categoryFilter: 'food'),
      );
    },
  );
}
