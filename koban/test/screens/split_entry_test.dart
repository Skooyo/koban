import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/screens/split/split_entry.dart';

Decimal d(String v) => Decimal.parse(v);

KeypadEntry type(List<PadKey> keys) =>
    keys.fold(const KeypadEntry(), (e, k) => e.press(k));

void main() {
  group('keypad', () {
    test('digits fill from the sen, as in Touch n Go', () {
      final steps = [
        for (final n in [1, 2, 3, 4])
          type([PadKey.d2, PadKey.d7, PadKey.d0, PadKey.d0].take(n).toList())
              .unit,
      ];
      expect(steps, ['0.02', '0.27', '2.70', '27.00']);
      expect(type([PadKey.d4, PadKey.d00]).unit, '4.00');
      expect(type([PadKey.d0, PadKey.d0, PadKey.d7]).unit, '0.07');
    });

    test('Delete takes off the last digit, and the price can end empty', () {
      expect(type([PadKey.d1, PadKey.d2, PadKey.d5, PadKey.back]).unit, '0.12');
      expect(type([PadKey.d5, PadKey.back]).unit, '');
      expect(type([PadKey.back]).unit, '');
    });

    test('a price past 999999.99 ignores the next digit', () {
      final full = type(List.filled(8, PadKey.d9));
      expect(full.unit, '999999.99');
      expect(full.press(PadKey.d1).unit, '999999.99');
    });

    test('quantity 3 at 2.70 is a line of RM 8.10', () {
      final e = type([PadKey.d2, PadKey.d7, PadKey.d0]).withQuantity(3);
      expect(e.linePrice, d('8.10'));
      expect(e.display, '3 × 2.70');
    });

    test('no price or a zero price has no line price', () {
      expect(type([]).linePrice, null);
      expect(type([PadKey.d0, PadKey.d00]).linePrice, null);
    });

    test('the stepper keeps the quantity between 1 and 999', () {
      final e = type([PadKey.d2, PadKey.d00]);
      expect(e.withQuantity(0).quantity, 1);
      expect(e.withQuantity(1200).quantity, 999);
      expect(e.withQuantity(4).linePrice, d('8.00'));
    });
  });

  group('charges', () {
    test('a rate is a percent of the subtotal to the sen', () {
      expect(chargeAmount(const RateCharge(10), d('74.50')), d('7.45'));
      expect(chargeAmount(const RateCharge(6), d('74.50')), d('4.47'));
      expect(chargeAmount(const RateCharge(8), d('33.33')), d('2.67'));
      expect(chargeAmount(FixedCharge(d('5.00')), d('74.50')), d('5.00'));
      expect(chargeAmount(const NoCharge(), d('74.50')), d('0'));
    });

    test('a stored amount is a rate only when the rate gives it exactly', () {
      expect(
        chargeFrom(d('7.45'), d('74.50'), serviceRates),
        const RateCharge(10),
      );
      expect(chargeFrom(d('5.96'), d('74.50'), sstRates), const RateCharge(8));
      expect(
        chargeFrom(d('7.40'), d('74.50'), serviceRates),
        FixedCharge(d('7.40')),
      );
      expect(chargeFrom(d('0'), d('74.50'), serviceRates), const NoCharge());
    });
  });

  test('rounding fills a gap of 5 sen or less and leaves a bigger gap', () {
    expect(autoRounding(d('86.40'), d('86.42')), d('-0.02'));
    expect(autoRounding(d('86.40'), d('86.35')), d('0.05'));
    expect(autoRounding(d('86.40'), d('86.34')), d('0'));
    expect(autoRounding(d('24.50'), d('24.00')), d('0'));
  });

  test('the missing item money takes the rates and the fixed charges out of the total', () {
    // 86.40 with 10% and 6%: a subtotal of 74.48, so 11.58 is not in the items yet.
    expect(
      missingItems(
        total: d('86.40'),
        itemsSum: d('62.90'),
        ratePercent: 16,
        fixed: d('0'),
      ),
      d('11.58'),
    );
    // A discount of 2.00 is a fixed charge of -2.00.
    expect(
      missingItems(
        total: d('20.00'),
        itemsSum: d('15.00'),
        ratePercent: 0,
        fixed: d('-2.00'),
      ),
      d('7.00'),
    );
    expect(
      missingItems(
        total: d('10.00'),
        itemsSum: d('12.00'),
        ratePercent: 0,
        fixed: d('0'),
      ),
      d('-2.00'),
    );
  });

  test('each of a split is the amount over the parts, to the sen', () {
    expect(eachOf(d('11.60'), 4), d('2.90'));
    expect(eachOf(d('10.00'), 3), d('3.33'));
  });
}
