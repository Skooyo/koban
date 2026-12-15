import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/app/home_shell.dart';
import 'package:koban/rules/periods.dart';
import 'package:koban/screens/activity/activity_view_model.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/screens/activity/activity_screen.dart';
import 'package:koban/theme/mon.dart';
import 'package:koban/theme/koban_theme.dart';
import 'package:koban/ui/kit.dart';
import 'package:koban/ui/money.dart';
import 'package:koban/ui/scene_band.dart';
import 'package:koban/screens/activity/activity_day.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';

Future<void> pay(
  AppServices s,
  String amount,
  DateTime at, {
  String category = 'food',
  String merchant = 'RESTORAN CONTOH',
  TransactionType type = TransactionType.withdraw,
}) => s.expenses.addManualExpense(
  amount: Decimal.parse(amount),
  merchant: merchant,
  postTime: at.millisecondsSinceEpoch,
  categoryId: category,
  notes: null,
  type: type,
);

/// Pumps the app on the Activity tab, in the Month view unless [day]. The harness drops the tree at the end.
Future<void> pumpActivity(
  WidgetTester tester,
  AppServices s, {
  double textScale = 1,
  bool day = false,
}) async {
  // A tall screen, so the lazy list builds all rows.
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await pumpKoban(tester, s, textScale: textScale);
  await tester.pumpAndSettle();
  await tester.tap(
    find.ancestor(
      of: find.descendant(
        of: find.byType(KobanTabBar),
        matching: find.text('Activity'),
      ),
      matching: find.byType(InkResponse),
    ),
  );
  await tester.pumpAndSettle();
  if (!day) {
    await tester.tap(
      find.descendant(of: find.byType(SceneBand), matching: find.text('Month')),
    );
    await tester.pumpAndSettle();
  }
}

Finder inActivity(Finder f) =>
    find.descendant(of: find.byType(ActivityScreen), matching: f);

void main() {
  testWidgets('payments show by day under Today, Yesterday and the date', (
    tester,
  ) async {
    final s = await testServices();
    await pay(s, '5.00', DateTime(2026, 11, 13, 9));
    await pay(s, '7.00', DateTime(2026, 11, 12, 9), merchant: 'Kedai Contoh');
    await pay(s, '3.00', DateTime(2026, 11, 10, 9), merchant: 'Kedai Ali');
    await pumpActivity(tester, s);
    expect(inActivity(find.text('Today')), findsOneWidget);
    expect(inActivity(find.text('Yesterday')), findsOneWidget);
    expect(inActivity(find.text('Tue, 10 Nov')), findsOneWidget);
    expect(find.text('RESTORAN CONTOH'), findsOneWidget);
    expect(find.text('Kedai Contoh'), findsOneWidget);
    expect(find.text('Kedai Ali'), findsOneWidget);
    // The chart card: the label and the total of the month.
    expect(find.text('Spent'), findsOneWidget);
    // The chart card holds the total of the month. The week chip has the same amount.
    final card = find
        .ancestor(of: find.text('Spent'), matching: find.byType(Material))
        .first;
    // The big total, and the Food row of the category list.
    expect(
      find.descendant(of: card, matching: find.text('RM 15.00')),
      findsNWidgets(2),
    );
  });

  testWidgets('a week chip shows Spent with the week dates', (tester) async {
    final s = await testServices();
    await pay(s, '5.00', DateTime(2026, 11, 13, 9));
    await pay(s, '3.00', DateTime(2026, 11, 2, 9), merchant: 'Kedai Ali');
    await pumpActivity(tester, s);
    expect(find.text('Whole month'), findsOneWidget);
    await tester.tap(find.text('9 Nov – 15 Nov'));
    await tester.pumpAndSettle();
    expect(find.text('Spent, 9 Nov – 15 Nov'), findsOneWidget);
    expect(find.text('Kedai Ali'), findsNothing);
    expect(find.text('RESTORAN CONTOH'), findsOneWidget);
    // The strip scrolled to the chosen week. Scroll back to the first chip.
    await tester.ensureVisible(find.text('Whole month'));
    await tester.tap(find.text('Whole month'));
    await tester.pumpAndSettle();
    expect(find.text('Spent'), findsOneWidget);
    expect(find.text('Kedai Ali'), findsOneWidget);
  });

  testWidgets('This week on Home opens Activity on the current week', (
    tester,
  ) async {
    final s = await testServices();
    await pay(s, '5.00', DateTime(2026, 11, 13, 9));
    await pumpKoban(tester, s);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spent this week'));
    await tester.pumpAndSettle();
    expect(
      tester.state<HomeShellState>(find.byType(HomeShell)).tab,
      KobanTab.activity,
    );
    expect(find.text('Spent, 9 Nov – 15 Nov'), findsOneWidget);
  });

  testWidgets('an empty month says No payments in November 2026.', (
    tester,
  ) async {
    await pumpActivity(tester, await testServices());
    expect(find.text('No payments in November 2026.'), findsOneWidget);
    expect(
      find.text('Add one, or turn on tracking to find them.'),
      findsOneWidget,
    );
    expect(find.byType(Mon), findsOneWidget);
    expect(find.text('Clear filter'), findsNothing);
    await tester.tap(find.text('9 Nov – 15 Nov'));
    await tester.pumpAndSettle();
    expect(find.text('No payments in this week.'), findsOneWidget);
  });

  testWidgets(
    'the category list shows the share, folds the rest in place, and a tap filters',
    (tester) async {
      final s = await testServices();
      final at = DateTime(2026, 11, 10, 9);
      await pay(s, '20.00', at, merchant: 'Kedai A');
      await pay(s, '20.00', at, merchant: 'Kedai B');
      await pay(s, '10.00', at, merchant: 'Kedai C');
      await pay(s, '15.00', at, category: 'transport', merchant: 'Grab 1');
      await pay(s, '15.00', at, category: 'transport', merchant: 'Grab 2');
      await pay(s, '20.00', at, category: 'shopping', merchant: 'Mall');
      await pay(s, '15.00', at, category: 'bills', merchant: 'Telco');
      await pay(s, '8.00', at, category: 'health', merchant: 'Klinik');
      await pay(s, '5.00', at, category: 'other', merchant: 'Misc');
      // Money received does not count as a payment in the list.
      await pay(s, '99.00', at, merchant: 'Ali', type: TransactionType.receive);
      await pumpActivity(tester, s);

      Finder row(String name) => find
          .ancestor(of: find.text(name), matching: find.byType(InkWell))
          .first;
      Finder inRow(String name, String text) =>
          find.descendant(of: row(name), matching: find.text(text));
      expect(find.text('By category'), findsNothing);
      // Of RM 128.00: 50.00 is 39%, 30.00 is 23%, 20.00 is 16%, 15.00 is 12%.
      expect(inRow('Food & Dining', '39%'), findsOneWidget);
      expect(inRow('Food & Dining', 'RM 50.00'), findsOneWidget);
      expect(inRow('Transport', '23%'), findsOneWidget);
      expect(inRow('Transport', 'RM 30.00'), findsOneWidget);
      expect(inRow('Shopping', '16%'), findsOneWidget);
      expect(inRow('Bills & Utilities', '12%'), findsOneWidget);
      expect(inRow('Bills & Utilities', 'RM 15.00'), findsOneWidget);
      // Health (8.00) and Other (5.00) fold into one row that opens in place.
      expect(find.text('Health'), findsNothing);
      expect(find.text('Other categories'), findsNothing);
      expect(find.text('2 more categories'), findsOneWidget);
      expect(find.text('RM 13.00'), findsOneWidget);
      await tester.tap(find.text('2 more categories'));
      await tester.pumpAndSettle();
      expect(inRow('Health', 'RM 8.00'), findsOneWidget);
      expect(inRow('Other', 'RM 5.00'), findsOneWidget);
      expect(find.text('Show fewer'), findsOneWidget);
      await tester.tap(find.text('Show fewer'));
      await tester.pumpAndSettle();
      expect(find.text('Health'), findsNothing);

      await tester.tap(row('Transport'));
      await tester.pumpAndSettle();
      expect(find.text('Grab 1'), findsOneWidget);
      expect(find.text('Grab 2'), findsOneWidget);
      expect(find.text('Kedai A'), findsNothing);
      expect(find.text('Mall'), findsNothing);
      // The chosen row shows a check, and only that row.
      final check = find.byIcon(Icons.check_circle);
      expect(check, findsOneWidget);
      final chosen = find
          .ancestor(of: check, matching: find.byType(InkWell))
          .first;
      expect(
        find.descendant(of: chosen, matching: find.text('RM 30.00')),
        findsOneWidget,
      );
      // The filter is a chip with a clear button in the month card.
      expect(find.text('Filter'), findsNothing);
      await tester.tap(find.byTooltip('Clear filter'));
      await tester.pumpAndSettle();
      expect(find.text('Kedai A'), findsOneWidget);
      expect(find.text('Filter'), findsOneWidget);
      expect(check, findsNothing);

      // A second tap on the chosen row clears the filter.
      await tester.tap(row('Transport'));
      await tester.pumpAndSettle();
      expect(find.text('Kedai A'), findsNothing);
      await tester.tap(chosen);
      await tester.pumpAndSettle();
      expect(find.text('Kedai A'), findsOneWidget);
      expect(check, findsNothing);
    },
  );

  testWidgets('a limit with no spending shows a row after the spent ones', (
    tester,
  ) async {
    final s = await testServices();
    await pay(s, '30.00', DateTime(2026, 11, 10, 9), category: 'transport');
    await s.budgets.setLimit('food', Decimal.parse('500'));
    await pumpActivity(tester, s);
    expect(find.text('RM 0.00 of RM 500.00'), findsOneWidget);
    expect(find.text('RM 500.00 left'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Food & Dining')).dy,
      greaterThan(tester.getTopLeft(find.text('Transport')).dy),
    );
  });

  testWidgets('a limit shows the card when nothing was spent', (tester) async {
    final s = await testServices();
    await s.budgets.setLimit('food', Decimal.parse('500'));
    await pumpActivity(tester, s);
    expect(find.text('Food & Dining'), findsOneWidget);
    expect(find.text('RM 0.00 of RM 500.00'), findsOneWidget);
    expect(find.text('RM 500.00 left'), findsOneWidget);
  });

  testWidgets('the category list does not show for a month with no payment', (
    tester,
  ) async {
    await pumpActivity(tester, await testServices());
    expect(find.text('Food & Dining'), findsNothing);
    expect(find.textContaining('more categor'), findsNothing);
  });

  testWidgets(
    'budget bars: category color under 80%, warn from 80%, error with the amount over at 100%',
    (tester) async {
      final s = await testServices();
      final at = DateTime(2026, 11, 10, 9);
      await pay(s, '85.00', at, merchant: 'Kedai A');
      await pay(s, '56.70', at, category: 'transport', merchant: 'Grab');
      await pay(s, '10.00', at, category: 'shopping', merchant: 'Mall');
      await pay(s, '5.00', at, category: 'bills', merchant: 'Telco');
      await s.budgets.setLimit('food', Decimal.parse('100'));
      await s.budgets.setLimit('transport', Decimal.parse('20'));
      await s.budgets.setLimit('shopping', Decimal.parse('100'));
      await pumpActivity(tester, s);

      expect(find.text('RM 85.00 of RM 100.00'), findsOneWidget);
      expect(find.text('RM 15.00 left'), findsOneWidget);
      expect(find.text('RM 56.70 of RM 20.00'), findsOneWidget);
      expect(find.text('RM 36.70 over'), findsOneWidget);
      expect(find.text('RM 10.00 of RM 100.00'), findsOneWidget);
      expect(find.text('RM 90.00 left'), findsOneWidget);
      // Bills has no limit: no bar.
      expect(find.textContaining('of RM'), findsNWidgets(3));
      // The bars sit in the order of the rows: Food, Transport, Shopping (by amount).
      final bars = tester.widgetList<RelativeBar>(find.byType(RelativeBar));
      final context = tester.element(find.byType(ActivityScreen));
      final colors = MoneyColors.of(context);
      expect(bars.map((b) => b.color).toList(), <Color?>[
        colors.warn,
        Theme.of(context).colorScheme.error,
        colors.purple,
      ]);
      expect(find.text('Transport is over its limit.'), findsOneWidget);

      // A week has no budget bar: the limit is for the month.
      await tester.tap(find.text('9 Nov – 15 Nov'));
      await tester.pumpAndSettle();
      expect(find.textContaining('of RM'), findsNothing);
      await tester.ensureVisible(find.text('Whole month'));
      await tester.tap(find.text('Whole month'));
      await tester.pumpAndSettle();
      expect(find.textContaining('of RM'), findsNWidgets(3));

      // October has no limit and no bar.
      await pay(s, '30.00', DateTime(2026, 10, 10, 9), merchant: 'Kedai B');
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      expect(find.text('Kedai B'), findsOneWidget);
      expect(find.textContaining('of RM'), findsNothing);
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(find.textContaining('of RM'), findsNWidgets(3));
    },
  );

  testWidgets('Next month is off at the current month', (tester) async {
    await pumpActivity(tester, await testServices());
    IconButton button(String tip) => tester.widget<IconButton>(
      find
          .ancestor(of: find.byTooltip(tip), matching: find.byType(IconButton))
          .first,
    );
    expect(find.text('November 2026'), findsOneWidget);
    expect(button('Next month').onPressed, isNull);
    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    expect(find.text('October 2026'), findsOneWidget);
    expect(find.text('No payments in October 2026.'), findsOneWidget);
    expect(button('Next month').onPressed, isNotNull);
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsOneWidget);
  });

  testWidgets('the month sheet picks a month', (tester) async {
    final s = await testServices();
    await pay(s, '4.00', DateTime(2026, 9, 13, 9), merchant: 'Kedai Ali');
    await pumpActivity(tester, s);
    await tester.tap(find.text('November 2026'));
    await tester.pumpAndSettle();
    expect(find.text('Pick a month'), findsOneWidget);
    expect(find.text('September 2026'), findsOneWidget);
    await tester.tap(find.text('September 2026'));
    await tester.pumpAndSettle();
    expect(find.text('Pick a month'), findsNothing);
    expect(find.text('Kedai Ali'), findsOneWidget);
  });

  testWidgets(
    'the category sheet filters the list and the chip cross clears it',
    (tester) async {
      final s = await testServices();
      await pay(s, '5.00', DateTime(2026, 11, 13, 9));
      await pay(
        s,
        '7.00',
        DateTime(2026, 11, 12, 9),
        category: 'transport',
        merchant: 'Kedai Contoh',
      );
      final semantics = tester.ensureSemantics();
      await pumpActivity(tester, s);
      await tester.tap(find.text('Filter'));
      await tester.pumpAndSettle();
      expect(find.text('Show one category'), findsOneWidget);
      expect(find.text('All categories'), findsOneWidget);
      // 5 categories and Uncategorized have no spending in the month.
      expect(find.bySemanticsLabel(RegExp('No spending')), findsNWidgets(6));
      await tester.tap(find.text('Food & Dining').last);
      await tester.pumpAndSettle();
      expect(find.text('Show one category'), findsNothing);
      expect(find.text('RESTORAN CONTOH'), findsOneWidget);
      expect(find.text('Kedai Contoh'), findsNothing);
      // The summary row shows the category, the count and the spent total of the month.
      expect(find.text('1 payment, November 2026'), findsOneWidget);
      // The filter shows as a chip with the name. The cross clears it.
      expect(find.text('Filter'), findsNothing);
      await tester.tap(find.byTooltip('Clear filter'));
      await tester.pumpAndSettle();
      expect(find.text('1 payment, November 2026'), findsNothing);
      expect(find.text('Filter'), findsOneWidget);
      expect(find.text('RESTORAN CONTOH'), findsOneWidget);
      expect(find.text('Kedai Contoh'), findsOneWidget);
      semantics.dispose();
    },
  );

  Finder searchField() => find.widgetWithText(TextField, 'Search shop or note');

  Future<void> searchSeed(AppServices s) async {
    await pay(
      s,
      '18.80',
      DateTime(2026, 11, 13, 8, 15),
      category: 'transport',
      merchant: 'Grab',
    );
    await pay(
      s,
      '11.00',
      DateTime(2026, 11, 12, 9),
      category: 'transport',
      merchant: 'GRAB Food',
    );
    await pay(s, '14.20', DateTime(2026, 11, 11, 9), merchant: 'Mamak Corner');
    await s.expenses.addManualExpense(
      amount: Decimal.parse('6.50'),
      merchant: '7-Eleven',
      postTime: DateTime(2026, 11, 10, 9).millisecondsSinceEpoch,
      categoryId: 'food',
      notes: 'drink for the grab driver',
      type: TransactionType.withdraw,
    );
    await pay(
      s,
      '24.40',
      DateTime(2026, 10, 30, 9),
      category: 'transport',
      merchant: 'Grab',
    );
  }

  testWidgets('search filters by shop or note on the device', (tester) async {
    final s = await testServices();
    await searchSeed(s);
    await pumpActivity(tester, s);
    expect(find.text('Search shop or note'), findsOneWidget);
    expect(find.text('Filter'), findsOneWidget);
    expect(find.text('Mamak Corner'), findsOneWidget);

    await tester.enterText(searchField(), 'grab');
    await tester.pumpAndSettle();

    // Two shops (any case) and one note match. The Mamak payment and October stay out.
    expect(find.text('Grab'), findsOneWidget);
    expect(find.text('GRAB Food'), findsOneWidget);
    expect(find.text('7-Eleven'), findsOneWidget);
    expect(find.text('Mamak Corner'), findsNothing);
    // The summary row: the text, the count and the spent total of the view.
    expect(find.text('"grab"'), findsOneWidget);
    expect(find.text('3 payments, November 2026'), findsOneWidget);
    expect(find.text('RM 36.30'), findsOneWidget);
    // A search alone is not a category filter.
    expect(find.text('Filter'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Mamak Corner'), findsOneWidget);
    expect(find.text('"grab"'), findsNothing);
    expect(tester.widget<TextField>(searchField()).controller!.text, '');
  });

  testWidgets('search and a category filter together, in the All view', (
    tester,
  ) async {
    final s = await testServices();
    await searchSeed(s);
    await pumpActivity(tester, s);
    await tester.enterText(searchField(), 'grab');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transport').last);
    await tester.pumpAndSettle();

    // The chip shows the category filter. The 7-Eleven note match is Food.
    expect(find.text('Filter'), findsNothing);
    expect(find.byTooltip('Clear filter'), findsOneWidget);
    expect(find.text('Transport, "grab"'), findsOneWidget);
    expect(find.text('2 payments, November 2026'), findsOneWidget);
    final summary = find.widgetWithText(KobanRow, 'Transport, "grab"');
    expect(
      find.descendant(of: summary, matching: find.text('RM 29.80')),
      findsOneWidget,
    );
    expect(find.text('7-Eleven'), findsNothing);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('Transport, "grab"'), findsOneWidget);
    expect(find.text('3 payments, all months'), findsOneWidget);
    expect(
      find.descendant(of: summary, matching: find.text('RM 54.20')),
      findsOneWidget,
    );
    expect(find.text('October 2026'), findsOneWidget);
  });

  testWidgets('the summary count matches the spent total, not received', (
    tester,
  ) async {
    final s = await testServices();
    await searchSeed(s);
    await pay(
      s,
      '5.00',
      DateTime(2026, 11, 9, 9),
      merchant: 'Grab refund',
      type: TransactionType.receive,
    );
    await pumpActivity(tester, s);
    await tester.enterText(searchField(), 'grab');
    await tester.pumpAndSettle();
    expect(find.text('Grab refund'), findsOneWidget);
    expect(find.text('3 payments, November 2026'), findsOneWidget);
    expect(find.text('RM 36.30'), findsOneWidget);
  });

  testWidgets('a search with no match says so and Clear search resets it', (
    tester,
  ) async {
    final s = await testServices();
    await searchSeed(s);
    await pumpActivity(tester, s);
    await tester.enterText(searchField(), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No payments match "zzz".'), findsOneWidget);
    expect(find.text('Try another word, or clear the search.'), findsOneWidget);
    expect(find.text('0 payments, November 2026'), findsOneWidget);
    expect(find.text('RM 0.00'), findsWidgets);
    await tester.tap(find.text('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Mamak Corner'), findsOneWidget);
    expect(find.text('No payments match "zzz".'), findsNothing);
  });

  testWidgets('an empty month with a filter offers Clear filter', (
    tester,
  ) async {
    final s = await testServices();
    await pay(s, '5.00', DateTime(2026, 11, 13, 9));
    await pay(
      s,
      '7.00',
      DateTime(2026, 10, 12, 9),
      category: 'transport',
      merchant: 'Kedai Contoh',
    );
    await pumpActivity(tester, s);
    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transport').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(
      find.text('No Transport payments in November 2026.'),
      findsOneWidget,
    );
    expect(find.text('Clear the filter to see all payments.'), findsOneWidget);
    expect(find.byType(Mon), findsOneWidget);
    await tester.tap(find.text('Clear filter'));
    await tester.pumpAndSettle();
    expect(find.text('RESTORAN CONTOH'), findsOneWidget);
    expect(find.text('Clear filter'), findsNothing);
  });

  testWidgets('the All view shows a header for each month', (tester) async {
    final s = await testServices();
    await pay(s, '5.00', DateTime(2026, 11, 13, 9));
    await pay(s, '4.00', DateTime(2026, 10, 13, 9), merchant: 'Kedai Ali');
    await pumpActivity(tester, s);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsOneWidget);
    expect(find.text('October 2026'), findsOneWidget);
    expect(find.text('RESTORAN CONTOH'), findsOneWidget);
    expect(find.text('Kedai Ali'), findsOneWidget);
    // The month bar is only in the Month view.
    expect(find.byTooltip('Next month'), findsNothing);
  });

  testWidgets('the All view says No payments yet. with no payment', (
    tester,
  ) async {
    await pumpActivity(tester, await testServices());
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('No payments yet.'), findsOneWidget);
  });

  testWidgets('a tap on a payment opens it in the payment sheet', (
    tester,
  ) async {
    final s = await testServices();
    await pay(s, '5.00', DateTime(2026, 11, 13, 9));
    await pumpActivity(tester, s);
    await tester.tap(find.text('RESTORAN CONTOH'));
    await tester.pumpAndSettle();
    expect(find.text('Payment'), findsOneWidget);
    expect(find.text('Save payment'), findsOneWidget);
  });

  testWidgets('Add payment opens the payment sheet', (tester) async {
    await pumpActivity(tester, await testServices());
    await tester.tap(inActivity(find.text('Add payment')));
    await tester.pumpAndSettle();
    expect(find.text('Save payment'), findsOneWidget);
  });

  testWidgets('Activity meets the tap target guidelines', (tester) async {
    final s = await testServices();
    await pay(s, '5.00', DateTime(2026, 11, 13, 9));
    await pay(s, '50.00', DateTime(2026, 10, 13, 9), merchant: 'Kedai Ali');
    await s.budgets.setLimit('food', Decimal.parse('4.5'));
    await pumpActivity(tester, s);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  testWidgets('Activity works at text scale 1.3', (tester) async {
    final s = await testServices();
    await pay(s, '5.00', DateTime(2026, 11, 13, 9));
    await s.budgets.setLimit('food', Decimal.parse('4'));
    await pumpActivity(tester, s, textScale: 1.3);
    expect(find.text('RM 1.00 over'), findsOneWidget);
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Food & Dining').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('week chips count only the days of the month', (tester) async {
    final s = await testServices();
    await pay(s, '9.00', DateTime(2026, 10, 30, 9), merchant: 'Kedai Ali');
    await pay(s, '2.00', DateTime(2026, 11, 1, 9));
    await pay(s, '4.00', DateTime(2026, 11, 30, 9), merchant: 'Kedai Bob');
    await pumpActivity(tester, s);
    expect(find.text('26 Oct – 1 Nov'), findsNothing);
    expect(find.text('30 Nov – 6 Dec'), findsNothing);
    expect(find.text('30 Nov'), findsOneWidget);
    await tester.ensureVisible(find.text('1 Nov'));
    await tester.tap(find.text('1 Nov'));
    await tester.pumpAndSettle();
    expect(find.text('Spent, 1 Nov'), findsOneWidget);
    final card = find
        .ancestor(
          of: find.text('Spent, 1 Nov'),
          matching: find.byType(Material),
        )
        .first;
    // The big total, and the Food row of the category list.
    expect(
      find.descendant(of: card, matching: find.text('RM 2.00')),
      findsNWidgets(2),
    );
    expect(find.text('Kedai Ali'), findsNothing);
    expect(find.text('Kedai Bob'), findsNothing);
  });

  testWidgets('the day labels follow the clock after midnight', (tester) async {
    final s = await testServices();
    var time = DateTime(2026, 11, 13, 12);
    final moving = AppServices(
      db: s.db,
      settings: s.settings,
      importResult: s.importResult,
      listener: s.listener,
      paymentApps: s.paymentApps,
      captureHost: s.captureHost,
      device: s.device,
      online: s.online,
      now: () => time,
    );
    await pay(moving, '5.00', DateTime(2026, 11, 13, 9));
    await pumpActivity(tester, moving);
    expect(inActivity(find.text('Today')), findsOneWidget);
    expect(inActivity(find.text('Yesterday')), findsNothing);
    time = DateTime(2026, 11, 14, 0, 30);
    // A new payment makes the view model tell the screen.
    await pay(moving, '7.00', time, merchant: 'Kedai Ali');
    await tester.pumpAndSettle();
    expect(inActivity(find.text('Today')), findsOneWidget);
    expect(inActivity(find.text('Yesterday')), findsOneWidget);
  });

  testWidgets(
    'the month header at scale 1.3 fits its height and clears the list',
    (tester) async {
      final s = await testServices();
      await pay(s, '5.00', DateTime(2026, 9, 13, 9));
      await pay(
        s,
        '50.00',
        DateTime(2026, 9, 14, 9),
        merchant: 'Kedai Ali',
        type: TransactionType.receive,
      );
      await pumpActivity(tester, s, textScale: 1.3);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('+ RM 50.00 received'), findsOneWidget);
      final title = find.text('September 2026');
      final box = tester.getRect(
        find.ancestor(of: title, matching: find.byType(ColoredBox)).first,
      );
      final content = tester.getRect(
        find.ancestor(of: title, matching: find.byType(Padding)).first,
      );
      final group = ActivityMonthGroup(
        const YearMonth(2026, 9),
        Decimal.parse('5'),
        Decimal.parse('50'),
        const [],
      );
      final extent = monthHeaderExtent(
        tester.element(find.byType(ActivityScreen)),
        group,
      );
      expect(box.height, extent);
      // The text fits in the box, and the first row starts below it.
      expect(content.bottom, lessThanOrEqualTo(box.bottom));
      expect(
        tester.getRect(find.text('RESTORAN CONTOH')).top,
        greaterThanOrEqualTo(box.bottom),
      );
      expect(tester.takeException(), isNull);
    },
  );

  group('Day view', () {
    // Today is Fri 13 Nov 2026. November spends RM 65.00 over 13 days: RM 5.00 a day.
    Future<AppServices> dayData() async {
      final s = await testServices();
      await pay(
        s,
        '12.50',
        DateTime(2026, 11, 13, 9),
        merchant: 'Mamak Corner',
      );
      await pay(
        s,
        '18.00',
        DateTime(2026, 11, 13, 10),
        category: 'transport',
        merchant: 'Grab',
      );
      await pay(
        s,
        '50.00',
        DateTime(2026, 11, 13, 11),
        merchant: 'Ali Bin Abu',
        type: TransactionType.receive,
      );
      await pay(s, '34.50', DateTime(2026, 11, 10, 9), merchant: 'Kedai Ali');
      return s;
    }

    final card = find.byType(ActivityDayCard);

    testWidgets('opens on today, and a bar opens its day', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpActivity(tester, await dayData(), day: true);
      expect(find.text('Today, Fri 13 Nov'), findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('RM 30.50')),
        findsOneWidget,
      );
      expect(find.text('RM 25.50 above your daily average'), findsOneWidget);
      expect(find.text('+ RM 50.00 received'), findsOneWidget);
      expect(find.text('A big day.'), findsOneWidget);
      expect(find.text('3 payments'), findsOneWidget);
      expect(find.text('Grab'), findsOneWidget);
      expect(find.text('Kedai Ali'), findsNothing);
      expect(find.text('Mon 9 Nov – Sun 15 Nov'), findsOneWidget);
      expect(find.text('This week so far'), findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('RM 65.00')),
        findsOneWidget,
      );

      // A day still to come is not a button.
      await tester.tap(find.bySemanticsLabel('Saturday 14 November, not yet'));
      await tester.pumpAndSettle();
      expect(find.text('Today, Fri 13 Nov'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Tuesday 10 November, RM 34.50'));
      await tester.pumpAndSettle();
      expect(find.text('Tue, 10 Nov'), findsOneWidget);
      expect(find.text('RM 29.50 above your daily average'), findsOneWidget);
      expect(find.text('1 payment'), findsOneWidget);
      expect(find.text('Kedai Ali'), findsOneWidget);
      expect(find.text('Grab'), findsNothing);

      await tester.tap(find.byTooltip('Day after'));
      await tester.pumpAndSettle();
      expect(find.text('Wed, 11 Nov'), findsOneWidget);
      expect(find.text('No payments on this day.'), findsOneWidget);
      expect(find.text('Nothing spent this day.'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a category chip filters the day, the week and the list', (
      tester,
    ) async {
      await pumpActivity(tester, await dayData(), day: true);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Transport'));
      await tester.pumpAndSettle();
      expect(find.text('Spent on Transport'), findsOneWidget);
      // The day total and the week total.
      expect(
        find.descendant(of: card, matching: find.text('RM 18.00')),
        findsNWidgets(2),
      );
      expect(find.text('Out of RM 30.50 that day'), findsOneWidget);
      expect(find.text('Transport, this week so far'), findsOneWidget);
      expect(find.text('Only Transport.'), findsOneWidget);
      expect(find.text('1 Transport payment'), findsOneWidget);
      expect(find.text('Mamak Corner'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
      await tester.pumpAndSettle();
      expect(find.text('Spent'), findsOneWidget);
      expect(find.text('3 payments'), findsOneWidget);
    });

    testWidgets('the month zoom is a calendar, and a day opens in place', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpActivity(tester, await dayData(), day: true);
      await tester.tap(find.descendant(of: card, matching: find.text('Month')));
      await tester.pumpAndSettle();
      expect(find.text('November 2026'), findsOneWidget);
      expect(find.text('November so far'), findsOneWidget);
      expect(find.text('Tap a day to see its payments.'), findsOneWidget);
      // Whole ringgit in each day: RM 30.50 on the 13th, RM 34.50 on the 10th, nothing on the 11 other days so far.
      Finder inCard(String t) =>
          find.descendant(of: card, matching: find.text(t));
      expect(inCard('31'), findsOneWidget);
      expect(inCard('35'), findsOneWidget);
      expect(inCard('–'), findsNWidgets(11));

      // A day still to come is not a button.
      await tester.tap(find.bySemanticsLabel('Saturday 14 November, not yet'));
      await tester.pumpAndSettle();
      expect(find.text('Today, Fri 13 Nov'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Tuesday 10 November, RM 34.50'));
      await tester.pumpAndSettle();
      expect(find.text('Tue, 10 Nov'), findsOneWidget);
      expect(find.text('November 2026'), findsOneWidget);
      expect(find.text('Kedai Ali'), findsOneWidget);
      expect(find.text('Mamak Corner'), findsNothing);

      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      expect(find.text('Sat, 10 Oct'), findsOneWidget);
      // The month above the calendar and the month total below it.
      expect(inCard('October 2026'), findsNWidgets(2));
      expect(inCard('35'), findsNothing);
      semantics.dispose();
    });

    testWidgets('meets the tap target guidelines at text scale 1.3', (
      tester,
    ) async {
      await pumpActivity(tester, await dayData(), day: true, textScale: 1.3);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await tester.tap(find.descendant(of: card, matching: find.text('Month')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    });
  });
}
