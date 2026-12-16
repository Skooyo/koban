import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/data/subscription_alerts.dart';
import 'package:koban/data/subscription_repository.dart';
import 'package:koban/rules/periods.dart';
import 'package:koban/rules/subscription_rules.dart';

/// Noon in Malaysia on the given day, in ms.
int at(int y, int m, int d) =>
    GroupPeriodMath.malaysiaDayStartMs(DateTime.utc(y, m, d)) +
    const Duration(hours: 12).inMilliseconds;

Charge charge(String amount, int ms) => Charge(
  merchantKey: 'shop',
  displayName: 'Shop',
  amount: Decimal.parse(amount),
  currency: 'MYR',
  timeMs: ms,
);

/// A shop that last charged on 25 Oct, so the next charge is 25 Nov.
TrackedCharges shop(
  String name, {
  SubscriptionState state = SubscriptionState.tracking,
  int? cancelledAt,
  int remind = 3,
  int lastCharge = 0,
  List<Charge> after = const [],
}) => TrackedCharges(
  id: name,
  name: name,
  state: state,
  cancelledAt: cancelledAt,
  period: SubscriptionPeriod.monthly,
  remindDaysBefore: remind,
  currency: 'MYR',
  merchantKey: name.toLowerCase(),
  charges: [charge('89.40', lastCharge == 0 ? at(2026, 10, 25) : lastCharge)],
  chargesAfterCancel: after,
);

TrackedTrial trial(
  String name,
  int endsAt, {
  int remind = 1,
  SubscriptionState state = SubscriptionState.tracking,
  String? price,
}) => TrackedTrial(
  id: name,
  name: name,
  state: state,
  cancelledAt: state == SubscriptionState.cancelled ? at(2026, 11, 1) : null,
  period: SubscriptionPeriod.monthly,
  remindDaysBefore: remind,
  currency: 'MYR',
  trialEndsAt: endsAt,
  priceAfterTrial: price == null ? null : Decimal.parse(price),
);

List<(SubscriptionAlertKind, String, int)> brief(
  List<SubscriptionAlert> alerts,
) => [for (final a in alerts) (a.kind, a.subscription.name, a.daysAway)];

void main() {
  final now = at(2026, 11, 22);

  test('nothing to do gives no alert', () {
    expect(subscriptionAlerts(const [], nowMs: now), isEmpty);
    // 12 days from the charge: not due yet.
    expect(
      subscriptionAlerts([shop('ChatGPT')], nowMs: at(2026, 11, 13)),
      isEmpty,
    );
  });

  test('a charge is due from its reminder day to the day itself', () {
    final alerts = [shop('ChatGPT')];
    expect(brief(subscriptionAlerts(alerts, nowMs: at(2026, 11, 21))), isEmpty);
    expect(brief(subscriptionAlerts(alerts, nowMs: now)), [
      (SubscriptionAlertKind.chargeDue, 'ChatGPT', 3),
    ]);
    expect(brief(subscriptionAlerts(alerts, nowMs: at(2026, 11, 25))), [
      (SubscriptionAlertKind.chargeDue, 'ChatGPT', 0),
    ]);
    // Late: the list screen shows it, not an alert.
    expect(subscriptionAlerts(alerts, nowMs: at(2026, 11, 26)), isEmpty);
    final due = subscriptionAlerts(alerts, nowMs: now).single;
    expect(due.amount, Decimal.parse('89.40'));
    expect(due.atMs, at(2026, 11, 25));
  });

  test('a charge after the cancel comes first, then the soonest charge, then the trial', () {
    final cancelled = shop(
      'Netflix',
      state: SubscriptionState.cancelled,
      cancelledAt: at(2026, 11, 1),
      after: [
        charge('55.00', at(2026, 11, 20)),
        charge('55.00', at(2026, 10, 20)),
      ],
    );
    final later = shop('Spotify', lastCharge: at(2026, 10, 26), remind: 4);
    final sooner = shop('ChatGPT');
    final ends = trial('Canva Pro', at(2026, 11, 23), price: '54.99');
    final alerts = subscriptionAlerts([
      ends,
      later,
      sooner,
      cancelled,
    ], nowMs: now);
    expect(brief(alerts), [
      (SubscriptionAlertKind.chargedAfterCancel, 'Netflix', 0),
      (SubscriptionAlertKind.chargeDue, 'ChatGPT', 3),
      (SubscriptionAlertKind.chargeDue, 'Spotify', 4),
      (SubscriptionAlertKind.trialEnding, 'Canva Pro', 1),
    ]);
    expect(alerts.first.amount, Decimal.parse('110.00'));
    expect(alerts.first.atMs, at(2026, 11, 20));
    expect(alerts.last.amount, Decimal.parse('54.99'));
  });

  test(
    'a trial shows from its reminder days, at least one day, until it ends',
    () {
      List<(SubscriptionAlertKind, String, int)> run(int endsAt, int remind) =>
          brief(
            subscriptionAlerts([
              trial('Canva Pro', endsAt, remind: remind),
            ], nowMs: now),
          );
      const ending = SubscriptionAlertKind.trialEnding;
      expect(run(at(2026, 11, 22), 1), [(ending, 'Canva Pro', 0)]);
      expect(run(at(2026, 11, 23), 1), [(ending, 'Canva Pro', 1)]);
      // Remind 0 still shows the day before.
      expect(run(at(2026, 11, 23), 0), [(ending, 'Canva Pro', 1)]);
      expect(run(at(2026, 11, 24), 1), isEmpty);
      expect(run(at(2026, 11, 24), 3), [(ending, 'Canva Pro', 2)]);
      expect(run(at(2026, 11, 26), 3), isEmpty);
      // Ended yesterday.
      expect(run(at(2026, 11, 21), 3), isEmpty);
    },
  );

  test(
    'ignored, cancelled with no new charge, and a cancelled trial give nothing',
    () {
      expect(
        subscriptionAlerts([
          shop('A', state: SubscriptionState.ignored),
          shop(
            'B',
            state: SubscriptionState.cancelled,
            cancelledAt: at(2026, 11, 1),
          ),
          trial('C', at(2026, 11, 23), state: SubscriptionState.cancelled),
        ], nowMs: now),
        isEmpty,
      );
    },
  );
}
