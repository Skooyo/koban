import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/data/database.dart';
import 'package:koban/data/subscription_repository.dart';
import 'package:koban/data/trip_repository.dart';
import 'package:koban/rules/subscription_rules.dart';
import 'package:sqlite3/sqlite3.dart';

import 'test_db.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test(
    'upgrade from a version 2 file keeps every row and adds subscriptions',
    () async {
      final dir = Directory.systemTemp.createTempSync('koban_v2_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/koban.sqlite';

      // A version 2 file: the 31 fixture rows, budget_limits with one limit, no subscriptions.
      File('test/fixtures/room_v11.db').copySync(path);
      final v2 = sqlite3.open(path);
      v2.execute('PRAGMA journal_mode = DELETE');
      v2.execute('''
        CREATE TABLE budget_limits (
          categoryId TEXT NOT NULL, currency TEXT NOT NULL, startMonth TEXT NOT NULL,
          amount TEXT, PRIMARY KEY (categoryId, currency, startMonth))''');
      v2.execute(
        "INSERT INTO budget_limits VALUES ('food', 'MYR', '2026-11', '100.00')",
      );
      v2.execute('PRAGMA user_version = 2');
      expect(
        v2.select(
          "SELECT name FROM sqlite_master WHERE name = 'subscriptions'",
        ),
        isEmpty,
      );
      final rowsBefore = {
        for (final t in [...fixtureCounts.keys, 'budget_limits'])
          t: v2.select('SELECT * FROM $t').rows,
      };
      v2.close();

      final db = KobanDatabase(NativeDatabase(File(path)));
      addTearDown(db.close);
      expect(await rowCountsOf(db), fixtureCounts);
      for (final t in rowsBefore.keys) {
        final rows = [
          for (final r in await db.customSelect('SELECT * FROM $t').get())
            // Version 4 adds expenses.tripId and version 8 adds pending_payments.notes,
            // which are NULL for every old row.
            [
              for (final c in r.data.entries)
                if (c.key != 'tripId' &&
                    !(t == 'pending_payments' && c.key == 'notes'))
                  c.value,
            ],
        ];
        expect(rows, rowsBefore[t], reason: t);
      }
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        8,
      );

      // The new table works on the upgraded file.
      final repo = SubscriptionRepository(db);
      final id = await repo.addTrial(
        name: 'Canva',
        trialEndsAt: 1,
        priceAfterTrial: Decimal.parse('12.50'),
        period: SubscriptionPeriod.monthly,
      );
      expect((await repo.getTracked()).single.id, id);

      // So does the table of version 4, and an old payment can go into a trip.
      final trips = TripRepository(db);
      final trip = await trips.save(
        name: 'Bandung',
        startDay: '2026-12-18',
        endDay: '2026-12-22',
        rates: {'IDR': Decimal.fromInt(3700)},
      );
      await db.customStatement(
        "UPDATE expenses SET tripId = '$trip' WHERE id = "
        "(SELECT id FROM expenses WHERE status != 'DISMISSED' LIMIT 1)",
      );
      final summary = (await trips.watchSummaries().first).single;
      expect(summary.trip.rates, {'IDR': Decimal.fromInt(3700)});
      expect(summary.expenses.length, 1);
    },
  );

  test('upgrade from version 4 keeps the rupiah rate, also after a try that stopped halfway', () async {
    final dir = Directory.systemTemp.createTempSync('koban_v4_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/koban.sqlite');
    final fresh = KobanDatabase(NativeDatabase(file));
    await fresh.customSelect('SELECT 1').get();
    await fresh.close();
    // The trips table as version 4 had it.
    final v4 = sqlite3.open(file.path);
    v4.execute('ALTER TABLE pending_payments DROP COLUMN notes');
    v4.execute('DROP TABLE trips');
    v4.execute('''
      CREATE TABLE trips (
        id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL,
        startDay TEXT NOT NULL, endDay TEXT NOT NULL,
        rupiahRate TEXT, CHECK (endDay >= startDay))''');
    v4.execute(
      "INSERT INTO trips VALUES "
      "('a', 'Bandung', '2026-12-18', '2026-12-22', '3700.00'), "
      "('b', 'Penang', '2026-09-04', '2026-09-06', NULL)",
    );
    v4.execute('PRAGMA user_version = 4');
    // The index makes the last step of the upgrade fail, after the new column is there.
    v4.execute('CREATE INDEX stop ON trips (rupiahRate)');
    final stopped = KobanDatabase(NativeDatabase(file));
    await expectLater(
      stopped.customSelect('SELECT 1').get(),
      throwsA(isA<SqliteException>()),
    );
    await stopped.close();
    v4.execute('DROP INDEX stop');
    v4.close();

    final db = KobanDatabase(NativeDatabase(file));
    addTearDown(db.close);
    final rates = {
      for (final t in await TripRepository(db).getAll()) t.name: t.rates,
    };
    expect(rates, {
      'Bandung': {'IDR': Decimal.fromInt(3700)},
      'Penang': <String, Decimal>{},
    });
  });

  test('upgrade from version 6 gives a shop saved with "at" its name and its category', () async {
    final dir = Directory.systemTemp.createTempSync('koban_v6_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/koban.sqlite');
    final fresh = KobanDatabase(NativeDatabase(file));
    await fresh.customSelect('SELECT 1').get();
    await fresh.close();
    final v6 = sqlite3.open(file.path);
    v6.execute('ALTER TABLE pending_payments DROP COLUMN notes');
    v6.execute(
      'INSERT INTO pending_payments (id, amount, currency, merchant, transactionType, '
      'sourcePackage, rawNotificationText, notificationPostTime, dedupKey, format, '
      'likelyPromotion, createdAt, edited) '
      "VALUES ('w', '7.00', 'MYR', 'Kedai', 'WITHDRAW', 'app', 'raw', 1, 'w', 'KNOWN', 0, 1, 0)",
    );
    for (final (id, shop, raw) in [
      ('a', 'KEDAI CONTOH at', 'You spent RM 5.00 at KEDAI CONTOH at 12:45'),
      ('b', 'Dinner at', 'You spent RM 5.00 at KEDAI CONTOH at 12:45'),
      ('c', 'Look at', ''),
      (
        'e',
        'KEDAI CONTOH via DuitNow',
        'You paid RM 5.00 to KEDAI CONTOH via DuitNow',
      ),
      (
        'd',
        'KEDAI CONTOH at 3',
        'You spent RM 5.00 at KEDAI CONTOH at 3.45 PM',
      ),
    ]) {
      v6.execute(
        'INSERT INTO expenses (id, amount, currency, merchant, rawNotificationText, sourcePackage, '
        'notificationPostTime, createdAt, dedupKey, status, confidence, transactionType, privateToGroups) '
        "VALUES (?, '5.00', 'MYR', ?, ?, 'app', 1, 1, ?, 'EDITED', 'HIGH', 'WITHDRAW', 0)",
        [id, shop, raw, id],
      );
    }
    v6.execute(
      'INSERT INTO merchant_category_map VALUES '
      "('kedai contoh at', 'KEDAI CONTOH at', 'food', 1), "
      "('look at', 'Look at', 'shopping', 1)",
    );
    v6.execute('PRAGMA user_version = 6');
    v6.close();

    final db = KobanDatabase(NativeDatabase(file));
    addTearDown(db.close);
    expect(
      {for (final e in await db.select(db.expenses).get()) e.id: e.merchant},
      {
        'a': 'KEDAI CONTOH',
        'b': 'Dinner at',
        'c': 'Look at',
        'd': 'KEDAI CONTOH',
        'e': 'KEDAI CONTOH',
      },
    );
    expect(
      {
        for (final m in await db.select(db.merchantCategoryMap).get())
          m.merchantKey: m.categoryId,
      },
      {'kedai contoh': 'food', 'look at': 'shopping'},
    );
    final waiting = await db.select(db.pendingPayments).getSingle();
    expect(
      (waiting.id, waiting.amount, waiting.merchant, waiting.notes),
      ('w', Decimal.parse('7'), 'Kedai', null),
    );
  });
}
