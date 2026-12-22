import 'package:decimal/decimal.dart';

import '../data/budget_repository.dart';
import '../data/database.dart';
import '../data/settings_store.dart';
import '../data/split_repository.dart';
import '../device/device_control.dart';
import '../rules/amount_formatter.dart';
import '../rules/people_math.dart';
import '../rules/periods.dart';
import '../screens/person/person_dialogs.dart' show personDate;

/// The tag of the evening message. A new evening replaces the message of the last one.
const eveningTag = 'evening';

/// "Kedai Contoh, RM 14.00", or only the amount when the shop is not known.
String paymentLine(PendingPayment p) {
  final amount = AmountFormatter.withSymbol(p.amount, p.currency);
  final shop = (p.merchant ?? '').trim();
  return shop.isEmpty ? amount : '$shop, $amount';
}

/// Writes the one message of an evening. It reads the database when the alarm goes off,
/// so the text is never old.
///
/// At most one message: the month summary on the 1st, then the week summary on Sunday, then the
/// money people owe on Saturday, then the payments that wait. A summary also says how many wait.
class EveningMessages {
  EveningMessages(
    this._db, {
    required this._splits,
    required this._budgets,
    required this._now,
  });

  final KobanDatabase _db;
  final SplitRepository _splits;
  final BudgetRepository _budgets;
  final DateTime Function() _now;

  /// How many payments or debts one message lists.
  static const _listed = 5;

  /// A debt younger than this is not old enough for a message.
  static const _owedDays = 7;

  /// The message of this evening with only the kinds in [on], or null when there is nothing to say.
  Future<KobanNotice?> compose(Set<KobanAlert> on) async {
    final now = _now();
    final waiting = on.contains(KobanAlert.check)
        ? await _db.observePending().get()
        : const <PendingPayment>[];
    final stillWaiting = switch (waiting.length) {
      0 => const <String>[],
      1 => const ['1 payment still to check.'],
      final n => ['$n payments still to check.'],
    };
    KobanNotice? summary;
    if (now.day == 1 && on.contains(KobanAlert.month)) {
      summary = await _month(now, stillWaiting);
    }
    if (now.weekday == DateTime.sunday && on.contains(KobanAlert.week)) {
      summary ??= await _week(now, stillWaiting);
    }
    if (now.weekday == DateTime.saturday && on.contains(KobanAlert.owed)) {
      summary ??= await _owed(now, stillWaiting);
    }
    return summary ?? (waiting.isEmpty ? null : _check(waiting));
  }

  KobanNotice _check(List<PendingPayment> waiting) => KobanNotice(
    channel: NoticeChannel.check,
    tag: eveningTag,
    title: waiting.length == 1
        ? '1 payment to check'
        : '${waiting.length} payments to check',
    lines: _list([for (final p in waiting) paymentLine(p)]),
    target: 'check:',
  );

  static List<String> _list(List<String> lines) => lines.length <= _listed
      ? lines
      : [...lines.take(_listed), 'and ${lines.length - _listed} more'];

  Future<KobanNotice?> _month(DateTime now, List<String> stillWaiting) async {
    final month = YearMonth(now.year, now.month).plusMonths(-1);
    final before = month.plusMonths(-1);
    final spent = await _spentIn(month);
    if (spent <= Decimal.zero) return null;
    final over = [
      for (final b in (await _budgets.getMonth(month)).items)
        if (b.over > Decimal.zero) b,
    ];
    final name = _monthName(month);
    return KobanNotice(
      channel: NoticeChannel.month,
      tag: eveningTag,
      title: '$name: ${_rm(spent)} spent',
      lines: [
        ..._compare(spent, await _spentIn(before), _monthName(before)),
        if (over.length == 1)
          '${over.single.category.name} went ${_rm(over.single.over)} over its limit.',
        if (over.length > 1) '${over.length} categories went over their limit.',
        ...stillWaiting,
      ],
      lockTitle: 'Your $name summary',
      target: 'spending:$month',
    );
  }

  Future<KobanNotice?> _week(DateTime now, List<String> stillWaiting) async {
    final (start, end) = PeriodCalculator.range(
      SpendingPeriod.week,
      anchor: now,
    );
    final spent = await _spent(start, end);
    if (spent <= Decimal.zero) return null;
    final (lastStart, lastEnd) = PeriodCalculator.range(
      SpendingPeriod.week,
      anchor: DateTime(now.year, now.month, now.day - 7),
    );
    final top = (await _db.totalsByCategory(start, end).get()).first;
    final category = top.categoryId == null
        ? null
        : await _db.categoryById(top.categoryId!).getSingleOrNull();
    final monday = DateTime.fromMillisecondsSinceEpoch(start);
    final month = YearMonth(now.year, now.month);
    return KobanNotice(
      channel: NoticeChannel.week,
      tag: eveningTag,
      title: '${_rm(spent)} spent this week',
      lines: [
        ..._compare(spent, await _spent(lastStart, lastEnd), 'last week'),
        if (category != null) 'Most on ${category.name}, ${_rm(top.total)}.',
        ...stillWaiting,
      ],
      lockTitle: 'Your week summary',
      // Activity cuts a week at the end of the month, so the total of such a week would not be the
      // total here. Then the tap shows the month.
      target: monday.month == now.month
          ? 'spending:$month/$start'
          : 'spending:$month',
    );
  }

  Future<KobanNotice?> _owed(DateTime now, List<String> stillWaiting) async {
    final oldest = DateTime(
      now.year,
      now.month,
      now.day - _owedDays,
      now.hour,
    ).millisecondsSinceEpoch;
    final debts = <String, List<OpenDebtView>>{};
    for (final v in await _splits.watchOpenDebts().first) {
      (debts[v.debt.personId] ??= []).add(v);
    }
    final iOwe = <String, List<Decimal>>{};
    for (final i in await _db.allOpenOwedItems().get()) {
      (iOwe[i.personId] ??= []).add(i.amount);
    }
    final due = <(String, String, Decimal, List<OpenDebtView>)>[
      for (final person in await _db.allPeople().get())
        if (debts[person.id] case final open?
            when open.any((v) => v.billTime <= oldest))
          if (PeopleMath.balance([
                for (final v in open) v.debt.amount,
              ], iOwe[person.id] ?? const [])
              case PaysYou(:final amount))
            (person.id, person.name, amount, open),
    ];
    if (due.isEmpty) return null;
    final one = due.length == 1 ? due.single : null;
    return KobanNotice(
      channel: NoticeChannel.owed,
      tag: eveningTag,
      title: one != null
          ? '${one.$2} owes you ${_rm(one.$3)}'
          : '${due.length} people owe you '
                '${_rm(due.fold(Decimal.zero, (sum, d) => sum + d.$3))}',
      lines: [
        if (one != null)
          ..._list([
            for (final v in one.$4)
              '${v.billMerchant ?? 'Split'}, ${personDate(v.billTime)}: '
                  '${_rm(v.debt.amount)}',
          ])
        else
          ..._list([for (final d in due) '${d.$2}, ${_rm(d.$3)}']),
        ...stillWaiting,
      ],
      lockTitle: 'Money people owe you',
      target: one != null ? 'person:${one.$1}' : 'people:',
      buttons: [
        if (one != null) NoticeButton.open('Send reminder', 'remind:${one.$1}'),
      ],
    );
  }

  Future<Decimal> _spentIn(YearMonth m) {
    final (start, end) = PeriodCalculator.rangeForMonth(m.year, m.month - 1);
    return _spent(start, end);
  }

  /// The total that Activity shows: without trips, received money and other shares.
  Future<Decimal> _spent(int start, int end) =>
      _db.totalForRangeOnce(start, end).getSingle();

  /// "RM 58.00 less than last week." Nothing when there is nothing to compare with.
  static List<String> _compare(Decimal spent, Decimal before, String name) {
    if (before <= Decimal.zero) return const [];
    final diff = spent - before;
    return [
      if (diff == Decimal.zero)
        'The same as $name.'
      else
        '${_rm(diff.abs())} ${diff > Decimal.zero ? 'more' : 'less'} than $name.',
    ];
  }

  static String _monthName(YearMonth m) => MonthNav.label(m).split(' ').first;

  static String _rm(Decimal v) => AmountFormatter.withSymbol(v, 'MYR');
}
