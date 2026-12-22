import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/settings_store.dart';
import '../data/subscription_repository.dart';
import '../device/device_control.dart';
import '../rules/subscription_reminders.dart';

/// Keeps the reminder alarms of the phone in step with the subscriptions.
/// Each time the subscriptions change, and each time the app comes to the front, it plans
/// the reminders again and sends the list to the phone when it is not the one sent last.
class SubscriptionReminderSync {
  SubscriptionReminderSync({
    required this._tracked,
    required this._device,
    required this._now,
    required this._alerts,
  });

  final Stream<List<TrackedSubscription>> _tracked;
  final DeviceControl _device;
  final DateTime Function() _now;

  /// The notifications that are on. With the reminders off, the plan is empty.
  final ValueListenable<Set<KobanAlert>> _alerts;

  StreamSubscription<List<TrackedSubscription>>? _sub;
  AppLifecycleListener? _lifecycle;
  List<TrackedSubscription>? _latest;
  List<Reminder>? _sent;

  /// Starts to listen. The first list of subscriptions sends the first plan.
  void start() {
    _sub = _tracked.listen((list) {
      _latest = list;
      unawaited(replan());
    }, onError: _log);
    _lifecycle = AppLifecycleListener(onResume: replan);
    _alerts.addListener(replan);
  }

  /// Plans again from the last subscriptions at the time now. Sends the plan when it changed.
  Future<void> replan() async {
    final list = _latest;
    if (list == null) return;
    final plan = SubscriptionReminders.plan(
      _alerts.value.contains(KobanAlert.subscriptions) ? list : const [],
      _now().millisecondsSinceEpoch,
    );
    if (_sent != null && listEquals(_sent, plan)) return;
    try {
      await _device.scheduleSubscriptionReminders(plan);
      _sent = plan;
    } catch (e, s) {
      // Not kept as sent, so the next change or resume tries again.
      _log(e, s);
    }
  }

  void dispose() {
    unawaited(_sub?.cancel());
    _lifecycle?.dispose();
    _alerts.removeListener(replan);
  }

  void _log(Object e, StackTrace s) => developer.log(
    'Reminders not scheduled',
    name: 'Reminders',
    error: e,
    stackTrace: s,
  );
}
