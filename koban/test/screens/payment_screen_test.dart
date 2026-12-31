import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/app/routes.dart';
import 'package:koban/data/database.dart';
import 'package:koban/data/expense_repository.dart';
import 'package:koban/data/split_repository.dart';
import 'package:koban/data/undoable.dart';
import 'package:koban/rules/people_math.dart';
import 'package:koban/rules/split_math.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/screens/payment/payment_view_model.dart';
import 'package:koban/screens/split/split_editor_screen.dart';
import 'package:koban/ui/kit.dart';
import 'package:koban/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

import '../online/group_repository_test.dart' show jsonReply;
import '../online/group_session_test.dart' show storedSession, tokenReply;
import '../support/fake_backend.dart';
import '../support/harness.dart';

/// A page with one button. The button opens the payment sheet and keeps what it gives back.
class Opener extends StatefulWidget {
  const Opener({super.key, this.expenseId});

  final String? expenseId;

  @override
  State<Opener> createState() => OpenerState();
}

class OpenerState extends State<Opener> {
  bool closed = false;
  PaymentResult? result;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () async {
          final id = widget.expenseId;
          final r = id == null
              ? await openPaymentNew(context)
              : await openPaymentEdit(context, id);
          setState(() {
            closed = true;
            result = r;
          });
        },
        child: const Text('Open sheet'),
      ),
    ),
  );
}

Future<OpenerState> openSheet(
  WidgetTester tester,
  AppServices s, {
  String? expenseId,
  double textScale = 1,
}) async {
  await pumpKoban(
    tester,
    s,
    home: Opener(expenseId: expenseId),
    textScale: textScale,
  );
  // The tree goes first, so the category stream ends before the database closes.
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
  await tester.tap(find.text('Open sheet'));
  await tester.pumpAndSettle();
  return tester.state<OpenerState>(find.byType(Opener, skipOffstage: false));
}

Future<int> countExpenses(KobanDatabase db) async =>
    (await db.customSelect('SELECT COUNT(*) AS c FROM expenses').getSingle())
        .read<int>('c');

Future<String> addOne(AppServices s) async {
  await s.expenses.addManualExpense(
    amount: Decimal.parse('15.00'),
    merchant: 'Kedai Contoh',
    postTime: DateTime(2026, 11, 11, 20, 15).millisecondsSinceEpoch,
    categoryId: 'food',
    notes: null,
    type: TransactionType.withdraw,
  );
  return (await s.db.select(s.db.expenses).get()).single.id;
}

/// The amount field is the first text field on the page.
Finder get amountField => find.byType(TextField).first;

String amountText(WidgetTester tester) =>
    tester.widget<TextField>(amountField).controller!.text;

Future<void> typeAmount(WidgetTester tester, String text) async {
  await tester.enterText(amountField, text);
  await tester.pump();
}

bool saveOn(WidgetTester tester, String label) =>
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, label))
        .onPressed !=
    null;

void main() {
  testWidgets('a split payment shows who had what, and sends all of it', (
    tester,
  ) async {
    final device = FakeChannel(deviceChannelName, {});
    final s = await testServices(device: device);
    final day = DateTime(2026, 11, 13, 12).millisecondsSinceEpoch;
    final saved = await s.expenses.addManualExpense(
      amount: Decimal.parse('46.40'),
      merchant: 'Restoran Contoh',
      postTime: day,
      type: TransactionType.withdraw,
    );
    DraftItem item(String name, String price, Set<String> by, [int n = 1]) =>
        DraftItem(
          name: name,
          quantity: n,
          price: Decimal.parse(price),
          sharedBy: by,
        );
    await s.splits.saveSplit(
      SplitDraft(
        billId: null,
        merchant: 'Restoran Contoh',
        billTime: day,
        currency: 'MYR',
        printedTotal: null,
        items: [
          item('Nasi lemak', '12.00', {meId}),
          item('Satay', '18.00', {meId, 'ali'}, 10),
          item('Mee goreng', '10.00', {'ali'}),
        ],
        charges: SplitCharges(
          serviceCharge: Decimal.parse('4.00'),
          tax: Decimal.parse('2.40'),
        ),
        people: const [
          SplitPeopleData(
            id: 'ali',
            name: 'Ali',
            lastUsedAt: 0,
            archived: false,
          ),
        ],
        linkedExpenseId: saved.id,
      ),
    );

    await openSheet(tester, s, expenseId: saved.id);
    expect(find.text('Split this bill'), findsNothing);
    await tester.ensureVisible(find.text('Send summary'));
    await tester.pumpAndSettle();
    expect(find.text('RM 24.36'), findsOneWidget);
    expect(find.text('RM 22.04'), findsOneWidget);
    expect(find.text('10 × Satay (shared by 2)'), findsNWidgets(2));
    await tester.tap(find.text('Send summary'));
    await tester.pumpAndSettle();
    expect(
      (device.calls.singleWhere((c) => c.method == 'shareText').arguments
          as Map)['text'],
      'Restoran Contoh, 13 Nov 2026\n\n'
      'Me: RM 24.36\n'
      '• Nasi lemak 12.00\n'
      '• 10 × Satay (shared by 2) 9.00\n'
      '• Service and tax 3.36\n\n'
      'Ali: RM 22.04\n'
      '• 10 × Satay (shared by 2) 9.00\n'
      '• Mee goreng 10.00\n'
      '• Service and tax 3.04\n\n'
      'Total: RM 46.40',
    );

    await tester.tap(find.text('Open split'));
    await tester.pumpAndSettle();
    expect(find.byType(SplitEditorScreen), findsOneWidget);
  });

  testWidgets('Split with friends reads as a switch with its state', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await openSheet(tester, await testServices());
    await typeAmount(tester, '8');
    final row = find.widgetWithText(KobanRow, 'Split with friends');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(row),
      isSemantics(hasToggledState: true, isToggled: false),
    );
    await tester.tap(row);
    await tester.pump();
    expect(
      tester.getSemantics(row),
      isSemantics(hasToggledState: true, isToggled: true),
    );
    handle.dispose();
  });

  testWidgets('a new payment opens with the keyboard and Save payment off', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await openSheet(tester, await testServices());
    expect(find.text('Type the amount.'), findsNothing);
    expect(find.text('RM '), findsOneWidget);
    expect(find.text('Save payment'), findsOneWidget);
    expect(saveOn(tester, 'Save payment'), false);
    final field = tester.widget<TextField>(amountField);
    expect(field.focusNode!.hasFocus, true);
    expect(field.keyboardType, TextInputType.number);
    expect(find.text('7'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Amount')), findsOneWidget);
    await typeAmount(tester, '1250');
    expect(amountText(tester), '12.50');
    expect(saveOn(tester, 'Save payment'), true);
    handle.dispose();
  });

  testWidgets('typing 1250 then Save stores 12.50', (tester) async {
    final s = await testServices();
    await openSheet(tester, s);
    await typeAmount(tester, '1250');
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect(
      (await s.db.select(s.db.expenses).get()).single.amount,
      Decimal.parse('12.50'),
    );
  });

  testWidgets('digits fill from the cents, and letters and dots are ignored', (
    tester,
  ) async {
    await openSheet(tester, await testServices());
    await typeAmount(tester, '1');
    expect(amountText(tester), '0.01');
    await typeAmount(tester, '0.015');
    expect(amountText(tester), '0.15');
    await typeAmount(tester, '0.15x');
    expect(amountText(tester), '0.15');
    await typeAmount(tester, '0.15.');
    expect(amountText(tester), '0.15');
    await typeAmount(tester, '0.1');
    expect(amountText(tester), '0.01');
    // 10 whole digits is one too many.
    await typeAmount(tester, '123456789012');
    expect(amountText(tester), '0.01');
  });

  testWidgets('saving closes the sheet with Payment saved', (tester) async {
    final s = await testServices();
    final opener = await openSheet(tester, s);
    await typeAmount(tester, '8');
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect(opener.closed, true);
    expect((opener.result as PaymentClosed).message, 'Payment saved');
    expect(await countExpenses(s.db), 1);
  });

  testWidgets(
    'an edit shows Payment, the direction and date line and Save payment',
    (tester) async {
      final s = await testServices();
      final id = await addOne(s);
      await openSheet(tester, s, expenseId: id);
      expect(find.text('Payment'), findsOneWidget);
      expect(find.text('Wed, 11 Nov, 20:15'), findsOneWidget);
      expect(find.text('Save payment'), findsOneWidget);
      expect(find.text('Food & Dining'), findsOneWidget);
      expect(find.text('Kedai Contoh'), findsOneWidget);
      expect(find.byTooltip('Delete payment'), findsOneWidget);
      expect(amountText(tester), '15.00');
      expect(tester.widget<TextField>(amountField).focusNode!.hasFocus, false);
      await tester.tap(amountField);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(amountField).focusNode!.hasFocus, true);
    },
  );

  testWidgets('delete closes the page at once with no dialog', (tester) async {
    final s = await testServices();
    final id = await addOne(s);
    final opener = await openSheet(tester, s, expenseId: id);
    await tester.tap(find.byTooltip('Delete payment'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this payment?'), findsNothing);
    expect(opener.closed, true);
    final closed = opener.result as PaymentClosed;
    expect(closed.message, 'Payment deleted: Kedai Contoh, RM 15.00');
    expect(closed.undo, isNotNull);
    expect(
      (await s.db.select(s.db.expenses).get()).single.status,
      ExpenseStatus.dismissed,
    );
  });

  // Review Focus 4
  testWidgets('Back with typed data asks before it discards', (tester) async {
    final s = await testServices();
    final opener = await openSheet(tester, s);
    await typeAmount(tester, '5');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(opener.closed, false);
    expect(amountText(tester), '0.05');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(opener.closed, true);
    expect(opener.result, null);
    expect(await countExpenses(s.db), 0);
  });

  testWidgets('X with typed data asks too, and with no change closes at once', (
    tester,
  ) async {
    final s = await testServices();
    var opener = await openSheet(tester, s);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsNothing);
    expect(opener.closed, true);
    expect(opener.result, null);

    await tester.tap(find.text('Open sheet'));
    await tester.pumpAndSettle();
    await typeAmount(tester, '5');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    opener = tester.state<OpenerState>(
      find.byType(Opener, skipOffstage: false),
    );
    expect(opener.result, null);
    expect(await countExpenses(s.db), 0);
  });

  testWidgets('Back with no change closes at once', (tester) async {
    final opener = await openSheet(tester, await testServices());
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsNothing);
    expect(opener.closed, true);
  });

  testWidgets(
    'a new category with a shop offers to use it for all, and Undo puts the past back',
    (tester) async {
      final s = await testServices();
      final oldId = await addOne(s);
      final opener = await openSheet(tester, s);
      await typeAmount(tester, '9');
      await tester.enterText(find.byType(TextField).at(1), 'Kedai Contoh');
      await tester.pump();
      const text = 'Use Health for all Kedai Contoh payments';
      expect(find.text(text), findsNothing);
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Health'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Health'));
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      expect(
        find.text(
          'New Kedai Contoh payments get Health, and 1 past payment changes too.',
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        true,
      );
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();
      Future<String?> categoryOf(String id) async => (await (s.db.select(
        s.db.expenses,
      )..where((e) => e.id.equals(id))).getSingle()).categoryId;
      expect(await categoryOf(oldId), 'health');
      expect(await s.merchants.categoryIdForMerchant('Kedai Contoh'), 'health');
      final saved = opener.result as PaymentClosed;
      expect(
        saved.message,
        'Payment saved. 1 past Kedai Contoh payment now Health',
      );
      final undo = saved.undo!;
      await undo.undo();
      expect(await categoryOf(oldId), 'food');
    },
  );

  testWidgets(
    'unticked, only this payment changes, and a later edit keeps the shop default',
    (tester) async {
      final s = await testServices();
      final oldId = await addOne(s);
      final opener = await openSheet(tester, s);
      await typeAmount(tester, '9');
      await tester.enterText(find.byType(TextField).at(1), 'Kedai Contoh');
      await tester.ensureVisible(
        find.widgetWithText(ChoiceChip, 'Food & Dining'),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Food & Dining'));
      await tester.pumpAndSettle();
      // The shop's own default asks nothing.
      expect(find.byType(CheckboxListTile), findsNothing);
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Health'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Health'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      expect(
        find.text(
          'Only this payment is Health. Kedai Contoh stays Food & Dining.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();
      Future<String?> categoryOf(String id) async => (await (s.db.select(
        s.db.expenses,
      )..where((e) => e.id.equals(id))).getSingle()).categoryId;
      expect(await categoryOf(oldId), 'food');
      expect((opener.result as PaymentClosed).undo, null);
      expect(await s.merchants.categoryIdForMerchant('Kedai Contoh'), 'food');
      final newId = (await s.db.select(s.db.expenses).get())
          .singleWhere((e) => e.id != oldId)
          .id;
      expect(await categoryOf(newId), 'health');

      // An edit that leaves the category as it was asks nothing and keeps the default.
      await openSheet(tester, s, expenseId: newId);
      await tester.enterText(find.byType(TextField).first, '1200');
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsNothing);
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();
      expect(await categoryOf(newId), 'health');
      expect(await categoryOf(oldId), 'food');
      expect(await s.merchants.categoryIdForMerchant('Kedai Contoh'), 'food');
    },
  );

  testWidgets(
    'a recent shop chip fills the shop default, not its last one-off category',
    (tester) async {
      final s = await testServices();
      await addOne(s);
      await s.expenses.addManualExpense(
        amount: Decimal.parse('8.00'),
        merchant: 'Kedai Contoh',
        postTime: DateTime(2026, 11, 12, 9).millisecondsSinceEpoch,
        categoryId: 'health',
        type: TransactionType.withdraw,
        shop: ShopUpdate.none,
      );
      await openSheet(tester, s);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Kedai Contoh'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, 'Food & Dining'),
            )
            .selected,
        true,
      );
      expect(find.byType(CheckboxListTile), findsNothing);
    },
  );

  testWidgets('a new shop name on an edit learns the payment category', (
    tester,
  ) async {
    final s = await testServices();
    final id = await addOne(s);
    await openSheet(tester, s, expenseId: id);
    await tester.enterText(find.byType(TextField).at(1), 'Kedai Baru');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect(await s.merchants.categoryIdForMerchant('Kedai Baru'), 'food');
  });

  testWidgets(
    'Split with friends saves, then asks for the split of the new payment',
    (tester) async {
      final s = await testServices();
      await openSheet(tester, s);
      await typeAmount(tester, '20');
      expect(find.text('Save and split'), findsNothing);
      await tester.ensureVisible(find.text('Split with friends'));
      await tester.tap(find.text('Split with friends'));
      await tester.pump();
      await tester.tap(find.text('Save and split'));
      await tester.pumpAndSettle();
      final saved = (await s.db.select(s.db.expenses).get()).single;
      expect(
        tester
            .widget<SplitEditorScreen>(find.byType(SplitEditorScreen))
            .expenseId,
        saved.id,
      );
    },
  );

  for (final (side, label, balance, counted, hint) in [
    (
      'I owe them',
      'You owe Ali',
      YouPay(Decimal.parse('12.50')),
      null,
      'Counts as your spending now. When you pay Ali back, Koban asks, so it does not count twice.',
    ),
    (
      'They owe me',
      'Ali owes you',
      PaysYou(Decimal.parse('12.50')),
      Decimal.parse('0.00'),
      'Does not count as your spending',
    ),
  ]) {
    testWidgets('a new payment saves as a debt: $label', (tester) async {
      final s = await testServices();
      final opener = await openSheet(tester, s);
      await typeAmount(tester, '12.50');
      await tester.ensureVisible(find.text('Split with friends'));
      await tester.tap(find.text('Split with friends'));
      await tester.pump();
      await tester.ensureVisible(find.text('Add as a debt'));
      await tester.tap(find.text('Add as a debt'));
      await tester.pumpAndSettle();
      expect(saveOn(tester, 'Done'), false);
      await tester.tap(find.text(side));
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ali');
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text(label).hitTestable(), findsOneWidget);
      expect(find.text(hint), findsOneWidget);
      // The debt turned the split off.
      expect(find.text('Save and split'), findsNothing);
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();

      expect(
        (opener.result! as PaymentClosed).message,
        'Payment saved. $label RM 12.50',
      );
      final saved = (await s.db.select(s.db.expenses).get()).single;
      expect(saved.amount, Decimal.parse('12.50'));
      expect(saved.countedAmount, counted);
      final ali = (await tester.runAsync(() => s.people.watchPeople().first))!
          .single;
      expect((ali.person.name, ali.balance), ('Ali', balance));
      expect(
        (await s.splits.billForExpense(saved.id)) == null,
        counted == null,
      );
    });
  }

  testWidgets('a removed debt saves only the payment', (tester) async {
    final s = await testServices();
    await s.people.addPerson('Ali');
    await openSheet(tester, s);
    await typeAmount(tester, '8');
    await tester.ensureVisible(find.text('Add as a debt'));
    await tester.tap(find.text('Add as a debt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ali'));
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Remove the debt'));
    await tester.tap(find.byTooltip('Remove the debt'));
    await tester.pump();
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect((await s.db.select(s.db.expenses).get()).length, 1);
    expect(await s.db.select(s.db.owedItems).get(), isEmpty);
    expect(await s.db.select(s.db.splitDebts).get(), isEmpty);
  });

  testWidgets('Split on, then Receive, saves with no split editor', (
    tester,
  ) async {
    final s = await testServices();
    final opener = await openSheet(tester, s);
    await typeAmount(tester, '20');
    await tester.ensureVisible(find.text('Split with friends'));
    await tester.tap(find.text('Split with friends'));
    await tester.pump();
    await tester.ensureVisible(find.text('Received'));
    await tester.tap(find.text('Received'));
    await tester.pump();
    expect(find.text('Save payment'), findsOneWidget);
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect(find.byType(SplitEditorScreen), findsNothing);
    expect(opener.result, isA<PaymentClosed>());
  });

  testWidgets('Split with friends keeps the Undo for changed past payments', (
    tester,
  ) async {
    final s = await testServices();
    final oldId = await addOne(s);
    final opener = await openSheet(tester, s);
    await typeAmount(tester, '9');
    await tester.enterText(find.byType(TextField).at(1), 'Kedai Contoh');
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Health'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Health'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Split with friends'));
    await tester.tap(find.text('Split with friends'));
    await tester.pump();
    await tester.tap(find.text('Save and split'));
    await tester.pumpAndSettle();
    expect(find.byType(SplitEditorScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    final closed = opener.result as PaymentClosed;
    expect(
      closed.message,
      'Payment saved. 1 past Kedai Contoh payment now Health',
    );
    await closed.undo!.undo();
    final old = await (s.db.select(
      s.db.expenses,
    )..where((e) => e.id.equals(oldId))).getSingle();
    expect(old.categoryId, 'food');
  });

  testWidgets(
    'the category chips show six, More opens the full sheet, a pick moves the chip',
    (tester) async {
      final handle = tester.ensureSemantics();
      final s = await testServices();
      final id = await addOne(s);
      await openSheet(tester, s, expenseId: id);
      ChoiceChip chip(String n) =>
          tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, n));
      expect(find.text('Category'), findsOneWidget);
      for (final n in [
        'Bills & Utilities',
        'Entertainment',
        'Food & Dining',
        'Health',
        'Other',
        'Shopping',
      ]) {
        expect(find.widgetWithText(ChoiceChip, n), findsOneWidget);
      }
      expect(find.widgetWithText(ChoiceChip, 'Transport'), findsNothing);
      expect(chip('Food & Dining').selected, true);
      expect(chip('Health').selected, false);
      await tester.ensureVisible(find.text('More…'));
      await tester.tap(find.text('More…'));
      await tester.pumpAndSettle();
      Finder inSheet(String n) => find.widgetWithText(KobanRow, n);
      for (final n in [
        'Uncategorized',
        'Bills & Utilities',
        'Entertainment',
        'Health',
        'Other',
        'Shopping',
        'Transport',
      ]) {
        expect(inSheet(n), findsOneWidget);
      }
      expect(find.bySemanticsLabel(RegExp('Selected')), findsOneWidget);
      await tester.tap(inSheet('Transport'));
      await tester.pumpAndSettle();
      // The chosen category takes the last chip.
      expect(chip('Transport').selected, true);
      expect(find.widgetWithText(ChoiceChip, 'Shopping'), findsNothing);
      handle.dispose();
    },
  );

  testWidgets(
    'with the keyboard up, Save payment, the amount and the chips stay usable',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 2772);
      tester.view.devicePixelRatio = 1280 / 390;
      tester.view.viewInsets = const FakeViewPadding(bottom: 1000);
      addTearDown(tester.view.reset);
      final s = await testServices();
      await s.expenses.addManualExpense(
        amount: Decimal.parse('5.00'),
        merchant: 'Grab',
        postTime: DateTime(2026, 11, 5, 12).millisecondsSinceEpoch,
        categoryId: 'transport',
        notes: null,
        type: TransactionType.withdraw,
      );
      await openSheet(tester, s);
      expect(find.text('Save payment').hitTestable(), findsOneWidget);
      expect(amountField.hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('Food & Dining'));
      expect(find.text('Food & Dining').hitTestable(), findsOneWidget);
      await typeAmount(tester, '9');
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();
      expect(await countExpenses(s.db), 2);
    },
  );

  testWidgets('the Save payment label has the dark text color on gold', (
    tester,
  ) async {
    await openSheet(tester, await testServices());
    await typeAmount(tester, '5');
    await tester.pumpAndSettle();
    final label = find.text('Save payment');
    final color = tester
        .widget<RichText>(
          find.descendant(of: label, matching: find.byType(RichText)),
        )
        .text
        .style!
        .color;
    expect(color, Color(KobanColors.light.onGold));
  });

  testWidgets('an edit shows no recent shops', (tester) async {
    final s = await testServices();
    final id = await addOne(s);
    await openSheet(tester, s, expenseId: id);
    expect(find.text('Recent shops'), findsNothing);
  });

  testWidgets(
    'recent shops: four distinct chips, a tap fills Shop and its last category',
    (tester) async {
      final s = await testServices();
      Future<void> add(String shop, String? cat, int day) =>
          s.expenses.addManualExpense(
            amount: Decimal.parse('5.00'),
            merchant: shop,
            postTime: DateTime(2026, 11, day, 12).millisecondsSinceEpoch,
            categoryId: cat,
            notes: null,
            type: TransactionType.withdraw,
          );
      await add('Oldest Shop', 'other', 1);
      await add('Old Shop', 'other', 2);
      await add('Grab', 'transport', 5);
      await add('Mamak Corner', 'food', 8);
      await add('grab', 'transport', 9);
      await add('7-Eleven', 'shopping', 10);
      await openSheet(tester, s);
      expect(find.text('Recent shops'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '7-Eleven'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'grab'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Mamak Corner'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Old Shop'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Oldest Shop'), findsNothing);
      await tester.ensureVisible(
        find.widgetWithText(ChoiceChip, 'Mamak Corner'),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Mamak Corner'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
        'Mamak Corner',
      );
      expect(
        tester
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, 'Food & Dining'),
            )
            .selected,
        true,
      );
    },
  );

  testWidgets('the date picker offers no day after today', (tester) async {
    // A tall view: the chips leave no room for the Date row on the default one.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openSheet(tester, await testServices());
    await tester.tap(find.byIcon(Icons.calendar_month));
    await tester.pumpAndSettle();
    final picker = tester.widget<CalendarDatePicker>(
      find.byType(CalendarDatePicker),
    );
    expect(picker.lastDate, DateTime(2026, 11, 13));
    await tester.tap(find.text('12'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Thu, 12 Nov'), findsOneWidget);
  });

  testWidgets('Count in group totals does not show without groups', (
    tester,
  ) async {
    await openSheet(tester, await testServices());
    expect(find.text('Count in group totals'), findsNothing);
  });

  testWidgets(
    'Count in group totals shows for a spend when the person is in a group',
    (tester) async {
      final backend = FakeBackend();
      backend.on('POST', '/auth/v1/token', tokenReply);
      backend.on(
        'GET',
        '/rest/v1/profiles',
        (r) => jsonReply([
          {'alias': 'Ali'},
        ]),
      );
      backend.on('GET', '/rest/v1/join_requests', (r) => jsonReply([]));
      backend.on(
        'GET',
        '/rest/v1/groups',
        (r) => jsonReply([
          {
            'id': 'g1',
            'name': 'Makan Group',
            'code': 'GRP-AB12',
            'owner_id': 'user-1',
            'group_members': [
              {'user_id': 'user-1'},
            ],
          },
        ]),
      );
      backend.on('GET', '/rest/v1/removed_notices', (r) => jsonReply([]));
      final s = await testServices(
        http: backend.client,
        secrets: {
          'device_token': 'test-device-token',
          'group_session': storedSession,
        },
      );
      await s.online.groups.refresh();
      expect(s.inGroups.value, true);

      final handle = tester.ensureSemantics();
      await openSheet(tester, s);
      await typeAmount(tester, '8');
      final row = find.text('Count in group totals');
      final rowSemantics = find.widgetWithText(
        KobanRow,
        'Count in group totals',
      );
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      expect(
        find.text('Group members see this in your totals'),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(rowSemantics),
        isSemantics(hasToggledState: true, isToggled: true),
      );
      await tester.tap(row);
      await tester.pump();
      expect(
        find.text('Group members do not see this payment'),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(rowSemantics),
        isSemantics(hasToggledState: true, isToggled: false),
      );
      handle.dispose();
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();

      final saved = (await s.db.select(s.db.expenses).get()).single;
      expect(saved.privateToGroups, true);
    },
  );

  testWidgets(
    'the payment sheet meets the tap target guidelines and works at text scale 1.3',
    (tester) async {
      final handle = tester.ensureSemantics();
      final s = await testServices();
      final id = await addOne(s);
      await openSheet(tester, s, expenseId: id, textScale: 1.3);
      await tester.tap(amountField);
      await tester.pumpAndSettle();
      expect(tester.takeException(), null);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    },
  );

  testWidgets(
    'a new payment meets the guidelines and works at text scale 1.3',
    (tester) async {
      final handle = tester.ensureSemantics();
      await openSheet(tester, await testServices(), textScale: 1.3);
      expect(tester.takeException(), null);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    },
  );

  testWidgets('two fast taps on Save add one payment', (tester) async {
    final s = await testServices();
    await openSheet(tester, s);
    await typeAmount(tester, '7');
    final save = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Save payment'),
    );
    save.onPressed!();
    save.onPressed!();
    await tester.pumpAndSettle();
    expect(await countExpenses(s.db), 1);
  });

  testWidgets('Back during a save closes only the sheet, and the save lands', (
    tester,
  ) async {
    final base = await testServices();
    final gate = Completer<void>();
    final s = _GatedServices(base, gate);
    await openSheet(tester, s);
    await typeAmount(tester, '7');
    await tester.tap(find.text('Save payment'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 100));
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(Opener), findsOneWidget);
    expect(find.text('Open sheet'), findsOneWidget);
    expect(await countExpenses(s.db), 1);
  });

  testWidgets(
    'Back during a delete closes only the sheet, and the delete lands',
    (tester) async {
      final base = await testServices();
      final id = await addOne(base);
      final gate = Completer<void>();
      final s = _GatedServices(base, gate);
      await openSheet(tester, s, expenseId: id);
      await tester.tap(find.byTooltip('Delete payment'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 100));
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Open sheet'), findsOneWidget);
      expect(
        (await s.db.select(s.db.expenses).get()).single.status,
        ExpenseStatus.dismissed,
      );
    },
  );
}

/// Services whose repository holds each save and delete until [gate] completes.
class _GatedServices extends AppServices {
  _GatedServices(AppServices base, Completer<void> gate)
    : _gated = _GatedExpenses(base, gate),
      super(
        db: base.db,
        settings: base.settings,
        importResult: base.importResult,
        listener: base.listener,
        paymentApps: base.paymentApps,
        captureHost: base.captureHost,
        device: base.device,
        online: base.online,
        now: base.now,
      );

  final ExpenseRepository _gated;

  @override
  ExpenseRepository get expenses => _gated;
}

class _GatedExpenses extends ExpenseRepository {
  _GatedExpenses(AppServices base, this.gate)
    : super(
        base.db,
        categories: base.categories,
        merchants: base.merchants,
        splits: base.splits,
        now: base.now,
      );

  final Completer<void> gate;

  @override
  Future<({String id, Undoable? undo})> addManualExpense({
    required Decimal amount,
    String? merchant,
    required int postTime,
    String? categoryId,
    String? notes,
    required TransactionType type,
    bool privateToGroups = false,
    String currency = 'MYR',
    String? tripId,
    ShopUpdate shop = ShopUpdate.setDefaultAndPast,
  }) async {
    await gate.future;
    return super.addManualExpense(
      amount: amount,
      merchant: merchant,
      postTime: postTime,
      categoryId: categoryId,
      notes: notes,
      type: type,
      privateToGroups: privateToGroups,
      currency: currency,
      tripId: tripId,
      shop: shop,
    );
  }

  @override
  Future<Undoable?> dismissExpense(String id) async {
    await gate.future;
    return super.dismissExpense(id);
  }
}
