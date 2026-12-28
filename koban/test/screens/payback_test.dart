import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/data/database.dart';
import 'package:koban/rules/people_math.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/screens/check/check_payments_screen.dart';

import '../support/harness.dart';

final day = DateTime(2026, 11, 13, 12).millisecondsSinceEpoch;
const dayMs = 24 * 60 * 60 * 1000;

Decimal d(String v) => Decimal.parse(v);

/// The owner owes [name] RM 20.00 for a lunch.
Future<String> owe(AppServices s, String name) async {
  final id = await s.people.addPerson(name);
  await s.people.addOwedItem(id, 'Lunch', d('20'), day);
  return id;
}

/// A payment that Koban read from a notification and that the owner saved.
Future<void> spend(
  AppServices s,
  String? shop, {
  String raw = 'You spent money',
  String amount = '20',
  int? time,
}) => s.expenses.saveConfirmed(
  PendingPayment(
    id: 'card',
    amount: d(amount),
    currency: 'MYR',
    merchant: shop,
    transactionType: TransactionType.withdraw,
    sourcePackage: 'com.example.bank',
    rawNotificationText: raw,
    notificationPostTime: time ?? day + 2 * dayMs,
    dedupKey: 'key $shop $raw',
    format: CaptureFormat.known,
    likelyPromotion: false,
    createdAt: day,
    edited: false,
    directionUnclear: false,
  ),
);

Future<(Decimal?, DebtStatus)> state(AppServices s) async => (
  (await s.db.select(s.db.expenses).get()).single.countedAmount,
  (await s.db.select(s.db.owedItems).get()).single.status,
);

Future<List<String>> asked(AppServices s) async => [
  for (final p in await s.people.watchPaybacks().first) p.person.name,
];

void main() {
  Future<AppServices> openCheck(WidgetTester tester) async {
    final s = await testServices();
    await owe(s, 'Ali');
    await spend(s, 'ALI BIN ABU');
    await pumpKoban(tester, s);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Did you pay Ali back?'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckPaymentsScreen), findsOneWidget);
    return s;
  }

  testWidgets('a payback changes nothing before a yes, and Undo takes it back', (
    tester,
  ) async {
    final s = await openCheck(tester);
    expect(find.text('Did you pay Ali back?'), findsOneWidget);
    expect(
      find.text(
        'Yes marks Lunch as paid and takes this payment out of your spending.',
      ),
      findsOneWidget,
    );
    expect(await state(s), (null, DebtStatus.open));

    await tester.tap(find.text('Yes'));
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.text('Paid Ali back'), findsOneWidget);
    expect(await state(s), (d('0.00'), DebtStatus.paid));
    // Nothing is left to check, so the page closed. The Undo shows on Home.
    expect(find.byType(CheckPaymentsScreen), findsNothing);
    expect(find.text('Did you pay Ali back?'), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(await state(s), (null, DebtStatus.open));
    expect(find.text('Did you pay Ali back?'), findsOneWidget);
  });

  testWidgets('a no keeps the spending and the debt, and asks no more', (
    tester,
  ) async {
    final s = await openCheck(tester);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(find.text('Did you pay Ali back?'), findsNothing);
    expect(await state(s), (null, DebtStatus.open));
  });

  for (final settle in [false, true]) {
    testWidgets(
      'money that came in asks on Home too${settle ? ', also when it settles both sides' : ''}',
      (tester) async {
        final s = await testServices();
        final ali = await s.people.addPerson('Ali');
        await s.people.addOwedToMe(ali, 'Dinner', d(settle ? '25' : '20'), day);
        if (settle) await s.people.addOwedItem(ali, 'Coffee', d('5'), day);
        await s.expenses.addManualExpense(
          amount: d('20'),
          merchant: 'ALI BIN ABU',
          postTime: day + dayMs,
          type: TransactionType.receive,
        );
        Future<(DebtStatus, Decimal?)> now() async => (
          (await s.db.select(s.db.splitDebts).get()).single.status,
          (await s.db.select(s.db.expenses).get()).single.countedAmount,
        );
        final question = find.text('Did Ali pay you back?');
        await pumpKoban(tester, s);
        await tester.pumpAndSettle();
        await tester.tap(question);
        await tester.pumpAndSettle();
        expect(
          find.text(
            settle
                ? 'Yes settles everything with Ali.'
                : 'Yes marks Dinner as paid.',
          ),
          findsOneWidget,
        );
        expect(await now(), (DebtStatus.open, null));

        await tester.tap(find.text('No'));
        await tester.pumpAndSettle();
        expect(question, findsNothing);
        expect(await now(), (DebtStatus.open, null));
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();

        await tester.tap(question);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes'));
        await tester.pumpAndSettle();
        expect(find.text('Ali paid you back'), findsOneWidget);
        expect(question, findsNothing);
        expect(await now(), (DebtStatus.paid, d('0.00')));
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(question, findsOneWidget);
        expect(await now(), (DebtStatus.open, null));
      },
    );
  }

  group('Koban asks', () {
    test('for a transfer to a name it does not know', () async {
      final s = await testServices();
      await owe(s, 'Ah Boy');
      await spend(
        s,
        'TAN WEI MING',
        raw: 'You have transferred RM 20.00 to TAN WEI MING',
      );
      expect(await asked(s), ['Ah Boy']);
    });

    test('about the person that the payment names', () async {
      final s = await testServices();
      await owe(s, 'Ali');
      await owe(s, 'Farah');
      await spend(s, 'NUR FARAH BINTI OMAR');
      expect(await asked(s), ['Farah']);
    });

    test('when the payment is the difference of both sides, and a yes settles both', () async {
      final s = await testServices();
      final ali = await owe(s, 'Ali');
      await s.people.addOwedToMe(ali, 'Coffee', d('5'), day);
      await spend(s, 'ALI BIN ABU', amount: '15');
      final payback = (await s.people.watchPaybacks().first).single;
      expect(payback.settlesAll, true);
      await s.people.answerPayback(payback, yes: true);
      final person = (await s.people.watchPeople().first).single;
      expect(person.balance, const AllPaid());
      expect((await state(s)).$1, d('0.00'));
    });
  });

  group('Koban does not ask', () {
    test('for a shop that costs the same', () async {
      final s = await testServices();
      await owe(s, 'Ali');
      await spend(s, 'KEDAI CONTOH');
      expect(await asked(s), <String>[]);
    });

    test('when two people fit and the payment names none', () async {
      final s = await testServices();
      await owe(s, 'Ali');
      await owe(s, 'Farah');
      await spend(s, null);
      expect(await asked(s), <String>[]);
    });

    test('for another amount, or a payment from before the debt', () async {
      final s = await testServices();
      await owe(s, 'Ali');
      await spend(s, 'ALI BIN ABU', amount: '19');
      await spend(s, 'ALI B ABU', time: day - 2 * dayMs);
      expect(await asked(s), <String>[]);
    });

    test('any more after the payment changed', () async {
      final s = await testServices();
      await owe(s, 'Ali');
      await spend(s, 'ALI BIN ABU');
      final payback = (await s.people.watchPaybacks().first).single;
      final e = payback.expense;
      await s.expenses.updateExpense(
        e.id,
        amount: d('25'),
        merchant: e.merchant,
        postTime: e.notificationPostTime,
        type: e.transactionType,
      );
      expect(await asked(s), <String>[]);
      expect(await s.people.answerPayback(payback, yes: true), null);
      expect(await state(s), (null, DebtStatus.open));
    });
  });
}
