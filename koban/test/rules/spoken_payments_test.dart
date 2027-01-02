import 'package:flutter_test/flutter_test.dart';
import 'package:koban/rules/spoken_payments.dart';
import 'package:koban/rules/types.dart';

/// Friday 13 November 2026.
final now = DateTime(2026, 11, 13, 12);

/// "12.5 ringgit KFC (Lunch) @12/11", with a + for money in and the said day after @.
String show(SpokenPayment p) => [
  '${p.type == TransactionType.receive ? '+' : ''}${p.amount ?? '-'}',
  ?p.unit,
  if (p.shop.isNotEmpty) p.shop,
  if (p.notes.isNotEmpty) '(${p.notes})',
  if (p.day case final day?) '@${day.day}/${day.month}',
].join(' ');

void main() {
  const phrases = {
    // One payment, in English, Malay and both.
    'lunch 12.50': ['12.5 Lunch'],
    'nasi lemak RM12': ['12 ringgit Nasi lemak'],
    'Lunch, 12 ringgit.': ['12 ringgit Lunch'],
    'lunch at KFC 12 ringgit 50 sen': ['12.5 ringgit KFC (Lunch)'],
    'paid 15 ringgit at KFC': ['15 ringgit KFC'],
    'uh I spent like 30 on groceries': ['30 Groceries'],
    'beli ayam 8 ringgit 50 sen dekat Pasar Seni': [
      '8.5 ringgit Pasar Seni (Ayam)',
    ],
    'saya bayar 30 ringgit untuk Grab': ['30 ringgit Grab'],
    'lunch': ['- Lunch'],
    // How people say an amount.
    'twelve fifty for lunch': ['12.5 Lunch'],
    'burger king 25 90': ['25.9 Burger king'],
    'lunch 12:50': ['12.5 Lunch'],
    'grab 12 point 5': ['12.5 Grab'],
    'parking fifty sen': ['0.5 ringgit Parking'],
    'tiga ringgit setengah': ['3.5 ringgit'],
    'dua belas ringgit nasi lemak': ['12 ringgit Nasi lemak'],
    'makan dua ratus lima puluh ringgit': ['250 ringgit Makan'],
    'seribu lima ratus ringgit sewa': ['1500 ringgit Sewa'],
    'one hundred and twenty ringgit groceries': ['120 ringgit Groceries'],
    'a hundred ringgit groceries': ['100 ringgit Groceries'],
    'dinner 1,250.50': ['1250.5 Dinner'],
    // Other money.
    'makan 50 ribu rupiah': ['50000 rupiah Makan'],
    'dinner 50.000 rupiah': ['50000 rupiah Dinner'],
    'coffee 5 dollars': ['5 dollar Coffee'],
    // A number that is not the amount.
    '7 eleven 5.50': ['5.5 7-Eleven'],
    'seven eleven twenty ringgit': ['20 ringgit 7-Eleven'],
    '99 speedmart 20': ['20 99 Speedmart'],
    'hundred plus 3 ringgit': ['3 ringgit 100 Plus'],
    '2 teh tarik 5 ringgit': ['5 ringgit 2 teh tarik'],
    'iPhone 17 5000 ringgit': ['5000 ringgit iPhone 17'],
    // The day, and money in.
    'semalam makan 20 ringgit': ['20 ringgit Makan @12/11'],
    'grab 15 yesterday': ['15 Grab @12/11'],
    'lunch today 12': ['12 Lunch'],
    // Days ago. The number of days is not an amount.
    'lunch 12 ringgit 2 days ago': ['12 ringgit Lunch @11/11'],
    'two days ago lunch 12': ['12 Lunch @11/11'],
    'parking 3 a day ago': ['3 Parking @12/11'],
    'lunch 12 ringgit 50 at KFC': ['12.5 ringgit KFC (Lunch)'],
    'milo 3 ringgit 20 kedai Ali': ['3.2 ringgit Milo kedai Ali'],
    '12 ringgit 3 parking': ['12 ringgit 3 parking'],
    'lunch 12 ringgit 2 teh tarik 5 ringgit': [
      '12 ringgit Lunch',
      '5 ringgit 2 teh tarik',
    ],
    'lunch 12 minggu lepas': ['12 Lunch'],
    'malam tadi makan 20': ['20 Makan @12/11'],
    'tadi malam makan 20': ['20 Makan @12/11'],
    'pagi tadi sarapan 6': ['6 Sarapan'],
    'the day before yesterday lunch 12': ['12 Lunch @11/11'],
    'makan 20 kelmarin dulu': ['20 Makan @11/11'],
    'a week ago parking 3': ['3 Parking @6/11'],
    'grab 15 3 weeks ago': ['15 Grab @23/10'],
    'dua hari lepas makan 20 ringgit': ['20 ringgit Makan @11/11'],
    '2 hari lepas makan 20': ['20 Makan @11/11'],
    'makan 20 tiga hari lalu': ['20 Makan @10/11'],
    'seminggu lepas petrol 60': ['60 Petrol @6/11'],
    'minggu lepas petrol 60': ['60 Petrol'],
    'last week petrol 60': ['60 Last week petrol'],
    // A weekday needs a marker. It is the latest one before today, a Friday.
    'lunch 12 on Monday': ['12 Lunch @9/11'],
    'last Friday lunch 12': ['12 Lunch @6/11'],
    'this Thursday parking 3': ['3 Parking @12/11'],
    'hari Isnin makan 20': ['20 Makan @9/11'],
    'Sabtu lepas makan 20': ['20 Makan @7/11'],
    'Ahad lalu makan 20': ['20 Makan @8/11'],
    'TGI Friday 120': ['120 TGI Friday'],
    'Sunday roast 40': ['40 Sunday roast'],
    'lunch 12 yesterday and parking 3': ['12 Lunch @12/11', '3 Parking @12/11'],
    'dapat 50 ringgit dari Ali': ['+50 ringgit Ali'],
    'got 50 from Ali': ['+50 Ali'],
    'I got lunch 12 ringgit': ['12 ringgit Lunch'],
    // Several payments. The phone writes no commas.
    'lunch 12 ringgit parking 3 ringgit': [
      '12 ringgit Lunch',
      '3 ringgit Parking',
    ],
    'lunch 12 ringgit and parking 3': ['12 ringgit Lunch', '3 Parking'],
    '12 for lunch and 3 for parking': ['12 Lunch', '3 Parking'],
    'RM12 for fish and chips and RM3 for parking': [
      '12 ringgit Fish and chips',
      '3 ringgit Parking',
    ],
    'lunch 12 and fish and chips 10': ['12 Lunch', '10 Fish and chips'],
    'lunch 12 ringgit and 2 teh tarik 5 ringgit': [
      '12 ringgit Lunch',
      '5 ringgit 2 teh tarik',
    ],
    'lunch 12 ringgit at KFC dan parking 3 ringgit lepas tu petrol 60': [
      '12 ringgit KFC (Lunch)',
      '3 ringgit Parking',
      '60 Petrol',
    ],
  };
  for (final MapEntry(key: said, value: payments) in phrases.entries) {
    test('"$said"', () {
      expect(SpokenPayments.parse(said, now).map(show), payments);
    });
  }

  test('the first hearing with an amount wins', () {
    final (heard, said) = SpokenPayments.best([
      'launch twelfth',
      'lunch 12',
      'lunch 20',
    ], now);
    expect(heard, 'lunch 12');
    expect(said.map(show), ['12 Lunch']);
    expect(SpokenPayments.best(['', ' '], now).$2, isEmpty);
  });
}
