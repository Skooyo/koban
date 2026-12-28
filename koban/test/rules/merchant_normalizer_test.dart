import 'package:flutter_test/flutter_test.dart';
import 'package:koban/rules/merchant_normalizer.dart';

void main() {
  test('strips maybank debit card tail', () {
    expect(
      MerchantNormalizer.clean(
        'KK - SUPER MART - UMN with your Maybank Debit Card Visa ending with 3729',
      ),
      'KK - SUPER MART - UMN',
    );
  });

  test('leaves clean merchant alone', () {
    expect(MerchantNormalizer.clean('Starbucks'), 'Starbucks');
    expect(MerchantNormalizer.clean('AISYAH NUR RAHMAN'), 'AISYAH NUR RAHMAN');
  });

  test('blank becomes null', () {
    expect(MerchantNormalizer.clean('  '), isNull);
    expect(MerchantNormalizer.clean(null), isNull);
  });

  test('clean strips trailing date', () {
    expect(MerchantNormalizer.clean('KEDAI CONTOH 20/10/2026'), 'KEDAI CONTOH');
  });

  test('clean strips date and time', () {
    expect(
      MerchantNormalizer.clean('KEDAI CONTOH on 20 Oct 2026, 12:45'),
      'KEDAI CONTOH',
    );
  });

  test('clean keeps numbers in name', () {
    expect(MerchantNormalizer.clean('99 SPEEDMART 1234'), '99 SPEEDMART 1234');
  });

  test('a date or time after the name goes, with the word before it', () {
    for (final tail in [
      ' at 12:45',
      ' at 12:45:10 MYT',
      ' at 3pm',
      ' at 3.45 PM',
      ' at 3:45 p.m.',
      ' at 15.45',
      ' @ 12:45',
      ' 12:45PM',
      ' on 28 Dec',
      ' on 28/12',
      ' on 28/12/2026 at 12:45',
      ' on 28-12-2026, 3.45 PM',
      ' on 28-Dec-2026 12:45',
      ' on 2026-12-28 12:45',
      ' on 2026-12-28T12:45:10',
      ' on Dec 28, 2026 at 3pm',
      ' on Mon, 28 Dec 2026',
      ' today at 12:45',
      ' (28/12/2026 12:45)',
      ' pada 28 Disember 2026 jam 12:45',
      ' at 12:45 was successful',
      ' at 1245hrs',
      ' on 28122026',
      ' on Monday',
      ' at approximately 12:45',
      ' dated 28/12/2026',
      ' at 12:45 with your Maybank Debit Card ending with 3729',
    ]) {
      expect(
        MerchantNormalizer.clean('KEDAI CONTOH$tail'),
        'KEDAI CONTOH',
        reason: tail,
      );
    }
  });

  test('what a bank writes after the name goes', () {
    for (final tail in [
      ' via DuitNow QR',
      ' using Visa 3729',
      ' with card ending 3729',
      ' from account 1234',
      ' using your Maybank Debit Card',
      ' menggunakan kad debit',
      ' was successful',
      ' is successful. Thank you',
      ' has been approved',
      ' successfully',
      ' telah berjaya',
      ' for RM 5.00',
      ' Txn ID 12345',
      ' transaction ID 998',
      ' - 12345678',
      ' *1234',
      ' If this was not you, call us',
      '! Thank you',
      ' via DuitNow on 28 Dec at 3pm was successful',
    ]) {
      expect(
        MerchantNormalizer.clean('KEDAI CONTOH$tail'),
        'KEDAI CONTOH',
        reason: tail,
      );
    }
  });

  test('a date or time alone is not a name', () {
    expect(MerchantNormalizer.clean('12:45'), null);
    expect(MerchantNormalizer.clean('28/12/2026 at 3.45 PM'), null);
    expect(MerchantNormalizer.clean('28/12/2026 12:45 KEDAI'), 'KEDAI');
  });

  test('numbers and small words that belong to a name stay', () {
    for (final name in [
      'Cafe at Uptown',
      'Cafe on 5',
      'Mart 24/7',
      '7-ELEVEN 1234',
      '3PM Cafe',
      'Level 33 at Marina',
      'KK MART 1 MARINA 88',
      'RESTORAN 1 MAY',
      'Look at',
      'Toys for Kids',
      'USA Today',
      'Pizza Via Roma',
      'Gifts from Bali',
      'Order Coffee',
      'KEDAI - 12',
      'Thank You Cafe',
      'Card Factory',
      'QR Mart',
      'Success Hardware',
    ]) {
      expect(MerchantNormalizer.clean(name), name, reason: name);
    }
  });
}
