import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../theme/koban_theme.dart';
import 'money.dart';

/// The budget of one category: a bar, "RM 452.80 of RM 500.00" and "RM 47.20 left" or "RM 12.00 over".
class BudgetLines extends StatelessWidget {
  const BudgetLines({
    super.key,
    required this.spent,
    required this.limit,
    required this.color,
  });

  final Decimal spent;
  final Decimal limit;

  /// The bar color under 80% of the limit: the color of the category.
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.bodyMedium!;
    final warn = MoneyColors.of(context).warn;
    final state = BudgetState.of(spent, limit);
    final (barColor, noteColor) = switch (state) {
      BudgetState.under => (color, scheme.onSurfaceVariant),
      BudgetState.warn => (warn, warn),
      BudgetState.over => (scheme.error, scheme.error),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: ExcludeSemantics(
            child: RelativeBar(
              total: spent,
              max: limit,
              color: barColor,
              height: 6,
            ),
          ),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [
            Text(
              '${rm(spent)} of ${rm(limit)}',
              style: style.copyWith(color: scheme.onSurfaceVariant),
            ),
            Text(
              state == BudgetState.over
                  ? '${rm(spent - limit)} over'
                  : '${rm(limit - spent)} left',
              style: weighted(
                style,
                state == BudgetState.under ? 500 : 800,
              ).copyWith(color: noteColor),
            ),
          ],
        ),
      ],
    );
  }
}
