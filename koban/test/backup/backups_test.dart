import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/backup/backup_file.dart';
import 'package:koban/backup/csv_export.dart';
import 'package:koban/data/user_error.dart';
import 'package:koban/online/google_accounts.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../support/harness.dart';

/// A Google Drive in memory: the folder, the resumable upload, the list, the download and the delete.
class FakeDrive implements DriveAccess {
  final files = <String, ({Map<String, Object?> meta, List<int> bytes})>{};
  final tokens = ['token-1'];
  var folders = 0;
  var _next = 0;
  Map<String, Object?>? _uploading;

  /// The next answers have this status.
  int? failWith;
  var failBody = '';

  late final http.Client client = MockClient((r) async {
    if (r.headers['authorization'] != 'Bearer ${tokens.first}') {
      return http.Response('', 401);
    }
    if (failWith case final status?) return http.Response(failBody, status);
    http.Response json(Object? o) =>
        http.Response.bytes(utf8.encode(jsonEncode(o)), 200);
    final q = r.url.queryParameters['q'] ?? '';
    switch ((r.method, r.url.path)) {
      case ('GET', '/drive/v3/files') when q.contains('mimeType'):
        return json({
          'files': [
            if (folders > 0) {'id': 'folder'},
          ],
        });
      case ('GET', '/drive/v3/files'):
        return json({
          'files': [
            for (final MapEntry(:key, :value) in files.entries)
              {'id': key, 'appProperties': value.meta['appProperties']},
          ],
        });
      case ('POST', '/drive/v3/files'):
        folders++;
        return json({'id': 'folder'});
      case ('POST', '/upload/drive/v3/files'):
        _uploading = jsonDecode(r.body) as Map<String, Object?>;
        return http.Response(
          '',
          200,
          headers: {'location': 'https://www.googleapis.com/session/1'},
        );
      case ('PUT', '/session/1'):
        final id = 'file-${_next++}';
        files[id] = (meta: _uploading!, bytes: r.bodyBytes);
        return json({'id': id});
      case ('GET', final path):
        return http.Response.bytes(files[path.split('/').last]!.bytes, 200);
      case ('DELETE', final path):
        files.remove(path.split('/').last);
        return http.Response('', 204);
    }
    fail('unexpected ${r.method} ${r.url}');
  });

  @override
  Future<String?> connectDrive() async => 'ali@example.com';

  @override
  Future<String?> driveToken(String email) async => tokens.last;

  @override
  Future<void> forgetDriveToken(String token) async => tokens.remove(token);
}

Future<void> addPayment(AppServices s, String id, {String? trip}) =>
    s.db.customStatement(
      'INSERT INTO expenses (id, amount, currency, merchant, rawNotificationText, sourcePackage, '
      'notificationPostTime, createdAt, dedupKey, status, confidence, transactionType, '
      'privateToGroups, tripId, notes) '
      "VALUES (?, '12.50', 'MYR', '=Kedai \"A\"', '', 'manual', ?, 0, ?, 'EDITED', 'HIGH', 'WITHDRAW', 0, ?, 'lunch, two')",
      [id, DateTime(2026, 11, 3, 9, 5).millisecondsSinceEpoch, id, trip],
    );

BackupFiles filesOf(AppServices s) => BackupFiles(
  db: s.db,
  settings: s.settings,
  qr: s.qr,
  cacheDir: s.cacheDir,
  now: s.now,
);

Future<List<String>> paymentIds(AppServices s) async =>
    [for (final e in await s.db.select(s.db.expenses).get()) e.id]..sort();

Matcher userError(String text) =>
    throwsA(isA<KobanUserError>().having((e) => e.message, 'message', text));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// A phone that saves files into [saved] and picks [picked].
  Future<AppServices> phone({
    FakeDrive? drive,
    Map<String, Object> prefs = const {},
    DateTime? now,
  }) => testServices(http: drive?.client, drive: drive, prefs: prefs, now: now);

  test('a backup brings payments, people, pictures and settings to another phone, and can be undone', () async {
    final old = await phone(
      prefs: {
        'dark_mode': true,
        'evening_hour': 20,
        'payment_app_allowlist': ['com.maybank2u.life'],
        'alert_check': false,
      },
    );
    final tripId = await old.trips.save(
      name: 'Bandung',
      startDay: '2026-11-01',
      endDay: '2026-11-05',
      rates: const {},
    );
    await addPayment(old, 'p1', trip: tripId);
    await addPayment(old, 'p2');
    final qrPath = await old.qr.minePath();
    await old.qr.put(qrPath, utf8.encode('my qr'), null);
    final aaronQr = '${File(qrPath).parent.path}/aaron-1.img';
    await old.qr.put(aaronQr, utf8.encode('aaron qr'), null);
    await old.db.customStatement(
      "INSERT INTO split_people (id, name, lastUsedAt, qrPath) VALUES ('aaron-1', 'Aaron', 1, ?)",
      [aaronQr],
    );
    final file = File('${File(qrPath).parent.parent.path}/out.koban');
    final info = await filesOf(old).write(file);
    expect(info.payments, 2);

    final fresh = await phone(prefs: {'evening_hour': 22});
    await addPayment(fresh, 'new-1');
    expect((await fresh.backups.read(file)).payments, 2);
    await fresh.backups.restore(file);

    expect(await paymentIds(fresh), ['p1', 'p2']);
    expect((await fresh.trips.getAll()).single.name, 'Bandung');
    final aaron = (await fresh.db.select(fresh.db.splitPeople).get()).single;
    // The picture is in the folder of the new phone.
    expect(File(aaron.qrPath!).readAsStringSync(), 'aaron qr');
    expect(
      File(aaron.qrPath!).parent.path,
      File(await fresh.qr.minePath()).parent.path,
    );
    expect(File(await fresh.qr.minePath()).readAsStringSync(), 'my qr');
    expect(fresh.settings.darkMode.value, isTrue);
    expect(fresh.settings.eveningHour.value, 20);
    expect(fresh.settings.paymentApps.value, {'com.maybank2u.life'});

    expect(fresh.backups.hasBeforeRestore, isTrue);
    await fresh.backups.undoRestore();
    expect(await paymentIds(fresh), ['new-1']);
    expect(fresh.settings.eveningHour.value, 22);
    expect(fresh.settings.darkMode.value, isFalse);
    expect(fresh.backups.hasBeforeRestore, isFalse);
  });

  test(
    'a file that is not a backup, or is from a newer Koban, changes nothing',
    () async {
      final s = await phone();
      await addPayment(s, 'p1');
      final dir = File(await s.qr.minePath()).parent.parent;
      final photo = File('${dir.path}/photo.koban')
        ..writeAsBytesSync([1, 2, 3]);
      await expectLater(
        s.backups.restore(photo),
        userError('That file is not a Koban backup.'),
      );

      final good = File('${dir.path}/good.koban');
      await filesOf(s).write(good);
      final raw = '${dir.path}/newer.db';
      File(raw).writeAsBytesSync(gzip.decode(good.readAsBytesSync()));
      final db = sql.sqlite3.open(raw)..userVersion = s.db.schemaVersion + 1;
      db.close();
      final newer = File('${dir.path}/newer.koban')
        ..writeAsBytesSync(gzip.encode(File(raw).readAsBytesSync()));
      await expectLater(
        s.backups.restore(newer),
        userError(
          'That backup is from a newer Koban. Update Koban, then try again.',
        ),
      );
      expect(await paymentIds(s), ['p1']);
    },
  );

  test(
    'a backup of an older Koban comes back with the tables of this version',
    () async {
      final s = await phone();
      await addPayment(s, 'p1');
      final dir = File(await s.qr.minePath()).parent.parent;
      final now = File('${dir.path}/now.koban');
      await filesOf(s).write(now);
      // The same backup as version 5 wrote it: without the shared trips and the note of a card.
      final raw = '${dir.path}/older.db';
      File(raw).writeAsBytesSync(gzip.decode(now.readAsBytesSync()));
      final db = sql.sqlite3.open(raw)
        ..execute('DROP TABLE trip_copies')
        ..execute('DROP TABLE trip_outbox')
        ..execute('ALTER TABLE pending_payments DROP COLUMN notes')
        ..userVersion = 5;
      db.close();
      final older = File('${dir.path}/older.koban')
        ..writeAsBytesSync(gzip.encode(File(raw).readAsBytesSync()));

      await addPayment(s, 'p2');
      await s.backups.restore(older);
      expect(await paymentIds(s), ['p1']);
      expect(await s.sharedTrips.getAll(), isEmpty);
    },
  );

  test('the weekly backup runs when it is due, keeps 4 of this phone and leaves another phone alone', () async {
    final drive = FakeDrive();
    drive.files['other'] = (
      meta: {
        'appProperties': {
          'koban': 'backup',
          'madeAt': '${DateTime(2025).millisecondsSinceEpoch}',
          'payments': '900',
          'phone': 'old-phone',
        },
      },
      bytes: const [],
    );
    for (var i = 1; i <= 5; i++) {
      drive.files['mine-$i'] = (
        meta: {
          'appProperties': {
            'koban': 'backup',
            'madeAt': '${DateTime(2026, 10, i).millisecondsSinceEpoch}',
            'payments': '$i',
            'phone': 'this-phone',
          },
        },
        bytes: const [],
      );
    }
    final now = DateTime(2026, 11, 13, 12);
    Future<AppServices> after(int days) async {
      final s = await phone(
        drive: drive,
        now: now,
        prefs: {
          'backup_account': 'ali@example.com',
          'backup_phone': 'this-phone',
          'backup_last_at': now
              .subtract(Duration(days: days))
              .millisecondsSinceEpoch,
        },
      );
      await addPayment(s, 'p1');
      await s.backups.backUpIfDue();
      return s;
    }

    await after(6);
    expect(drive.files.length, 6, reason: 'not due yet');

    final s = await after(7);
    expect(s.backups.problem, isNull);
    expect(s.backups.lastAt, now);
    expect(drive.files.keys, ['other', 'mine-3', 'mine-4', 'mine-5', 'file-0']);

    // A second backup of the same day takes the place of the first.
    expect(await s.backups.backUpNow(), isNull);
    expect(drive.files.keys, ['other', 'mine-3', 'mine-4', 'mine-5', 'file-1']);
  });

  test(
    'an empty phone sends no weekly backup, and an old token is renewed',
    () async {
      final drive = FakeDrive();
      final s = await phone(drive: drive);
      expect(await s.backups.connect(), isNull);
      expect(s.backups.email, 'ali@example.com');
      expect(drive.files, isEmpty);

      await addPayment(s, 'p1');
      // The phone gives the old token first. Google refuses it.
      drive.tokens.add('old');
      await s.backups.backUpIfDue();
      expect(s.backups.problem, isNull);
      expect(s.backups.lastPayments, 1);
      expect(drive.files.length, 1);

      final list = await s.backups.listDrive();
      final file = await s.backups.download(list!.single);
      expect((await s.backups.read(file)).payments, 1);
    },
  );

  test('a failed backup says why and is tried again', () async {
    final drive = FakeDrive()..failWith = 403;
    final s = await phone(
      drive: drive,
      prefs: {'backup_account': 'ali@example.com'},
    );
    await addPayment(s, 'p1');
    await s.backups.backUpIfDue();
    expect(
      s.backups.problem,
      'Google Drive refused the backup. Save a backup file for now.',
    );
    drive.failBody = '{"error":{"errors":[{"reason":"storageQuotaExceeded"}]}}';
    expect(
      await s.backups.backUpNow(),
      'Your Google storage is full. Make space, then try again.',
    );
    expect(s.backups.isLate, isTrue);
    drive.failWith = null;
    await s.backups.backUpIfDue();
    expect(s.backups.problem, isNull);
    expect(s.backups.lastAt, DateTime(2026, 11, 13, 12));
  });

  test(
    'the spreadsheet has one line for each payment and runs no formula',
    () async {
      final device = FakeChannel(deviceChannelName, {'saveDocument': true});
      final s = await testServices(device: device);
      await addPayment(s, 'p1');
      final csv = await exportCsv(s.db);
      expect(csv.take(3), [
        0xEF,
        0xBB,
        0xBF,
      ], reason: 'the UTF-8 mark for Excel');
      expect(
        utf8.decode(csv),
        'Date,Time,Type,Shop,Category,Amount,Currency,Your share,Trip,Note\r\n'
        '2026-11-03,09:05,Spent,"\'=Kedai ""A""",,12.50,MYR,12.50,,"lunch, two"\r\n',
      );
      expect(await s.backups.saveCsv(), isTrue);
      final call = device.calls.singleWhere((c) => c.method == 'saveDocument');
      expect((call.arguments as Map)['name'], 'koban-2026-11-13.csv');
      expect((call.arguments as Map)['mimeType'], 'text/csv');
    },
  );
}
