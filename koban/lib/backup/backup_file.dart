import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../data/database.dart';
import '../data/qr_store.dart';
import '../data/settings_store.dart';
import '../data/user_error.dart';

/// What a backup holds, for the question before a restore.
class BackupInfo {
  const BackupInfo({required this.madeAt, required this.payments});

  final DateTime madeAt;

  /// How many saved payments it has.
  final int payments;
}

const _notABackup = KobanUserError('That file is not a Koban backup.');

/// The names that a QR picture can have. A backup file comes from outside, so no other name is written.
final _qrName = RegExp(r'^[A-Za-z0-9-]+\.img$');

/// Writes and reads backup files. A backup is a compressed copy of the database, with two more
/// tables: `koban_backup` (the time, the count and the settings) and `koban_backup_files` (the QR
/// pictures). It has no sign-in key: those are in the secrets store.
class BackupFiles {
  BackupFiles({
    required this._db,
    required this._settings,
    required this._qr,
    required this._cacheDir,
    required this._now,
  });

  final KobanDatabase _db;
  final KobanSettings _settings;
  final QrStore _qr;
  final Future<Directory> Function() _cacheDir;
  final DateTime Function() _now;

  Future<int> countPayments() async =>
      (await _db.customSelect('SELECT COUNT(*) AS c FROM expenses').getSingle())
          .read<int>('c');

  /// Writes everything on this phone to [to].
  Future<BackupInfo> write(File to) async {
    final info = BackupInfo(madeAt: _now(), payments: await countPayments());
    final settings = jsonEncode(await _settings.exportValues());
    final qrDir = p.dirname(await _qr.minePath());
    final raw = await _tempDatabase();
    try {
      // One consistent copy, also while the capture engine writes.
      await _db.customStatement('VACUUM INTO ?', [raw.path]);
      final rawPath = raw.path;
      final toPath = to.path;
      final meta = {
        'madeAt': '${info.madeAt.millisecondsSinceEpoch}',
        'payments': '${info.payments}',
        'settings': settings,
      };
      await Isolate.run(() => _pack(rawPath, toPath, qrDir, meta));
      return info;
    } finally {
      await _deleteDatabase(raw);
    }
  }

  /// Reads what [file] holds and changes nothing.
  /// A file that Koban cannot restore gives a [KobanUserError].
  Future<BackupInfo> read(File file) async {
    final raw = await _tempDatabase();
    try {
      return (await _unpack(file, raw)).info;
    } finally {
      await _deleteDatabase(raw);
    }
  }

  /// Replaces everything on this phone with [file]. The rows change in one transaction,
  /// so a problem leaves the phone as it was.
  Future<void> restore(File file) async {
    final raw = await _tempDatabase();
    try {
      final backup = await _unpack(file, raw);
      // Opening it brings a backup of an older Koban to the tables of this version.
      final copy = KobanDatabase(NativeDatabase(raw));
      try {
        await copy.customSelect('SELECT 1').get();
      } finally {
        await copy.close();
      }
      await _db.customStatement('ATTACH DATABASE ? AS restored', [raw.path]);
      try {
        await _db.transaction(() => _copyRows(backup.pictures.keys.toSet()));
      } finally {
        await _db.customStatement('DETACH DATABASE restored');
      }
      await _putPictures(backup.pictures);
      await _settings.importValues(backup.settings);
      _db.markTablesUpdated(_db.allTables);
    } finally {
      await _deleteDatabase(raw);
    }
  }

  Future<void> _copyRows(Set<String> pictures) async {
    for (final table in _db.allTables) {
      final name = '"${table.actualTableName}"';
      final columns = table.$columns.map((c) => '"${c.name}"').join(', ');
      await _db.customStatement('DELETE FROM main.$name');
      await _db.customStatement(
        'INSERT INTO main.$name ($columns) SELECT $columns FROM restored.$name',
      );
    }
    // The pictures can be in another folder on this phone.
    final dir = p.dirname(await _qr.minePath());
    final people = await _db
        .customSelect(
          'SELECT id, qrPath FROM split_people WHERE qrPath IS NOT NULL',
        )
        .get();
    for (final person in people) {
      final file = person.read<String>('qrPath').split(RegExp(r'[/\\]')).last;
      await _db.customStatement(
        'UPDATE split_people SET qrPath = ? WHERE id = ?',
        [
          pictures.contains(file) ? p.join(dir, file) : null,
          person.read<String>('id'),
        ],
      );
    }
  }

  Future<void> _putPictures(Map<String, Uint8List> pictures) async {
    final dir = Directory(p.dirname(await _qr.minePath()));
    if (await dir.exists()) {
      for (final f in await dir.list().toList()) {
        if (f is File && !pictures.containsKey(p.basename(f.path))) {
          await _qr.delete(f.path);
        }
      }
    }
    for (final MapEntry(key: name, value: bytes) in pictures.entries) {
      await _qr.put(p.join(dir.path, name), bytes, null);
    }
  }

  Future<_Backup> _unpack(File file, File raw) async {
    final from = file.path;
    final to = raw.path;
    final newest = _db.schemaVersion;
    return Isolate.run(() => _open(from, to, newest));
  }

  Future<File> _tempDatabase() async {
    final dir = await _cacheDir();
    await dir.create(recursive: true);
    return File(
      p.join(dir.path, 'backup-${DateTime.now().microsecondsSinceEpoch}.db'),
    );
  }

  static Future<void> _deleteDatabase(File raw) async {
    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      final f = File('${raw.path}$suffix');
      if (await f.exists()) await f.delete();
    }
  }
}

class _Backup {
  const _Backup(this.info, this.settings, this.pictures);

  final BackupInfo info;
  final Map<String, Object?> settings;
  final Map<String, Uint8List> pictures;
}

/// Adds the settings and the pictures to the database copy at [raw], and compresses it to [to].
void _pack(String raw, String to, String qrDir, Map<String, String> meta) {
  final db = sqlite3.open(raw);
  try {
    db.execute('CREATE TABLE koban_backup (key TEXT PRIMARY KEY, value TEXT)');
    db.execute(
      'CREATE TABLE koban_backup_files (name TEXT PRIMARY KEY, bytes BLOB)',
    );
    for (final MapEntry(:key, :value) in meta.entries) {
      db.execute('INSERT INTO koban_backup VALUES (?, ?)', [key, value]);
    }
    final dir = Directory(qrDir);
    if (dir.existsSync()) {
      for (final f in dir.listSync().whereType<File>()) {
        final name = p.basename(f.path);
        if (!_qrName.hasMatch(name)) continue;
        db.execute('INSERT INTO koban_backup_files VALUES (?, ?)', [
          name,
          f.readAsBytesSync(),
        ]);
      }
    }
  } finally {
    db.close();
  }
  // A stop of the app halfway must not leave half a file under the final name.
  final part = File('$to.part')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(gzip.encode(File(raw).readAsBytesSync()), flush: true);
  final target = File(to);
  if (target.existsSync()) target.deleteSync();
  part.renameSync(to);
}

/// Opens the backup [from] as a database at [raw] and checks it.
_Backup _open(String from, String raw, int newestVersion) {
  try {
    File(raw).writeAsBytesSync(gzip.decode(File(from).readAsBytesSync()));
  } on FormatException {
    throw _notABackup;
  } on ArgumentError {
    throw _notABackup;
  }
  Database? db;
  try {
    db = sqlite3.open(raw);
    if (db.select('PRAGMA quick_check').first.columnAt(0) != 'ok') {
      throw const KobanUserError('That backup is damaged.');
    }
    final meta = {
      for (final r in db.select('SELECT key, value FROM koban_backup'))
        r['key'] as String: r['value'] as String,
    };
    final version = db.userVersion;
    if (version > newestVersion) {
      throw const KobanUserError(
        'That backup is from a newer Koban. Update Koban, then try again.',
      );
    }
    if (version < 1) throw _notABackup;
    return _Backup(
      BackupInfo(
        madeAt: DateTime.fromMillisecondsSinceEpoch(int.parse(meta['madeAt']!)),
        payments: int.parse(meta['payments']!),
      ),
      jsonDecode(meta['settings']!) as Map<String, Object?>,
      {
        for (final r in db.select('SELECT name, bytes FROM koban_backup_files'))
          if (_qrName.hasMatch(r['name'] as String))
            r['name'] as String: r['bytes'] as Uint8List,
      },
    );
  } on SqliteException {
    throw _notABackup;
  } on FormatException {
    throw _notABackup;
  } on TypeError {
    throw _notABackup;
  } finally {
    db?.close();
  }
}
