import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';

import '../../app/app_services.dart';
import '../../data/subscription_repository.dart';
import '../../data/user_error.dart';
import '../../rules/subscription_rules.dart';

/// The state of the Subscriptions list: what the owner pays each month, the ones that charge
/// soon, the free trials and the cancelled ones.
class SubscriptionsViewModel extends ChangeNotifier with LoadErrors {
  SubscriptionsViewModel(this._s) {
    _sub = _s.subscriptions.watchTracked().listen((rows) {
      _rows = rows;
      notifyListeners();
    }, onError: onLoadError);
  }

  final AppServices _s;
  late final StreamSubscription<List<TrackedSubscription>> _sub;
  List<TrackedSubscription>? _rows;

  /// False until the first database read, so the empty text does not flash.
  bool get loaded => _rows != null;

  /// The time of the clock, in ms.
  int get nowMs => _s.now().millisecondsSinceEpoch;
  DateTime get now => _s.now();

  Iterable<TrackedSubscription> get _all => _rows ?? const [];

  /// Subscriptions found from payments that the owner tracks, the next charge first.
  /// A row with no known next charge goes last.
  List<TrackedCharges> get comingUp =>
      [
        for (final r in _all)
          if (r is TrackedCharges && r.state == SubscriptionState.tracking) r,
      ]..sort((a, b) {
        final x = a.nextChargeAt, y = b.nextChargeAt;
        if (x == null || y == null) {
          return x == y ? 0 : (x == null ? 1 : -1);
        }
        return x.compareTo(y);
      });

  /// Free trials that are not cancelled, the one that ends first on top.
  List<TrackedTrial> get trials => [
    for (final r in _all)
      if (r is TrackedTrial && r.state == SubscriptionState.tracking) r,
  ]..sort((a, b) => a.trialEndsAt.compareTo(b.trialEndsAt));

  /// The cancelled ones, the newest cancel first.
  List<TrackedSubscription> get cancelled => [
    for (final r in _all)
      if (r.state == SubscriptionState.cancelled) r,
  ]..sort((a, b) => b.cancelledAt!.compareTo(a.cancelledAt!));

  /// The rows that count in the monthly total: tracked, in ringgit, with a known price.
  /// Free trials do not count: nothing is charged yet.
  List<TrackedCharges> get _counted => [
    for (final r in comingUp)
      if (r.currency == 'MYR' && r.monthlyCost != null) r,
  ];

  /// What the owner pays each month, in ringgit.
  Decimal get monthlyTotal =>
      _counted.fold(Decimal.zero, (total, r) => total + r.monthlyCost!);

  /// How many subscriptions are in [monthlyTotal].
  int get countedCount => _counted.length;

  /// True when a tracked subscription charges in another currency. It is not in the total.
  bool get hasOtherCurrency => comingUp.any((r) => r.currency != 'MYR');

  /// True when there is nothing to list yet.
  bool get isEmpty => comingUp.isEmpty && trials.isEmpty && cancelled.isEmpty;

  @override
  void dispose() {
    unawaited(_sub.cancel());
    super.dispose();
  }
}
