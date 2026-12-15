import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/rules/periods.dart';
import 'package:koban/rules/subscription_rules.dart';

Decimal d(String s) => Decimal.parse(s);

/// A payment at 12:00 Malaysia time on the given day.
int at(int y, int m, int day) =>
    GroupPeriodMath.malaysiaDayStartMs(DateTime.utc(y, m, day)) +
    const Duration(hours: 12).inMilliseconds;

Charge charge(
  String shop,
  String amount,
  int timeMs, {
  String currency = 'MYR',
}) => Charge(
  merchantKey: shop.toLowerCase(),
  displayName: shop,
  amount: d(amount),
  currency: currency,
  timeMs: timeMs,
);

/// 20 December 2026.
final now = at(2026, 12, 20);

DateTime dayOf(int ms) =>
    GroupPeriodMath.malaysiaDay(DateTime.fromMillisecondsSinceEpoch(ms));

void main() {
  test('ChatGPT three months in a row is one monthly candidate', () {
    final found = SubscriptionRules.detect([
      charge('OpenAI ChatGPT', '88.90', at(2026, 10, 15)),
      charge('OpenAI ChatGPT', '89.60', at(2026, 11, 15)),
      charge('OpenAI ChatGPT', '89.40', at(2026, 12, 15)),
    ], nowMs: now);
    final c = found.single;
    expect(c.merchantKey, 'openai chatgpt');
    expect(c.period, SubscriptionPeriod.monthly);
    expect(c.charges.map((x) => x.timeMs), [
      at(2026, 12, 15),
      at(2026, 11, 15),
      at(2026, 10, 15),
    ]);
    expect(c.latestAmount, d('89.40'));
    expect(c.paidSoFar, d('267.90'));
    expect(dayOf(c.nextChargeAt), DateTime.utc(2027, 1, 15));
  });

  test('a shop paid several times a week is not a candidate', () {
    final grab = [
      for (var i = 0; i < 20; i++)
        charge('Grab', '${12 + i % 3}.00', at(2026, 11, 1) + i * 2 * 86400000),
    ];
    expect(SubscriptionRules.detect(grab, nowMs: now), isEmpty);
  });

  test('two charges 365 days apart are a yearly candidate', () {
    final found = SubscriptionRules.detect([
      charge('Apple iCloud', '109.00', at(2025, 12, 1)),
      charge('Apple iCloud', '109.00', at(2026, 12, 1)),
    ], nowMs: now);
    expect(found.single.period, SubscriptionPeriod.yearly);
    expect(dayOf(found.single.nextChargeAt), DateTime.utc(2027, 12, 1));
  });

  test('a yearly pair counts when the first charge is 24 months old', () {
    final found = SubscriptionRules.detect([
      charge('Apple iCloud', '109.00', at(2024, 12, 1)),
      charge('Apple iCloud', '109.00', at(2025, 12, 1)),
    ], nowMs: now);
    expect(found.single.period, SubscriptionPeriod.yearly);
  });

  test('an amount 50% off breaks the run', () {
    final shop = ['Netflix'];
    expect(
      SubscriptionRules.detect([
        charge(shop.first, '89.00', at(2026, 10, 15)),
        charge(shop.first, '44.50', at(2026, 11, 15)),
        charge(shop.first, '89.00', at(2026, 12, 15)),
      ], nowMs: now),
      isEmpty,
    );
    // The odd amount is the oldest: the two newest charges still make a run.
    final found = SubscriptionRules.detect([
      charge(shop.first, '44.50', at(2026, 10, 15)),
      charge(shop.first, '89.00', at(2026, 11, 15)),
      charge(shop.first, '89.00', at(2026, 12, 15)),
    ], nowMs: now);
    expect(found.single.paidSoFar, d('178.00'));
  });

  test('card exchange rate drift of 20% is allowed, 21% is not', () {
    List<SubscriptionCandidate> run(String older) => SubscriptionRules.detect([
      charge('Figma', older, at(2026, 11, 15)),
      charge('Figma', '100.00', at(2026, 12, 15)),
    ], nowMs: now);
    expect(run('80.00'), hasLength(1));
    expect(run('120.00'), hasLength(1));
    expect(run('79.00'), isEmpty);
  });

  test('the gap must be 26 to 35 days', () {
    List<SubscriptionCandidate> run(int days) => SubscriptionRules.detect([
      charge('Spotify', '19.90', at(2026, 12, 15) - days * 86400000),
      charge('Spotify', '19.90', at(2026, 12, 15)),
    ], nowMs: now);
    expect(run(25), isEmpty);
    expect(run(26), hasLength(1));
    expect(run(35), hasLength(1));
    expect(run(36), isEmpty);
  });

  test('a charge from before 13 months ago does not count', () {
    expect(
      SubscriptionRules.detect([
        charge('Spotify', '19.90', at(2025, 10, 1)),
        charge('Spotify', '19.90', at(2025, 10, 31)),
      ], nowMs: now),
      isEmpty,
    );
  });

  test('money in other currencies is a separate group', () {
    expect(
      SubscriptionRules.detect([
        charge('Notion', '10.00', at(2026, 11, 15), currency: 'USD'),
        charge('Notion', '10.00', at(2026, 12, 15), currency: 'MYR'),
      ], nowMs: now),
      isEmpty,
    );
  });

  test('a charge on 31 January is followed by the last day of February', () {
    expect(
      dayOf(SubscriptionPeriod.monthly.nextChargeAfter(at(2027, 1, 31))),
      DateTime.utc(2027, 2, 28),
    );
    expect(
      dayOf(SubscriptionPeriod.monthly.nextChargeAfter(at(2028, 1, 31))),
      DateTime.utc(2028, 2, 29),
    );
    expect(
      dayOf(SubscriptionPeriod.yearly.nextChargeAfter(at(2028, 2, 29))),
      DateTime.utc(2029, 2, 28),
    );
  });

  test('the next charge keeps the time of day in Malaysia time', () {
    // 00:30 in Malaysia on 31 Jan is 16:30 UTC on 30 Jan.
    final late = DateTime.utc(2027, 1, 30, 16, 30).millisecondsSinceEpoch;
    expect(
      SubscriptionPeriod.monthly.nextChargeAfter(late),
      DateTime.utc(2027, 2, 27, 16, 30).millisecondsSinceEpoch,
    );
  });

  test(
    'monthly cost of a yearly amount is divided by 12 and rounded half up',
    () {
      expect(
        SubscriptionRules.monthlyCost(d('109.00'), SubscriptionPeriod.yearly),
        d('9.08'),
      );
      expect(
        SubscriptionRules.monthlyCost(d('89.40'), SubscriptionPeriod.monthly),
        d('89.40'),
      );
      expect(
        SubscriptionRules.monthlyCost(d('0.30'), SubscriptionPeriod.yearly),
        d('0.03'),
      );
    },
  );

  test('due soon runs from N days before the charge day until that day', () {
    final next = at(2027, 1, 15);
    bool due(int y, int m, int day) =>
        SubscriptionRules.isDueSoon(at(y, m, day), next, 3);
    expect(due(2027, 1, 11), isFalse);
    expect(due(2027, 1, 12), isTrue);
    expect(due(2027, 1, 15), isTrue);
    expect(due(2027, 1, 16), isFalse);
  });

  test('charges after the cancel time keep their order', () {
    final all = [
      charge('Netflix', '55.00', at(2027, 2, 15)),
      charge('Netflix', '55.00', at(2027, 1, 15)),
      charge('Netflix', '55.00', at(2026, 12, 15)),
    ];
    final after = SubscriptionRules.chargedAfterCancel(at(2027, 1, 10), all);
    expect(after.map((c) => c.timeMs), [at(2027, 2, 15), at(2027, 1, 15)]);
  });
}
