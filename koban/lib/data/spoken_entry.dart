import 'package:decimal/decimal.dart';

import '../rules/currencies.dart';
import '../rules/spoken_payments.dart';
import '../rules/types.dart';
import 'database.dart';
import 'trip_repository.dart';

/// The source of a payment that the owner said, in place of the package of a bank app.
const voiceSource = 'voice';

/// A spoken payment with its date and its currency.
class SpokenEntry {
  const SpokenEntry({
    required this.amount,
    required this.currency,
    required this.needsRate,
    required this.shop,
    required this.notes,
    required this.type,
    required this.postTime,
    this.categoryId,
  });

  final Decimal? amount;
  final String currency;

  /// True for a foreign amount on a day with no trip that has a rate for it.
  final bool needsRate;
  final String shop;
  final String notes;
  final TransactionType type;
  final int postTime;

  /// The category that Claude named, when the person has it.
  final String? categoryId;
}

/// Gives each payment of [said] its date, currency and category. In "lunch 12 ringgit and parking 3",
/// the 3 is ringgit too. With no money word at all, a day of a trip uses the first foreign currency
/// of the trip, as the payment form does.
List<SpokenEntry> spokenEntries(
  List<SpokenPayment> said,
  List<Trip> trips,
  List<Category> categories,
  DateTime now,
) {
  final units = {for (final p in said) ?p.unit};
  final sameUnit = units.length == 1 ? units.single : null;
  return [
    for (final p in said)
      () {
        final day = p.day ?? now;
        final postTime = DateTime(
          day.year,
          day.month,
          day.day,
          now.hour,
          now.minute,
          now.second,
        ).millisecondsSinceEpoch;
        final trip = trips.covering(postTime);
        final rates = [...?trip?.rates.keys];
        final currency = switch (p.unit ?? sameUnit) {
          null when p.type == TransactionType.receive => 'MYR',
          null => rates.firstOrNull ?? 'MYR',
          'ringgit' => 'MYR',
          // "Dollar" is the one of the trip, else the first that people here use.
          final unit => [
            ...rates,
            ...commonCurrencies,
          ].firstWhere((c) => currencyName(c).toLowerCase().endsWith(unit)),
        };
        return SpokenEntry(
          amount: p.amount,
          currency: currency,
          needsRate:
              p.amount != null && !(trip?.takes(currency) ?? currency == 'MYR'),
          shop: p.shop,
          notes: p.notes,
          type: p.type,
          postTime: postTime,
          categoryId: categories
              .where((c) => c.name == p.category)
              .firstOrNull
              ?.id,
        );
      }(),
  ];
}
