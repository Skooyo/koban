import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/data/database.dart';
import 'package:koban/data/subscription_repository.dart';
import 'package:koban/rules/periods.dart';
import 'package:koban/rules/subscription_rules.dart';
import 'package:koban/rules/types.dart';

Decimal d(String s) => Decimal.parse(s);

/// A payment at 12:00 Malaysia time on the given day.
int at(int y, int m, int day) =>
    GroupPeriodMath.malaysiaDayStartMs(DateTime.utc(y, m, day)) +
    const Duration(hours: 12).inMilliseconds;

DateTime dayOf(int ms) =>
    GroupPeriodMath.malaysiaDay(DateTime.fromMillisecondsSinceEpoch(ms));

void main() {
  late KobanDatabase db;
  late SubscriptionRepository repo;
  // 20 December 2026.
  final clock = DateTime.utc(2026, 12, 20, 4);

  setUp(() {
    db = KobanDatabase(NativeDatabase.memory());
    repo = SubscriptionRepository(db, now: () => clock);
  });
  tearDown(() => db.close());

  var n = 0;
  Future<void> pay(
    String? shop,
    String amount,
    int timeMs, {
    TransactionType type = TransactionType.withdraw,
    ExpenseStatus status = ExpenseStatus.autoSaved,
    String? counted,
  }) => db
      .into(db.expenses)
      .insert(
        ExpensesCompanion.insert(
          id: 'e${n++}',
          amount: d(amount),
          currency: 'MYR',
          rawNotificationText: 'raw',
          sourcePackage: 'pkg',
          notificationPostTime: timeMs,
          createdAt: 0,
          dedupKey: 'k$n',
          status: status,
          confidence: ParseConfidence.high,
          transactionType: type,
          privateToGroups: false,
          merchant: Value(shop),
          countedAmount: Value(counted == null ? null : d(counted)),
        ),
      );

  Future<void> chatGpt() async {
    await pay('OpenAI ChatGPT', '88.90', at(2026, 10, 15));
    await pay('OpenAI ChatGPT', '89.60', at(2026, 11, 15));
    await pay('OpenAI ChatGPT', '89.40', at(2026, 12, 15));
  }

  Future<SubscriptionCandidate> suggestion() async =>
      (await repo.getSuggestions()).single;

  test('three monthly payments show up as one suggestion', () async {
    await chatGpt();
    final c = await suggestion();
    expect(c.displayName, 'OpenAI ChatGPT');
    expect(c.merchantKey, 'openai chatgpt');
    expect(c.period, SubscriptionPeriod.monthly);
    expect(c.paidSoFar, d('267.90'));
    expect(dayOf(c.nextChargeAt), DateTime.utc(2027, 1, 15));
  });

  test('refunds, dismissed payments and blank shops do not count', () async {
    await pay('Netflix', '55.00', at(2026, 10, 15));
    await pay(
      'Netflix',
      '55.00',
      at(2026, 11, 15),
      type: TransactionType.receive,
    );
    await pay(
      'Netflix',
      '55.00',
      at(2026, 12, 15),
      status: ExpenseStatus.dismissed,
    );
    await pay('  ', '55.00', at(2026, 9, 15));
    await pay(null, '55.00', at(2026, 8, 15));
    expect(await repo.getSuggestions(), isEmpty);
  });

  test('the counted amount is used, like in budgets', () async {
    await pay('Spotify', '60.00', at(2026, 11, 15), counted: '20.00');
    await pay('Spotify', '20.00', at(2026, 12, 15));
    expect((await suggestion()).paidSoFar, d('40.00'));
  });

  test('shop names of different case and spaces are one shop', () async {
    await pay('Netflix', '55.00', at(2026, 11, 15));
    await pay(' NETFLIX ', '55.00', at(2026, 12, 15));
    expect((await suggestion()).merchantKey, 'netflix');
  });

  test('track removes the suggestion and adds a tracked row', () async {
    await chatGpt();
    await repo.track(await suggestion());
    await repo.track(
      SubscriptionCandidate(
        merchantKey: 'openai chatgpt',
        displayName: 'x',
        currency: 'MYR',
        period: SubscriptionPeriod.monthly,
        charges: [
          Charge(
            merchantKey: 'openai chatgpt',
            displayName: 'x',
            amount: d('1'),
            currency: 'MYR',
            timeMs: 0,
          ),
        ],
      ),
    ); // the second track changes nothing

    expect(await repo.getSuggestions(), isEmpty);
    final row = (await repo.getTracked()).single as TrackedCharges;
    expect(row.name, 'OpenAI ChatGPT');
    expect(row.state, SubscriptionState.tracking);
    expect(row.cancelledAt, isNull);
    expect(row.remindDaysBefore, 3);
    expect(row.period, SubscriptionPeriod.monthly);
    expect(row.latestAmount, d('89.40'));
    expect(row.paidSoFar, d('267.90'));
    expect(row.monthlyCost, d('89.40'));
    expect(dayOf(row.nextChargeAt!), DateTime.utc(2027, 1, 15));
    expect(
      (await repo.watchMarks().first).of('OpenAI ChatGPT')?.name,
      'OpenAI ChatGPT',
    );
  });

  test(
    'a tracked shop keeps its history after a missed month and a price rise',
    () async {
      await chatGpt();
      await repo.track(await suggestion());
      // The January charge is 60% higher and the February one never came.
      await pay('OpenAI ChatGPT', '143.00', at(2027, 1, 15));
      final row = (await repo.getTracked()).single as TrackedCharges;
      expect(row.charges.map((c) => c.amount), [
        d('143.00'),
        d('89.40'),
        d('89.60'),
        d('88.90'),
      ]);
      // Two months later only one old charge is left in the run.
      await pay('OpenAI ChatGPT', '143.00', at(2027, 3, 20));
      final late = (await repo.getTracked()).single as TrackedCharges;
      expect(late.charges.map((c) => c.timeMs), [at(2027, 3, 20)]);
      expect(dayOf(late.nextChargeAt!), DateTime.utc(2027, 4, 20));
    },
  );

  test(
    'ignore hides the suggestion and keeps it out of the subscription keys',
    () async {
      await chatGpt();
      await repo.ignore(await suggestion());
      expect(await repo.getSuggestions(), isEmpty);
      final row = (await repo.getTracked()).single;
      expect(row.state, SubscriptionState.ignored);
      expect((await repo.watchMarks().first).of('OpenAI ChatGPT'), isNull);
    },
  );

  test('undoDecision brings the suggestion back', () async {
    await chatGpt();
    await repo.ignore(await suggestion());
    await repo.undoDecision('openai chatgpt');
    expect(await repo.getTracked(), isEmpty);
    expect((await suggestion()).merchantKey, 'openai chatgpt');
  });

  test(
    'track after ignore tracks, ignore after track changes nothing',
    () async {
      await chatGpt();
      final c = await suggestion();
      await repo.ignore(c);
      await repo.track(c);
      expect(
        (await repo.getTracked()).single.state,
        SubscriptionState.tracking,
      );
      await repo.ignore(c);
      expect(
        (await repo.getTracked()).single.state,
        SubscriptionState.tracking,
      );
    },
  );

  test('payments after the cancel time show in chargesAfterCancel', () async {
    await chatGpt();
    await repo.track(await suggestion());
    final id = (await repo.getTracked()).single.id;
    final cancelAt = at(2026, 12, 20);
    await repo.markCancelled(id, cancelAt);
    await repo.markCancelled(
      id,
      at(2026, 12, 28),
    ); // the first cancel time stays

    var row = (await repo.getTracked()).single as TrackedCharges;
    expect(row.state, SubscriptionState.cancelled);
    expect(row.cancelledAt, cancelAt);
    expect(row.chargesAfterCancel, isEmpty);
    expect(
      (await repo.watchMarks().first).of('OpenAI ChatGPT')?.name,
      'OpenAI ChatGPT',
    );

    await pay('OpenAI ChatGPT', '89.40', at(2027, 1, 15));
    row = (await repo.getTracked()).single as TrackedCharges;
    expect(row.chargesAfterCancel.map((c) => c.timeMs), [at(2027, 1, 15)]);
    expect(row.chargesAfterCancel.single.amount, d('89.40'));
    // A suggestion does not come back for a cancelled subscription.
    expect(await repo.getSuggestions(), isEmpty);

    await repo.markActive(id);
    row = (await repo.getTracked()).single as TrackedCharges;
    expect(row.state, SubscriptionState.tracking);
    expect(row.cancelledAt, isNull);
    expect(row.chargesAfterCancel, isEmpty);
  });

  test('markCancelled does nothing to an ignored row and markActive to a tracked one', () async {
    await chatGpt();
    final c = await suggestion();
    await repo.ignore(c);
    final id = (await repo.getTracked()).single.id;
    await repo.markCancelled(id, 5);
    expect((await repo.getTracked()).single.state, SubscriptionState.ignored);
    expect((await repo.getTracked()).single.cancelledAt, isNull);
    await repo.undoDecision(c.merchantKey);
    await repo.track(c);
    await repo.markActive((await repo.getTracked()).single.id);
    expect((await repo.getTracked()).single.state, SubscriptionState.tracking);
  });

  test('addTrial shows in watchTracked with its trial fields', () async {
    final id = await repo.addTrial(
      name: '  Canva Pro ',
      trialEndsAt: at(2027, 1, 5),
      priceAfterTrial: d('109.00'),
      period: SubscriptionPeriod.yearly,
    );
    final tracked = await repo.watchTracked().first;
    final t = tracked.single as TrackedTrial;
    expect(t.id, id);
    expect(t.name, 'Canva Pro');
    expect(t.state, SubscriptionState.tracking);
    expect(t.trialEndsAt, at(2027, 1, 5));
    expect(t.priceAfterTrial, d('109.00'));
    expect(t.period, SubscriptionPeriod.yearly);
    expect(t.remindDaysBefore, 1);
    expect(t.currency, 'MYR');
    expect(t.monthlyCost, d('9.08'));
    // A trial has no shop key, so Activity marks nothing.
    expect((await repo.watchMarks().first).of('Canva Pro'), isNull);

    // A trial can be cancelled and deleted.
    await repo.markCancelled(id, at(2027, 1, 1));
    expect((await repo.getTracked()).single.state, SubscriptionState.cancelled);
    await repo.delete(id);
    expect(await repo.getTracked(), isEmpty);
  });

  test('addTrial refuses a blank name and a negative reminder', () async {
    expect(
      () => repo.addTrial(
        name: ' ',
        trialEndsAt: 1,
        period: SubscriptionPeriod.monthly,
      ),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          'Enter a name for the trial.',
        ),
      ),
    );
    expect(
      () => repo.addTrial(
        name: 'x',
        trialEndsAt: 1,
        period: SubscriptionPeriod.monthly,
        remindDaysBefore: -1,
      ),
      throwsArgumentError,
    );
    expect(await repo.getTracked(), isEmpty);
  });

  test('the database refuses a cancel time on a row that is not cancelled', () async {
    await expectLater(
      db.customStatement(
        "INSERT INTO subscriptions (id, kind, merchantKey, name, state, cancelledAt, period, createdAt) "
        "VALUES ('a', 'CHARGES', 'k', 'K', 'TRACKING', 5, 'MONTHLY', 0)",
      ),
      throwsA(isA<Exception>()),
    );
    await expectLater(
      db.customStatement(
        "INSERT INTO subscriptions (id, kind, name, state, period, createdAt) "
        "VALUES ('b', 'CHARGES', 'K', 'TRACKING', 'MONTHLY', 0)",
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('watchSuggestions emits again after a new payment', () async {
    final seen = <int>[];
    final sub = repo.watchSuggestions().listen((l) => seen.add(l.length));
    addTearDown(sub.cancel);
    await pay('Netflix', '55.00', at(2026, 11, 15));
    await pumpEventQueue();
    await pay('Netflix', '55.00', at(2026, 12, 15));
    await pumpEventQueue();
    expect(seen.last, 1);
    expect(seen.first, 0);
  });
}
