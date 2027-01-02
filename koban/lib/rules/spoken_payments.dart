import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'currencies.dart';
import 'types.dart';

/// One payment that the owner said, for example "lunch at KFC 12 ringgit 50".
class SpokenPayment {
  const SpokenPayment({
    required this.amount,
    this.unit,
    this.shop = '',
    this.notes = '',
    this.type = TransactionType.withdraw,
    this.day,
    this.category,
  });

  /// Null when the owner said no amount.
  final Decimal? amount;

  /// The money word the owner said: "ringgit", "rupiah", "dollar". Null when there was none.
  final String? unit;

  /// The shop, or what the payment was for when the owner named no shop.
  final String shop;

  /// What the payment was for, when the owner also named the shop.
  final String notes;
  final TransactionType type;

  /// The day that was said, at midnight. Null for today, or when no day was said.
  final DateTime? day;

  /// A category name of the person, from Claude. The rules of the phone give none.
  final String? category;
}

/// Reads the payments out of what the phone heard, in English, Malay or both.
/// The phone writes no commas or full stops, so the amounts show where one payment ends.
abstract final class SpokenPayments {
  /// The hearing to use: the first one with an amount, since the phone puts its best guess first.
  /// It gives the words and the payments in them, which is empty when the phone heard nothing.
  static (String, List<SpokenPayment>) best(
    List<String> hearings,
    DateTime now,
  ) {
    (String, List<SpokenPayment>)? noAmount;
    for (final h in hearings) {
      final found = parse(h, now);
      if (found.isEmpty) continue;
      if (found.first.amount != null) return (h, found);
      noAmount ??= (h, found);
    }
    return noAmount ?? ('', const []);
  }

  /// The payments in the reply of Claude's check, or null when the reply is not valid.
  /// This is the only place that checks it.
  static List<SpokenPayment>? fromReply(String reply, DateTime now) {
    try {
      final json = jsonDecode(reply) as Map<String, Object?>;
      return [
        for (final p in json['payments']! as List<Object?>)
          _fromJson(p! as Map<String, Object?>, now),
      ];
    } catch (_) {
      return null;
    }
  }

  static final _money = RegExp(r'^\d+(\.\d{1,2})?$');

  /// The day of the reply. Throws on a date that is not real, or is after today.
  static DateTime? _dayOf(String? text, DateTime now) {
    if (text == null) return null;
    final day = DateTime.parse(text);
    // Parse takes "2027-02-30" as March, and more forms than YYYY-MM-DD.
    final today = DateTime(now.year, now.month, now.day);
    if (day.toIso8601String().substring(0, 10) != text || day.isAfter(today)) {
      throw const FormatException('date');
    }
    return day == today ? null : day;
  }

  /// One payment of the reply. Throws when a value is not valid.
  static SpokenPayment _fromJson(Map<String, Object?> json, DateTime now) {
    final text = json['amount'] as String?;
    final amount = text != null && _money.hasMatch(text)
        ? Decimal.parse(text)
        : null;
    if (text != null && (amount == null || amount <= Decimal.zero)) {
      throw const FormatException('amount');
    }
    // A unit with no currency would stop the date and currency step.
    final unit = json['unit'] as String?;
    if (unit != null &&
        unit != 'ringgit' &&
        (unit.isEmpty ||
            !commonCurrencies.any(
              (c) => currencyName(c).toLowerCase().endsWith(unit),
            ))) {
      throw const FormatException('unit');
    }
    return SpokenPayment(
      amount: amount,
      unit: unit,
      shop: (json['shop']! as String).trim(),
      notes: (json['notes']! as String).trim(),
      type: switch (json['type']) {
        'out' => TransactionType.withdraw,
        'in' => TransactionType.receive,
        _ => throw const FormatException('type'),
      },
      day: _dayOf(json['date'] as String?, now),
      category: json['category'] as String?,
    );
  }

  static List<SpokenPayment> parse(String text, DateTime now) {
    final (day, words) = _takeDay(text, now);
    if (words.isEmpty) return const [];
    final amounts = _amounts(words);
    if (amounts.isEmpty) {
      return [_payment(words, null, null, day)];
    }
    final cuts = _cuts(words, amounts);
    return [
      for (final (i, a) in amounts.indexed)
        _payment(
          [
            ...words.sublist(cuts[i], a.start),
            ...words.sublist(a.end, cuts[i + 1]),
          ],
          a.value,
          a.unit,
          day,
        ),
    ];
  }

  /// A weekday counts only with "on", "last", "this", "hari", "lepas" or "lalu",
  /// so "TGI Friday" stays a shop.
  static final _dayWords = RegExp(
    r'\b(?:(?<before>(?:the )?day before yesterday|kelmarin dulu)'
    r'|(?<yesterday>yesterday|last night|semalam|kelmarin|malam tadi|tadi malam)'
    r'|today|tonight|just now|this (?:morning|afternoon|evening)'
    r'|hari ini|tadi|(?:pagi|petang) (?:ini|tadi)|malam ini'
    '|(?:(?:on|last|this) )+(?<english>${_english.join('|')})'
    '|hari (?<malay>${_malay.join('|')})(?: (?:lepas|lalu))?'
    '|(?<past>${_malay.join('|')}) (?:lepas|lalu))'
    r'\b',
    caseSensitive: false,
  );

  static const _english = [
    ...['monday', 'tuesday', 'wednesday', 'thursday'],
    ...['friday', 'saturday', 'sunday'],
  ];
  static const _malay = [
    ...['isnin', 'selasa', 'rabu', 'khamis'],
    ...['jumaat', 'sabtu', 'ahad'],
  ];

  /// The day that [text] says, and its words without the day.
  static (DateTime?, List<String>) _takeDay(String text, DateTime now) {
    int? back;
    final words = _words(
      text.replaceAllMapped(_dayWords, (match) {
        final m = match as RegExpMatch;
        final english = m.namedGroup('english')?.toLowerCase();
        final malay = (m.namedGroup('malay') ?? m.namedGroup('past'))
            ?.toLowerCase();
        if (m.namedGroup('before') != null) back ??= 2;
        if (m.namedGroup('yesterday') != null) back ??= 1;
        if (english != null || malay != null) {
          final weekday = english != null
              ? _english.indexOf(english) + 1
              : _malay.indexOf(malay!) + 1;
          // The latest such day before today.
          back ??= (now.weekday - weekday - 1) % 7 + 1;
        }
        return ' ';
      }),
    );
    // "two days ago", "a week ago", "3 hari lepas", "seminggu lalu".
    for (var i = 0; i < words.length; i++) {
      final unit = words[i].toLowerCase();
      final next = i + 1 < words.length ? words[i + 1].toLowerCase() : '';
      final english = next == 'ago';
      if (!english && next != 'lepas' && next != 'lalu') continue;
      final days = switch (unit) {
        'day' || 'days' when english => 1,
        'week' || 'weeks' when english => 7,
        'hari' || 'sehari' when !english => 1,
        'minggu' || 'seminggu' when !english => 7,
        _ => null,
      };
      if (days == null) continue;
      var start = i;
      int? count;
      if (unit.startsWith('se')) {
        count = 1;
      } else if (i > 0 &&
          const {'a', 'an'}.contains(words[i - 1].toLowerCase())) {
        count = 1;
        start = i - 1;
      } else {
        // The longest number that ends here: "twenty one days".
        for (var j = i > 4 ? i - 4 : 0; j < i; j++) {
          if (_numberAt(words, j) case (final n, final end)
              when end == i && n.isInteger) {
            count = n.toBigInt().toInt();
            start = j;
            break;
          }
        }
      }
      // In "lunch 12 minggu lepas" the 12 is the amount, and last week names no day.
      final isAmount =
          !english &&
          start > 0 &&
          start < i &&
          !Iterable.generate(words.length)
              .any((j) => (j < start || j > i) && _numberAt(words, j) != null);
      if (isAmount || (count == null && !english)) {
        words.removeRange(i, i + 2);
        i--;
        continue;
      }
      if (count == null || count < 1 || count * days > 366) continue;
      back ??= count * days;
      words.removeRange(start, i + 2);
      i = start - 1;
    }
    final day = back == null
        ? null
        : DateTime(now.year, now.month, now.day - back!);
    return (day, words);
  }

  /// Shops with a number in the name. The number is not an amount.
  static final _numberShops = {
    RegExp(r'\b(?:7|seven)[\s-]*(?:eleven|11)\b', caseSensitive: false):
        '7-Eleven',
    RegExp(r'\b(?:99|ninety[\s-]nine)\s*speed\s*mart\b', caseSensitive: false):
        '99\u00a0Speedmart',
    RegExp(r'\b(?:100|hundred|one hundred)[\s-]*plus\b', caseSensitive: false):
        '100\u00a0Plus',
  };

  static List<String> _words(String text) {
    var t = text;
    for (final MapEntry(:key, :value) in _numberShops.entries) {
      t = t.replaceAll(key, value);
    }
    return [
      // "RM12", "12ringgit" and "$12" are one word for the phone.
      for (final w
          in t
              .replaceAllMapped(
                RegExp(r'\b(rm|myr)(?=\d)|\$(?=\d)', caseSensitive: false),
                (m) => m[1] == null ? 'dollar ' : 'RM ',
              )
              .replaceAllMapped(
                RegExp(
                  r'(\d)(rm|ringgit|sen|ribu|juta|k)\b',
                  caseSensitive: false,
                ),
                (m) => '${m[1]} ${m[2]}',
              )
              .split(RegExp(r'[ \t\r\n]+')))
        if (_trim(w) case final word when word.isNotEmpty) word,
    ];
  }

  static String _trim(String w) =>
      w.replaceAll(RegExp(r'^[.,;:!?"“”]+|[.,;:!?"“”]+$'), '');

  // ---- Numbers

  static const _ones = {
    ...{'zero': 0, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5},
    ...{'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'kosong': 0, 'satu': 1},
    ...{'dua': 2, 'tiga': 3, 'empat': 4, 'lima': 5, 'enam': 6, 'tujuh': 7},
    ...{'lapan': 8, 'delapan': 8, 'sembilan': 9},
  };
  static const _teens = {
    ...{'ten': 10, 'eleven': 11, 'twelve': 12, 'thirteen': 13, 'fourteen': 14},
    ...{'fifteen': 15, 'sixteen': 16, 'seventeen': 17, 'eighteen': 18},
    ...{'nineteen': 19, 'sepuluh': 10, 'sebelas': 11},
  };
  static const _tens = {
    ...{'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50, 'sixty': 60},
    ...{'seventy': 70, 'eighty': 80, 'ninety': 90},
  };
  static const _scales = {
    ...{'hundred': 100, 'ratus': 100, 'thousand': 1000, 'ribu': 1000},
    ...{'k': 1000, 'million': 1000000, 'juta': 1000000},
  };

  static final _digits = RegExp(
    r'^(?:\d{1,3}(?:[.,]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,:]\d{1,2})?)$',
  );

  /// "12", "12.50", "12,50", "12:50", "1,250.00", "50.000". Null for anything else.
  static Decimal? _digitsOf(String w) {
    if (!_digits.hasMatch(w)) return null;
    // Three digits after a separator are thousands. One or two are the cents.
    final cents = RegExp(r'[.,:](\d{1,2})$').firstMatch(w);
    final whole = w
        .substring(0, cents?.start ?? w.length)
        .replaceAll(RegExp('[.,]'), '');
    return Decimal.parse(cents == null ? whole : '$whole.${cents[1]}');
  }

  /// The number that starts at [i], and the index after it.
  static (Decimal, int)? _numberAt(List<String> words, int i) {
    String at(int j) => j < words.length ? words[j].toLowerCase() : '';
    var j = i;
    Decimal? value;
    if (_digitsOf(at(j)) case final d?) {
      value = d;
      j++;
    } else {
      var total = 0;
      var part = 0;
      while (true) {
        final w = at(j);
        final parts = w.split('-');
        if (parts.length == 2 &&
            _tens[parts[0]] != null &&
            _ones[parts[1]] != null &&
            part % 100 == 0) {
          part += _tens[parts[0]]! + _ones[parts[1]]!;
          j++;
          break;
        }
        // "a hundred", "one hundred and twenty"
        if (w == 'a' && part == 0 && total == 0 && _scales[at(j + 1)] != null) {
          part = 1;
          j++;
          continue;
        }
        if (w == 'and' &&
            part >= 100 &&
            part % 100 == 0 &&
            (_ones[at(j + 1)] ?? _teens[at(j + 1)] ?? _tens[at(j + 1)]) !=
                null) {
          j++;
          continue;
        }
        if (w == 'seratus' || w == 'seribu') {
          total += w == 'seribu' ? 1000 : 0;
          part += w == 'seratus' ? 100 : 0;
          j++;
          continue;
        }
        if (_ones[w] case final one?) {
          if (part % 10 != 0 || part % 100 == 10) break;
          final next = at(j + 1);
          if (next == 'belas' || next == 'puluh') {
            if (part % 100 != 0) break;
            part += next == 'belas' ? 10 + one : one * 10;
            j += 2;
          } else {
            part += one;
            j++;
          }
          continue;
        }
        if (_teens[w] ?? _tens[w] case final n?) {
          if (part % 100 != 0) break;
          part += n;
          j++;
          continue;
        }
        if (_scales[w] case final scale? when j > i && part > 0) {
          if (scale == 100) {
            if (part >= 10) break;
            part *= 100;
          } else {
            total += part * scale;
            part = 0;
          }
          j++;
          continue;
        }
        break;
      }
      if (j == i) return null;
      value = Decimal.fromInt(total + part);
    }
    // "50 ribu", after digits.
    for (var s = _scales[at(j)]; s != null; s = _scales[at(++j)]) {
      value = value! * Decimal.fromInt(s);
    }
    // "12 point 5"
    if (at(j) == 'point' || at(j) == 'perpuluhan') {
      final after = StringBuffer();
      var k = j + 1;
      while (after.length < 2) {
        final digit = _ones[at(k)]?.toString() ?? at(k);
        if (!RegExp(r'^\d{1,2}$').hasMatch(digit)) break;
        after.write(digit);
        k++;
      }
      if (after.isNotEmpty && value!.isInteger) {
        value += Decimal.parse(
          '0.${after.toString().substring(0, after.length.clamp(0, 2))}',
        );
        j = k;
      }
    }
    return (value!, j);
  }

  // ---- Amounts

  /// "rupiah", "dollar", "baht". Only the currencies people travel with, so "real" stays a word.
  static final _units = {
    for (final c in commonCurrencies)
      currencyName(c).toLowerCase().split(' ').last,
  };

  static String? _unitOf(String word) {
    final w = word.toLowerCase();
    if (const {'rm', 'myr', 'ringgit', 'ringgits'}.contains(w)) {
      return 'ringgit';
    }
    if (_units.contains(w)) return w;
    final one = w.endsWith('s') ? w.substring(0, w.length - 1) : w;
    return _units.contains(one) ? one : null;
  }

  static const _joins = {'and', 'then', 'plus', 'dan', 'lepas', 'pastu', '&'};
  static const _forWords = {'for', 'on', 'untuk', 'from', 'dari', ..._atShop};
  static const _atShop = {'at', 'dekat', 'kat', 'di', 'pada'};

  static List<_Amount> _amounts(List<String> words) {
    final found = <_Amount>[];
    final bare = <_Amount>[];
    var i = 0;
    var used = 0;
    while (i < words.length) {
      // In "12 ringgit 3 parking" the word belongs to the 12.
      final before = i > used ? _unitOf(words[i - 1]) : null;
      final n = _numberAt(words, i);
      if (n == null) {
        i++;
        continue;
      }
      var (value, end) = n;
      var unit = end < words.length ? _unitOf(words[end]) : null;
      final sen = end < words.length && words[end].toLowerCase() == 'sen';
      var start = i;
      if (sen) {
        value = (value / Decimal.fromInt(100)).toDecimal();
        unit = 'ringgit';
        end++;
      } else if (unit != null) {
        end++;
        // "tiga ringgit setengah", "three ringgit and a half"
        final rest = words.skip(end).take(3).join(' ').toLowerCase();
        final half = rest.startsWith('setengah')
            ? 1
            : rest == 'and a half'
            ? 3
            : 0;
        if (half > 0) {
          value += Decimal.parse('0.5');
          end += half;
        }
        // "12 ringgit 50 sen", "12 ringgit 50 at KFC"
        final skip =
            end < words.length && _joins.contains(words[end].toLowerCase());
        final cents = _numberAt(words, end + (skip ? 1 : 0));
        if (cents case (final c, final after)
            when value.isInteger && c.isInteger && c < Decimal.fromInt(100)) {
          final saysSen =
              after < words.length && words[after].toLowerCase() == 'sen';
          // Before a name, it is the cents only when nothing after it has its own price.
          final plain =
              !skip &&
              c >= Decimal.ten &&
              (_amountEndsAt(words, after) ||
                  !words.skip(after).any((w) => _unitOf(w) != null));
          if (saysSen || plain) {
            value += (c / Decimal.fromInt(100)).toDecimal();
            end = after + (saysSen ? 1 : 0);
          }
        }
      } else {
        // "twelve fifty"
        if (_numberAt(words, end) case (final c, final after)
            when value.isInteger &&
                c.isInteger &&
                c >= Decimal.ten &&
                c < Decimal.fromInt(100) &&
                (before != null || _amountEndsAt(words, after))) {
          value += (c / Decimal.fromInt(100)).toDecimal();
          end = after;
        }
      }
      if (before != null && unit == null) {
        unit = before;
        start--;
      }
      i = used = end;
      if (value <= Decimal.zero) continue;
      final amount = _Amount(start, end, value, unit);
      found.add(amount);
      if (unit == null) bare.add(amount);
    }
    final marked = found.length > bare.length;
    // A number with no money word can also be a count: "2 teh tarik 5 ringgit".
    bool counts(_Amount a) {
      if (a.unit != null || !a.value.isInteger) return true;
      if (!_amountEndsAt(words, a.end)) return false;
      if (!marked) return true;
      final i = found.indexOf(a);
      return i > 0 &&
          words
              .sublist(found[i - 1].end, a.start)
              .any((w) => _joins.contains(w.toLowerCase()));
    }

    final kept = [
      for (final a in found)
        if (counts(a)) a,
    ];
    return kept.isEmpty && bare.isNotEmpty ? [bare.last] : kept;
  }

  /// True when the words stop or a new payment starts at [i].
  static bool _endsAt(List<String> words, int i) =>
      i >= words.length || _joins.contains(words[i].toLowerCase());

  /// The same, or the name comes next: "12 for lunch".
  static bool _amountEndsAt(List<String> words, int i) =>
      _endsAt(words, i) || _forWords.contains(words[i].toLowerCase());

  /// Where each payment starts, and the end of the last one.
  static List<int> _cuts(List<String> words, List<_Amount> amounts) {
    // "lunch 12 parking 3" or "12 for lunch 3 for parking".
    final nameFirst = _name(words.sublist(0, amounts.first.start)).isNotEmpty;
    return [
      0,
      for (var i = 1; i < amounts.length; i++)
        _cut(words, amounts[i - 1].end, amounts[i].start, nameFirst),
      words.length,
    ];
  }

  static int _cut(List<String> words, int from, int to, bool nameFirst) {
    bool joins(int i) => _joins.contains(words[i].toLowerCase());
    if (from < to && nameFirst && joins(from)) return from;
    for (var i = to - 1; i >= from; i--) {
      if (joins(i)) return i;
    }
    return nameFirst ? from : to;
  }

  // ---- The name

  static const _filler = {
    ...{'i', 'we', 'my', 'a', 'an', 'the', 'some', 'saya', 'aku', 'kami'},
    ...{'paid', 'pay', 'spent', 'spend', 'bought', 'buy', 'cost', 'costs'},
    ...{'beli', 'bayar', 'belanja', 'add', 'tambah', 'was', 'is', 'got'},
    ...{'received', 'receive', 'terima', 'dapat', 'about', 'tu', 'harga'},
    ...{'like', 'just', 'guna', 'for', 'untuk', 'on', 'it', 'um', 'uh', 'me'},
    ..._joins,
  };

  static List<String> _name(List<String> words) {
    var start = 0;
    var end = words.length;
    while (start < end && _filler.contains(words[start].toLowerCase())) {
      start++;
    }
    while (end > start && _filler.contains(words[end - 1].toLowerCase())) {
      end--;
    }
    return words.sublist(start, end);
  }

  static final _receivedWords = RegExp(
    r'\b(?:received|receive|got from|terima|dapat|salary|gaji|refund)\b',
    caseSensitive: false,
  );

  static SpokenPayment _payment(
    List<String> words,
    Decimal? amount,
    String? unit,
    DateTime? day,
  ) {
    final name = _name(words);
    final received = _receivedWords.hasMatch(words.join(' '));
    final at = name.lastIndexWhere(
      (w) =>
          _atShop.contains(w.toLowerCase()) ||
          const {'from', 'dari', 'daripada'}.contains(w.toLowerCase()),
    );
    final shop = at < 0 ? name : _name(name.sublist(at + 1));
    final what = at < 0 ? const <String>[] : _name(name.sublist(0, at));
    return SpokenPayment(
      amount: amount,
      unit: unit,
      shop: _label(shop.isEmpty ? what : shop),
      notes: shop.isEmpty ? '' : _label(what),
      type: received ? TransactionType.receive : TransactionType.withdraw,
      day: day,
    );
  }

  static String _label(List<String> words) {
    final s = words.join(' ').replaceAll('\u00a0', ' ');
    // "iPhone case" keeps its own capitals.
    return s.isEmpty || words.first != words.first.toLowerCase()
        ? s
        : s[0].toUpperCase() + s.substring(1);
  }
}

class _Amount {
  const _Amount(this.start, this.end, this.value, this.unit);

  /// The words of the amount: [start] up to, not including, [end].
  final int start;
  final int end;
  final Decimal value;
  final String? unit;
}
