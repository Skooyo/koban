import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../capture/payment_apps.dart';
import '../data/ids.dart';
import '../data/user_error.dart';
import '../device/device_control.dart';
import '../online/google_accounts.dart';
import '../online/online_http.dart';
import '../online/online_services.dart';
import 'backup_file.dart';
import 'drive_backups.dart';

/// The weekly backup to Google Drive, backup files, and the restore of both.
class Backups extends ChangeNotifier {
  Backups({
    required this._online,
    required this._files,
    required this._paymentApps,
    required this._device,
    required this._prefs,
    required this._filesDir,
    required this._cacheDir,
    required this._csv,
    required this._now,
  }) : _drive = DriveBackups(_online.http, _online.drive);

  final OnlineServices _online;
  final BackupFiles _files;
  final PaymentApps _paymentApps;
  final DeviceControl _device;
  final SharedPreferencesAsync _prefs;
  final Future<Directory> Function() _filesDir;
  final Future<Directory> Function() _cacheDir;
  final Future<List<int>> Function() _csv;
  final DateTime Function() _now;
  final DriveBackups _drive;

  static const _emailKey = 'backup_account';
  static const _lastKey = 'backup_last_at';
  static const _lastCountKey = 'backup_last_payments';
  static const _phoneKey = 'backup_phone';

  static const _every = Duration(days: 7);

  /// With no backup for this long, Settings shows a warning.
  static const _late = Duration(days: 14);

  static const onlineOff = 'Turn on Online features first.';
  static const _ended = 'Google Drive needs you to sign in again.';

  String? _email;
  DateTime? _lastAt;
  int _lastPayments = 0;
  String? _problem;
  var _busy = false;
  var _hasBeforeRestore = false;
  Future<void>? _loaded;

  /// The Google account of the weekly backup. Null when it is off.
  String? get email => _email;

  /// The last backup in Google Drive that worked.
  DateTime? get lastAt => _lastAt;
  int get lastPayments => _lastPayments;

  /// Why the last backup did not work. Null when it did.
  String? get problem => _problem;
  bool get busy => _busy;

  /// True when the phone still has the data from before the last restore.
  bool get hasBeforeRestore => _hasBeforeRestore;

  /// True when the weekly backup is on but did not work for two weeks.
  bool get isLate =>
      _email != null &&
      _problem != null &&
      (_lastAt == null || _now().difference(_lastAt!) > _late);

  /// Reads the stored state for the screens.
  Future<void> load() async {
    await _loadState();
    _hasBeforeRestore = await (await _beforeRestore()).exists();
    notifyListeners();
  }

  /// Reads the state of the weekly backup one time.
  Future<void> _loadState() => _loaded ??= _load();

  Future<void> _load() async {
    _email = await _prefs.getString(_emailKey);
    final last = await _prefs.getInt(_lastKey);
    _lastAt = last == null ? null : DateTime.fromMillisecondsSinceEpoch(last);
    _lastPayments = await _prefs.getInt(_lastCountKey) ?? 0;
    notifyListeners();
  }

  // ---- Google Drive ----

  /// Turns the weekly backup on and makes the first one. Gives an error text, or null.
  /// A phone with no payments makes none: there is nothing to keep yet.
  Future<String?> connect() => _run(() async {
    if (!await _signIn()) return;
    if (await _files.countPayments() > 0) await _upload();
  });

  /// Signs in for a restore. False when the person cancels.
  Future<bool> _signIn() async {
    if (!_online.allowed) throw const KobanUserError(onlineOff);
    final email = await _online.drive.connectDrive();
    if (email == null) return false;
    await _prefs.setString(_emailKey, email);
    _email = email;
    _problem = null;
    return true;
  }

  /// Turns the weekly backup off. The backups in Google Drive stay.
  Future<void> disconnect() async {
    await _prefs.remove(_emailKey);
    _email = null;
    _problem = null;
    notifyListeners();
  }

  /// Makes a backup in Google Drive now. Gives an error text, or null.
  Future<String?> backUpNow() => _run(_upload);

  /// Makes the weekly backup when one is due. The app calls it at the start and each time it
  /// comes to the front. A failed one is tried again at the next call.
  // ponytail: runs only while the app opens. A person who never opens Koban gets no backup; WorkManager would fix that.
  Future<void> backUpIfDue() async {
    await _loadState();
    final last = _lastAt;
    if (_email == null ||
        _busy ||
        !_online.allowed ||
        (last != null && _now().difference(last) < _every)) {
      return;
    }
    if (await _files.countPayments() == 0) return;
    await _run(_upload);
  }

  Future<void> _upload() async {
    final email = _email;
    if (!_online.allowed) throw const KobanUserError(onlineOff);
    if (email == null) throw const KobanUserError(_ended);
    var phone = await _prefs.getString(_phoneKey);
    if (phone == null) {
      phone = newId();
      await _prefs.setString(_phoneKey, phone);
    }
    final file = await _temp('upload.koban');
    try {
      final info = await _files.write(file);
      await _drive.upload(
        email,
        file,
        madeAt: info.madeAt,
        payments: info.payments,
        phone: phone,
      );
      await _prefs.setInt(_lastKey, info.madeAt.millisecondsSinceEpoch);
      await _prefs.setInt(_lastCountKey, info.payments);
      _lastAt = info.madeAt;
      _lastPayments = info.payments;
      _problem = null;
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  /// The backups in Google Drive, the newest first. It asks for the account when there is none.
  /// Null when the person cancels. A problem gives a [KobanUserError].
  Future<List<DriveBackup>?> listDrive() => _guard(() async {
    if (_email == null && !await _signIn()) return null;
    return _drive.list(_email!);
  });

  /// Downloads [backup] for [restore].
  Future<File> download(DriveBackup backup) => _guard(() async {
    final file = await _temp('download.koban');
    await _drive.download(_email!, backup.id, file);
    return file;
  });

  // ---- Files ----

  /// Saves a backup where the person picks. False when they cancel.
  Future<bool> saveFile() => _guard(() async {
    final file = await _temp('save.koban');
    try {
      await _files.write(file);
      return await _device.saveDocument(
        file.path,
        backupFileName(_now()),
        'application/octet-stream',
      );
    } finally {
      if (await file.exists()) await file.delete();
    }
  });

  /// Saves all payments as a spreadsheet file. False when the person cancels.
  Future<bool> saveCsv() => _guard(() async {
    final file = await _temp('payments.csv');
    try {
      await file.writeAsBytes(await _csv());
      return await _device.saveDocument(
        file.path,
        backupFileName(_now()).replaceFirst('.koban', '.csv'),
        'text/csv',
      );
    } finally {
      if (await file.exists()) await file.delete();
    }
  });

  /// A file that the person picks, or null when they cancel.
  Future<File?> pickFile() => _guard(() async {
    final path = await _device.openDocument();
    return path == null ? null : File(path);
  });

  // ---- Restore ----

  /// What [file] holds. A file that is not a backup gives a [KobanUserError].
  Future<BackupInfo> read(File file) => _files.read(file);

  Future<int> countPayments() => _files.countPayments();

  /// Replaces the data of this phone with [file]. The data from before stays in a file,
  /// so [undoRestore] can bring it back.
  Future<void> restore(File file) => _guard(() async {
    final before = await _beforeRestore();
    if (await _files.countPayments() > 0) {
      await _files.write(before);
    } else if (await before.exists()) {
      await before.delete();
    }
    await _files.restore(file);
    await _paymentApps.syncToNative();
    _hasBeforeRestore = await before.exists();
  });

  /// Brings back the data from before the last restore.
  Future<void> undoRestore() => _guard(() async {
    final before = await _beforeRestore();
    await _files.restore(before);
    await _paymentApps.syncToNative();
    await before.delete();
    _hasBeforeRestore = false;
  });

  Future<File> _beforeRestore() async =>
      File(p.join((await _filesDir()).path, 'backup', 'before-restore.koban'));

  Future<File> _temp(String name) async {
    final dir = Directory(p.join((await _cacheDir()).path, 'backup'));
    await dir.create(recursive: true);
    return File(p.join(dir.path, name));
  }

  /// Runs [work] for the weekly backup and keeps its problem for the screen.
  Future<String?> _run(Future<void> Function() work) async {
    try {
      await _guard(work);
      return null;
    } on KobanUserError catch (e) {
      _problem = e.message;
      notifyListeners();
      return e.message;
    }
  }

  /// Runs one job at a time and turns each error into a text for the person.
  Future<T> _guard<T>(Future<T> Function() work) async {
    if (_busy) {
      throw const KobanUserError('Koban is still busy with a backup.');
    }
    _busy = true;
    notifyListeners();
    try {
      await _loadState();
      return await work();
    } on KobanUserError {
      rethrow;
    } on GoogleSignInError catch (e) {
      throw KobanUserError(e.message);
    } on DriveAccessEnded {
      throw const KobanUserError(_ended);
    } on DriveError catch (e) {
      debugPrint('Koban: Google Drive answered ${e.status}');
      throw KobanUserError(
        e.full
            ? 'Your Google storage is full. Make space, then try again.'
            : e.status == 403
            ? 'Google Drive refused the backup. Save a backup file for now.'
            : 'Google Drive had a problem. Try again later.',
      );
    } catch (e) {
      // The type only: a message can hold a path or a token.
      debugPrint('Koban: backup failed (${e.runtimeType})');
      throw KobanUserError(
        isNoConnection(e)
            ? 'Could not reach Google Drive. Check the internet connection.'
            : 'The backup did not work. Check the free space on this phone and try again.',
      );
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
