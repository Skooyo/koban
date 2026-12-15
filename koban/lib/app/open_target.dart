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
  static const _subscriptionPrefix = 'subscription:';

  final MethodChannel _channel;

  /// The id of the subscription whose notification was tapped, or null when there is none.
  /// Taking it clears it, so a target opens one page.
  Future<String?> takeSubscriptionId() async {
    try {
      final target = await _channel.invokeMethod<String>('takeTarget');
      return target != null && target.startsWith(_subscriptionPrefix)
          ? target.substring(_subscriptionPrefix.length)
          : null;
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
