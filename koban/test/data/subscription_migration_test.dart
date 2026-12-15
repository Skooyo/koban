import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koban/data/database.dart';
import 'package:koban/data/subscription_repository.dart';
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
            r.data.values.toList(),
        ];
        expect(rows, rowsBefore[t], reason: t);
      }
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        3,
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
    },
  );
}
