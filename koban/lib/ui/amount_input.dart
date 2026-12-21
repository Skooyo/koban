import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';

import '../rules/amount_formatter.dart';
import '../rules/currencies.dart';

/// Typing rules for the payment amount.
/// The text is the raw typed string: no "RM", no grouping.
abstract final class AmountInput {
  static const maxWholeDigits = 9;

  /// The digits of [text] read as sen, as in Touch 'n Go: "1250" gives "12.50".
  /// Other characters are ignored. No digits, or only zeros, give ''.
  /// Null when it has more than [maxWholeDigits] whole digits.
  ///
  /// A currency with no decimals reads them as whole units: "22200" gives "22.200" for rupiah.
  static String? fromDigits(String text, {String currency = 'MYR'}) {
    final digits = text
        .replaceAll(RegExp(r'\D'), '')
        .replaceFirst(RegExp(r'^0+'), '');
    final cents = hasDecimals(currency);
    if (digits.length > maxWholeDigits + (cents ? 2 : 0)) return null;
    if (digits.isEmpty) return '';
    if (!cents) {
      return AmountFormatter.formatIn(Decimal.parse(digits), currency);
    }
    final d = digits.padLeft(3, '0');
    return '${d.substring(0, d.length - 2)}.${d.substring(d.length - 2)}';
  }

  /// Digits fill from the cents: typing 1, 2, 5, 0 shows 0.01, 0.12, 1.25, 12.50,
  /// and Backspace goes back. The cursor stays at the end. Too many digits leave the
  /// old text.
  static final formatter = _formatter(signed: false);

  /// As [formatter], for the decimals of [currency].
  static TextInputFormatter formatterFor(String currency) =>
      hasDecimals(currency)
      ? formatter
      : _formatter(signed: false, currency: currency);

  /// As [formatter], and each '-' typed flips the sign, for a rounding.
  static final signedFormatter = _formatter(signed: true);

  static TextInputFormatter _formatter({
    required bool signed,
    String currency = 'MYR',
  }) => TextInputFormatter.withFunction((old, next) {
    var text = fromDigits(next.text, currency: currency);
    if (text == null) return old;
    if (signed && text.isNotEmpty && '-'.allMatches(next.text).length.isOdd) {
      text = '-$text';
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  });

  /// The amount of the text, or null for no amount or zero.
  static Decimal? toAmount(String text, {String currency = 'MYR'}) {
    final v = AmountFormatter.parseInput(
      currency == 'IDR' ? text.replaceAll('.', '') : text,
    );
    return v == null || v == Decimal.zero ? null : v;
  }

  static String fromAmount(Decimal amount, {String currency = 'MYR'}) =>
      amount == Decimal.zero
      ? ''
      : hasDecimals(currency)
      ? AmountFormatter.formatDisplay(amount)
      : AmountFormatter.formatIn(amount, currency);
}
