import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/rules/notification_parser.dart';
import 'package:koban/rules/types.dart';

Decimal d(String s) => Decimal.parse(s);

void main() {
  test('parse standard RM with space', () {
    final result = NotificationParser.parse('You spent RM 14.23 at Starbucks');
    expect(result, isNotNull);
    expect(result!.amount, d('14.23'));
    expect(result.merchant, 'Starbucks');
    expect(result.currency, 'MYR');
    expect(result.confidence, ParseConfidence.high);
  });

  test('parse RM without space', () {
    final result = NotificationParser.parse('Payment of RM14.23 successful');
    expect(result, isNotNull);
    expect(result!.amount, d('14.23'));
  });

  test('parse MYR currency', () {
    final result = NotificationParser.parse(
      'Debited MYR 1,234.56 from account',
    );
    expect(result, isNotNull);
    expect(result!.amount, d('1234.56'));
    expect(result.confidence, ParseConfidence.high);
  });

  test('parse negative indicator', () {
    final result = NotificationParser.parse('Transaction: - RM 50.00');
    expect(result, isNotNull);
    expect(result!.amount, d('50.00'));
    expect(result.confidence, ParseConfidence.high);
  });

  test('parse multiple amounts gives low confidence', () {
    final result = NotificationParser.parse(
      'RM 10.00 spent. Balance RM 500.00',
    );
    expect(result, isNotNull);
    expect(result!.amount, d('10.00'));
    expect(result.confidence, ParseConfidence.low);
  });

  test('parse no amount returns null', () {
    expect(NotificationParser.parse('Your payment was successful'), isNull);
  });

  test('parse GrabPay style merchant from body', () {
    final result = NotificationParser.parse('RM 8.50 paid to ABC Mart');
    expect(result, isNotNull);
    expect(result!.amount, d('8.50'));
    expect(result.merchant, 'ABC Mart');
  });

  test('parse quoted merchant to pattern', () {
    final result = NotificationParser.parse(
      'Payment successful. To "ABC Mart" RM 12.34',
    );
    expect(result, isNotNull);
    expect(result!.amount, d('12.34'));
    expect(result.merchant, 'ABC Mart');
    expect(result.confidence, ParseConfidence.high);
  });

  test('parse TNG style merchant from body', () {
    final result = NotificationParser.parse(
      'You have paid RM 25.00 to Merchant XYZ',
    );
    expect(result, isNotNull);
    expect(result!.amount, d('25.00'));
    expect(result.merchant, 'Merchant XYZ');
    expect(result.confidence, ParseConfidence.high);
  });

  test('normalize amount strips commas and scales', () {
    expect(NotificationParser.normalizeAmount('1,234.56'), d('1234.56'));
    expect(NotificationParser.normalizeAmount('10'), d('10.00'));
  });

  test('parse received detects receive type', () {
    final result = NotificationParser.parse(
      'You received RM 100.00 in your wallet',
    );
    expect(result, isNotNull);
    expect(result!.transactionType, TransactionType.receive);
  });

  test('parse paid detects withdraw type', () {
    final result = NotificationParser.parse('You paid RM 25.00 to Merchant');
    expect(result, isNotNull);
    expect(result!.transactionType, TransactionType.withdraw);
  });

  test('parse transfer successful style', () {
    final result = NotificationParser.parse(
      'RM 1.00 has been successfully transferred to AISYAH NUR RAHMAN',
    );
    expect(result, isNotNull);
    expect(result!.amount, d('1.00'));
    expect(result.merchant, 'AISYAH NUR RAHMAN');
    expect(result.transactionType, TransactionType.withdraw);
    expect(result.confidence, ParseConfidence.high);
  });

  test('parse Maybank transfer style', () {
    final result = NotificationParser.parse(
      "You've transferred RM 2.00 to AISYAH NUR RAHMAN",
    );
    expect(result, isNotNull);
    expect(result!.amount, d('2.00'));
    expect(result.merchant, 'AISYAH NUR RAHMAN');
    expect(result.transactionType, TransactionType.withdraw);
    expect(result.confidence, ParseConfidence.high);
  });

  test('parse Maybank spend at strips card tail', () {
    final result = NotificationParser.parse(
      'RM 12.50 spent at KK - SUPER MART - UMN with your Maybank Debit Card Visa ending with 3729',
    );
    expect(result, isNotNull);
    expect(result!.amount, d('12.50'));
    expect(result.merchant, 'KK - SUPER MART - UMN');
  });

  test('find all amounts deduplicates', () {
    final amounts = NotificationParser.findAllAmounts(
      'RM 10.00 and RM 10.00 again',
    );
    expect(amounts.length, 1);
    expect(amounts.first, d('10.00'));
  });

  test('text with a non-breaking space and mixed case parses like Kotlin', () {
    final r = NotificationParser.parse(
      'Pembayaran RM\u00a012.50 kepada KEDAI Café berjaya',
    );
    // The desktop JVM gives null (its \s is ASCII only). Android ICU \s matches U+00A0 like Dart, so 12.50 is the Android result.
    expect(r?.amount, d('12.50'));
  });

  // The formats are the ones Indonesian wallets and banks write, with made-up shops.
  for (final (text, amount, merchant, type, clear) in [
    (
      'Pembayaran Rp 22.200 ke Es Cendol Contoh berhasil',
      '22200',
      'Es Cendol Contoh',
      TransactionType.withdraw,
      true,
    ),
    (
      'Kamu telah membayar Rp74.000,00 di Warung Contoh pada 21 Des 2026.',
      '74000',
      'Warung Contoh',
      TransactionType.withdraw,
      true,
    ),
    (
      'You paid IDR 1,250,000.00 to HOTEL CONTOH.',
      '1250000',
      'HOTEL CONTOH',
      TransactionType.withdraw,
      true,
    ),
    (
      'Kamu menerima Rp 50.000 dari BUDI. Terima kasih!',
      '50000',
      'BUDI',
      TransactionType.receive,
      true,
    ),
    // Both a debit and a credit word: the owner chooses.
    (
      'Pembayaran Rp 5.000 ke Parkir Contoh telah diterima',
      '5000',
      'Parkir Contoh',
      TransactionType.withdraw,
      false,
    ),
  ]) {
    test('rupiah: $text', () {
      final r = NotificationParser.parse(text)!;
      expect(r.amount, d(amount));
      expect(r.currency, 'IDR');
      expect(r.merchant, merchant);
      expect(r.transactionType, type);
      expect(r.directionClear, clear);
    });
  }

  test('a text with ringgit and rupiah is the ringgit that the card paid', () {
    final r = NotificationParser.parse(
      'You spent RM 6.05 at ES CENDOL CONTOH (IDR 22,200.00).',
    )!;
    expect(r.amount, d('6.05'));
    expect(r.currency, 'MYR');
  });

  test('the short price of a promotion is not a payment', () {
    expect(NotificationParser.parse('Diskon sampai Rp 50rb hari ini!'), null);
  });

  for (final (text, amount, currency, merchant) in [
    ('You paid THB 120.00 to 7-Eleven.', '120', 'THB', '7-Eleven'),
    (r'Payment of S$12.80 to Toast Box', '12.80', 'SGD', 'Toast Box'),
    ('Purchase of ¥1,200 at LAWSON', '1200', 'JPY', 'LAWSON'),
    ('Purchase of JP¥1,200 at LAWSON', '1200', 'JPY', 'LAWSON'),
    // Yen has no cents.
    ('Payment of ¥25.50 to LUCKIN', '25.50', 'CNY', 'LUCKIN'),
    (r'You spent MX$85.00 at OXXO', '85', 'MXN', 'OXXO'),
    ('You spent 1.234,50 € at HOTEL CONTOH', '1234.50', 'EUR', 'HOTEL CONTOH'),
    ('Paid ₫85.000 to Pho Contoh', '85000', 'VND', 'Pho Contoh'),
    ('Card charged KWD 3.250 at CAFE', '3.25', 'KWD', 'CAFE'),
    (r'You spent US$9.99 at STEAM', '9.99', 'USD', 'STEAM'),
    // The number before the code belongs to something else.
    ('Txn 4821 KRW 15,000 paid to GS25', '15000', 'KRW', 'GS25'),
  ]) {
    test('foreign: $text', () {
      final r = NotificationParser.parse(text)!;
      expect((r.amount, r.currency), (d(amount), currency));
      expect(r.merchant, merchant);
      expect(r.transactionType, TransactionType.withdraw);
    });
  }

  test('a word that is also a currency code needs decimals', () {
    expect(NotificationParser.parse('TRY 2 new dishes today'), null);
    expect(NotificationParser.parse('Paid TRY 120.00')!.currency, 'TRY');
  });
}
