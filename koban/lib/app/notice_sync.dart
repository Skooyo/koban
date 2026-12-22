import 'dart:async';
import 'dart:developer' as developer;

import '../data/database.dart';
import '../data/settings_store.dart';
import '../device/device_control.dart';

/// Keeps the phone in step with the app: which payments wait, and when the evening message comes.
/// The capture engine does the same for the payments that it stores or saves.
class NoticeSync {
  NoticeSync({
    required this._waiting,
    required this._settings,
    required this._device,
  });

  final Stream<List<PendingPayment>> _waiting;
  final KobanSettings _settings;
  final DeviceControl _device;

  StreamSubscription<void>? _sub;

  void start() {
    _sub = _waiting.listen(
      (rows) => _send(() => _device.setWaiting([for (final p in rows) p.id])),
      onError: _log,
    );
    _settings.alerts.addListener(_plan);
    _settings.eveningHour.addListener(_plan);
    _plan();
  }

  void _plan() =>
      _send(() => _device.scheduleEvening(_settings.eveningAlarmHour));

  Future<void> _send(Future<void> Function() call) async {
    try {
      await call();
    } catch (e, s) {
      _log(e, s);
    }
  }

  void dispose() {
    unawaited(_sub?.cancel());
    _settings.alerts.removeListener(_plan);
    _settings.eveningHour.removeListener(_plan);
  }

  void _log(Object e, StackTrace s) => developer.log(
    'Phone not told',
    name: 'NoticeSync',
    error: e,
    stackTrace: s,
  );
}
