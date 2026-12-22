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
    'shared_trip_queries.drift',
  },
)
class KobanDatabase extends _$KobanDatabase {
  KobanDatabase(super.executor);

  @override
  int get schemaVersion => 6;

  /// Version 2 adds `budget_limits`. Version 3 adds `subscriptions`.
  /// Version 4 adds `trips` and `expenses.tripId`. Version 5 gives a trip a rate for each currency,
  /// where version 4 had only one for rupiah.
  /// Version 6 adds `trip_copies` and `trip_outbox`. Every other table and row stays.
  @override
  MigrationStrategy get migration => MigrationStrategy(
    // One transaction with the version number in it. Without it, a stop of the app between two steps
    // leaves half an upgrade, and each later start fails on "duplicate column name".
    onUpgrade: (m, from, to) => transaction(() async {
      if (from < 2) await m.createTable(budgetLimits);
      if (from < 3) await m.createTable(subscriptions);
      if (from < 4) {
        await m.createTable(trips);
        await m.addColumn(expenses, expenses.tripId);
      }
      if (from == 4) {
        await m.addColumn(trips, trips.rates);
        await customStatement(
          "UPDATE trips SET rates = json_object('IDR', rupiahRate) "
          'WHERE rupiahRate IS NOT NULL',
        );
        await customStatement('ALTER TABLE trips DROP COLUMN rupiahRate');
      }
      if (from < 6) {
        await m.createTable(tripCopies);
        await m.createTable(tripOutbox);
      }
      await customStatement('PRAGMA user_version = $to');
    }),
  );
}
