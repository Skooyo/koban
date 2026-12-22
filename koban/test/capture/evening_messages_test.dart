import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/capture/evening_messages.dart';
import 'package:koban/data/budget_repository.dart';
import 'package:koban/data/settings_store.dart';
import 'package:koban/device/device_control.dart';
import 'package:koban/rules/types.dart';

import '../screens/check_payments_view_model_test.dart' show addCard;
import '../support/harness.dart';

Decimal d(String s) => Decimal.parse(s);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppServices s;

  /// 2026-12-22 is a Tuesday, 26 a Saturday, 27 a Sunday. 2027-01-01 is a Friday.
  Future<KobanNotice?> evening(
    int year,
    int month,
    int day, {
    Set<KobanAlert>? on,
  }) => EveningMessages(
    s.db,
    splits: s.splits,
    budgets: s.budgets,
    now: () => DateTime(year, month, day, 21),
  ).compose(on ?? KobanAlert.values.toSet());

  Future<void> spend(
    String amount,
    int year,
    int month,
    int day, {
    String category = 'food',
  }) => s.expenses.addManualExpense(
    amount: d(amount),
    // A shop has one category, so each category has its own shop here.
    merchant: 'Kedai $category',
    postTime: DateTime(year, month, day, 12).millisecondsSinceEpoch,
    categoryId: category,
    notes: null,
    type: TransactionType.withdraw,
  );

  Future<void> wait(int n) async {
    for (var i = 1; i <= n; i++) {
      await addCard(
        s,
        order: i,
        amount: '$i.00',
        merchant: 'Kedai $i',
        rawText: 'Payment $i',
      );
    }
  }

  int day(int month, int day) =>
      DateTime(2026, month, day, 12).millisecondsSinceEpoch;

  setUp(() async => s = await testServices(now: DateTime(2026, 12, 22, 21)));

  test('a normal evening lists the first 5 waiting payments, and says nothing '
      'when none waits or the switch is off', () async {
    expect(await evening(2026, 12, 22), isNull);
    await wait(7);
    final n = (await evening(2026, 12, 22))!;
    expect(n.title, '7 payments to check');
    expect(n.lines, [
      'Kedai 1, RM 1.00',
      'Kedai 2, RM 2.00',
      'Kedai 3, RM 3.00',
      'Kedai 4, RM 4.00',
      'Kedai 5, RM 5.00',
      'and 2 more',
    ]);
    expect((n.channel, n.target), (NoticeChannel.check, 'check:'));
    expect(await evening(2026, 12, 22, on: {KobanAlert.week}), isNull);
  });

  test('Saturday names a debt older than 7 days with Send reminder, and falls '
      'back to the payments when every debt is new', () async {
    await wait(1);
    final ali = await s.people.addPerson('Ali');
    await s.people.addOwedToMe(ali, 'Nasi', d('14'), day(12, 20));
    expect((await evening(2026, 12, 26))!.title, '1 payment to check');

    await s.people.addOwedToMe(ali, 'Teh', d('21'), day(12, 19));
    await s.people.addOwedItem(ali, 'Petrol', d('5'), day(12, 1));
    final one = (await evening(2026, 12, 26))!;
    expect(one.title, 'Ali owes you RM 30.00');
    expect(one.lines, [
      'Teh, 19 Dec: RM 21.00',
      'Nasi, 20 Dec: RM 14.00',
      '1 payment still to check.',
    ]);
    expect(one.target, 'person:$ali');
    expect(
      [for (final b in one.buttons) (b.label, b.target)],
      [('Send reminder', 'remind:$ali')],
    );

    final mei = await s.people.addPerson('Mei');
    await s.people.addOwedToMe(mei, 'Lunch', d('45.50'), day(11, 13));
    final two = (await evening(2026, 12, 26))!;
    expect(two.title, '2 people owe you RM 75.50');
    expect(two.lines.take(2).toSet(), {'Ali, RM 30.00', 'Mei, RM 45.50'});
    expect((two.target, two.buttons.length), ('people:', 0));

    // Another day of the week does not name them.
    expect((await evening(2026, 12, 22))!.channel, NoticeChannel.check);
  });

  test('Sunday sums the week against the last one', () async {
    await spend('100', 2026, 12, 21);
    await spend('60', 2026, 12, 27, category: 'transport');
    await spend('210', 2026, 12, 20);
    await wait(2);
    final n = (await evening(2026, 12, 27))!;
    expect(n.title, 'RM 160.00 spent this week');
    expect(n.lines, [
      'RM 50.00 less than last week.',
      'Most on Food & Dining, RM 100.00.',
      '2 payments still to check.',
    ]);
    expect(
      n.target,
      'spending:2026-12/${DateTime(2026, 12, 21).millisecondsSinceEpoch}',
    );
    expect(n.lockTitle, 'Your week summary');
  });

  test(
    'a week over two months opens the month, because Activity cuts the week',
    () async {
      await spend('10', 2026, 12, 31);
      final n = (await evening(2027, 1, 3))!;
      expect(n.title, 'RM 10.00 spent this week');
      expect(n.target, 'spending:2027-01');
    },
  );

  test(
    'the 1st sums last month and goes before the week and the debts',
    () async {
      // The limits count from the month in which the owner sets them.
      final october = BudgetRepository(s.db, now: () => DateTime(2026, 10, 5));
      await october.setLimit('food', d('80'));
      await spend('115', 2026, 10, 3);
      await spend('95', 2026, 9, 3);
      await spend('30', 2026, 11, 1);
      // 1 Nov 2026 is a Sunday.
      final n = (await evening(2026, 11, 1))!;
      expect(n.title, 'October: RM 115.00 spent');
      expect(n.lines, [
        'RM 20.00 more than September.',
        'Food & Dining went RM 35.00 over its limit.',
      ]);
      expect((n.channel, n.target), (NoticeChannel.month, 'spending:2026-10'));

      // With the month off, or a month with no spending, the week comes.
      final rest = KobanAlert.values.toSet()..remove(KobanAlert.month);
      expect(
        (await evening(2026, 11, 1, on: rest))!.channel,
        NoticeChannel.week,
      );
    },
  );
}
