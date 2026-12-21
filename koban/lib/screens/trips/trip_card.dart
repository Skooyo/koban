import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/trip_repository.dart';
import '../../theme/koban_theme.dart';
import '../../theme/tokens.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';
import '../activity/activity_screen.dart' show ByCategoryList;
import 'trip_text.dart';

/// The total of a trip in ringgit, what was paid in each currency, and the categories.
/// Home shows it on the days of the trip. The page of the trip shows it always.
class TripCard extends StatelessWidget {
  const TripCard({
    super.key,
    required this.summary,
    required this.label,
    required this.now,
    required this.onPick,
    this.selected,
    this.onOpen,
    this.spentToday,
  });

  final TripSummary summary;
  final String label;
  final DateTime now;

  /// Gets the category id, as [ByCategoryList] gives it.
  final ValueChanged<String> onPick;
  final String? selected;

  /// Opens the page of the trip. Null on that page.
  final VoidCallback? onOpen;

  /// Null hides the line.
  final Decimal? spentToday;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);
    final today = spentToday;
    final body = Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: muted)),
              const SizedBox(width: 8),
              Text(
                tripProgress(summary.trip, now),
                style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: MoneyText(
              rm(summary.total),
              style: text.displayLarge,
              color: scheme.onSurface,
            ),
          ),
          // With no rupiah the total says it all.
          if (summary.rupiah > Decimal.zero)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                rupiahAndRinggit(summary.rupiah, summary.ringgit),
                style: tabular(muted),
              ),
            ),
          if (summary.received > Decimal.zero)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: ReceivedNote(summary.received),
            ),
          if (summary.breakdown.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 8),
              child: ExcludeSemantics(
                child: NoteStrip(breakdown: summary.breakdown, height: 12),
              ),
            ),
            ByCategoryList(
              breakdown: summary.breakdown,
              selected: selected,
              onPick: onPick,
            ),
          ],
          if (today != null) ...[
            if (summary.breakdown.isNotEmpty)
              Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  Expanded(child: Text('Spent today', style: muted)),
                  MoneyText(
                    rm(today),
                    style: weighted(text.titleMedium!, 700),
                    color: scheme.onSurface,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(KobanRadius.r24),
      clipBehavior: Clip.antiAlias,
      child: onOpen == null
          ? body
          : Semantics(
              button: true,
              onTapHint: 'Open the trip',
              child: InkWell(onTap: onOpen, child: body),
            ),
    );
  }
}
