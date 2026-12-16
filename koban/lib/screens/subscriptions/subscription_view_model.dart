import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/app_services.dart';
import '../../data/subscription_repository.dart';
import '../../data/undoable.dart';
import '../../data/user_error.dart';
import '../../rules/subscription_rules.dart';
import '../../ui/alerts_off_row.dart';

/// The state of one subscription page. The row can be a subscription found from payments or a free trial.
class SubscriptionViewModel extends ChangeNotifier with LoadErrors {
  SubscriptionViewModel(this._s, this.id) {
    _sub = _s.subscriptions.watchTracked().listen((rows) {
      _loaded = true;
      _row = rows
          .where((r) => r.id == id && r.state != SubscriptionState.ignored)
          .firstOrNull;
      notifyListeners();
    }, onError: onLoadError);
  }

  final AppServices _s;
  final String id;
  late final StreamSubscription<List<TrackedSubscription>> _sub;
  bool _loaded = false;
  TrackedSubscription? _row;

  /// The subscription. Null while it loads and after it is gone.
  TrackedSubscription? get subscription => _row;

  bool _alertsOff = false;

  /// True when Android blocks the notifications of Koban, so no reminder can show.
  bool get alertsOff => _alertsOff;

  /// Reads the notification setting again. The page calls it at the start and when the app comes back.
  Future<void> refreshAlerts() async {
    final off = await alertsBlocked(_s.device);
    if (off == _alertsOff || _disposed) return;
    _alertsOff = off;
    notifyListeners();
  }

  /// Opens the notification settings of Koban.
  Future<void> openAlertSettings() => _s.device.openAppNotificationSettings();

  /// True when the row is deleted or marked "not a subscription": the page closes.
  bool get gone => _loaded && _row == null;

  DateTime get now => _s.now();
  int get nowMs => _s.now().millisecondsSinceEpoch;

  /// The owner cancelled it, now.
  Future<void> markCancelled() => _s.subscriptions.markCancelled(id, nowMs);

  /// The owner did not cancel it after all.
  Future<void> markActive() => _s.subscriptions.markActive(id);

  /// "Not a subscription". Returns the Undo, or null when nothing changed.
  Future<Undoable?> stopTracking() => _s.subscriptions.stopTracking(id);

  /// Deletes a free trial. Returns the Undo, or null when nothing changed.
  Future<Undoable?> deleteTrial() => _s.subscriptions.removeTrial(id);

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub.cancel());
    super.dispose();
  }
}
