import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';

import '../rules/merchant_normalizer.dart';
import '../rules/subscription_rules.dart';
import 'database.dart';
import 'ids.dart';
import 'undoable.dart';
import 'user_error.dart';
import 'watch.dart';

/// A subscription the owner decided about, with what the payments say about it.
/// Only a TRACKING or CANCELLED row is a subscription. An IGNORED row is a "not a subscription" answer.
sealed class TrackedSubscription {
  const TrackedSubscription({
    required this.id,
    required this.name,
    required this.state,
    required this.cancelledAt,
    required this.period,
    required this.remindDaysBefore,
    required this.currency,
  });

  final String id;
  final String name;
  final SubscriptionState state;

  /// When the owner cancelled, in ms. Not null exactly when [state] is cancelled.
  final int? cancelledAt;
  final SubscriptionPeriod period;
  final int remindDaysBefore;
  final String currency;

  /// What it costs per month, or null when the price is not known.
  Decimal? get monthlyCost;
}

/// A subscription found from payments of one shop.
class TrackedCharges extends TrackedSubscription {
  const TrackedCharges({
    required super.id,
    required super.name,
    required super.state,
    required super.cancelledAt,
    required super.period,
    required super.remindDaysBefore,
    required super.currency,
    required this.merchantKey,
    required this.charges,
    required this.chargesAfterCancel,
  });

  final String merchantKey;

  /// The newest run of charges that fit [period], newest first. Amounts may differ: a price rise stays.
  /// It can have fewer than 2 charges, for example after a missed month. It is empty when
  /// the payments are gone.
  final List<Charge> charges;

  /// Every payment of the shop after [cancelledAt], newest first. Empty unless cancelled.
  final List<Charge> chargesAfterCancel;

  Decimal? get latestAmount => charges.isEmpty ? null : charges.first.amount;

  /// The expected time of the next charge, from the newest charge. It can be in the past
  /// when the charge did not come. Null when there is no charge.
  int? get nextChargeAt =>
      charges.isEmpty ? null : period.nextChargeAfter(charges.first.timeMs);

  /// The sum of [charges].
  Decimal get paidSoFar => SubscriptionRules.sum(charges);

  @override
  Decimal? get monthlyCost => latestAmount == null
      ? null
      : SubscriptionRules.monthlyCost(latestAmount!, period);
}

/// A free trial that the owner typed in.
class TrackedTrial extends TrackedSubscription {
  const TrackedTrial({
    required super.id,
    required super.name,
    required super.state,
    required super.cancelledAt,
    required super.period,
    required super.remindDaysBefore,
    required super.currency,
    required this.trialEndsAt,
    required this.priceAfterTrial,
  });

  /// When the trial ends, in ms.
  final int trialEndsAt;

  /// The price per [period] after the trial, or null when the owner did not say.
  final Decimal? priceAfterTrial;

  @override
  Decimal? get monthlyCost => priceAfterTrial == null
      ? null
      : SubscriptionRules.monthlyCost(priceAfterTrial!, period);
}

/// The subscription of a shop, as a payment of that shop shows it.
class SubscriptionMark {
  const SubscriptionMark({
    required this.id,
    required this.name,
    required this.period,
  });

  final String id;
  final String name;
  final SubscriptionPeriod period;
}

/// The tracked and cancelled subscriptions by shop key. Payments of these shops show a marker.
class SubscriptionMarks {
  const SubscriptionMarks(this._byKey);

  static const none = SubscriptionMarks({});

  final Map<String, SubscriptionMark> _byKey;

  /// The subscription of the shop [merchant] as a payment names it, or null.
  SubscriptionMark? of(String? merchant) {
    final key = MerchantNormalizer.key(merchant);
    return key == null ? null : _byKey[key];
  }
}

/// The subscriptions the owner tracks (issue: subscription tracking, phase 1).
/// It finds shops that charge on a schedule, keeps the owner's answer for each, and
/// gives back what the payments say. Money is MYR in the screens for now.
class SubscriptionRepository {
  SubscriptionRepository(this._db, {this._now = DateTime.now});

  final KobanDatabase _db;
  final DateTime Function() _now;

  static const defaultRemindDays = 3;

  /// The shops that look like subscriptions and have no row yet. Check payments shows them.
  Stream<List<SubscriptionCandidate>> watchSuggestions() =>
      watchTables(_db, {_db.subscriptions, _db.expenses}, getSuggestions);

  Future<List<SubscriptionCandidate>> getSuggestions() async {
    final decided = {
      for (final r in await _db.select(_db.subscriptions).get())
        if (r.merchantKey != null) r.merchantKey!,
    };
    final candidates = SubscriptionRules.detect(
      (await _chargesByShop()).values.expand((c) => c),
      nowMs: _now().millisecondsSinceEpoch,
    );
    return [
      for (final c in candidates)
        if (!decided.contains(c.merchantKey)) c,
    ];
  }

  /// Every row, oldest first, with its payments. The owner's screens filter by [TrackedSubscription.state].
  Stream<List<TrackedSubscription>> watchTracked() =>
      watchTables(_db, {_db.subscriptions, _db.expenses}, getTracked);

  Future<List<TrackedSubscription>> getTracked() async {
    final rows = await (_db.select(
      _db.subscriptions,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
    final byShop = await _chargesByShop();
    return [
      for (final r in rows)
        switch (r.kind) {
          SubscriptionKind.charges => () {
            final all =
                byShop[(r.merchantKey!, r.currency)] ?? const <Charge>[];
            return TrackedCharges(
              id: r.id,
              name: r.name,
              state: r.state,
              cancelledAt: r.cancelledAt,
              period: r.period,
              remindDaysBefore: r.remindDaysBefore,
              currency: r.currency,
              merchantKey: r.merchantKey!,
              charges: SubscriptionRules.latestRun(
                all,
                r.period,
                checkAmounts: false,
              ),
              chargesAfterCancel: r.cancelledAt == null
                  ? const []
                  : SubscriptionRules.chargedAfterCancel(r.cancelledAt!, all),
            );
          }(),
          SubscriptionKind.trial => TrackedTrial(
            id: r.id,
            name: r.name,
            state: r.state,
            cancelledAt: r.cancelledAt,
            period: r.period,
            remindDaysBefore: r.remindDaysBefore,
            currency: r.currency,
            trialEndsAt: r.trialEndsAt!,
            priceAfterTrial: r.priceAfterTrial,
          ),
        },
    ];
  }

  /// The shop keys of the subscriptions that are tracked or cancelled. Activity marks their payments.
  Stream<Set<String>> watchSubscriptionMerchantKeys() =>
      watchTables(_db, {_db.subscriptions}, () async {
        return {for (final key in await _db.trackedMerchantKeys().get()) ?key};
      });

  /// The subscription of each shop that is tracked or cancelled. Activity, Home and the payment page mark its payments.
  Stream<SubscriptionMarks> watchMarks() =>
      watchTables(_db, {_db.subscriptions}, () async {
        final rows = await _db.select(_db.subscriptions).get();
        return SubscriptionMarks({
          for (final r in rows)
            if (r.merchantKey != null && r.state != SubscriptionState.ignored)
              r.merchantKey!: SubscriptionMark(
                id: r.id,
                name: r.name,
                period: r.period,
              ),
        });
      });

  /// Tracks the shop of [candidate]. A shop that is tracked or cancelled already stays as it is.
  /// A shop that the owner ignored before becomes tracked.
  Future<void> track(SubscriptionCandidate candidate) =>
      _decide(candidate, SubscriptionState.tracking);

  /// Marks the shop of [candidate] as not a subscription. A shop with any other row stays as it is.
  Future<void> ignore(SubscriptionCandidate candidate) =>
      _decide(candidate, SubscriptionState.ignored);

  Future<void> _decide(
    SubscriptionCandidate candidate,
    SubscriptionState state,
  ) => _db.transaction(() async {
    final existing = await _db
        .subscriptionByMerchantKey(candidate.merchantKey)
        .getSingleOrNull();
    if (existing != null) {
      final replaceIgnored =
          existing.state == SubscriptionState.ignored &&
          state == SubscriptionState.tracking;
      if (!replaceIgnored) return;
      await _db.deleteSubscription(existing.id);
    }
    await _db
        .into(_db.subscriptions)
        .insert(
          SubscriptionsCompanion.insert(
            id: newId(),
            kind: SubscriptionKind.charges,
            merchantKey: Value(candidate.merchantKey),
            name: candidate.displayName,
            state: state,
            period: candidate.period,
            remindDaysBefore: const Value(defaultRemindDays),
            currency: Value(candidate.currency),
            createdAt: _now().millisecondsSinceEpoch,
          ),
        );
  });

  /// Removes the answer for the shop, so it is a suggestion again. It is the Undo of [track] and [ignore].
  Future<void> undoDecision(String merchantKey) =>
      _db.deleteSubscriptionOfMerchant(merchantKey);

  /// Marks a tracked subscription as cancelled at [atMs]. Other rows stay as they are.
  Future<void> markCancelled(String id, int atMs) =>
      _db.cancelSubscription(atMs, id);

  /// Marks a cancelled subscription as tracked again and clears the cancel time.
  Future<void> markActive(String id) => _db.reactivateSubscription(id);

  /// Adds a free trial that ends at [trialEndsAt] (ms). [period] and [priceAfterTrial] say
  /// what it costs after the trial. Returns the id of the new row.
  Future<String> addTrial({
    required String name,
    required int trialEndsAt,
    Decimal? priceAfterTrial,
    required SubscriptionPeriod period,
    int remindDaysBefore = 1,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const KobanUserError('Enter a name for the trial.');
    }
    if (remindDaysBefore < 0) {
      throw ArgumentError.value(remindDaysBefore, 'remindDaysBefore');
    }
    if (priceAfterTrial != null && priceAfterTrial <= Decimal.zero) {
      throw ArgumentError.value(priceAfterTrial, 'priceAfterTrial');
    }
    final id = newId();
    await _db
        .into(_db.subscriptions)
        .insert(
          SubscriptionsCompanion.insert(
            id: id,
            kind: SubscriptionKind.trial,
            name: trimmed,
            state: SubscriptionState.tracking,
            period: period,
            remindDaysBefore: Value(remindDaysBefore),
            trialEndsAt: Value(trialEndsAt),
            priceAfterTrial: Value(priceAfterTrial),
            createdAt: _now().millisecondsSinceEpoch,
          ),
        );
    return id;
  }

  /// Deletes the row. A shop that was tracked becomes a suggestion again.
  Future<void> delete(String id) => _db.deleteSubscription(id);

  /// Marks the subscription [id] as "not a subscription", so Koban does not ask about the shop again.
  /// Only a row found from payments can change. Returns the Undo, or null when nothing changed.
  Future<Undoable?> stopTracking(String id) async {
    final row = await (_db.select(
      _db.subscriptions,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null ||
        row.kind != SubscriptionKind.charges ||
        row.state == SubscriptionState.ignored) {
      return null;
    }
    Future<void> set(SubscriptionState state, int? cancelledAt) =>
        (_db.update(_db.subscriptions)..where((t) => t.id.equals(id))).write(
          SubscriptionsCompanion(
            state: Value(state),
            cancelledAt: Value(cancelledAt),
          ),
        );
    await set(SubscriptionState.ignored, null);
    return Undoable(changed: 1, undo: () => set(row.state, row.cancelledAt));
  }

  /// Deletes the free trial [id]. Returns the Undo, or null when there is no such trial.
  Future<Undoable?> removeTrial(String id) async {
    final row = await (_db.select(
      _db.subscriptions,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null || row.kind != SubscriptionKind.trial) return null;
    await _db.deleteSubscription(id);
    return Undoable(
      changed: 1,
      undo: () => _db.into(_db.subscriptions).insert(row),
    );
  }

  /// Money out to named shops, grouped by shop key and currency, newest first.
  // ponytail: reads every payment with a shop name on each change; fine for a phone's
  // few thousand rows. Upgrade path: a time window in the query for suggestions.
  Future<Map<(String, String), List<Charge>>> _chargesByShop() async {
    final byShop = <(String, String), List<Charge>>{};
    for (final r in await _db.subscriptionChargeRows().get()) {
      final key = MerchantNormalizer.key(r.merchant);
      if (key == null) continue;
      (byShop[(key, r.currency)] ??= []).add(
        Charge(
          merchantKey: key,
          displayName: r.merchant!.trim(),
          amount: r.charged,
          currency: r.currency,
          timeMs: r.timeMs,
        ),
      );
    }
    for (final list in byShop.values) {
      list.sort((a, b) => b.timeMs.compareTo(a.timeMs));
    }
    return byShop;
  }
}
