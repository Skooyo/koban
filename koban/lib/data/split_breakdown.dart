import 'package:decimal/decimal.dart';
import 'package:intl/intl.dart';

import '../rules/amount_formatter.dart';
import '../rules/split_math.dart';
import '../rules/text.dart';
import 'split_repository.dart';

/// What one person pays for in a split: each item with their part of it, then their part of
/// the service, tax and discount. [lines] add up to [total]. They are empty when the split has
/// no real items, such as one amount shared by everyone.
class PersonBreakdown {
  const PersonBreakdown({
    required this.id,
    required this.name,
    required this.lines,
    required this.total,
  });

  final String id;
  final String name;
  final List<(String, Decimal)> lines;
  final Decimal total;
}

/// Everyone who pays a part of [draft], the owner ("Me") first. Every item needs a person.
List<PersonBreakdown> breakdownOf(SplitDraft draft) {
  final c = draft.charges;
  final shares = SplitMath.shares([
    for (final i in draft.items)
      SplitItemInput(price: i.price, sharedBy: i.sharedBy),
  ], c);
  final names = {meId: 'Me', for (final p in draft.people) p.id: p.name};
  final itemized = draft.items.any((i) => !isMadeItem(i.name, draft.merchant));
  final charges = [
    if (c.serviceCharge.sign != 0) 'service',
    if (c.tax.sign != 0) 'tax',
    if (c.discount.sign != 0) 'discount',
  ];
  final extraLabel = charges.isEmpty
      ? 'Rounding'
      : toBeginningOfSentenceCase(joinNames(charges));

  PersonBreakdown of(String id) {
    final total = shares[id]!;
    final lines = [
      if (itemized)
        for (final i in draft.items)
          if (i.sharedBy.contains(id))
            (
              [
                if (i.quantity > 1) '${i.quantity} ×',
                i.name,
                if (i.sharedBy.length > 1) '(shared by ${i.sharedBy.length})',
              ].join(' '),
              AmountFormatter.toMoney(
                (i.price / Decimal.fromInt(i.sharedBy.length)).toDecimal(
                  scaleOnInfinitePrecision: 10,
                ),
              ),
            ),
    ];
    // The rest of the share, so the lines always add up to what the person pays.
    final extra = lines.fold(total, (left, l) => left - l.$2);
    return PersonBreakdown(
      id: id,
      name: names[id] ?? id,
      lines: [...lines, if (itemized && extra.sign != 0) (extraLabel, extra)],
      total: total,
    );
  }

  return [
    for (final id in {meId, ...shares.keys})
      if (of(id) case final p when p.total.sign != 0 || p.lines.isNotEmpty) p,
  ];
}

/// The whole split as text to send: the shop, the date, what each person had, and the total.
String breakdownText(SplitDraft draft) {
  final people = breakdownOf(draft);
  final date = DateFormat(
    'd MMM yyyy',
    'en_US',
  ).format(DateTime.fromMillisecondsSinceEpoch(draft.billTime));
  final total = people.fold(Decimal.zero, (sum, p) => sum + p.total);
  // With items, an empty line keeps the people apart.
  final gap = people.any((p) => p.lines.isNotEmpty) ? '\n\n' : '\n';
  return [
    '${draft.merchant ?? 'Bill'}, $date',
    for (final p in people)
      [
        '${p.name}: RM ${AmountFormatter.formatGrouped(p.total)}',
        for (final (label, amount) in p.lines)
          '• $label ${AmountFormatter.formatGrouped(amount)}',
      ].join('\n'),
    'Total: RM ${AmountFormatter.formatGrouped(total)}',
  ].join(gap);
}
