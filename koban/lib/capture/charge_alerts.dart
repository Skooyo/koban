import 'dart:developer' as developer;

import 'package:decimal/decimal.dart';

import '../data/database.dart';
import '../device/device_control.dart';
import '../rules/amount_formatter.dart';
import '../rules/merchant_normalizer.dart';
import '../rules/subscription_reminders.dart';
import '../rules/subscription_rules.dart';
import '../rules/types.dart';
import '../screens/subscriptions/subscription_text.dart';
import '../ui/date_labels.dart';

/// Tells the owner at once when a shop that they cancelled charges them again.
/// The capture worker calls it for each new payment it stores.
class ChargeAlerts {
  ChargeAlerts({
    required this._db,
    required this._device,
    this._now = DateTime.now,
  });

  final KobanDatabase _db;
  final DeviceControl _device;
  final DateTime Function() _now;

  /// Shows the alert when the payment [paymentId] is money out to a shop that the owner
  /// cancelled before [postTimeMs]. A failure is logged and never stops the capture.
  Future<void> check({
    required String paymentId,
    required String? merchant,
    required Decimal amount,
    required String currency,
    required TransactionType type,
    required int postTimeMs,
  }) async {
    try {
      final key = MerchantNormalizer.key(merchant);
      if (key == null || type != TransactionType.withdraw) return;
      final sub = await _db.subscriptionByMerchantKey(key).getSingleOrNull();
      final cancelledAt = sub?.cancelledAt;
      if (sub == null ||
          sub.state != SubscriptionState.cancelled ||
          cancelledAt == null ||
          postTimeMs <= cancelledAt) {
        return;
      }
      final paid = moneyIn(AmountFormatter.toMoney(amount), currency);
      await _device.showSubscriptionAlert(
        // One payment, one notification number: a repeat replaces it.
        id: SubscriptionReminders.stableId('charge:$paymentId'),
        title: '${sub.name} charged you $paid',
        text:
            'You marked it as cancelled on ${shortDateLabel(cancelledAt, _now())}. '
            'Check your ${sub.name} account, then ask for a refund.',
        subscriptionId: sub.id,
      );
    } catch (e, s) {
      developer.log(
        'Charge alert failed',
        name: 'ChargeAlerts',
        error: e,
        stackTrace: s,
      );
    }
  }
}
