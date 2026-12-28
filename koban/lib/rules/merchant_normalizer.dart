import 'text.dart';

/// Clean shop and person names from bank and wallet notifications.
/// Card and account tails, for example "with your Maybank Debit Card ending with 3729",
/// are not part of the name.
abstract final class MerchantNormalizer {
  /// The trimmed, lower-case name that groups the payments of one shop.
  /// A blank or null name gives null.
  static String? key(String? merchant) {
    final key = merchant?.trim().toLowerCase();
    return key == null || key.isEmpty ? null : key;
  }

  static final List<RegExp> _trailingJunk = [
    RegExp(r'\s+with\s+your\b.*$', caseSensitive: false),
    RegExp(r'\s+using\s+your\b.*$', caseSensitive: false),
    RegExp(r'\s+via\s+your\b.*$', caseSensitive: false),
    RegExp(
      r'\s+from\s+your\s+(?:maybank|cimb|rhb|hlb|public|bank|debit|credit|visa|mastercard|card|account)\b.*$',
      caseSensitive: false,
    ),
    RegExp(r'\s+ending\s+with\s+\d+.*$', caseSensitive: false),
    RegExp(r'\s+ending\s+\*+\d+.*$', caseSensitive: false),
    RegExp(r'\s+\(\s*(?:ref|txn|transaction|auth).*$', caseSensitive: false),
    RegExp(r'\s+ref(?:erence)?[\s.:#].*$', caseSensitive: false),
    RegExp(
      r'\s+(?:txn|trx|trans|transaction|auth|authori[sz]ation|approval|invoice|receipt|order)\s*(?:id|no|number|code|#)\b.*$',
      caseSensitive: false,
    ),
    // How it was paid: "via DuitNow QR", "using Visa 3729", "dengan kad".
    RegExp(
      r'\s+(?:with|using|via|from|dengan|menggunakan|melalui)\s+(?:(?:your|a|the|maybank|cimb|rhb|debit|credit|virtual)\s+)*'
      r'(?:card|account|acct|a/c|visa|mastercard|amex|mydebit|duitnow|fpx|qr|qris|(?:apple|google|samsung)\s+pay|kad|akaun|kartu)\b.*$',
      caseSensitive: false,
    ),
    // How it went: "was successful", "has been approved", "telah berjaya".
    RegExp(
      r'\s+(?:was|is|has\s+been|have\s+been)\s+(?:successful|a\s+success|approved|completed?|processed|made|received|charged|debited|deducted)\b.*$',
      caseSensitive: false,
    ),
    RegExp(
      r'\s+(?:successfully|(?:telah\s+)?berjaya)\b.*$',
      caseSensitive: false,
    ),
    // The next sentence of the bank.
    RegExp(
      r'[\s.,!-]+(?:if\s+(?:this|it|you)\b|not\s+you\b|thank\s+you\b|terima\s+kasih\b).*$',
      caseSensitive: false,
    ),
    // The amount again. A reader can have taken the number out already.
    RegExp(r'\s+for(?:\s+(?:rm|myr)\s*\d.*)?$', caseSensitive: false),
    // Card and terminal numbers. A short number can be the branch, so it stays.
    RegExp(r'\s+(?:\*+\s*\d{2,}|-\s*\d{6,})$'),
  ];

  // English and Malay or Indonesian. Whole words only, so "1 Mart" is not a date in March.
  static const String _month =
      '(?:jan(?:uary|uari)?|feb(?:ruary|ruari)?|mar(?:ch|et)?|mac|apr(?:il)?|may|mei|june?|juni|july?|juli|julai'
      '|aug(?:ust)?|ogos|agu(?:stus)?|sept?(?:ember)?|o[ck]t(?:ober)?|nov(?:ember)?|de[cs](?:ember)?|dis(?:ember)?)';
  static const String _hour = r'(?:[01]?\d|2[0-3])';
  static const String _day = r'(?:0?[1-9]|[12]\d|3[01])';
  static const String _amPm = r'\s*[ap]\.?m\b\.?';

  /// Dates and times that no shop name has: "12:45", "3.45 PM", "20/10/2026", "2026-10-20", "20 Oct 2026".
  static const String _clearMoment =
      '(?:$_hour:[0-5]\\d(?::[0-5]\\d)?(?:$_amPm)?(?:\\s*(?:hrs?|myt|wib|wita|wit)\\b)?'
      '|$_hour\\.[0-5]\\d$_amPm'
      '|\\d{4}-\\d{2}-\\d{2}(?:T$_hour:[0-5]\\d(?::[0-5]\\d(?:\\.\\d+)?)?Z?)?'
      '|$_day[/.-]\\d{1,2}[/.-](?:\\d{4}|\\d{2})'
      '|$_day(?:st|nd|rd|th)?[\\s-]*$_month\\.?,?[\\s-]*(?:\\d{4}|\\d{2})'
      '|$_month\\.?\\s+$_day(?:st|nd|rd|th)?,?\\s+\\d{4})';

  /// Dates and times that a shop name can have, as in "Mart 24/7". They count only after a word
  /// such as "at", or after another date or time.
  static const String _shortMoment =
      '(?:$_hour$_amPm|$_hour[.]?[0-5]\\d\\s*hrs?|$_hour\\.[0-5]\\d|\\d{2}(?:0\\d|1[0-2])20\\d{2}|$_day/(?:1[0-2]|0?[1-9])'
      '|$_day(?:st|nd|rd|th)?\\s*$_month|$_month\\s+$_day(?:st|nd|rd|th)?)';

  static const String _nearDay = '(?:today|yesterday|hari\\s+ini|semalam)';
  static const String _dayWord =
      '(?:(?:mon|tue|tues|wed|wednes|thu|thur|thurs|fri|sat|satur|sun)(?:day)?|$_nearDay)';
  static const String _link =
      '(?:(?:\\b(?:at|on|pada|jam|pukul|tanggal|dated|bertarikh)\\b|@)\\s*'
      '(?:(?:approximately|approx\\.?|about|around)\\s+)?(?:$_dayWord\\b,?\\s*)?|\\b$_nearDay\\b,?\\s*)';

  /// A date or a time with the words that lead to it: "at 12:45", "on 28 Dec, 3.45 PM".
  static final RegExp _moment = RegExp(
    '[\\s,(-]*(?:$_link*(?<![\\w.:/])$_clearMoment|$_link+$_shortMoment)(?![\\w:/])'
    '(?:[\\s,-]*$_link*(?:$_clearMoment|$_shortMoment)(?![\\w:/]))*\\)?',
    caseSensitive: false,
  );

  /// [text] with a full stop in place of each date and time, so a shop name ends there.
  static String endAtMoments(String text) => text.replaceAll(_moment, '. ');

  static final RegExp _onWeekday = RegExp(
    '\\s+on\\s+(?:mon|tues|wednes|thurs|fri|satur|sun)day\$',
    caseSensitive: false,
  );

  static final RegExp _danglingLink = RegExp(
    r'\s+(?:(?:at|pada|jam|pukul|@)(?:\s+\d{1,2})?|on)$',
    caseSensitive: false,
  );

  /// Cleans [merchant] as an older version saved it from the notification [raw]. That version kept
  /// more of the text after the name, and took
  /// the time out of "KEDAI at 12:45" but left "KEDAI at", and "KEDAI at 3" of "at 3.45 PM".
  /// A name the owner typed stays.
  static String cleanSaved(String merchant, String raw) {
    var cleaned = clean(merchant);
    if (_moment.hasMatch(raw)) {
      cleaned = cleaned?.replaceFirst(_danglingLink, '');
    }
    return cleaned != null && raw.toLowerCase().contains(cleaned.toLowerCase())
        ? cleaned
        : merchant;
  }

  static final RegExp _manySpaces = RegExp(r'\s{2,}');

  /// Return the cleaned name, or null if it is blank or shorter than 2 characters.
  static String? clean(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    var value = trimChars(raw.trim(), '"\'“”‘’').trim();

    // The name is the first part with text, and what a bank writes after the time is not part of it.
    value = value
        .split(_moment)
        .map((part) => part.trim())
        .firstWhere((part) => part.length >= 2, orElse: () => '');
    for (final pattern in [..._trailingJunk, _onWeekday]) {
      value = value.replaceAll(pattern, '').trim();
    }

    value = trimChars(value, '-:·•,;|').replaceAll(_manySpaces, ' ').trim();

    return value.length >= 2 ? value : null;
  }
}
