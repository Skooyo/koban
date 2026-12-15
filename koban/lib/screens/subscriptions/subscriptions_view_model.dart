import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';

import '../../app/app_services.dart';
import '../../data/subscription_overview.dart';
import '../../data/subscription_repository.dart';
import '../../data/user_error.dart';

/// The state of the Subscriptions list: what the owner pays each month, the ones that charge
/// soon, the free trials and the cancelled ones.
class SubscriptionsViewModel extends ChangeNotifier with LoadErrors {
  SubscriptionsViewModel(this._s) {
    _sub = _s.subscriptions.watchTracked().listen((rows) {
      _rows = rows;
      _overview = SubscriptionOverview(rows);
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

  SubscriptionOverview _overview = SubscriptionOverview(const []);

  /// Subscriptions found from payments that the owner tracks, the next charge first.
  List<TrackedCharges> get comingUp => _overview.comingUp;

  /// Free trials that are not cancelled, the one that ends first on top.
  List<TrackedTrial> get trials => _overview.trials;

  /// The cancelled ones, the newest cancel first.
  List<TrackedSubscription> get cancelled => _overview.cancelled;

  /// What the owner pays each month, in ringgit.
  Decimal get monthlyTotal => _overview.monthlyTotal;

  /// How many subscriptions are in [monthlyTotal].
  int get countedCount => _overview.countedCount;

  /// True when a tracked subscription charges in another currency. It is not in the total.
  bool get hasOtherCurrency => _overview.hasOtherCurrency;

  /// True when there is nothing to list yet.
  bool get isEmpty => _overview.isEmpty;

  @override
  void dispose() {
    unawaited(_sub.cancel());
    super.dispose();
  }
}
