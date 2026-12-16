import 'package:material_ui/material_ui.dart';

import '../../data/subscription_repository.dart';
import '../../rules/subscription_rules.dart';
import '../../theme/koban_theme.dart';
import '../../ui/date_labels.dart';
import '../subscriptions/subscription_text.dart';

/// "Looks like a subscription": a shop that charges on a steady schedule.
/// The owner tracks it or says it is not a subscription.
class SubscriptionSuggestionCard extends StatelessWidget {
  const SubscriptionSuggestionCard({
    super.key,
    required this.candidate,
    required this.now,
    required this.onTrack,
    required this.onSkip,
  });

  final SubscriptionCandidate candidate;
  final DateTime now;
  final VoidCallback onTrack;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final muted = text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);
    final c = candidate;
    final every = c.period == SubscriptionPeriod.monthly
        ? 'every month'
        : 'every year';
    // The last 3 charges, the oldest first.
    final shown = c.charges.take(3).toList().reversed.toList();
    final remind = SubscriptionRepository.defaultRemindDays;
    final next = c.nextChargeAt;
    final late =
        SubscriptionRules.daysBetween(now.millisecondsSinceEpoch, next) < 0;
    final nextText = late
        ? 'Last charge was on ${shortDateLabel(c.charges.first.timeMs, now)}. '
              'Track it and Koban reminds you $remind days before the next one.'
        : 'Next charge around ${shortDateLabel(next, now)}. '
              'Track it and Koban reminds you $remind days before.';
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(
              spacing: 12,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox.square(
                    dimension: 40,
                    child: ExcludeSemantics(
                      child: Icon(
                        Icons.autorenew,
                        size: 22,
                        color: MoneyColors.of(context).goldText,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          'Looks like a subscription',
                          style: weighted(text.titleMedium!, 700),
                        ),
                      ),
                      Text('${c.displayName}, about $every', style: muted),
                    ],
                  ),
                ),
              ],
            ),
            Column(
              children: [
                for (final charge in shown) ...[
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: scheme.outlineVariant,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: MergeSemantics(
                      child: Row(
                        spacing: 12,
                        children: [
                          Expanded(
                            child: Text(
                              shortDateLabel(charge.timeMs, now),
                              style: text.bodyLarge,
                            ),
                          ),
                          Text(
                            moneyIn(charge.amount, charge.currency),
                            style: tabular(weighted(text.bodyLarge!, 700)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            Text(nextText, style: muted),
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: onSkip,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      foregroundColor: scheme.onSurface,
                      side: BorderSide(color: scheme.outline),
                    ),
                    child: const Text(
                      'Not a subscription',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: onTrack,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    child: const Text('Track it'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The one-line result after the owner answered a card, with Undo.
class SubscriptionSuggestionResult extends StatelessWidget {
  const SubscriptionSuggestionResult({
    super.key,
    required this.text,
    required this.tracked,
    required this.onUndo,
  });

  final String text;
  final bool tracked;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        spacing: 12,
        children: [
          if (tracked)
            ExcludeSemantics(
              child: Icon(Icons.check, color: MoneyColors.of(context).received),
            ),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(text, style: theme.textTheme.bodyLarge),
            ),
          ),
          TextButton(
            onPressed: onUndo,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: MoneyColors.of(context).goldText,
            ),
            child: const Text('Undo'),
          ),
        ],
      ),
    );
  }
}
