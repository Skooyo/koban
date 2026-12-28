import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'amount_formatter.dart';
import 'currencies.dart';
import 'merchant_normalizer.dart';
import 'parsed_expense.dart';
import 'text.dart';
import 'types.dart';

/// Read an amount, a direction and a shop name from a bank or wallet notification text.
abstract final class NotificationParser {
  static final RegExp _rmPattern = RegExp(
    r'RM\s*([\d,]+(?:\.\d{1,2})?)',
    caseSensitive: false,
  );
  static final RegExp _genericPattern = RegExp(
    r'(?:MYR|RM)\s*([\d,]+(?:\.\d{1,2})?)',
    caseSensitive: false,
  );
  static final RegExp _debitKeywords = RegExp(
    r'\b(spent|paid|debited|payment|purchase|charged|withdrawn|withdrawal|transferred)\b',
    caseSensitive: false,
  );
  static final RegExp _creditKeywords = RegExp(
    r'\b(received|credited|refund|refunded|incoming|transfer\s+from|money\s+in)\b',
    caseSensitive: false,
  );

  /// "received from" and "received RM 5.00 from" say money came in, whatever else the text says.
  /// "Payment received from ALI" has a debit word too, but it is not a spend.
  static final RegExp _receivedFrom = RegExp(
    r'\breceived\s+(?:(?:MYR|RM)\s*[\d,]+(?:\.[\d]{1,2})?\s+)?from\b|(?:MYR|RM)\s*[\d,]+(?:\.[\d]{1,2})?\s+received\s+from\b',
    caseSensitive: false,
  );

  /// Stop before card and account tails that banks add after the shop name.
  static const String _merchantStop =
      r'(?:\s+with\s+your\b|\s+using\s+your\b|\s+via\s+your\b|\s+from\s+your\b|\.|$)';

  static final List<RegExp> _merchantPatterns = [
    RegExp(r'\bto\s+"([^"]+)', caseSensitive: false),
    RegExp(r"\bto\s+'([^']+)'", caseSensitive: false),
    RegExp(r'\btransferred\s+to\s+(.+?)' + _merchantStop, caseSensitive: false),
    RegExp(r'\bpaid\s+to\s+(.+?)' + _merchantStop, caseSensitive: false),
    RegExp(r'\bpayment\s+to\s+(.+?)' + _merchantStop, caseSensitive: false),
    RegExp(r'\bto\s+(.+?)' + _merchantStop, caseSensitive: false),
    RegExp(r'\bat\s+(.+?)' + _merchantStop, caseSensitive: false),
  ];

  static final RegExp _rmAmountText = RegExp(
    r'RM\s*[\d,]+(?:\.\d{1,2})?',
    caseSensitive: false,
  );
  static final RegExp _anyAmountText = RegExp(
    r'(?:MYR|RM)\s*[\d,]+(?:\.\d{1,2})?',
    caseSensitive: false,
  );

  // Foreign money, for the trips. A text with an RM amount too is read as RM: the card was charged in ringgit.

  // ponytail: "$", "¥" and "Rs" belong to more than one currency, so these are guesses.
  // The owner can change the currency on the card.
  static const _symbols = {
    'US\$': 'USD',
    'HK\$': 'HKD',
    'NT\$': 'TWD',
    'NZ\$': 'NZD',
    'CA\$': 'CAD',
    'AU\$': 'AUD',
    'S\$': 'SGD',
    'A\$': 'AUD',
    'R\$': 'BRL',
    'MX\$': 'MXN',
    '\$': 'USD',
    'CN¥': 'CNY',
    'JP¥': 'JPY',
    'RMB': 'CNY',
    '¥': 'JPY',
    '￥': 'JPY',
    '円': 'JPY',
    '元': 'CNY',
    '€': 'EUR',
    '£': 'GBP',
    '₩': 'KRW',
    '원': 'KRW',
    '฿': 'THB',
    'บาท': 'THB',
    '₫': 'VND',
    'đ': 'VND',
    '₱': 'PHP',
    '₹': 'INR',
    'Rs.': 'INR',
    'Rs': 'INR',
    '₺': 'TRY',
    '₽': 'RUB',
    '₪': 'ILS',
    '₴': 'UAH',
    '₦': 'NGN',
    '₸': 'KZT',
    '₭': 'LAK',
    '៛': 'KHR',
    '₮': 'MNT',
    'zł': 'PLN',
    'Kč': 'CZK',
    'Rp.': 'IDR',
    'Rp': 'IDR',
    'RP': 'IDR',
    'rp': 'IDR',
  };

  /// The currency of a mark. Yen has no cents, so "¥25.50" is yuan.
  static String _currencyOf(String mark, String number) =>
      (mark == '¥' || mark == '￥') && RegExp(r'\.\d{2}$').hasMatch(number)
      ? 'CNY'
      : _symbols[mark] ?? mark;

  /// Codes that are English words too. They count only with decimals: "TRY 120.00", not "TRY 2".
  static const _wordCodes = {
    'ALL',
    'BOB',
    'CUP',
    'GEL',
    'MAD',
    'PEN',
    'TOP',
    'TRY',
  };

  static final String _mark =
      '(${[..._symbols.keys, ...currencyNames.keys].map(RegExp.escape).join('|')})';

  /// Not the short prices of a promotion, such as "Rp 50rb".
  static const String _number =
      r'(\d[\d.,]*)(?![\d.,]|\s*(?:rb|ribu|k|jt|juta)\b)';
  static final RegExp _markFirst = RegExp('(?<![A-Za-z\$])$_mark\\s*$_number');
  static final RegExp _numberFirst = RegExp(
    '(?<![\\d.,A-Za-z])$_number\\s*$_mark(?![A-Za-z])',
  );

  static final RegExp _rupiahDebit = RegExp(
    r'\b(bayar|membayar|dibayar|pembayaran|belanja|pembelian|transfer\s+ke|dikirim|terkirim|penarikan|tarik\s+tunai)\b',
    caseSensitive: false,
  );
  static final RegExp _rupiahCredit = RegExp(
    r'\b(menerima|diterima|terima(?!\s+kasih)|masuk|pengembalian)\b',
    caseSensitive: false,
  );
  static const String _rupiahStop =
      r'(?=\s+(?:sebesar|senilai|berhasil|pada|dengan|menggunakan|pakai|via|telah|sudah|Rp|IDR)|[.,!]?\s*$|[.,!]\s)';
  static final List<RegExp> _rupiahMerchantPatterns = [
    RegExp(r'\b(?:ke|kepada)\s+(.+?)' + _rupiahStop, caseSensitive: false),
    RegExp(r'\bdi\s+(.+?)' + _rupiahStop, caseSensitive: false),
    RegExp(r'\bdari\s+(.+?)' + _rupiahStop, caseSensitive: false),
  ];

  /// "1,234.50" and "1.234,50" are the same amount, and "25.000" is 25000. The last separator is
  /// for decimals only when 1 or 2 digits follow it (up to 3 for a currency that writes 3).
  static Decimal? _normalizeForeign(String raw, String currency) {
    final m = RegExp(
      '^(.*?)(?:[.,](\\d{1,${writtenDecimals(currency)}}))?[.,]*\$',
    ).firstMatch(raw)!;
    final whole = m.group(1)!.replaceAll(RegExp(r'\D'), '');
    if (whole.isEmpty) return null;
    final v = Decimal.parse('$whole.${m.group(2) ?? '0'}');
    return hasDecimals(currency) ? AmountFormatter.toMoney(v) : v.round();
  }

  /// The currency and the number text of each foreign amount. The mark comes before the number.
  /// Only when no amount is written so, a mark after the number counts: "120 THB".
  static List<(String, String)> _foreignAmounts(String body) {
    List<(String, String)> found(RegExp p, int mark, int number) => [
      for (final m in p.allMatches(body))
        if (!_wordCodes.contains(m.group(mark)) ||
            RegExp(r'[.,]\d{2}[.,]*$').hasMatch(m.group(number)!))
          (_currencyOf(m.group(mark)!, m.group(number)!), m.group(number)!),
    ];
    final first = found(_markFirst, 1, 2);
    return first.isNotEmpty ? first : found(_numberFirst, 2, 1);
  }

  static ParsedExpense? _parseForeign(String body) {
    final found = _foreignAmounts(body);
    if (found.isEmpty) return null;
    final currency = found.first.$1;
    final amounts = <Decimal>{
      for (final (c, number) in found)
        if (c == currency) ?_normalizeForeign(number, c),
    }.toList();
    if (amounts.isEmpty || amounts.first == Decimal.zero) return null;
    final rupiah = currency == 'IDR';
    final credit =
        _creditKeywords.hasMatch(body) ||
        rupiah && _rupiahCredit.hasMatch(body);
    final debit =
        _debitKeywords.hasMatch(body) || rupiah && _rupiahDebit.hasMatch(body);
    String strip(String text) =>
        text.replaceAll(_markFirst, ' ').replaceAll(_numberFirst, ' ').trim();
    String? merchant;
    final text = MerchantNormalizer.endAtMoments(body);
    for (final p in [
      if (rupiah) ..._rupiahMerchantPatterns,
      ..._merchantPatterns,
    ]) {
      final shop = p.firstMatch(text)?.group(1);
      if (shop == null) continue;
      merchant = MerchantNormalizer.clean(trimChars(strip(shop), '-:·•"\''));
      if (merchant != null) break;
    }
    final clear = _receivedFrom.hasMatch(body) || credit != debit;
    return ParsedExpense(
      amount: amounts.first,
      currency: currency,
      merchant: merchant ?? _fallbackMerchantFromBody(strip(body), ''),
      confidence: amounts.length > 1
          ? ParseConfidence.low
          : credit || debit
          ? ParseConfidence.high
          : ParseConfidence.medium,
      transactionType: _receivedFrom.hasMatch(body) || (credit && !debit)
          ? TransactionType.receive
          : TransactionType.withdraw,
      directionClear: clear,
    );
  }

  /// Return the expense in the text, or null when the text has no amount of money.
  static ParsedExpense? parse(String notificationBody) {
    final body = notificationBody.trim();
    if (body.isEmpty) return null;

    final amounts = findAllAmounts(body);
    if (amounts.isEmpty) return _parseForeign(body);

    final amount = amounts.first;
    final transactionType = detectTransactionType(body);
    final confidence = _determineConfidence(body, amounts, transactionType);
    final merchant = extractMerchantFromBody(body, amount);

    return ParsedExpense(
      amount: amount,
      currency: 'MYR',
      merchant: merchant,
      confidence: confidence,
      transactionType: transactionType,
      directionClear: isDirectionClear(body),
    );
  }

  static TransactionType detectTransactionType(String text) {
    if (_receivedFrom.hasMatch(text)) return TransactionType.receive;
    final credit = _creditKeywords.hasMatch(text);
    final debit = _debitKeywords.hasMatch(text);
    return credit && !debit
        ? TransactionType.receive
        : TransactionType.withdraw;
  }

  /// True when exactly one of a debit word or a credit word shows,
  /// so [detectTransactionType] is not a guess.
  static bool isDirectionClear(String text) =>
      _receivedFrom.hasMatch(text) ||
      _creditKeywords.hasMatch(text) != _debitKeywords.hasMatch(text);

  static List<Decimal> findAllAmounts(String text) {
    final matches = <Decimal>[];
    final seen = <String>{};

    for (final pattern in [_rmPattern, _genericPattern]) {
      for (final match in pattern.allMatches(text)) {
        final normalized = normalizeAmount(match.group(1)!);
        if (normalized == null) continue;
        if (seen.add(normalized.toStringAsFixed(2))) {
          matches.add(normalized);
        }
      }
    }
    return matches;
  }

  /// Remove commas and round to 2 decimal places. Return null when the text is not a number.
  static Decimal? normalizeAmount(String raw) {
    final cleaned = raw.replaceAll(',', '').trim();
    if (cleaned.isEmpty) return null;
    final value = Decimal.tryParse(cleaned);
    return value == null ? null : AmountFormatter.toMoney(value);
  }

  static String? extractMerchantFromBody(String body, Decimal amount) {
    final amountStr = amount.toStringAsFixed(2);
    final text = MerchantNormalizer.endAtMoments(body);
    for (final pattern in _merchantPatterns) {
      final match = pattern.firstMatch(text);
      if (match == null) continue;
      final candidate = _stripAmount(match.group(1)!, amountStr);
      final cleaned = MerchantNormalizer.clean(candidate);
      if (cleaned != null) return cleaned;
    }
    return _fallbackMerchantFromBody(body, amountStr);
  }

  static String? _fallbackMerchantFromBody(String body, String amountStr) {
    for (final line in const LineSplitter().convert(body)) {
      final cleaned = MerchantNormalizer.clean(_stripAmount(line, amountStr));
      if (cleaned != null) return cleaned;
    }
    return null;
  }

  static String _stripAmount(String text, String amountStr) => trimChars(
    text
        .replaceAll(_rmAmountText, '')
        .replaceAll(_anyAmountText, '')
        .replaceAll(amountStr, '')
        .trim(),
    '-:·•"\'',
  );

  static ParseConfidence _determineConfidence(
    String text,
    List<Decimal> amounts,
    TransactionType transactionType,
  ) {
    final hasMerchantPattern = _merchantPatterns.any((p) => p.hasMatch(text));
    final hasKeyword =
        _debitKeywords.hasMatch(text) || _creditKeywords.hasMatch(text);
    if (amounts.length > 1) return ParseConfidence.low;
    if (hasMerchantPattern && hasKeyword) return ParseConfidence.high;
    if (hasKeyword) return ParseConfidence.high;
    if (transactionType == TransactionType.withdraw &&
        text.contains('-') &&
        _rmPattern.hasMatch(text)) {
      return ParseConfidence.high;
    }
    return ParseConfidence.medium;
  }
}
