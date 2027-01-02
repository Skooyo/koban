import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../online/secret_store.dart';

/// The notifications that Koban sends itself and that the owner can turn off.
enum KobanAlert {
  /// The question right after each new payment.
  eachPayment('alert_each_payment'),

  /// Payments that wait, in the evening.
  check('alert_check'),

  /// Money that people owe, on Saturday evening.
  owed('alert_owed'),

  /// What the week cost, on Sunday evening.
  week('alert_week', on: false),

  /// What last month cost, on the evening of the 1st.
  month('alert_month'),
  budgets('alert_budgets'),
  subscriptions('alert_subscriptions');

  const KobanAlert(this.key, {this.on = true});

  /// The key of the stored choice.
  final String key;

  /// True when it is on before the owner chooses.
  final bool on;

  /// True for the messages of the evening.
  bool get isEvening => switch (this) {
    check || owed || week || month => true,
    _ => false,
  };
}

/// The language that the phone listens for in "Say it".
enum VoiceLanguage {
  phone('Same as the phone', null),
  english('English', 'en-GB'),
  malay('Malay', 'ms-MY');

  const VoiceLanguage(this.label, this.tag);

  final String label;

  /// Null leaves the choice to the phone.
  final String? tag;
}

/// The app settings. The keys and defaults equal `SettingsRepository.kt` of 0.1.1,
/// except dark mode, which is off by default since the light redesign.
/// The 0.1.1 import copied the values into the same keys.
/// The device token is in the [SecretStore], as 0.1.1 kept it in its secrets store.
class KobanSettings {
  KobanSettings._(this._prefs, this._secrets);

  static const _darkModeKey = 'dark_mode';
  static const _onboardingDoneKey = 'onboarding_done';
  static const _chosenKey = 'payment_apps_chosen';
  static const _allowlistKey = 'payment_app_allowlist';
  static const _onlineFeaturesKey = 'online_features';
  static const _lastUpdateCheckKey = 'last_update_check';
  static const _budgetAlertsKey = 'budget_alerts_sent';
  static const _eveningHourKey = 'evening_hour';
  static const _voiceLanguageKey = 'voice_language';
  static const _groupTotalsFromKey = 'group_totals_from';

  // Flutter only: 0.1.1 kept these two values in a SavedStateHandle.
  static const _onboardingStepKey = 'flutter_onboarding_step';
  static const _onboardingOpenedKey = 'flutter_onboarding_opened_settings';
  static const _onboardingAutostartKey = 'flutter_onboarding_autostart_checked';

  final SharedPreferencesAsync _prefs;
  final SecretStore _secrets;

  final _darkMode = ValueNotifier<bool>(false);
  final _onboardingDone = ValueNotifier<bool>(false);
  final _paymentAppsChosen = ValueNotifier<bool>(false);
  final _paymentApps = ValueNotifier<Set<String>>(const {});
  final _onlineFeatures = ValueNotifier<bool>(true);
  final _hasDeviceToken = ValueNotifier<bool>(false);
  final _alerts = ValueNotifier<Set<KobanAlert>>(const {});
  final _eveningHour = ValueNotifier<int>(21);
  final _voiceLanguage = ValueNotifier(VoiceLanguage.phone);
  String? _onboardingStep;
  var _onboardingOpenedSettings = false;
  var _onboardingAutostartChecked = false;

  /// Loads the settings. [hasDeviceToken] follows the device token of [secrets].
  static Future<KobanSettings> load(
    SharedPreferencesAsync prefs, {
    required SecretStore secrets,
  }) async {
    final settings = KobanSettings._(prefs, secrets);
    secrets.deviceToken.addListener(settings._readDeviceToken);
    await settings.reload();
    return settings;
  }

  void _readDeviceToken() =>
      _hasDeviceToken.value = _secrets.deviceToken.value.isNotEmpty;

  /// Dark mode. Off by default. A stored choice wins.
  ValueListenable<bool> get darkMode => _darkMode;
  ValueListenable<bool> get onboardingDone => _onboardingDone;

  /// True when the owner chose the payment apps.
  /// Unset means chosen when an older version stored a list.
  ValueListenable<bool> get paymentAppsChosen => _paymentAppsChosen;
  ValueListenable<Set<String>> get paymentApps => _paymentApps;

  /// The online features switch. On by default.
  ValueListenable<bool> get onlineFeatures => _onlineFeatures;
  ValueListenable<bool> get hasDeviceToken => _hasDeviceToken;

  /// The notifications that are on.
  ValueListenable<Set<KobanAlert>> get alerts => _alerts;

  /// The hour of the evening message, on the phone clock. 21 until the owner picks another.
  ValueListenable<int> get eveningHour => _eveningHour;

  ValueListenable<VoiceLanguage> get voiceLanguage => _voiceLanguage;

  /// The hour to wake at in the evening, or null when every evening message is off.
  int? get eveningAlarmHour =>
      _alerts.value.any((a) => a.isEvening) ? _eveningHour.value : null;

  /// The name of the onboarding step that showed last. Null before the first step change
  /// and after onboarding is done. It brings onboarding back after Android stops the app.
  String? get onboardingStep => _onboardingStep;

  /// True when the friend opened the access settings from onboarding and did not come back yet.
  bool get onboardingOpenedSettings => _onboardingOpenedSettings;

  /// True when the friend came back from the Autostart settings in onboarding.
  /// Android gives no way to read that setting, so Koban only knows the friend checked it.
  bool get onboardingAutostartChecked => _onboardingAutostartChecked;

  Future<void> setOnboardingAutostartChecked() async {
    _onboardingAutostartChecked = true;
    await _prefs.setBool(_onboardingAutostartKey, true);
  }

  Future<void> setDarkMode(bool on) async {
    await _prefs.setBool(_darkModeKey, on);
    _darkMode.value = on;
  }

  Future<void> setAlert(KobanAlert alert, bool on) async {
    await _prefs.setBool(alert.key, on);
    _alerts.value = {
      for (final a in KobanAlert.values)
        if (a == alert ? on : _alerts.value.contains(a)) a,
    };
  }

  Future<void> setEveningHour(int hour) async {
    await _prefs.setInt(_eveningHourKey, hour);
    _eveningHour.value = hour;
  }

  Future<void> setVoiceLanguage(VoiceLanguage v) async {
    await _prefs.setString(_voiceLanguageKey, v.name);
    _voiceLanguage.value = v;
  }

  /// Stores the onboarding step and the access settings flag.
  Future<void> setOnboardingProgress(
    String step, {
    required bool openedSettings,
  }) async {
    _onboardingStep = step;
    _onboardingOpenedSettings = openedSettings;
    await _prefs.setString(_onboardingStepKey, step);
    await _prefs.setBool(_onboardingOpenedKey, openedSettings);
  }

  /// Stores onboarding as done and removes the stored step.
  Future<void> setOnboardingDone() async {
    await _prefs.setBool(_onboardingDoneKey, true);
    _onboardingDone.value = true;
    _onboardingStep = null;
    _onboardingOpenedSettings = false;
    _onboardingAutostartChecked = false;
    await _prefs.remove(_onboardingAutostartKey);
    await _prefs.remove(_onboardingStepKey);
    await _prefs.remove(_onboardingOpenedKey);
  }

  Future<void> setOnlineFeatures(bool on) async {
    await _prefs.setBool(_onlineFeaturesKey, on);
    _onlineFeatures.value = on;
  }

  /// The time of the last update check in ms. 0 when there was none.
  Future<int> lastUpdateCheck() async =>
      await _prefs.getInt(_lastUpdateCheckKey) ?? 0;

  Future<void> setLastUpdateCheck(int ms) =>
      _prefs.setInt(_lastUpdateCheckKey, ms);

  /// The marks of the budget alerts that showed. Null before the first check.
  Future<Set<String>?> budgetAlertsSent() async =>
      (await _prefs.getStringList(_budgetAlertsKey))?.toSet();

  Future<void> setBudgetAlertsSent(Set<String> marks) =>
      _prefs.setStringList(_budgetAlertsKey, marks.toList());

  /// The first day that this phone sent group totals for, as "2026-12-18". Null before the first time.
  Future<String?> groupTotalsFrom() => _prefs.getString(_groupTotalsFromKey);

  Future<void> setGroupTotalsFrom(String day) =>
      _prefs.setString(_groupTotalsFromKey, day);

  /// The settings that go into a backup. The device token and the group sign-in are not here:
  /// they are secrets. Onboarding belongs to the phone.
  static final _backupKeys = {
    _darkModeKey,
    _chosenKey,
    _allowlistKey,
    _onlineFeaturesKey,
    _budgetAlertsKey,
    _eveningHourKey,
    _voiceLanguageKey,
    for (final a in KobanAlert.values) a.key,
  };

  /// The stored settings for a backup.
  Future<Map<String, Object?>> exportValues() =>
      _prefs.getAll(allowList: _backupKeys);

  /// Replaces the settings with the ones of a backup. A setting that the backup
  /// does not have goes back to its default.
  Future<void> importValues(Map<String, Object?> values) async {
    for (final key in _backupKeys) {
      switch (values[key]) {
        case final bool v:
          await _prefs.setBool(key, v);
        case final int v:
          await _prefs.setInt(key, v);
        case final String v:
          await _prefs.setString(key, v);
        case final List<Object?> v:
          await _prefs.setStringList(key, v.cast<String>());
        default:
          await _prefs.remove(key);
      }
    }
    await reload();
  }

  Future<void> removeDeviceToken() => _secrets.setDeviceToken('');

  /// Read every value again, the device token of the secrets store too.
  /// Use it after another writer changed the settings.
  Future<void> reload() async {
    final list =
        (await _prefs.getStringList(_allowlistKey))?.toSet() ?? <String>{};
    _paymentApps.value = list;
    _paymentAppsChosen.value =
        await _prefs.getBool(_chosenKey) ?? list.isNotEmpty;
    _darkMode.value = await _prefs.getBool(_darkModeKey) ?? false;
    _onboardingDone.value = await _prefs.getBool(_onboardingDoneKey) ?? false;
    _onboardingStep = await _prefs.getString(_onboardingStepKey);
    _onboardingOpenedSettings =
        await _prefs.getBool(_onboardingOpenedKey) ?? false;
    _onboardingAutostartChecked =
        await _prefs.getBool(_onboardingAutostartKey) ?? false;
    _onlineFeatures.value = await _prefs.getBool(_onlineFeaturesKey) ?? true;
    _alerts.value = {
      for (final a in KobanAlert.values)
        if (await _prefs.getBool(a.key) ?? a.on) a,
    };
    _eveningHour.value = await _prefs.getInt(_eveningHourKey) ?? 21;
    final voice = await _prefs.getString(_voiceLanguageKey);
    _voiceLanguage.value = VoiceLanguage.values.firstWhere(
      (v) => v.name == voice,
      orElse: () => VoiceLanguage.phone,
    );
    await _secrets.load();
    _readDeviceToken();
  }
}
