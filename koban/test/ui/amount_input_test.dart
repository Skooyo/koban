import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/ui/amount_input.dart';

/// Sends [text] through the formatter as the field would, after [old].
String typed(String old, String text) => AmountInput.formatter
    .formatEditUpdate(TextEditingValue(text: old), TextEditingValue(text: text))
    .text;

void main() {
  test('digits fill from the cents, as in Touch n Go', () {
    var t = '';
    final shown = <String>[];
    for (final digit in ['1', '2', '5', '0']) {
      t = typed(t, '$t$digit');
      shown.add(t);
    }
    expect(shown, ['0.01', '0.12', '1.25', '12.50']);
  });

  test(
    'Backspace takes the last digit off, and the last one empties the field',
    () {
      expect(typed('12.50', '12.5'), '1.25');
      expect(typed('0.01', '0.0'), '');
    },
  );

  test('a first zero and other characters are ignored', () {
    expect(typed('', '0'), '');
    expect(typed('', 'RM 1,234.56'), '1234.56');
    expect(typed('1.25', '1.25.'), '1.25');
  });

  test('more than 9 whole digits keeps the old text', () {
    expect(typed('123456789.12', '123456789.123'), '123456789.12');
  });

  test('the signed formatter flips the sign on each minus', () {
    String signed(String old, String text) => AmountInput.signedFormatter
        .formatEditUpdate(
          TextEditingValue(text: old),
          TextEditingValue(text: text),
        )
        .text;
    expect(signed('0.03', '0.03-'), '-0.03');
    expect(signed('-0.03', '-0.035'), '-0.35');
    expect(signed('-0.03', '-0.03-'), '0.03');
    expect(signed('-0.03', '-0.0'), '');
    expect(typed('0.03', '0.03-'), '0.03');
  });

  test('the cursor stays at the end', () {
    final v = AmountInput.formatter.formatEditUpdate(
      TextEditingValue.empty,
      const TextEditingValue(text: '125'),
    );
    expect(v.selection, const TextSelection.collapsed(offset: 4));
  });

  test('an empty or zero text gives no amount', () {
    expect(AmountInput.toAmount(''), isNull);
    expect(AmountInput.toAmount('0.'), isNull);
    expect(AmountInput.toAmount('0.00'), isNull);
  });

  test('a text gives an amount with two decimal places', () {
    expect(AmountInput.toAmount('12.5'), Decimal.parse('12.50'));
  });

  test('an amount keeps two decimal places in the text', () {
    expect(AmountInput.fromAmount(Decimal.parse('12.50')), '12.50');
  });

  test('a zero amount gives an empty text', () {
    expect(AmountInput.fromAmount(Decimal.parse('0.00')), '');
  });
}
