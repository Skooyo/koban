import 'package:decimal/decimal.dart';

import '../rules/subscription_rules.dart';
import 'subscription_repository.dart';

/// What the owner's subscription rows add up to. One place for the list, Activity and Settings.
/// Pure: it only sorts and counts the [rows] it gets.
class SubscriptionOverview {
  SubscriptionOverview(Iterable<TrackedSubscription> rows)
    : _rows = rows.toList();

  final List<TrackedSubscription> _rows;

  /// Subscriptions found from payments that the owner tracks, the next charge first.
  /// A row with no known next charge goes last.
  late final List<TrackedCharges> comingUp =
      [
        for (final r in _rows)
          if (r is TrackedCharges && r.state == SubscriptionState.tracking) r,
      ]..sort((a, b) {
        final x = a.nextChargeAt, y = b.nextChargeAt;
        if (x == null || y == null) {
          return x == y ? 0 : (x == null ? 1 : -1);
        }
        return x.compareTo(y);
      });

  /// Free trials that are not cancelled, the one that ends first on top.
  late final List<TrackedTrial> trials = [
    for (final r in _rows)
      if (r is TrackedTrial && r.state == SubscriptionState.tracking) r,
  ]..sort((a, b) => a.trialEndsAt.compareTo(b.trialEndsAt));

  /// The cancelled ones, the newest cancel first.
  late final List<TrackedSubscription> cancelled = [
    for (final r in _rows)
      if (r.state == SubscriptionState.cancelled) r,
  ]..sort((a, b) => b.cancelledAt!.compareTo(a.cancelledAt!));

  /// The rows that count in the monthly total: tracked, in ringgit, with a known price.
  /// Free trials do not count: nothing is charged yet.
  late final List<TrackedCharges> _counted = [
    for (final r in comingUp)
      if (r.currency == 'MYR' && r.monthlyCost != null) r,
  ];

  /// What the owner pays each month, in ringgit.
  late final Decimal monthlyTotal = _counted.fold(
    Decimal.zero,
    (total, r) => total + r.monthlyCost!,
  );

  /// How many subscriptions are in [monthlyTotal].
  int get countedCount => _counted.length;

  /// True when a tracked subscription charges in another currency. It is not in the total.
  bool get hasOtherCurrency => comingUp.any((r) => r.currency != 'MYR');

  /// True when there is nothing to list yet.
  bool get isEmpty => comingUp.isEmpty && trials.isEmpty && cancelled.isEmpty;

  /// The soonest charge or trial end that has not passed at [nowMs], or null when none.
  ({String name, int atMs})? nextUp(int nowMs) {
    ({String name, int atMs})? best;
    void offer(String name, int? atMs) {
      if (atMs == null || SubscriptionRules.daysBetween(nowMs, atMs) < 0) {
        return;
      }
      if (best == null || atMs < best!.atMs) best = (name: name, atMs: atMs);
    }

    for (final r in comingUp) {
      offer(r.name, r.nextChargeAt);
    }
    for (final t in trials) {
      offer(t.name, t.trialEndsAt);
    }
    return best;
  }
}
