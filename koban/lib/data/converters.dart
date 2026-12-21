import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';

import '../rules/amount_formatter.dart';
import '../rules/subscription_rules.dart';
import '../rules/types.dart';

/// Stores money as text with 2 decimals, the same as Room (for example "12.50").
class MoneyConverter extends TypeConverter<Decimal, String> {
  const MoneyConverter();

  @override
  Decimal fromSql(String fromDb) =>
      AmountFormatter.toMoney(Decimal.parse(fromDb));

  @override
  String toSql(Decimal value) =>
      AmountFormatter.toMoney(value).toStringAsFixed(2);
}

/// Stores the rates of a trip as JSON, such as {"IDR":"3700","SGD":"3.185"}. The order stays.
class RatesConverter extends TypeConverter<Map<String, Decimal>, String> {
  const RatesConverter();

  @override
  Map<String, Decimal> fromSql(String fromDb) => {
    for (final MapEntry(:key, :value)
        in (jsonDecode(fromDb) as Map<String, Object?>).entries)
      key: Decimal.parse(value! as String),
  };

  @override
  String toSql(Map<String, Decimal> value) =>
      jsonEncode({for (final e in value.entries) e.key: '${e.value}'});
}

/// Stores a [TransactionType] as the Kotlin constant name.
class TransactionTypeConverter extends TypeConverter<TransactionType, String> {
  const TransactionTypeConverter();

  @override
  TransactionType fromSql(String fromDb) => TransactionType.fromDbName(fromDb);

  @override
  String toSql(TransactionType value) => value.dbName;
}

/// Stores a [ParseConfidence] as the Kotlin constant name.
class ParseConfidenceConverter extends TypeConverter<ParseConfidence, String> {
  const ParseConfidenceConverter();

  @override
  ParseConfidence fromSql(String fromDb) => ParseConfidence.fromDbName(fromDb);

  @override
  String toSql(ParseConfidence value) => value.dbName;
}

/// Stores an [ExpenseStatus] as the Kotlin constant name.
class ExpenseStatusConverter extends TypeConverter<ExpenseStatus, String> {
  const ExpenseStatusConverter();

  @override
  ExpenseStatus fromSql(String fromDb) => ExpenseStatus.fromDbName(fromDb);

  @override
  String toSql(ExpenseStatus value) => value.dbName;
}

/// Stores a [CaptureFormat] as the Kotlin constant name.
class CaptureFormatConverter extends TypeConverter<CaptureFormat, String> {
  const CaptureFormatConverter();

  @override
  CaptureFormat fromSql(String fromDb) => CaptureFormat.fromDbName(fromDb);

  @override
  String toSql(CaptureFormat value) => value.dbName;
}

/// Stores a [DebtStatus] as the Kotlin constant name.
class DebtStatusConverter extends TypeConverter<DebtStatus, String> {
  const DebtStatusConverter();

  @override
  DebtStatus fromSql(String fromDb) => DebtStatus.fromDbName(fromDb);

  @override
  String toSql(DebtStatus value) => value.dbName;
}

/// Stores a bool as INTEGER 0 or 1, the same as Room.
class BoolConverter extends TypeConverter<bool, int> {
  const BoolConverter();

  @override
  bool fromSql(int fromDb) => fromDb != 0;

  @override
  int toSql(bool value) => value ? 1 : 0;
}

/// Stores a [SubscriptionKind] as its upper-case name.
class SubscriptionKindConverter
    extends TypeConverter<SubscriptionKind, String> {
  const SubscriptionKindConverter();

  @override
  SubscriptionKind fromSql(String fromDb) =>
      SubscriptionKind.fromDbName(fromDb);

  @override
  String toSql(SubscriptionKind value) => value.dbName;
}

/// Stores a [SubscriptionState] as its upper-case name.
class SubscriptionStateConverter
    extends TypeConverter<SubscriptionState, String> {
  const SubscriptionStateConverter();

  @override
  SubscriptionState fromSql(String fromDb) =>
      SubscriptionState.fromDbName(fromDb);

  @override
  String toSql(SubscriptionState value) => value.dbName;
}

/// Stores a [SubscriptionPeriod] as its upper-case name.
class SubscriptionPeriodConverter
    extends TypeConverter<SubscriptionPeriod, String> {
  const SubscriptionPeriodConverter();

  @override
  SubscriptionPeriod fromSql(String fromDb) =>
      SubscriptionPeriod.fromDbName(fromDb);

  @override
  String toSql(SubscriptionPeriod value) => value.dbName;
}
