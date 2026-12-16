import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/app/routes.dart';
import 'package:koban/data/database.dart';
import 'package:koban/data/subscription_repository.dart';
import 'package:koban/rules/periods.dart';
import 'package:koban/rules/subscription_rules.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/screens/check/subscription_suggestion_card.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import 'check_payments_view_model_test.dart' show addThreeCards, maeDevice;

/// Noon in Malaysia on the given day, in ms.
int at(int y, int m, int d) =>
    GroupPeriodMath.malaysiaDayStartMs(DateTime.utc(y, m, d)) +
    const Duration(hours: 12).inMilliseconds;

Decimal dec(String s) => Decimal.parse(s);

/// The clock of these tests: Friday 13 Nov 2026, noon in Malaysia.
Future<AppServices> services({FakeChannel? device}) => testServices(
  now: DateTime.fromMillisecondsSinceEpoch(at(2026, 11, 13)),
  device: device,
);

Future<void> pay(AppServices s, String shop, String amount, int ms) =>
    s.expenses.addManualExpense(
      amount: dec(amount),
      merchant: shop,
      postTime: ms,
      categoryId: 'food',
      notes: null,
      type: TransactionType.withdraw,
    );

var _usd = 0;

/// A payment in US dollars, written straight to the database.
Future<void> payUsd(AppServices s, String shop, String amount, int ms) => s.db
    .into(s.db.expenses)
    .insert(
      ExpensesCompanion.insert(
        id: 'usd${_usd++}',
        amount: dec(amount),
        currency: 'USD',
        rawNotificationText: '',
        sourcePackage: 'test',
        notificationPostTime: ms,
        createdAt: 0,
        dedupKey: 'usd$_usd',
        status: ExpenseStatus.edited,
        confidence: ParseConfidence.high,
        transactionType: TransactionType.withdraw,
        privateToGroups: false,
        merchant: Value(shop),
      ),
    );

/// Three monthly payments. The next one is expected on 25 Nov, 12 days away.
Future<void> chatGpt(AppServices s) async {
  await pay(s, 'OpenAI ChatGPT', '88.90', at(2026, 8, 25));
  await pay(s, 'OpenAI ChatGPT', '89.60', at(2026, 9, 25));
  await pay(s, 'OpenAI ChatGPT', '89.40', at(2026, 10, 25));
}

Future<void> monthly(AppServices s, String shop, String amount, int day) async {
  for (final month in [8, 9, 10]) {
    await pay(s, shop, amount, at(2026, month, day));
  }
}

/// Tracks the suggestion of the shop [key].
Future<String> track(AppServices s, String key) async {
  final c = (await s.subscriptions.getSuggestions()).singleWhere(
    (c) => c.merchantKey == key,
  );
  await s.subscriptions.track(c);
  return (await s.subscriptions.getTracked())
      .singleWhere((r) => r is TrackedCharges && r.merchantKey == key)
      .id;
}

/// Pumps a page with one button that runs [open], then taps it.
Future<void> openPage(
  WidgetTester tester,
  AppServices s,
  Future<void> Function(BuildContext) open, {
  double textScale = 1,
  Size size = const Size(411, 1600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await pumpKoban(
    tester,
    s,
    textScale: textScale,
    home: Scaffold(
      body: Center(
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

/// Taps [text] and waits for the writes and the database streams that follow.
/// A stream answer needs a few timer ticks, and no frame asks for them.
Future<void> tapText(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Future<List<TrackedSubscription>> tracked(AppServices s) =>
    s.subscriptions.getTracked();

const small = Size(360, 800);

void main() {
  group('Check payments', () {
    testWidgets('Track it turns the card into a result, Undo brings it back', (
      tester,
    ) async {
      final s = await services();
      await chatGpt(s);
      await openPage(tester, s, openCheckPayments);

      expect(find.text('Looks like a subscription'), findsOneWidget);
      expect(find.text('OpenAI ChatGPT, about every month'), findsOneWidget);
      for (final line in [
        '25 Aug',
        'RM 88.90',
        '25 Sep',
        'RM 89.60',
        '25 Oct',
        'RM 89.40',
      ]) {
        expect(find.text(line), findsOneWidget);
      }
      expect(
        find.text(
          'Next charge around 25 Nov. Track it and Koban reminds you 3 days before.',
        ),
        findsOneWidget,
      );
      expect(find.text('1 thing to check'), findsOneWidget);
      // A suggestion is something to check: the empty state does not show.
      expect(find.text('All checked'), findsNothing);

      await tapText(tester, 'Track it');
      expect(find.text('Looks like a subscription'), findsNothing);
      expect(
        find.text('Tracking OpenAI ChatGPT. Reminder on 22 Nov.'),
        findsOneWidget,
      );
      // The result line keeps the screen open and nothing else is waiting.
      expect(find.text('All checked'), findsOneWidget);
      final row = (await tracked(s)).single as TrackedCharges;
      expect(row.state, SubscriptionState.tracking);
      expect(row.name, 'OpenAI ChatGPT');

      await tapText(tester, 'Undo');
      expect(find.text('Looks like a subscription'), findsOneWidget);
      expect(find.textContaining('Tracking OpenAI'), findsNothing);
      expect(find.text('All checked'), findsNothing);
      expect(await tracked(s), isEmpty);
    });

    testWidgets('Not a subscription hides the card for good', (tester) async {
      final s = await services();
      await chatGpt(s);
      await openPage(tester, s, openCheckPayments);

      await tapText(tester, 'Not a subscription');
      expect(
        find.text("Koban won't ask about OpenAI ChatGPT again."),
        findsOneWidget,
      );
      expect(find.text('Looks like a subscription'), findsNothing);
      expect((await tracked(s)).single.state, SubscriptionState.ignored);
      expect(await s.subscriptions.getSuggestions(), isEmpty);

      await tapText(tester, 'Undo');
      expect(find.text('Looks like a subscription'), findsOneWidget);
      expect(await tracked(s), isEmpty);
    });

    testWidgets('the card sits above a waiting payment and counts both', (
      tester,
    ) async {
      final s = await services(device: maeDevice());
      await chatGpt(s);
      await addThreeCards(s);
      await openPage(tester, s, openCheckPayments);

      expect(find.text('4 things to check'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Looks like a subscription')).dy,
        lessThan(tester.getTopLeft(find.text('From MAE')).dy),
      );
      expect(find.text('Save payment'), findsOneWidget);
    });

    testWidgets('a late next charge says when the last charge was', (
      tester,
    ) async {
      final s = await services();
      // The next charge was expected on 25 Sep. Nothing came.
      await pay(s, 'Netflix', '55.00', at(2026, 7, 25));
      await pay(s, 'Netflix', '55.00', at(2026, 8, 25));
      await openPage(tester, s, openCheckPayments);
      expect(
        find.text(
          'Last charge was on 25 Aug. Track it and Koban reminds you 3 days before the next one.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('text scale 1.3 at 360 px does not overflow', (tester) async {
      final s = await services(device: maeDevice());
      await chatGpt(s);
      await addThreeCards(s);
      await openPage(tester, s, openCheckPayments, textScale: 1.3, size: small);
      expect(find.byType(SubscriptionSuggestionCard), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Track it'));
      await tapText(tester, 'Track it');
      expect(find.byType(SubscriptionSuggestionResult), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Subscriptions list', () {
    testWidgets('shows the exact monthly total and the sections', (
      tester,
    ) async {
      final s = await services();
      await chatGpt(s); // 89.40, next 25 Nov
      await monthly(s, 'Netflix', '55.00', 20); // next 20 Nov
      await monthly(s, 'Spotify', '17.90', 15); // next 15 Nov, 2 days away
      await monthly(s, 'Disney+ Hotstar', '30.00', 3);
      // A yearly charge of 120.00 is 10.00 a month.
      await pay(s, 'Domain', '120.00', at(2025, 3, 10));
      await pay(s, 'Domain', '120.00', at(2026, 3, 10));
      for (final key in ['openai chatgpt', 'netflix', 'spotify', 'domain']) {
        await track(s, key);
      }
      final disney = await track(s, 'disney+ hotstar');
      await s.subscriptions.markCancelled(disney, at(2026, 11, 3));
      await s.subscriptions.addTrial(
        name: 'Canva Pro',
        trialEndsAt: at(2026, 11, 22),
        priceAfterTrial: dec('54.99'),
        period: SubscriptionPeriod.monthly,
      );
      await s.subscriptions.addTrial(
        name: 'Duolingo',
        trialEndsAt: at(2026, 12, 2),
        period: SubscriptionPeriod.yearly,
      );

      await openPage(tester, s, openSubscriptions);

      expect(find.text('You pay each month'), findsOneWidget);
      // 89.40 + 55.00 + 17.90 + 10.00. Trials and cancelled ones are not in it.
      expect(find.text('RM 172.30'), findsOneWidget);
      expect(find.text('4 subscriptions, RM 2,067.60 a year'), findsOneWidget);
      for (final heading in ['Coming up', 'Free trials', 'Cancelled']) {
        expect(find.text(heading), findsOneWidget);
      }
      // The next charge first.
      double y(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(y('Spotify'), lessThan(y('Netflix')));
      expect(y('Netflix'), lessThan(y('OpenAI ChatGPT')));
      expect(y('OpenAI ChatGPT'), lessThan(y('Domain')));
      expect(find.text('In 2 days'), findsOneWidget);
      expect(find.text('RM 120.00'), findsOneWidget);
      expect(find.text('a year'), findsOneWidget);
      // Trials, the one that ends first on top.
      expect(find.text('Trial ends, then RM 54.99 a month'), findsOneWidget);
      expect(find.text('Trial ends'), findsOneWidget);
      expect(y('Canva Pro'), lessThan(y('Duolingo')));
      expect(
        find.text('No charge since you cancelled on 3 Nov'),
        findsOneWidget,
      );
    });

    testWidgets('a subscription in another currency stays out of the total', (
      tester,
    ) async {
      final s = await services();
      await chatGpt(s);
      await track(s, 'openai chatgpt');
      await payUsd(s, 'Figma', '20.00', at(2026, 9, 12));
      await payUsd(s, 'Figma', '20.00', at(2026, 10, 12));
      await track(s, 'figma');
      await openPage(tester, s, openSubscriptions);
      // The total and the row of ChatGPT.
      expect(find.text('RM 89.40'), findsNWidgets(2));
      expect(find.text('USD 20.00'), findsOneWidget);
      expect(find.text('1 subscription, RM 1,072.80 a year'), findsOneWidget);
      expect(
        find.text(
          'Subscriptions in another currency are listed but not in the total.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('empty list says what goes here and how to add one', (
      tester,
    ) async {
      final s = await services();
      await openPage(tester, s, openSubscriptions);
      expect(find.text('No subscriptions yet'), findsOneWidget);
      expect(
        find.text(
          'Koban finds subscriptions in your payments. You can also add a free trial.',
        ),
        findsOneWidget,
      );
      expect(find.text('Add free trial'), findsOneWidget);
      expect(find.text('You pay each month'), findsNothing);
    });

    testWidgets('text scale 1.3 at 360 px does not overflow', (tester) async {
      final s = await services();
      await chatGpt(s);
      await monthly(s, 'Disney+ Hotstar With A Very Long Name', '30.00', 3);
      await track(s, 'openai chatgpt');
      final disney = await track(s, 'disney+ hotstar with a very long name');
      await s.subscriptions.markCancelled(disney, at(2026, 11, 3));
      await s.subscriptions.addTrial(
        name: 'Canva Pro',
        trialEndsAt: at(2026, 11, 22),
        priceAfterTrial: dec('54.99'),
        period: SubscriptionPeriod.monthly,
      );
      await openPage(tester, s, openSubscriptions, textScale: 1.3, size: small);
      expect(find.text('RM 89.40'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('One subscription', () {
    testWidgets('I cancelled it, a late charge, and It is still active', (
      tester,
    ) async {
      final s = await services();
      await chatGpt(s);
      await track(s, 'openai chatgpt');
      await openPage(tester, s, openSubscriptions);
      await tapText(tester, 'OpenAI ChatGPT');

      // The big amount and the newest charge.
      expect(find.text('RM 89.40'), findsNWidgets(2));
      expect(find.text('a month'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('About 25 Nov'), findsOneWidget);
      expect(find.text('3 days before'), findsOneWidget);
      expect(find.text('RM 267.90 in 3 months'), findsOneWidget);
      expect(find.text('Charges'), findsOneWidget);

      await tapText(tester, 'I cancelled it');
      expect(find.text('Cancelled on 13 Nov'), findsOneWidget);
      expect(
        find.text(
          'If OpenAI ChatGPT charges you again, Koban alerts you at once.',
        ),
        findsOneWidget,
      );
      expect(find.text('Next charge'), findsNothing);
      final cancelled = (await tracked(s)).single;
      expect(cancelled.state, SubscriptionState.cancelled);
      expect(cancelled.cancelledAt, at(2026, 11, 13));

      await tapText(tester, "It's still active");
      expect(find.text('Active'), findsOneWidget);
      expect((await tracked(s)).single.state, SubscriptionState.tracking);

      // Cancel again, then the shop charges once more.
      await tapText(tester, 'I cancelled it');
      await pay(s, 'OpenAI ChatGPT', '89.40', at(2026, 11, 25));
      await settle(tester);
      expect(
        find.text('OpenAI ChatGPT charged you RM 89.40 after you cancelled.'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Charged RM 89.40 after you cancelled'), findsOneWidget);
      expect(
        find.text('No charge since you cancelled on 13 Nov'),
        findsNothing,
      );
    });

    testWidgets('a late charge says Expected, not a future date', (
      tester,
    ) async {
      final s = await services();
      await pay(s, 'Netflix', '55.00', at(2026, 6, 25));
      await pay(s, 'Netflix', '55.00', at(2026, 7, 25));
      await pay(s, 'Netflix', '55.00', at(2026, 8, 25));
      final id = await track(s, 'netflix');
      await openPage(tester, s, (c) => openSubscription(c, id));
      expect(find.text('Expected 25 Sep, no charge seen yet'), findsOneWidget);
      expect(find.textContaining('About'), findsNothing);
    });

    testWidgets('Not a subscription closes the page, Undo restores it', (
      tester,
    ) async {
      final s = await services();
      await chatGpt(s);
      await track(s, 'openai chatgpt');
      await openPage(tester, s, openSubscriptions);
      await tapText(tester, 'OpenAI ChatGPT');
      await tapText(tester, 'Not a subscription');

      expect(find.text('Subscription'), findsNothing);
      expect(find.text('No subscriptions yet'), findsOneWidget);
      expect(
        find.text("Koban won't ask about OpenAI ChatGPT again."),
        findsOneWidget,
      );
      expect((await tracked(s)).single.state, SubscriptionState.ignored);
      expect(await s.subscriptions.getSuggestions(), isEmpty);

      await tapText(tester, 'Undo');
      expect(find.text('OpenAI ChatGPT'), findsOneWidget);
      expect((await tracked(s)).single.state, SubscriptionState.tracking);
    });

    testWidgets('a trial shows its end and Delete trial can be undone', (
      tester,
    ) async {
      final s = await services();
      await s.subscriptions.addTrial(
        name: 'Canva Pro',
        trialEndsAt: at(2026, 11, 22),
        priceAfterTrial: dec('54.99'),
        period: SubscriptionPeriod.yearly,
      );
      await openPage(tester, s, openSubscriptions);
      await tapText(tester, 'Canva Pro');

      expect(find.text('RM 54.99'), findsOneWidget);
      expect(find.text('a year after the trial'), findsOneWidget);
      expect(find.text('Trial ends'), findsOneWidget);
      expect(find.text('On 22 Nov'), findsOneWidget);
      expect(find.text('1 day before'), findsOneWidget);

      await tapText(tester, 'Delete trial');
      expect(find.text('Subscription'), findsNothing);
      expect(find.text('No subscriptions yet'), findsOneWidget);
      expect(find.text('Canva Pro deleted'), findsOneWidget);
      expect(await tracked(s), isEmpty);

      await tapText(tester, 'Undo');
      expect(find.text('Canva Pro'), findsOneWidget);
      final back = (await tracked(s)).single as TrackedTrial;
      expect(back.trialEndsAt, at(2026, 11, 22));
      expect(back.priceAfterTrial, dec('54.99'));
    });

    testWidgets('text scale 1.3 at 360 px does not overflow', (tester) async {
      final s = await services();
      await chatGpt(s);
      final id = await track(s, 'openai chatgpt');
      await s.subscriptions.markCancelled(id, at(2026, 10, 26));
      await pay(s, 'OpenAI ChatGPT', '89.40', at(2026, 11, 25));
      await openPage(
        tester,
        s,
        (c) => openSubscription(c, id),
        textScale: 1.3,
        size: small,
      );
      expect(find.text('Charges'), findsOneWidget);
      expect(find.text('Cancelled on 26 Oct'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('text scale 1.3 at 360 px does not overflow on a trial', (
      tester,
    ) async {
      final s = await services();
      final id = await s.subscriptions.addTrial(
        name: 'Canva Pro',
        trialEndsAt: at(2026, 11, 22),
        priceAfterTrial: dec('54.99'),
        period: SubscriptionPeriod.monthly,
      );
      await openPage(
        tester,
        s,
        (c) => openSubscription(c, id),
        textScale: 1.3,
        size: small,
      );
      expect(find.text('Delete trial'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Add free trial', () {
    testWidgets('the form saves a trial that shows in Free trials', (
      tester,
    ) async {
      final s = await services();
      await openPage(tester, s, openSubscriptions);
      await tapText(tester, 'Add free trial');

      final save = find.widgetWithText(FilledButton, 'Save trial');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(find.text('Type a name to save the trial.'), findsOneWidget);
      expect(find.text('Ends Fri, 20 Nov'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'What is it?'),
        'Canva Pro',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      expect(find.text('Type a name to save the trial.'), findsNothing);

      await tapText(tester, 'In 14 days');
      expect(find.text('Ends Fri, 27 Nov'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '5499');
      await tapText(tester, '3 days before');
      expect(
        find.text('Koban reminds you about Canva Pro on 24 Nov.'),
        findsOneWidget,
      );
      await tapText(tester, 'Save trial');

      expect(find.text('Add free trial'), findsOneWidget); // the list button
      expect(find.text('Free trials'), findsOneWidget);
      expect(find.text('Canva Pro'), findsOneWidget);
      expect(find.text('Trial ends, then RM 54.99 a month'), findsOneWidget);
      expect(find.text('Canva Pro added to free trials.'), findsOneWidget);
      final row = (await tracked(s)).single as TrackedTrial;
      expect(row.name, 'Canva Pro');
      expect(row.trialEndsAt, at(2026, 11, 27));
      expect(row.priceAfterTrial, dec('54.99'));
      expect(row.period, SubscriptionPeriod.monthly);
      expect(row.remindDaysBefore, 3);
    });

    testWidgets('Pick date opens the calendar and Back asks before it drops '
        'what was typed', (tester) async {
      final s = await services();
      await openPage(tester, s, openTrialNew);
      await tester.enterText(
        find.widgetWithText(TextField, 'What is it?'),
        'Notion',
      );
      await tapText(tester, 'Pick date');
      await tapText(tester, '24');
      await tapText(tester, 'OK');
      expect(find.text('Ends Tue, 24 Nov'), findsOneWidget);
      expect(find.text('24 Nov'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tapText(tester, 'Keep editing');
      expect(find.text('Add free trial'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Discard');
      expect(find.text('Add free trial'), findsNothing);
      expect(await tracked(s), isEmpty);
    });

    testWidgets('an untouched form closes without asking', (tester) async {
      final s = await services();
      await openPage(tester, s, openTrialNew);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.text('Add free trial'), findsNothing);
    });

    testWidgets('text scale 1.3 at 360 px does not overflow', (tester) async {
      final s = await services();
      await openPage(tester, s, openTrialNew, textScale: 1.3, size: small);
      await tester.enterText(
        find.widgetWithText(TextField, 'What is it?'),
        'A trial with a rather long name',
      );
      await tester.pump();
      expect(find.text('Save trial'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Home', () {
    testWidgets('the Check payments row counts subscriptions too', (
      tester,
    ) async {
      final s = await services();
      await chatGpt(s);
      await addThreeCards(s);
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpKoban(tester, s);
      await tester.pumpAndSettle();
      expect(
        find.text('3 payments and 1 subscription to check'),
        findsOneWidget,
      );
      expect(find.text('3 payments to check'), findsNothing);
    });

    testWidgets('with only subscriptions the row still shows', (tester) async {
      final s = await services();
      await chatGpt(s);
      await monthly(s, 'Netflix', '55.00', 20);
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpKoban(tester, s);
      await tester.pumpAndSettle();
      expect(find.text('2 subscriptions to check'), findsOneWidget);
      expect(find.text('Look like subscriptions'), findsOneWidget);
    });

    testWidgets('with no suggestion the wording stays as it was', (
      tester,
    ) async {
      final s = await services();
      await addThreeCards(s);
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpKoban(tester, s);
      await tester.pumpAndSettle();
      expect(find.text('3 payments to check'), findsOneWidget);
    });
  });
}
