import 'package:shared_preferences/shared_preferences.dart';

import '../data/database.dart';
import '../data/legacy_import.dart' show ImportResult;
import '../data/pending_payment_repository.dart';
import '../data/settings_store.dart';
import '../device/device_control.dart';
import '../online/secret_store.dart';
import 'capture_host.dart';
import 'capture_worker.dart';
import 'charge_alerts.dart';
import 'payment_apps.dart';
import 'payment_notices.dart';

/// Starts capture in the background engine.
///
/// The drain handler is set first, so a native `drain` call always has a
/// listener. When [open] fails, this function throws, and the next `drain`
/// call tries to open again and then reads the queue. After the open, the
/// worker reads the rows that the queue got before Dart was ready.
Future<CaptureWorker> runCapture({
  required CaptureHost host,
  required Future<(KobanDatabase, ImportResult)> Function() open,
  required SharedPreferencesAsync prefs,
  DeviceControl? device,
}) async {
  Future<CaptureWorker>? starting;

  Future<CaptureWorker> start() async {
    final (db, _) = await open();
    final phone = device ?? DeviceControl();
    return CaptureWorker(
      host: host,
      payments: PendingPaymentRepository(db),
      paymentApps: PaymentApps(prefs, host),
      alerts: ChargeAlerts(db: db, device: phone),
      notices: PaymentNotices(
        db: db,
        settings: await KobanSettings.load(
          prefs,
          secrets: SecretStore.forPhone(),
        ),
        device: phone,
        host: host,
      ),
    );
  }

  // A failed start is not kept, so the next call tries again.
  Future<CaptureWorker> ready() =>
      starting ??= start().catchError((Object e, StackTrace s) {
        starting = null;
        Error.throwWithStackTrace(e, s);
      });

  host.onDrain(() async => (await ready()).drain());
  final worker = await ready();
  await worker.drain();
  return worker;
}
