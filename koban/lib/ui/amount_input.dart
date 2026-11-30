import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';

import '../rules/amount_formatter.dart';

/// Typing rules for the payment amount.
/// The text is the raw typed string: no "RM", no grouping.
abstract final class AmountInput {
  static const maxWholeDigits = 9;

  /// Digits fill from the cents, as in Touch 'n Go: typing 1, 2, 5, 0 shows
  /// 0.01, 0.12, 1.25, 12.50, and Backspace goes back. Other characters are ignored
  /// and the cursor stays at the end. More than [maxWholeDigits] whole digits leaves
  /// the old text. No digits, or only zeros, give an empty text.
  static final formatter = TextInputFormatter.withFunction((old, next) {
    final digits = next.text
        .replaceAll(RegExp(r'\D'), '')
        .replaceFirst(RegExp(r'^0+'), '');
    if (digits.length > maxWholeDigits + 2) return old;
    final d = digits.padLeft(3, '0');
    final text = digits.isEmpty
        ? ''
        : '${d.substring(0, d.length - 2)}.${d.substring(d.length - 2)}';
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  });

  /// The amount of the text, or null for no amount or zero.
  static Decimal? toAmount(String text) {
    final v = AmountFormatter.parseInput(text);
    return v == null || v == Decimal.zero ? null : v;
  }

  static String fromAmount(Decimal amount) =>
      amount == Decimal.zero ? '' : AmountFormatter.formatDisplay(amount);
}
