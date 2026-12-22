import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../online/google_accounts.dart';
import '../online/online_http.dart';

/// Google took the access away, so the person must connect again.
class DriveAccessEnded implements Exception {
  const DriveAccessEnded();
}

/// Google Drive answered with an error. [status] is the HTTP status.
class DriveError implements Exception {
  const DriveError(this.status, {this.full = false});

  final int status;

  /// True when the Google storage of the person is full.
  final bool full;

  @override
  String toString() => 'DriveError($status)';
}

/// A backup in Google Drive.
class DriveBackup {
  const DriveBackup({
    required this.id,
    required this.madeAt,
    required this.payments,
    required this.phone,
  });

  final String id;
  final DateTime madeAt;
  final int payments;

  /// The random id of the phone that made it.
  final String? phone;
}

/// The "Koban backups" folder in the person's own Google Drive.
/// The access covers only the files that Koban made.
class DriveBackups {
  DriveBackups(http.Client client, this._access)
    : _http = TimeoutClient(client, timeout: const Duration(minutes: 2));

  final http.Client _http;
  final DriveAccess _access;

  static const folderName = 'Koban backups';

  /// How many backups of one phone stay.
  static const keep = 4;

  static const _folderType = 'application/vnd.google-apps.folder';
  static final _files = Uri.https('www.googleapis.com', '/drive/v3/files');

  /// The backups, the newest first.
  Future<List<DriveBackup>> list(String email) async {
    final r = await _send(
      email,
      'GET',
      _files.replace(
        queryParameters: {
          'q': "appProperties has { key='koban' and value='backup' } and trashed = false",
          'orderBy': 'createdTime desc',
          'pageSize': '100',
          'fields': 'files(id,appProperties)',
        },
      ),
    );
    final found = [
      for (final f in _json(r)['files']! as List)
        if (f case {
          'id': final String id,
          'appProperties': {
            'madeAt': final String madeAt,
            'payments': final String payments,
          },
        })
          DriveBackup(
            id: id,
            madeAt: DateTime.fromMillisecondsSinceEpoch(int.parse(madeAt)),
            payments: int.parse(payments),
            phone: (f['appProperties'] as Map)['phone'] as String?,
          ),
    ];
    return found..sort((a, b) => b.madeAt.compareTo(a.madeAt));
  }

  /// Uploads [file], then deletes the old backups of the same [phone]: the ones of the same day,
  /// and all but the newest [keep]. Backups of another phone stay.
  Future<void> upload(
    String email,
    File file, {
    required DateTime madeAt,
    required int payments,
    required String phone,
  }) async {
    final folder = await _folder(email);
    final start = await _send(
      email,
      'POST',
      Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
        'uploadType': 'resumable',
        'fields': 'id',
      }),
      json: {
        'name': backupFileName(madeAt),
        'parents': [folder],
        'appProperties': {
          'koban': 'backup',
          'madeAt': '${madeAt.millisecondsSinceEpoch}',
          'payments': '$payments',
          'phone': phone,
        },
      },
    );
    final session = Uri.parse(start.headers['location']!);
    final done = await _send(
      email,
      'PUT',
      session,
      bytes: await file.readAsBytes(),
    );
    final id = _json(done)['id'];
    bool sameDay(DateTime t) =>
        t.year == madeAt.year && t.month == madeAt.month && t.day == madeAt.day;
    final older = [
      for (final b in await list(email))
        if (b.phone == phone && b.id != id) b,
    ];
    final days = older.where((b) => !sameDay(b.madeAt)).toList();
    for (final b in [
      ...older.where((b) => sameDay(b.madeAt)),
      ...days.skip(keep - 1),
    ]) {
      await _send(
        email,
        'DELETE',
        _files.replace(path: '${_files.path}/${b.id}'),
      );
    }
  }

  /// Downloads the backup [id] to [to].
  Future<void> download(String email, String id, File to) async {
    final r = await _send(
      email,
      'GET',
      _files.replace(
        path: '${_files.path}/$id',
        queryParameters: {'alt': 'media'},
      ),
    );
    await to.parent.create(recursive: true);
    await to.writeAsBytes(r.bodyBytes, flush: true);
  }

  Future<String> _folder(String email) async {
    final found = await _send(
      email,
      'GET',
      _files.replace(
        queryParameters: {
          'q':
              "mimeType = '$_folderType' and name = '$folderName' and trashed = false",
          'fields': 'files(id)',
        },
      ),
    );
    if (_json(found)['files'] case [{'id': final String id}, ...]) return id;
    final made = await _send(
      email,
      'POST',
      _files.replace(queryParameters: {'fields': 'id'}),
      json: {'name': folderName, 'mimeType': _folderType},
    );
    return _json(made)['id']! as String;
  }

  static Map<String, Object?> _json(http.Response r) =>
      jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, Object?>;

  Future<http.Response> _send(
    String email,
    String method,
    Uri url, {
    Object? json,
    List<int>? bytes,
  }) async {
    for (var retry = false; ; retry = true) {
      final token = await _access.driveToken(email);
      if (token == null) throw const DriveAccessEnded();
      final request = http.Request(method, url)
        ..headers['authorization'] = 'Bearer $token';
      if (json != null) {
        request
          ..headers['content-type'] = 'application/json; charset=utf-8'
          ..bodyBytes = utf8.encode(jsonEncode(json));
      } else if (bytes != null) {
        request
          ..headers['content-type'] = 'application/octet-stream'
          ..bodyBytes = bytes;
      }
      final r = await http.Response.fromStream(await _http.send(request));
      if (r.statusCode < 300) return r;
      if (r.statusCode != 401) {
        throw DriveError(
          r.statusCode,
          full: r.body.contains('storageQuotaExceeded'),
        );
      }
      // The phone can hold a token that ran out. Take a new one, one time.
      await _access.forgetDriveToken(token);
      if (retry) throw const DriveAccessEnded();
    }
  }
}

/// "koban-2026-12-22.koban"
String backupFileName(DateTime t) =>
    'koban-${t.year}-${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}.koban';
