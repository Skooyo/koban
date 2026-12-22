import 'package:decimal/decimal.dart';

/// [total] split evenly between [people], to the cent. The first people carry the cents that are
/// left over. The server keeps the order of the people, so each phone gets the same shares.
Map<String, Decimal> evenShares(Decimal total, List<String> people) {
  final cents = total.shift(2).round().toBigInt();
  final n = BigInt.from(people.length);
  final each = cents ~/ n;
  final left = (cents % n).toInt();
  return {
    for (final (i, p) in people.indexed)
      p: Decimal.fromBigInt(i < left ? each + BigInt.one : each).shift(-2),
  };
}

/// Money that one person pays another to settle up.
typedef Transfer = ({String from, String to, Decimal amount});

/// The payments that bring every balance to zero. A balance above zero is money to get back.
/// With n people there are n - 1 payments at most.
// ponytail: the biggest debt goes to the biggest credit. Now and then one payment fewer is possible;
// finding that is an NP-hard search. Two equal balances always settle in one payment.
List<Transfer> settleUp(Map<String, Decimal> balances) {
  final left = {
    for (final MapEntry(:key, :value) in balances.entries)
      if (value != Decimal.zero) key: value,
  };
  final out = <Transfer>[];
  void pay(String from, String to, Decimal amount) {
    out.add((from: from, to: to, amount: amount));
    left[from] = left[from]! + amount;
    left[to] = left[to]! - amount;
    left.removeWhere((_, v) => v == Decimal.zero);
  }

  for (final from in [...left.keys]) {
    final debt = left[from];
    if (debt == null || debt.sign >= 0) continue;
    final to = left.entries.where((e) => e.value == -debt).firstOrNull?.key;
    if (to != null) pay(from, to, -debt);
  }
  while (left.isNotEmpty) {
    // The id breaks a tie, so each phone shows the same payments.
    final sorted = left.entries.toList()
      ..sort((a, b) {
        final c = a.value.compareTo(b.value);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    final from = sorted.first;
    final to = sorted.last;
    if (from.value.sign >= 0 || to.value.sign <= 0) break;
    pay(from.key, to.key, -from.value < to.value ? -from.value : to.value);
  }
  return out;
}
