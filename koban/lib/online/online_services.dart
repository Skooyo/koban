import 'dart:developer' as developer;

import 'package:http/http.dart' show Client;
import 'package:supabase/supabase.dart';

import '../data/category_repository.dart';
import '../data/database.dart';
import '../data/settings_store.dart';
import 'google_accounts.dart';
import 'group_repository.dart';
import 'group_session.dart';
import 'online_config.dart';
import 'online_http.dart';
import 'receipt_cloud_client.dart';
import 'secret_store.dart';

/// The online parts of the app: the build-time settings, the shared HTTP client,
/// the secrets and the Supabase client. Every network call first reads [allowed].
class OnlineServices {
  OnlineServices({
    required this.config,
    required this.http,
    required this.secrets,
    required this.settings,
    required this._db,
    this._now = DateTime.now,
    this._google,
    this._drive,
  });

  final GoogleAccounts? _google;
  final DriveAccess? _drive;

  /// One object for both, because the plugin starts one time in each process.
  late final _phone = PhoneGoogleAccounts(config.googleWebClientId);

  final KobanDatabase _db;
  final DateTime Function() _now;

  final OnlineConfig config;

  /// The one HTTP client of the app. Tests give a `MockClient`.
  final Client http;
  final SecretStore secrets;
  final KobanSettings settings;

  /// The Supabase client, made at the first use (it starts a JSON isolate).
  /// Automatic token refresh is off, so no timer makes a call when Online features are off.
  SupabaseClient get supabase => _supabase ??= SupabaseClient(
    config.supabaseUrl,
    config.supabaseKey,
    httpClient: TimeoutClient(http),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    // One try for each read, as 0.1.1. Only `supabase.rest` and `supabase.rpc` use
    // these options: `supabase.from` ignores them (supabase 2.16.5), so the
    // group code calls `rest.from`.
    postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
  );
  SupabaseClient? _supabase;

  /// Stops the Supabase client and its JSON isolate, when the client was made.
  /// The app never calls it: the client lives with the process. Tests call it.
  Future<void> dispose() async => _supabase?.dispose();

  /// The group sign-in. It listens to the auth events of [supabase].
  late final GroupSession session = GroupSession(this);

  /// Google sign-in. Tests give a fake.
  late final GoogleAccounts google = _google ?? _phone;

  /// Access to Koban's files in Google Drive. Tests give a fake.
  late final DriveAccess drive = _drive ?? _phone;

  /// The groups: reads, actions and the shared totals sync. Made at the first use.
  late final GroupRepository groups = GroupRepository(
    online: this,
    session: session,
    google: google,
    db: _db,
    now: _now,
  );

  /// The receipt functions of Koban's server.
  late final ReceiptCloudClient receiptCloud = ReceiptCloudClient(this);

  /// Asks Claude to check what the phone heard. Null with no invite code.
  /// The future never throws.
  Future<SpeechCheck>? checkSpeech(List<String> hearings) {
    final token = secrets.deviceToken.value;
    return token.isEmpty ? null : _checkSpeech(hearings, token);
  }

  Future<SpeechCheck> _checkSpeech(List<String> hearings, String token) async {
    try {
      final categories = await CategoryRepository(_db).getAll();
      final check = await receiptCloud.checkSpeech(
        hearings,
        token,
        today: _now(),
        categories: [for (final c in categories) c.name],
      );
      if (check case SpeechNotChecked(tokenRevoked: true)) {
        try {
          await secrets.setDeviceToken('');
        } catch (e) {
          developer.log(
            'Remove device token failed (${e.runtimeType})',
            name: 'Online',
          );
        }
      }
      return check;
    } catch (e) {
      developer.log('Speech check failed: ${e.runtimeType}', name: 'Online');
      return const SpeechNotChecked(ReceiptCloudClient.notReachable);
    }
  }

  /// Trades the invite code for a device token and stores the token (never the code).
  /// Gives an error message for the person, or null when it worked.
  Future<String?> useInviteCode(String code) async {
    final Registration r;
    try {
      r = await receiptCloud.register(code);
    } catch (e) {
      // Log only the type: the message of a body error can hold the token.
      developer.log(
        'Invite code check failed: ${e.runtimeType}',
        name: 'Online',
      );
      return "Koban's server had a problem. Try again later.";
    }
    switch (r) {
      case RegistrationFailed(:final message):
        return message;
      case RegistrationOk(:final deviceToken):
        try {
          await secrets.setDeviceToken(deviceToken);
        } catch (e) {
          developer.log(
            'Invite code save failed: ${e.runtimeType}',
            name: 'Online',
          );
          return 'Koban could not save the invite code on this phone. Try again.';
        }
        return null;
    }
  }

  /// True when the Online features switch is on.
  bool get allowed => settings.onlineFeatures.value;
}
