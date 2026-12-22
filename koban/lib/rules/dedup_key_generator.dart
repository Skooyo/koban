import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:decimal/decimal.dart';

import 'amount_formatter.dart';
import 'types.dart';

/// Make the key that finds the same payment when two notifications arrive.
/// The key text of a ringgit spend must stay the same as the Kotlin app makes it.
abstract final class DedupKeyGenerator {
  /// The same payment notification often arrives twice within 30 minutes.
  static const int _dateBucketMs = 30 * 60 * 1000;

  /// True when two payments of one amount can be the same only with the same shop or sender.
  /// Friends often pay back equal shares at the same time, and foreign prices are often round.
  static bool needsSameShop(TransactionType type, String currency) =>
      type == TransactionType.receive || currency != 'MYR';

  /// Key from app + amount + time bucket. The shop name is not in the key of a ringgit spend,
  /// because duplicate notifications often parse the name in a different way.
  /// [sameShop] puts it in the key: see [needsSameShop].
  /// [postTime] is in milliseconds since 1970 (UTC).
  static String generate({
    required String packageName,
    required Decimal amount,
    required String? merchant,
    required int postTime,
    TransactionType type = TransactionType.withdraw,
    String currency = 'MYR',
    bool sameShop = false,
  }) {
    final dateBucket = postTime ~/ _dateBucketMs;
    final normalizedAmount = AmountFormatter.formatDisplay(amount);
    var raw = '$packageName|$normalizedAmount|$dateBucket';
    if (sameShop || needsSameShop(type, currency)) {
      raw += '|$currency|${merchant ?? ''}';
    }
    if (type == TransactionType.receive) raw += '|in';
    return sha256.convert(utf8.encode(raw)).toString();
  }

  static int dedupLookbackMs() => _dateBucketMs;
}
