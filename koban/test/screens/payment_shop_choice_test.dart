import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/data/expense_repository.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/screens/payment/payment_view_model.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import 'check_payments_screen_test.dart' show endHold, openCheck, saveButton;
import 'check_payments_ux_test.dart' as check show addOne;
import 'check_payments_view_model_test.dart' show maeDevice;
import 'payment_screen_test.dart' show addOne, openSheet, typeAmount;

/// The shop choice on the payment page: a category that is not the shop's default asks
/// "Use it for all payments from the shop", ticked by default. Unticked changes only this payment.
void main() {
  Future<String> add(
    AppServices s,
    String name,
    String category, {
    int day = 12,
    ShopUpdate shop = ShopUpdate.setDefaultAndPast,
  }) async => (await s.expenses.addManualExpense(
    amount: Decimal.parse('8.00'),
    merchant: name,
    postTime: DateTime(2026, 11, day, 9).millisecondsSinceEpoch,
    categoryId: category,
    type: TransactionType.withdraw,
    shop: shop,
  )).id;

  Future<String?> categoryOf(AppServices s, String id) async =>
      (await s.expenses.getById(id))!.categoryId;

  Future<void> pick(WidgetTester tester, String category) async {
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, category));
    await tester.tap(find.widgetWithText(ChoiceChip, category));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Save payment'));
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
  }

  final box = find.byType(CheckboxListTile);

  testWidgets('a brand-new shop asks nothing and learns its first category', (
    tester,
  ) async {
    final s = await testServices();
    await openSheet(tester, s);
    await typeAmount(tester, '9');
    await tester.enterText(find.byType(TextField).at(1), 'Kedai Baru');
    await pick(tester, 'Health');
    expect(box, findsNothing);
    await save(tester);
    expect(await s.merchants.categoryIdForMerchant('Kedai Baru'), 'health');
  });

  testWidgets(
    'a shop with past payments but no default asks, and ticked sets both',
    (tester) async {
      final s = await testServices();
      final oldId = await add(s, 'Kedai Lama', 'food', shop: ShopUpdate.none);
      expect(await s.merchants.categoryIdForMerchant('Kedai Lama'), null);
      await openSheet(tester, s);
      await typeAmount(tester, '9');
      await tester.enterText(find.byType(TextField).at(1), 'Kedai Lama');
      await pick(tester, 'Health');
      expect(
        find.text('Use Health for all Kedai Lama payments'),
        findsOneWidget,
      );
      expect(
        find.text(
          'New Kedai Lama payments get Health, and 1 past payment changes too.',
        ),
        findsOneWidget,
      );
      await save(tester);
      expect(await s.merchants.categoryIdForMerchant('Kedai Lama'), 'health');
      expect(await categoryOf(s, oldId), 'health');
    },
  );

  testWidgets(
    'an edit to a new category, ticked, sets the default and the past, and Undo puts both back',
    (tester) async {
      final s = await testServices();
      final firstId = await addOne(s);
      final editedId = await add(s, 'Kedai Contoh', 'food');
      final opener = await openSheet(tester, s, expenseId: editedId);
      expect(box, findsNothing);
      await pick(tester, 'Health');
      expect(tester.widget<CheckboxListTile>(box).value, true);
      await save(tester);
      expect(await categoryOf(s, editedId), 'health');
      expect(await categoryOf(s, firstId), 'health');
      expect(await s.merchants.categoryIdForMerchant('Kedai Contoh'), 'health');
      await (opener.result as PaymentClosed).undo!.undo();
      expect(await categoryOf(s, firstId), 'food');
      expect(await s.merchants.categoryIdForMerchant('Kedai Contoh'), 'food');
    },
  );

  testWidgets(
    'a one-off moved back to the shop default asks nothing and changes no other payment',
    (tester) async {
      final s = await testServices();
      final firstId = await addOne(s);
      final otherOff = await add(
        s,
        'Kedai Contoh',
        'shopping',
        day: 13,
        shop: ShopUpdate.none,
      );
      final oneOff = await add(
        s,
        'Kedai Contoh',
        'health',
        day: 14,
        shop: ShopUpdate.none,
      );
      await openSheet(tester, s, expenseId: oneOff);
      // Another category that is not the default asks.
      await pick(tester, 'Shopping');
      expect(box, findsOneWidget);
      await pick(tester, 'Food & Dining');
      expect(box, findsNothing);
      await save(tester);
      expect(await categoryOf(s, oneOff), 'food');
      expect(await categoryOf(s, otherOff), 'shopping');
      expect(await categoryOf(s, firstId), 'food');
      expect(await s.merchants.categoryIdForMerchant('Kedai Contoh'), 'food');
    },
  );

  testWidgets('a new payment at the shop default leaves past one-offs alone', (
    tester,
  ) async {
    final s = await testServices();
    await addOne(s);
    final oneOff = await add(
      s,
      'Kedai Contoh',
      'health',
      shop: ShopUpdate.none,
    );
    await openSheet(tester, s);
    await typeAmount(tester, '9');
    await tester.enterText(find.byType(TextField).at(1), 'Kedai Contoh');
    await pick(tester, 'Food & Dining');
    expect(box, findsNothing);
    await save(tester);
    expect(await categoryOf(s, oneOff), 'health');
    expect(await s.merchants.categoryIdForMerchant('Kedai Contoh'), 'food');
  });

  /// A Check payments card from RESTORAN CONTOH, a shop whose default is Food & Dining.
  /// The owner picks Health on the card, then saves it with the box as [tick] leaves it.
  Future<AppServices> saveCardAsHealth(
    WidgetTester tester, {
    required bool tick,
  }) async {
    final s = await testServices(device: maeDevice());
    await s.merchants.saveMapping('RESTORAN CONTOH', 'food');
    await check.addOne(s);
    await openCheck(tester, s);
    expect(box, findsNothing);
    await pick(tester, 'Health');
    expect(
      find.text('Use Health for new RESTORAN CONTOH payments'),
      findsOneWidget,
    );
    expect(tester.widget<CheckboxListTile>(box).value, true);
    if (!tick) {
      await tester.tap(box);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Only this payment is Health. RESTORAN CONTOH stays Food & Dining.',
        ),
        findsOneWidget,
      );
    }
    await tester.tap(saveButton);
    await tester.pumpAndSettle();
    await endHold(tester);
    final saved = (await s.db.select(s.db.expenses).get()).single;
    expect(saved.categoryId, 'health');
    return s;
  }

  testWidgets('a card picked as a one-off keeps the shop default', (
    tester,
  ) async {
    final s = await saveCardAsHealth(tester, tick: false);
    expect(await s.merchants.categoryIdForMerchant('RESTORAN CONTOH'), 'food');
  });

  testWidgets('a card with the box ticked makes the pick the shop default', (
    tester,
  ) async {
    final s = await saveCardAsHealth(tester, tick: true);
    expect(
      await s.merchants.categoryIdForMerchant('RESTORAN CONTOH'),
      'health',
    );
  });
}
