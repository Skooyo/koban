import 'package:decimal/decimal.dart';

import '../rules/subscription_rules.dart';
import 'subscription_repository.dart';

/// Why a subscription needs the owner now. The order is the urgency: first is most urgent.
enum SubscriptionAlertKind {
  /// A cancelled subscription charged again.
  chargedAfterCancel,

  /// A tracked subscription charges soon.
  chargeDue,

  /// A free trial ends soon.
  trialEnding,
}

/// One subscription that needs the owner.
class SubscriptionAlert {
  const SubscriptionAlert({
    required this.kind,
    required this.subscription,
    required this.atMs,
    required this.daysAway,
    required this.amount,
  });

  final SubscriptionAlertKind kind;
  final TrackedSubscription subscription;

  /// [SubscriptionAlertKind.chargedAfterCancel]: the newest charge after the cancel.
  /// [SubscriptionAlertKind.chargeDue]: the expected charge.
  /// [SubscriptionAlertKind.trialEnding]: the end of the trial.
  final int atMs;

  /// Calendar days in Malaysia time from now to [atMs]. 0 is today. Zero for a charge after cancel.
  final int daysAway;

  /// [SubscriptionAlertKind.chargedAfterCancel]: the sum charged after the cancel.
  /// [SubscriptionAlertKind.chargeDue]: the newest amount.
  /// [SubscriptionAlertKind.trialEnding]: the price after the trial, or null when not known.
  final Decimal? amount;
}

/// The subscriptions that need the owner at [nowMs], the most urgent first.
///
/// 1. A cancelled subscription that charged after the cancel, the newest charge first.
/// 2. A tracked subscription that is due soon ([SubscriptionRules.isDueSoon]), the soonest first.
/// 3. A tracked free trial that ends today or within its reminder days (at least 1), the soonest first.
///
/// An IGNORED row never shows. A late charge and an ended trial are not here: the list screen shows them.
/// Pure: no database, no clock.
List<SubscriptionAlert> subscriptionAlerts(
  Iterable<TrackedSubscription> rows, {
  required int nowMs,
}) {
  final found = <SubscriptionAlert>[];
  for (final r in rows) {
    if (r is TrackedCharges) {
      final next = r.nextChargeAt;
      if (r.state == SubscriptionState.cancelled &&
          r.chargesAfterCancel.isNotEmpty) {
        found.add(
          SubscriptionAlert(
            kind: SubscriptionAlertKind.chargedAfterCancel,
            subscription: r,
            atMs: r.chargesAfterCancel.first.timeMs,
            daysAway: 0,
            amount: SubscriptionRules.sum(r.chargesAfterCancel),
          ),
        );
      } else if (r.state == SubscriptionState.tracking &&
          next != null &&
          SubscriptionRules.isDueSoon(nowMs, next, r.remindDaysBefore)) {
        found.add(
          SubscriptionAlert(
            kind: SubscriptionAlertKind.chargeDue,
            subscription: r,
            atMs: next,
            daysAway: SubscriptionRules.daysBetween(nowMs, next),
            amount: r.latestAmount,
          ),
        );
      }
    } else if (r is TrackedTrial && r.state == SubscriptionState.tracking) {
      final days = SubscriptionRules.daysBetween(nowMs, r.trialEndsAt);
      final window = r.remindDaysBefore < 1 ? 1 : r.remindDaysBefore;
      if (days >= 0 && days <= window) {
        found.add(
          SubscriptionAlert(
            kind: SubscriptionAlertKind.trialEnding,
            subscription: r,
            atMs: r.trialEndsAt,
            daysAway: days,
            amount: r.priceAfterTrial,
          ),
        );
      }
    }
  }
  return found..sort((a, b) {
    final byKind = a.kind.index.compareTo(b.kind.index);
    if (byKind != 0) return byKind;
    final byDate = a.kind == SubscriptionAlertKind.chargedAfterCancel
        ? b.atMs.compareTo(a.atMs)
        : a.atMs.compareTo(b.atMs);
    return byDate != 0
        ? byDate
        : a.subscription.name.compareTo(b.subscription.name);
  });
}
