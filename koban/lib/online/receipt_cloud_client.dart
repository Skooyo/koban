import 'dart:convert';
import 'dart:io' show IOException;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import '../device/device_control.dart';
import '../rules/receipt_cloud.dart' as rules;
import '../rules/receipt_cloud.dart'
    show CloudRead, CloudReadFailed, CloudReadOk;
import '../rules/spoken_payments.dart';
import 'online_http.dart';
import 'online_services.dart';

/// The answer of Koban's server to an invite code.
sealed class Registration {
  const Registration();
}

/// The server accepted the code and gave a device token.
final class RegistrationOk extends Registration {
  const RegistrationOk(this.deviceToken);
  final String deviceToken;
}

/// The server did not accept the code. [message] is the text for the friend.
final class RegistrationFailed extends Registration {
  const RegistrationFailed(this.message);
  final String message;
}

/// The answer of Claude's check of what the phone heard.
sealed class SpeechCheck {
  const SpeechCheck();
}

/// Claude read the words. [payments] can be empty.
final class SpeechChecked extends SpeechCheck {
  const SpeechChecked(this.payments);
  final List<SpokenPayment> payments;
}

/// There is no answer of Claude. [why] is the text for the person.
final class SpeechNotChecked extends SpeechCheck {
  const SpeechNotChecked(this.why, {this.tokenRevoked = false});
  final String why;
  final bool tokenRevoked;
}

/// Talks to Koban's Supabase edge functions. Port of the 0.1.1 `ReceiptCloudClient`.
class ReceiptCloudClient {
  ReceiptCloudClient(
    this._online, {
    Future<Uint8List?> Function(String path)? shrink,
  }) : _shrink = shrink ?? DeviceControl().shrinkReceipt;

  final OnlineServices _online;

  /// Makes the photo small for the upload.
  final Future<Uint8List?> Function(String path) _shrink;

  /// The text when the Online features switch is off.
  static const onlineOff =
      'Turn on online features in Settings to read with Claude.';

  /// Claude 60 s, then the edge function 70 s, then the app 90 s, as 0.1.1.
  static const _timeout = Duration(seconds: 90);

  /// Words are much faster to read than a photo, and the owner can be waiting.
  static const _speechTimeout = Duration(seconds: 45);

  static const couldNotCheck = 'Claude could not read this.';

  /// Trades an invite code for a device token. With Online features off, it sends no request.
  /// The request has no `Authorization` header, as in 0.1.1.
  Future<Registration> register(String inviteCode) async {
    if (!_online.allowed) return const RegistrationFailed(onlineOff);
    final client = TimeoutClient(_online.http, timeout: _timeout);
    try {
      final r = await client.post(
        _online.config.function('register'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({'inviteCode': inviteCode.trim().toUpperCase()}),
      );
      return switch (r.statusCode) {
        200 => RegistrationOk(
          (jsonDecode(r.body) as Map<String, Object?>)['deviceToken']!
              as String,
        ),
        400 => const RegistrationFailed(
          'The invite code looks like XXXX-XXXX.',
        ),
        429 => const RegistrationFailed(
          'Too many tries. Try again in an hour.',
        ),
        403 => const RegistrationFailed('Invite code not accepted.'),
        _ => const RegistrationFailed(
          "Koban's server had a problem. Try again later.",
        ),
      };
    } on http.ClientException catch (_) {
      return _unreachable;
    } catch (e) {
      if (isNoConnection(e)) return _unreachable;
      rethrow;
    }
  }

  static const notReachable = 'Claude was not reachable.';
  static const couldNotRead =
      "Claude could not read this receipt. This used 1 of today's reads.";

  /// Sends the photo at [path] to Claude. With Online features off, it
  /// sends nothing. The log has the error type only: no body, token, path or photo.
  Future<CloudRead> read(String path, String deviceToken) async {
    if (!_online.allowed) return const CloudReadFailed(onlineOff);
    final Uint8List? photo;
    try {
      photo = await _shrink(path);
    } catch (e) {
      debugPrint('Koban: photo shrink failed (${e.runtimeType})');
      return const CloudReadFailed(notReachable);
    }
    if (photo == null) return const CloudReadFailed(notReachable);
    return _post(
      deviceToken,
      contentType: 'image/jpeg',
      body: photo,
      timeout: _timeout,
      ownLimit: 'You used your 10 Claude reads for today.',
      unreadable: couldNotRead,
      ok: _okOrUnreadable,
      failed: (f) => f,
    );
  }

  /// Sends what the phone heard to Claude, the first 5 [hearings] only, with the date of the
  /// phone and the first 50 [categories]. With Online features off, it sends nothing. The log has
  /// the error type only, never the words.
  Future<SpeechCheck> checkSpeech(
    List<String> hearings,
    String deviceToken, {
    required DateTime today,
    required List<String> categories,
  }) async {
    if (!_online.allowed) return const SpeechNotChecked(onlineOff);
    return _post(
      deviceToken,
      contentType: 'application/json',
      // Bytes, so the client adds no charset to the type.
      body: utf8.encode(
        jsonEncode({
          'today': today.toIso8601String().substring(0, 10),
          'categories': categories.take(50).toList(),
          'heard': hearings.take(5).toList(),
        }),
      ),
      timeout: _speechTimeout,
      ownLimit: 'You used your 30 Claude checks for today.',
      unreadable: couldNotCheck,
      ok: (reply) => switch (SpokenPayments.fromReply(reply, today)) {
        final payments? => SpeechChecked(payments),
        null => const SpeechNotChecked(couldNotCheck),
      },
      failed: (f) => SpeechNotChecked(f.why, tokenRevoked: f.tokenRevoked),
    );
  }

  /// One call of `read-receipt`. [ok] reads a 200 reply, and [failed] gets every other end.
  Future<T> _post<T>(
    String deviceToken, {
    required String contentType,
    required Uint8List body,
    required Duration timeout,
    required String ownLimit,
    required String unreadable,
    required T Function(String reply) ok,
    required T Function(CloudReadFailed failure) failed,
  }) async {
    final client = TimeoutClient(_online.http, timeout: timeout);
    try {
      final r = await client.post(
        _online.config.function('read-receipt'),
        headers: {
          'Authorization': 'Bearer $deviceToken',
          'Content-Type': contentType,
        },
        body: body,
      );
      return switch (r.statusCode) {
        200 => ok(r.body),
        401 => failed(
          const CloudReadFailed(
            'Your invite code is no longer active.',
            tokenRevoked: true,
          ),
        ),
        429 => failed(
          CloudReadFailed(switch (_limit(r.body)) {
            'all' => "Koban reached today's Claude limit.",
            'code' => 'Your invite code used all its Claude reads for today.',
            _ => ownLimit,
          }),
        ),
        502 || 504 => failed(CloudReadFailed(unreadable, usedRead: true)),
        _ => failed(const CloudReadFailed(notReachable)),
      };
    } catch (e) {
      debugPrint('Koban: Claude read failed (${e.runtimeType})');
      // 0.1.1 caught IOException: a TLS failure is also "not reachable".
      if (isNoConnection(e) || e is IOException) {
        return failed(const CloudReadFailed(notReachable));
      }
      rethrow;
    }
  }

  static CloudRead _okOrUnreadable(String body) {
    final read = rules.ReceiptCloudClient.parse(body);
    if (read == null) {
      return const CloudReadFailed(couldNotRead, usedRead: true);
    }
    final left = (jsonDecode(body) as Map<String, Object?>)['readsLeftToday'];
    return CloudReadOk(read, left is num && left >= 0 ? left.toInt() : null);
  }

  static String? _limit(String body) {
    try {
      return (jsonDecode(body) as Map<String, Object?>)['limit'] as String?;
    } catch (_) {
      return null;
    }
  }

  static const _unreachable = RegistrationFailed(
    "Could not reach Koban's server. Check the internet connection.",
  );
}
