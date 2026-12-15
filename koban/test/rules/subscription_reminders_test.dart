import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/data/subscription_repository.dart';
import 'package:koban/rules/periods.dart';
import 'package:koban/rules/subscription_reminders.dart';
import 'package:koban/rules/subscription_rules.dart';

/// A time on the given day in Malaysia, in ms.
int at(int y, int m, int d, [int hour = 12]) =>
    GroupPeriodMath.malaysiaDayStartMs(DateTime.utc(y, m, d)) +
    Duration(hours: hour).inMilliseconds;

TrackedCharges chatGpt({
  int remind = 3,
  SubscriptionState state = SubscriptionState.tracking,
  List<Charge>? charges,
  String id = 'sub-chatgpt',
}) => TrackedCharges(
  id: id,
  name: 'ChatGPT',
  state: state,
  cancelledAt: state == SubscriptionState.cancelled ? at(2026, 12, 16) : null,
  period: SubscriptionPeriod.monthly,
  remindDaysBefore: remind,
  currency: 'MYR',
  merchantKey: 'chatgpt',
  // The last charge is on 15 Dec 2026, so the next one is on 15 Jan 2027.
  charges:
      charges ??
      [
        Charge(
          merchantKey: 'chatgpt',
          displayName: 'ChatGPT',
          amount: Decimal.parse('89'),
          currency: 'MYR',
          timeMs: at(2026, 12, 15),
        ),
      ],
  chargesAfterCancel: const [],
);

TrackedTrial canvaTrial({
  int remind = 1,
  String? price = '54.99',
  SubscriptionState state = SubscriptionState.tracking,
}) => TrackedTrial(
  id: 'sub-canva',
  name: 'Canva Pro',
  state: state,
  cancelledAt: state == SubscriptionState.cancelled ? at(2026, 12, 16) : null,
  period: SubscriptionPeriod.monthly,
  remindDaysBefore: remind,
  currency: 'MYR',
  trialEndsAt: at(2026, 12, 20),
  priceAfterTrial: price == null ? null : Decimal.parse(price),
);

void main() {
  // 17 Dec 2026, 10:00 in Malaysia.
  final now = at(2026, 12, 17, 10);

  List<Reminder> plan(Iterable<TrackedSubscription> subs, [int? nowMs]) =>
      SubscriptionReminders.plan(subs, nowMs ?? now);

  group('found from payments', () {
    test('3 days before: 09:00 Malaysia time on 12 Jan', () {
      final r = plan([chatGpt()]).single;
      expect(r.atMs, at(2027, 1, 12, 9));
      expect(
        DateTime.fromMillisecondsSinceEpoch(r.atMs, isUtc: true),
        DateTime.utc(2027, 1, 12, 1),
      );
      expect(r.title, 'ChatGPT renews in 3 days');
      expect(
        r.text,
        "About RM 89.00 on 15 Jan. Cancel before then if you don't use it.",
      );
      expect(r.subscriptionId, 'sub-chatgpt');
      expect(r.id, SubscriptionReminders.stableId('sub-chatgpt'));
    });

    test('1 day before says tomorrow, on the day says today', () {
      final tomorrow = plan([chatGpt(remind: 1)]).single;
      expect(tomorrow.atMs, at(2027, 1, 14, 9));
      expect(tomorrow.title, 'ChatGPT renews tomorrow');
      final today = plan([chatGpt(remind: 0)]).single;
      expect(today.atMs, at(2027, 1, 15, 9));
      expect(today.title, 'ChatGPT renews today');
    });

    test('a reminder in the past is skipped', () {
      expect(plan([chatGpt()], at(2027, 1, 12, 9)), isEmpty);
      expect(plan([chatGpt()], at(2027, 1, 12, 8)), hasLength(1));
    });

    test('with no charge there is nothing to remind', () {
      expect(plan([chatGpt(charges: const [])]), isEmpty);
    });
  });

  group('free trial', () {
    test('1 day before with a price', () {
      final r = plan([canvaTrial()]).single;
      expect(r.atMs, at(2026, 12, 19, 9));
      expect(r.title, 'Canva Pro trial ends tomorrow');
      expect(r.text, 'Then RM 54.99 a month. Cancel today to pay nothing.');
      expect(r.subscriptionId, 'sub-canva');
    });

    test('3 days before and on the day', () {
      expect(
        plan([canvaTrial(remind: 3)], at(2026, 12, 1)).single.title,
        'Canva Pro trial ends in 3 days',
      );
      final today = plan([canvaTrial(remind: 0)]).single;
      expect(today.atMs, at(2026, 12, 20, 9));
      expect(today.title, 'Canva Pro trial ends today');
    });

    test('without a price', () {
      expect(
        plan([canvaTrial(price: null)]).single.text,
        "Cancel it before then if you don't want it.",
      );
    });

    test('a reminder in the past is skipped', () {
      expect(plan([canvaTrial()], at(2026, 12, 19, 9)), isEmpty);
    });
  });

  test('cancelled and ignored subscriptions get nothing', () {
    expect(
      plan([
        chatGpt(state: SubscriptionState.cancelled),
        chatGpt(state: SubscriptionState.ignored, id: 'other'),
        canvaTrial(state: SubscriptionState.cancelled),
      ]),
      isEmpty,
    );
  });

  test('each subscription keeps its own number and the order of the input', () {
    final list = plan([chatGpt(), canvaTrial()]);
    expect(
      [for (final r in list) r.subscriptionId],
      ['sub-chatgpt', 'sub-canva'],
    );
    expect(list[0].id, isNot(list[1].id));
    expect(list[0].id, plan([chatGpt()]).single.id);
    expect(list[0].id, inInclusiveRange(0, 0x7fffffff));
  });
}
