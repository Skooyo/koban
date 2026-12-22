import 'dart:developer' as developer;

import 'package:flutter/services.dart';

/// The page that a tap on a Koban notification asks for.
/// Android keeps the target of the tap until the app takes it.
class OpenTargets {
  OpenTargets({required void Function() onTarget, MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName) {
    // The phone calls "target" when a tap arrives while the app already runs.
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'target') onTarget();
    });
  }

  static const channelName = 'io.github.skooyo.koban/open';

  final MethodChannel _channel;

  /// The kind (for example "subscription", "budget" or "check") and the id of the notification that was tapped,
  /// or null when there is none. Taking it clears it, so a target opens one page.
  Future<(String kind, String id)?> take() async {
    try {
      final target = await _channel.invokeMethod<String>('takeTarget');
      final colon = target?.indexOf(':') ?? -1;
      return colon < 0
          ? null
          : (target!.substring(0, colon), target.substring(colon + 1));
    } catch (e, s) {
      developer.log(
        'Open target not read',
        name: 'OpenTargets',
        error: e,
        stackTrace: s,
      );
      return null;
    }
  }

  void dispose() => _channel.setMethodCallHandler(null);
}
