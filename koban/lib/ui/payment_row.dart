import 'package:decimal/decimal.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/trip_repository.dart';
import '../rules/amount_formatter.dart';
import '../rules/subscription_rules.dart';
import '../rules/types.dart';
import '../theme/koban_theme.dart';
import 'date_labels.dart';
import 'kit.dart';
import 'money.dart';

Decimal _effective(Expense e) => e.countedAmount ?? e.amount;

/// One transaction as a row for a [ListGroup]. A tap on the row edits it.
class ExpenseListCard extends StatelessWidget {
  const ExpenseListCard({
    super.key,
    required this.expense,
    required this.categoryName,
    required this.onEdit,
    this.showConfidence = false,
    this.timePattern = 'HH:mm',
    this.subscription,
    this.trip,
    this.showTrip = true,
  });

  final Expense expense;
  final String? categoryName;
  final VoidCallback onEdit;
  final bool showConfidence;
  final String timePattern;

  /// How often the shop charges, when the payment belongs to a subscription. It adds
  /// "Monthly" or "Yearly" with a repeat icon at the start of the subtitle.
  final SubscriptionPeriod? subscription;

  /// The trip the payment counts in, or null for the month. A foreign amount gets its ringgit under it.
  final Trip? trip;

  /// True adds the name of [trip] to the subtitle.
  final bool showTrip;

  @override
  Widget build(BuildContext context) {
    final e = expense;
    final scheme = Theme.of(context).colorScheme;
    final time = DateFormat(
      timePattern,
      'en_US',
    ).format(DateTime.fromMillisecondsSinceEpoch(e.notificationPostTime));
    final merchant = e.merchant != null && e.merchant!.trim().isNotEmpty
        ? e.merchant!
        : 'Unknown shop';
    final counted = e.countedAmount;
    final isRepayment =
        e.transactionType == TransactionType.receive && counted == Decimal.zero;
    final partlyCounted =
        e.transactionType == TransactionType.withdraw &&
        counted != null &&
        counted != e.amount;
    final signed = isRepayment
        ? e.amount
        : e.transactionType == TransactionType.receive
        ? -e.amount
        : _effective(e);
    final info = [
      [time, ?categoryName, if (showTrip) ?trip?.title].join(' · '),
      if (isRepayment)
        'Repayment'
      else if (partlyCounted)
        'paid ${AmountFormatter.withSymbol(e.amount, e.currency)}',
    ];
    final notes = e.notes != null && e.notes!.trim().isNotEmpty
        ? e.notes!
        : null;
    final subtitle = [...info, ?notes].join('\n');
    final amount = MoneyAmount(
      amount: signed,
      currency: e.currency,
      style: weighted(Theme.of(context).textTheme.titleMedium!, 700),
      color: isRepayment ? scheme.onSurfaceVariant : scheme.onSurface,
    );
    final inRinggit = e.currency != 'MYR'
        ? trip?.toRinggit(signed.abs(), e.currency)
        : null;

    return KobanRow(
      title: merchant,
      subtitle: subscription == null ? subtitle : ' · $subtitle',
      subtitleLead: subscription == null
          ? null
          : _subscriptionLead(context, subscription!),
      leading: CategoryBadge(e.categoryId),
      trailing: inRinggit == null
          ? amount
          : Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                amount,
                Text(
                  rm(inRinggit),
                  style: tabular(Theme.of(context).textTheme.bodySmall!)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
      titleSuffix: showConfidence && e.confidence != ParseConfidence.high
          ? _CheckBadge(
              e.confidence == ParseConfidence.low
                  ? 'Check amount'
                  : 'Check shop',
            )
          : null,
      onTap: onEdit,
      onTapLabel: 'Edit',
      // The info lines always show. The notes get at most 2 lines.
      subtitleMaxLines: info.length + 2,
    );
  }
}

/// The repeat icon and "Monthly" or "Yearly", in gold text, to put in front of a subtitle.
InlineSpan _subscriptionLead(BuildContext context, SubscriptionPeriod period) {
  final style = Theme.of(context).textTheme.bodyMedium!;
  final color = MoneyColors.of(context).goldText;
  return TextSpan(
    children: [
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Icon(Icons.repeat, size: 14, color: color),
        ),
      ),
      TextSpan(
        text: period == SubscriptionPeriod.monthly ? 'Monthly' : 'Yearly',
        style: weighted(style, 700).copyWith(color: color),
      ),
    ],
  );
}

/// A small "Check" tag for a payment whose amount or shop the parser was unsure about.
class _CheckBadge extends StatelessWidget {
  const _CheckBadge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final review = MoneyColors.of(context).review;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: review),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: Theme.of(context).textTheme.labelSmall!.copyWith(color: review),
      ),
    );
  }
}

/// The transactions under one heading per day, each day in one [ListGroup].
/// [expenses] must be sorted newest first.
///
/// A payment that is in a trip does not count in the total of its day, because the month totals
/// leave it out too. On the page of a trip, [tripPage] counts them, in ringgit.
List<Widget> expensesByDay({
  required List<Expense> expenses,
  required String? Function(Expense) categoryName,
  required void Function(Expense) onEdit,
  required DateTime now,
  SubscriptionPeriod? Function(Expense)? subscriptionOf,
  Trip? Function(Expense)? tripOf,
  bool tripPage = false,
}) {
  final days = <String, List<Expense>>{};
  final dayKey = DateFormat('yyyyMMdd', 'en_US');
  for (final e in expenses) {
    final key = dayKey.format(
      DateTime.fromMillisecondsSinceEpoch(e.notificationPostTime),
    );
    days.putIfAbsent(key, () => []).add(e);
  }
  return [
    for (final MapEntry(:key, value: dayExpenses) in days.entries)
      Padding(
        key: ValueKey('day-$key'),
        padding: const EdgeInsets.only(top: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DayHeader(
              expenses: dayExpenses,
              now: now,
              valueOf: (e) => tripPage
                  ? tripOf!(e)!.toRinggit(_effective(e), e.currency)
                  : e.tripId != null
                  ? Decimal.zero
                  : _effective(e),
            ),
            ListGroup(
              children: [
                for (final e in dayExpenses)
                  ExpenseListCard(
                    key: ValueKey(e.id),
                    expense: e,
                    categoryName: categoryName(e),
                    onEdit: () => onEdit(e),
                    showConfidence: true,
                    subscription: subscriptionOf?.call(e),
                    trip: tripOf?.call(e),
                    showTrip: !tripPage,
                  ),
              ],
            ),
          ],
        ),
      ),
  ];
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.expenses,
    required this.now,
    required this.valueOf,
  });

  final List<Expense> expenses;
  final DateTime now;

  /// What a payment adds to the total of the day, in ringgit.
  final Decimal Function(Expense) valueOf;

  @override
  Widget build(BuildContext context) {
    final spent = expenses.fold(
      Decimal.zero,
      (sum, e) =>
          e.transactionType == TransactionType.receive ? sum : sum + valueOf(e),
    );
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: SectionHeading(
              dayHeaderLabel(expenses.first.notificationPostTime, now),
            ),
          ),
          MoneyAmount(
            amount: spent,
            style: theme.textTheme.labelLarge!,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}
