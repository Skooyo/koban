import 'package:flutter/services.dart';

import '../data/user_error.dart';
import '../online/online_config.dart';
import '../rules/subscription_reminders.dart';

/// One launcher app on the phone.
class InstalledApp {
  const InstalledApp({
    required this.packageName,
    required this.label,
    required this.icon,
  });

  final String packageName;
  final String label;

  /// PNG bytes, or null when the icon did not load.
  final Uint8List? icon;
}

/// The kinds of [KobanNotice]. Same names as the Kotlin enum. Android has one switch for each.
enum NoticeChannel { check, payment, owed, week, month }

/// A button of a [KobanNotice]. It opens a page, or it runs a task with no screen.
class NoticeButton {
  const NoticeButton.open(this.label, String this.target) : task = null;
  const NoticeButton.run(this.label, String this.task) : target = null;

  final String label;

  /// The page, as `HomeShell` reads it: `check:`, `remind:<person id>`.
  final String? target;

  /// What the background engine does: `save:<payment id>`.
  final String? task;
}

/// A notification of Koban. The same [tag] again replaces it.
class KobanNotice {
  const KobanNotice({
    required this.channel,
    required this.tag,
    required this.title,
    required this.lines,
    required this.target,
    String? lockTitle,
    this.buttons = const [],
    this.silent = false,
    this.goneAfter = Duration.zero,
  }) : lockTitle = lockTitle ?? title;

  final NoticeChannel channel;
  final String tag;
  final String title;
  final List<String> lines;

  /// The page that a tap opens.
  final String target;

  /// Shows on a lock screen that hides private text: no amount and no name.
  final String lockTitle;
  final List<NoticeButton> buttons;
  final bool silent;

  /// Android removes it after this time. Zero keeps it.
  final Duration goneAfter;
}

/// Phone features of the device channel. One method for each native method.
class DeviceControl {
  DeviceControl([
    this._channel = const MethodChannel('io.github.skooyo.koban/device'),
  ]);

  final MethodChannel _channel;

  /// Launcher apps other than Koban. One row for each package. Not sorted.
  Future<List<InstalledApp>> installedApps() async {
    final rows = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'installedApps',
    );
    return [
      for (final r in rows ?? const <Map<Object?, Object?>>[])
        InstalledApp(
          packageName: r['packageName']! as String,
          label: r['label']! as String,
          icon: r['icon'] as Uint8List?,
        ),
    ];
  }

  /// The label of each package. The package name stands in when the app is not visible.
  Future<Map<String, String>> appLabels(Iterable<String> packages) async {
    final m = await _channel.invokeMapMethod<String, String>('appLabels', {
      'packages': packages.toList(),
    });
    return m ?? const {};
  }

  Future<int> sdkInt() async => (await _channel.invokeMethod<int>('sdkInt'))!;

  Future<String> versionName() async =>
      (await _channel.invokeMethod<String>('versionName'))!;

  Future<bool> notificationsAllowed() async =>
      (await _channel.invokeMethod<bool>('notificationsAllowed'))!;

  Future<bool> shouldShowNotificationRationale() async =>
      (await _channel.invokeMethod<bool>('shouldShowNotificationRationale'))!;

  /// Asks for the alerts permission. True when granted.
  Future<bool> requestNotificationPermission() async =>
      (await _channel.invokeMethod<bool>('requestNotificationPermission'))!;

  Future<void> openAppNotificationSettings() =>
      _channel.invokeMethod<void>('openAppNotificationSettings');

  Future<void> openAppInfo() => _channel.invokeMethod<void>('openAppInfo');

  Future<bool> storageAllowed() async =>
      (await _channel.invokeMethod<bool>('storageAllowed'))!;

  /// Asks for the storage permission. True when granted.
  Future<bool> requestStoragePermission() async =>
      (await _channel.invokeMethod<bool>('requestStoragePermission'))!;

  /// Saves the picture at [path] to Pictures/Koban. A picture that does not decode throws
  /// [KobanUserError] "That file isn't an image.". Another failure rethrows the
  /// [PlatformException], so the screen shows its general message, as 0.1.1 did.
  Future<void> saveImageToGallery(String path, String displayName) async {
    const notImage = "That file isn't an image.";
    try {
      await _channel.invokeMethod<String>('saveImageToGallery', {
        'path': path,
        'displayName': displayName,
      });
    } on PlatformException catch (e) {
      if (e.code == 'GALLERY' && e.message == notImage) {
        throw const KobanUserError(notImage);
      }
      rethrow;
    }
  }

  /// The photo at [path] as JPEG bytes: 1600 px on the long side at most, upright, quality 85.
  /// Null when the file is not an image.
  Future<Uint8List?> shrinkReceipt(String path) =>
      _channel.invokeMethod<Uint8List>('shrinkReceipt', {'path': path});

  /// The build-time online settings of the Android build.
  Future<OnlineConfig> onlineConfig() async {
    final m = (await _channel.invokeMapMethod<String, String>('onlineConfig'))!;
    return OnlineConfig(
      supabaseUrl: m['supabaseUrl']!,
      supabaseKey: m['supabaseKey']!,
      googleWebClientId: m['googleWebClientId']!,
    );
  }

  /// The Android text for [time] as seen at [now] (epoch ms), for example "3 hours ago".
  Future<String> relativeTime(int time, int now) async => (await _channel
      .invokeMethod<String>('relativeTime', {'time': time, 'now': now}))!;

  /// Opens the system share chooser with [text], and with the picture at [imagePath] if given.
  Future<void> shareText(
    String text, {
    String chooserTitle = 'Share summary',
    String? imagePath,
  }) => _channel.invokeMethod<void>('shareText', {
    'text': text,
    'chooserTitle': chooserTitle,
    'imagePath': ?imagePath,
  });

  /// Copies the file at [path] to a place that the person picks. False when they cancel.
  Future<bool> saveDocument(String path, String name, String mimeType) async =>
      (await _channel.invokeMethod<bool>('saveDocument', {
        'path': path,
        'name': name,
        'mimeType': mimeType,
      }))!;

  /// Lets the person pick a file. Gives the path of a copy in the app cache, or null when they cancel.
  Future<String?> openDocument() =>
      _channel.invokeMethod<String>('openDocument');

  /// Opens the speech box of the phone. Gives what it heard, the best guess first, or null when the
  /// person cancels. [language] is a tag such as "ms-MY"; null is the language of the phone.
  /// Throws a [PlatformException] when the phone has no speech box.
  Future<List<String>?> hearSpeech({required String? language}) =>
      _channel.invokeListMethod<String>('hearSpeech', {
        'language': language,
        'prompt': 'Say what you paid, such as "lunch 12 ringgit"',
      });

  /// Gives the phone the full list of reminders. It replaces the list from before:
  /// the alarms of the old list are cancelled and one alarm is set for each reminder.
  Future<void> scheduleSubscriptionReminders(List<Reminder> reminders) =>
      _channel.invokeMethod<void>('scheduleSubscriptionReminders', [
        for (final r in reminders)
          {
            'id': r.id,
            'atMs': r.atMs,
            'title': r.title,
            'text': r.text,
            'subscriptionId': r.subscriptionId,
          },
      ]);

  /// Shows a subscription notification at once. A tap opens the subscription [subscriptionId].
  /// The same [id] again replaces the notification.
  Future<void> showSubscriptionAlert({
    required int id,
    required String title,
    required String text,
    required String subscriptionId,
  }) => _channel.invokeMethod<void>('showSubscriptionAlert', {
    'id': id,
    'title': title,
    'text': text,
    'subscriptionId': subscriptionId,
  });

  Future<void> showNotice(KobanNotice n) =>
      _channel.invokeMethod<void>('showNotice', {
        'channel': n.channel.name.toUpperCase(),
        'tag': n.tag,
        'title': n.title,
        'lines': n.lines,
        'target': n.target,
        'lockTitle': n.lockTitle,
        'buttons': [
          for (final b in n.buttons)
            {'label': b.label, 'target': b.target, 'task': b.task},
        ],
        'silent': n.silent,
        'goneAfterMs': n.goneAfter.inMilliseconds,
      });

  /// Gives the phone the ids of the payments that wait. The tracking notification shows the
  /// number, and the notifications about other payments go away.
  Future<void> setWaiting(List<String> ids) =>
      _channel.invokeMethod<void>('setWaiting', {'ids': ids});

  /// Wakes the background engine each evening at [hour] of the phone clock. Null turns it off.
  Future<void> scheduleEvening(int? hour) =>
      _channel.invokeMethod<void>('scheduleEvening', {'hour': hour});

  /// Shows a budget notification at once. A tap opens this month in Activity with the
  /// category [categoryId]. The same [id] again replaces the notification.
  Future<void> showBudgetAlert({
    required int id,
    required String title,
    required String text,
    required String categoryId,
  }) => _channel.invokeMethod<void>('showBudgetAlert', {
    'id': id,
    'title': title,
    'text': text,
    'categoryId': categoryId,
  });
}
