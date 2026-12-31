import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/app/routes.dart';
import 'package:koban/data/subscription_repository.dart';
import 'package:koban/rules/subscription_rules.dart';
import 'package:koban/ui/kit.dart';
import 'package:koban/ui/header.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import 'activity_screen_test.dart' show pumpActivity;
import 'subscriptions_test.dart'
    show at, monthly, openPage, pay, settle, tapText, track, tracked, chatGpt;

/// Services with the clock at noon in Malaysia on [day] November 2026.
Future<AppServices> servicesOn(int day) =>
    testServices(now: DateTime.fromMillisecondsSinceEpoch(at(2026, 11, day)));

Future<void> pumpHomeAt(
  WidgetTester tester,
  AppServices s, {
  double textScale = 1,
  Size size = const Size(800, 2400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await pumpKoban(tester, s, textScale: textScale);
  await settle(tester);
}

/// The id of the subscription row of the shop [key].
Future<String> idOf(AppServices s, String key) async =>
    (await tracked(s))
        .singleWhere((r) => r is TrackedCharges && r.merchantKey == key)
        .id;

/// The row (KobanRow) that holds [title].
Finder rowOf(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(KobanRow));

Finder inRow(String title, Finder what) =>
    find.descendant(of: rowOf(title), matching: what);

/// Spotify and ChatGPT are tracked. ChatGPT is cancelled on 1 Nov and charged again on 20 Nov.
/// Spotify charges on 25 Nov.
Future<void> cancelledAndDue(AppServices s) async {
  await chatGpt(s);
  await monthly(s, 'Spotify', '16.90', 25);
  await track(s, 'openai chatgpt');
  await track(s, 'spotify');
  await s.subscriptions.markCancelled(
    await idOf(s, 'openai chatgpt'),
    at(2026, 11, 1),
  );
  await pay(s, 'OpenAI ChatGPT', '89.40', at(2026, 11, 20));
}

void main() {
  group('Home row', () {
    testWidgets('no row when nothing needs the owner', (tester) async {
      // The next charge is 12 days away.
      final s = await servicesOn(13);
      await chatGpt(s);
      await track(s, 'openai chatgpt');
      await pumpHomeAt(tester, s);
      expect(find.textContaining('charges '), findsNothing);
      expect(find.textContaining('trial ends'), findsNothing);
      expect(find.textContaining('after you cancelled'), findsNothing);
      expect(find.byIcon(Icons.repeat), findsNothing);
    });

    testWidgets(
      'a due charge shows the exact text and opens the subscription',
      (tester) async {
        final s = await servicesOn(22);
        await chatGpt(s);
        await track(s, 'openai chatgpt');
        await pumpHomeAt(tester, s);
        expect(find.text('OpenAI ChatGPT charges in 3 days'), findsOneWidget);
        expect(find.text('About RM 89 on Wed, 25 Nov'), findsOneWidget);
        expect(find.byIcon(Icons.repeat), findsOneWidget);

        await tapText(tester, 'OpenAI ChatGPT charges in 3 days');
        // The page of this subscription, not the list.
        expect(find.text('Next charge'), findsOneWidget);
        expect(find.text('You pay each month'), findsNothing);
      },
    );

    for (final (day, words) in [(24, 'tomorrow'), (25, 'today')]) {
      testWidgets('a charge that comes $words says $words', (tester) async {
        final s = await servicesOn(day);
        await chatGpt(s);
        await track(s, 'openai chatgpt');
        await pumpHomeAt(tester, s);
        expect(find.text('OpenAI ChatGPT charges $words'), findsOneWidget);
      });
    }

    testWidgets(
      'a charge after a cancel wins, and "and 1 more" opens the list',
      (tester) async {
        final s = await servicesOn(22);
        await cancelledAndDue(s);
        await pumpHomeAt(tester, s);
        expect(
          find.text('OpenAI ChatGPT charged you RM 89.40 after you cancelled'),
          findsOneWidget,
        );
        expect(find.text('You cancelled on 1 Nov, and 1 more'), findsOneWidget);
        // One row only: the due charge of Spotify is the "1 more".
        expect(find.text('Spotify charges in 3 days'), findsNothing);
        expect(find.byIcon(Icons.error), findsOneWidget);

        await tapText(
          tester,
          'OpenAI ChatGPT charged you RM 89.40 after you cancelled',
        );
        expect(find.text('You pay each month'), findsOneWidget);
        expect(find.text('Spotify'), findsOneWidget);
      },
    );

    for (final (price, subtitle) in [
      ('54.99', 'Then RM 54.99 a month'),
      (null, 'Cancel it before then'),
    ]) {
      testWidgets('a trial that ends tomorrow says "$subtitle"', (
        tester,
      ) async {
        final s = await servicesOn(22);
        await s.subscriptions.addTrial(
          name: 'Canva Pro',
          trialEndsAt: at(2026, 11, 23),
          priceAfterTrial: price == null ? null : Decimal.parse(price),
          period: SubscriptionPeriod.monthly,
        );
        await pumpHomeAt(tester, s);
        expect(find.text('Canva Pro trial ends tomorrow'), findsOneWidget);
        expect(find.text(subtitle), findsOneWidget);
      });
    }

    testWidgets('text scale 1.3 at 360 px does not overflow', (tester) async {
      final s = await servicesOn(22);
      await cancelledAndDue(s);
      await pumpHomeAt(tester, s, textScale: 1.3, size: const Size(360, 2400));
      expect(
        find.text('OpenAI ChatGPT charged you RM 89.40 after you cancelled'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Activity', () {
    testWidgets(
      'the Subscriptions row shows the next charge and the monthly total',
      (tester) async {
        final s = await servicesOn(13);
        await monthly(s, 'OpenAI ChatGPT', '89.40', 12);
        await monthly(s, 'Spotify', '16.90', 18);
        await track(s, 'openai chatgpt');
        await track(s, 'spotify');
        await pumpActivity(tester, s);
        await settle(tester);
        expect(find.text('Next: Spotify, 18 Nov'), findsOneWidget);
        expect(inRow('Subscriptions', find.text('RM 106.30')), findsOneWidget);
        expect(inRow('Subscriptions', find.text('a month')), findsOneWidget);

        await tapText(tester, 'Subscriptions');
        expect(find.text('You pay each month'), findsOneWidget);
      },
    );

    testWidgets('only the Month view has the row', (tester) async {
      final s = await servicesOn(13);
      await monthly(s, 'Spotify', '16.90', 18);
      await track(s, 'spotify');
      await pumpActivity(tester, s);
      await settle(tester);
      expect(find.text('Subscriptions'), findsOneWidget);
      for (final view in ['All', 'Day']) {
        await tester.tap(
          find.descendant(
            of: find.byType(KobanHeader),
            matching: find.text(view),
          ),
        );
        await settle(tester);
        expect(find.text('Subscriptions'), findsNothing, reason: view);
      }
    });

    testWidgets(
      'no row with no subscription, or with only a "not a subscription" answer',
      (tester) async {
        final s = await servicesOn(13);
        await monthly(s, 'Spotify', '16.90', 18);
        await pumpActivity(tester, s);
        await settle(tester);
        expect(find.text('Subscriptions'), findsNothing);

        await s.subscriptions.ignore(
          (await s.subscriptions.getSuggestions()).single,
        );
        await settle(tester);
        expect(find.text('Subscriptions'), findsNothing);
      },
    );

    testWidgets('a trial alone shows the row with its end date and no total', (
      tester,
    ) async {
      final s = await servicesOn(13);
      await s.subscriptions.addTrial(
        name: 'Canva Pro',
        trialEndsAt: at(2026, 11, 20),
        period: SubscriptionPeriod.monthly,
      );
      await pumpActivity(tester, s);
      await settle(tester);
      expect(find.text('Next: Canva Pro, 20 Nov'), findsOneWidget);
      expect(find.text('a month'), findsNothing);
    });
  });

  group('Payment marker', () {
    /// ChatGPT every month on the 13th, a shop that is not a subscription, and a yearly payment.
    Future<void> payments(AppServices s) async {
      for (final month in [8, 9, 10, 11]) {
        await pay(s, 'OpenAI ChatGPT', '89.40', at(2026, month, 13));
      }
      await pay(s, 'Kedai Ali', '12.50', at(2026, 11, 13));
      await pay(s, 'Domain Renewal', '45.00', at(2025, 11, 13));
      await pay(s, 'Domain Renewal', '45.00', at(2026, 11, 13));
    }

    testWidgets(
      'Month, All and Day views mark the payments of a tracked shop',
      (tester) async {
        final s = await servicesOn(13);
        await payments(s);
        await pumpActivity(tester, s);
        await settle(tester);
        // A suggestion is not a subscription yet.
        expect(find.textContaining('Monthly'), findsNothing);
        expect(find.textContaining('Yearly'), findsNothing);

        await track(s, 'openai chatgpt');
        await track(s, 'domain renewal');
        await settle(tester);
        // The marker changes the row, not its tap.
        expect(
          inRow('OpenAI ChatGPT', find.textContaining('Monthly · ')),
          findsOneWidget,
        );
        expect(
          inRow('Domain Renewal', find.textContaining('Yearly · ')),
          findsOneWidget,
        );
        expect(inRow('Kedai Ali', find.textContaining('ly')), findsNothing);
        expect(find.byIcon(Icons.repeat), findsNWidgets(3));

        await tester.tap(
          find.descendant(
            of: find.byType(KobanHeader),
            matching: find.text('All'),
          ),
        );
        await settle(tester);
        // The 4 ChatGPT payments and the 2 yearly ones. Kedai Ali has none.
        expect(find.textContaining('Monthly · '), findsNWidgets(4));
        expect(find.textContaining('Yearly · '), findsNWidgets(2));

        await tester.tap(
          find.descendant(
            of: find.byType(KobanHeader),
            matching: find.text('Day'),
          ),
        );
        await settle(tester);
        expect(find.textContaining('Monthly · '), findsOneWidget);
        expect(find.textContaining('Yearly · '), findsOneWidget);
        expect(inRow('Kedai Ali', find.textContaining('ly')), findsNothing);
      },
    );

    testWidgets('a cancelled subscription keeps its marker', (tester) async {
      final s = await servicesOn(13);
      await payments(s);
      await track(s, 'openai chatgpt');
      await s.subscriptions.markCancelled(
        await idOf(s, 'openai chatgpt'),
        at(2026, 11, 1),
      );
      await pumpActivity(tester, s);
      await settle(tester);
      expect(
        inRow('OpenAI ChatGPT', find.textContaining('Monthly · ')),
        findsOneWidget,
      );
    });

    testWidgets('Home latest payments are marked too', (tester) async {
      final s = await servicesOn(13);
      await payments(s);
      await track(s, 'openai chatgpt');
      await pumpHomeAt(tester, s);
      expect(find.text('Latest this month'), findsOneWidget);
      expect(
        inRow('OpenAI ChatGPT', find.textContaining('Monthly · ')),
        findsOneWidget,
      );
      expect(inRow('Kedai Ali', find.textContaining('Monthly')), findsNothing);
    });

    testWidgets('the payment page links to the subscription', (tester) async {
      final s = await servicesOn(13);
      await payments(s);
      await track(s, 'openai chatgpt');
      final id = (await s.db.select(s.db.expenses).get())
          .firstWhere((e) => e.merchant == 'OpenAI ChatGPT')
          .id;
      await openPage(tester, s, (c) => openPaymentEdit(c, id));
      await settle(tester);

      await tapText(tester, 'Part of a subscription: OpenAI ChatGPT, monthly');
      expect(find.text('Next charge'), findsOneWidget);
      expect(
        find.text('Part of a subscription: OpenAI ChatGPT, monthly'),
        findsNothing,
      );
    });

    testWidgets('a payment of another shop has no link', (tester) async {
      final s = await servicesOn(13);
      await payments(s);
      await track(s, 'openai chatgpt');
      final id = (await s.db.select(s.db.expenses).get())
          .firstWhere((e) => e.merchant == 'Kedai Ali')
          .id;
      await openPage(tester, s, (c) => openPaymentEdit(c, id));
      await settle(tester);
      expect(find.text('Kedai Ali'), findsOneWidget);
      expect(find.textContaining('Part of a subscription'), findsNothing);
    });
  });

  group('Settings', () {
    testWidgets('None yet, and the row opens the empty list', (tester) async {
      final s = await servicesOn(13);
      await openPage(tester, s, openSettings);
      expect(find.text('All subscriptions'), findsOneWidget);
      expect(find.text('None yet'), findsOneWidget);
      await tapText(tester, 'All subscriptions');
      expect(find.text('No subscriptions yet'), findsOneWidget);
    });

    testWidgets('the subtitle counts what the owner has and leaves out zeros', (
      tester,
    ) async {
      final s = await servicesOn(13);
      await monthly(s, 'OpenAI ChatGPT', '89.40', 12);
      await monthly(s, 'Spotify', '16.90', 18);
      await monthly(s, 'Netflix', '55.00', 20);
      await track(s, 'openai chatgpt');
      await track(s, 'spotify');
      await track(s, 'netflix');
      await s.subscriptions.markCancelled(
        await idOf(s, 'netflix'),
        at(2026, 11, 1),
      );
      await s.subscriptions.addTrial(
        name: 'Canva Pro',
        trialEndsAt: at(2026, 11, 20),
        period: SubscriptionPeriod.monthly,
      );
      await openPage(tester, s, openSettings);
      await settle(tester);
      expect(find.text('2 active, 1 free trial, 1 cancelled'), findsOneWidget);
    });

    testWidgets('a trial alone gives "1 free trial"', (tester) async {
      final s = await servicesOn(13);
      await s.subscriptions.addTrial(
        name: 'Canva Pro',
        trialEndsAt: at(2026, 11, 20),
        period: SubscriptionPeriod.monthly,
      );
      await openPage(tester, s, openSettings);
      await settle(tester);
      expect(find.text('1 free trial'), findsOneWidget);
    });
  });
}
