import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/trip_repository.dart';
import '../rules/periods.dart';
import '../theme/koban_theme.dart';

/// The choice where a payment counts: a trip, or the month of the payment.
class CountsIn extends StatelessWidget {
  const CountsIn({
    super.key,
    required this.trips,
    required this.selected,
    required this.postTime,
    required this.onPick,
    this.monthAllowed = true,
  });

  final List<Trip> trips;

  /// Null is the month, or no choice yet when [monthAllowed] is false.
  final Trip? selected;
  final int postTime;

  /// Gets the id of the trip, or [monthChoice].
  final ValueChanged<String> onPick;

  /// False for a foreign payment that has no rate yet: only a trip can take it.
  final bool monthAllowed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = DateTime.fromMillisecondsSinceEpoch(postTime);
    final month = MonthNav.label(YearMonth(d.year, d.month)).split(' ').first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text('Counts in', style: weighted(theme.textTheme.titleSmall!, 700)),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in trips)
              ChoiceChip(
                label: Text(t.title),
                showCheckmark: false,
                selected: t.id == selected?.id,
                onSelected: (_) => onPick(t.id),
              ),
            if (monthAllowed)
              ChoiceChip(
                label: Text(month),
                showCheckmark: false,
                selected: selected == null,
                onSelected: (_) => onPick(monthChoice),
              ),
          ],
        ),
        Text(
          selected != null
              ? 'In the trip. Not in your $month total or budgets.'
              : monthAllowed
              ? 'In $month, not in the trip.'
              : 'Choose the trip of this payment.',
          style: theme.textTheme.bodyMedium!.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
