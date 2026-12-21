import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';

import '../rules/amount_formatter.dart';

/// Typing rules for the payment amount.
/// The text is the raw typed string: no "RM", no grouping.
abstract final class AmountInput {
  static const maxWholeDigits = 9;

  /// The digits of [text] read as sen, as in Touch 'n Go: "1250" gives "12.50".
  /// Other characters are ignored. No digits, or only zeros, give ''.
  /// Null when it has more than [maxWholeDigits] whole digits.
  ///
  /// Rupiah has no sen, so the digits are whole rupiah: "22200" gives "22.200".
  static String? fromDigits(String text, {String currency = 'MYR'}) {
    final digits = text
        .replaceAll(RegExp(r'\D'), '')
        .replaceFirst(RegExp(r'^0+'), '');
    final rupiah = currency == 'IDR';
    if (digits.length > maxWholeDigits + (rupiah ? 0 : 2)) return null;
    if (digits.isEmpty) return '';
    if (rupiah) return AmountFormatter.formatIn(Decimal.parse(digits), 'IDR');
    final d = digits.padLeft(3, '0');
    return '${d.substring(0, d.length - 2)}.${d.substring(d.length - 2)}';
  }

  /// Digits fill from the cents: typing 1, 2, 5, 0 shows 0.01, 0.12, 1.25, 12.50,
  /// and Backspace goes back. The cursor stays at the end. Too many digits leave the
  /// old text.
  static final formatter = _formatter(signed: false);

  /// As [formatter], for whole rupiah.
  static final _rupiahFormatter = _formatter(signed: false, currency: 'IDR');

  static TextInputFormatter formatterFor(String currency) =>
      currency == 'IDR' ? _rupiahFormatter : formatter;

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
      : currency == 'IDR'
      ? AmountFormatter.formatIn(amount, currency)
      : AmountFormatter.formatDisplay(amount);
}
