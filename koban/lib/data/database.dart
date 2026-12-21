import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';

import '../rules/subscription_rules.dart';
import '../rules/types.dart';
import 'converters.dart';

part 'database.g.dart';

/// The 11 table names in the order of the old Room database.
/// The import copies and reports the tables in this order.
const legacyTableOrder = <String>[
  'expenses',
  'categories',
  'merchant_category_map',
  'pending_payments',
  'dropped_notifications',
  'split_bills',
  'split_items',
  'split_people',
  'split_item_shares',
  'split_debts',
  'owed_items',
];

/// The Koban database. Its first tables equal Room version 11, so the import is a copy.
@DriftDatabase(
  include: {
    'schema.drift',
    'capture_queries.drift',
    'split_queries.drift',
    'expense_queries.drift',
    'group_queries.drift',
    'budget_queries.drift',
    'subscription_queries.drift',
    'trip_queries.drift',
  },
)
class KobanDatabase extends _$KobanDatabase {
  KobanDatabase(super.executor);

  @override
  int get schemaVersion => 4;

  /// Version 2 adds `budget_limits`. Version 3 adds `subscriptions`.
  /// Version 4 adds `trips` and `expenses.tripId`. Every other table and row stays.
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.createTable(budgetLimits);
      if (from < 3) await m.createTable(subscriptions);
      if (from < 4) {
        await m.createTable(trips);
        await m.addColumn(expenses, expenses.tripId);
      }
    },
  );
}
