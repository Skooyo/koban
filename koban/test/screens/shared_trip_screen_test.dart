import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:koban/app/app_services.dart';
import 'package:koban/app/routes.dart';
import 'package:koban/data/database.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/ui/kit.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import 'subscriptions_test.dart' show openPage, settle, tapText;
import 'trips_test.dart' show bandung, capture, dec, pay, payments, tripDay;

/// The Bandung trip, shared with Vin and Aaron. Vin paid a dinner of Rp 333.000 for all three.
Future<String> sharedBandung(
  AppServices s, {
  List<Map<String, String>> requests = const [],
}) async {
  final id = await bandung(s);
  await s.db
      .into(s.db.tripCopies)
      .insert(
        TripCopiesCompanion.insert(
          tripId: id,
          data: jsonEncode({
            'id': id,
            'name': 'Bandung',
            'start_day': '2026-12-18',
            'end_day': '2026-12-22',
            'rates': {'IDR': '3700', 'SGD': '3.185'},
            'code': 'TRP-ABC234',
            'is_owner': true,
            'me': 'p-1',
            'people': [
              {'id': 'p-1', 'name': 'Ali', 'member': true},
              {'id': 'p-2', 'name': 'Vin', 'member': true},
              {'id': 'p-3', 'name': 'Aaron', 'member': false},
            ],
            'requests': requests,
            'costs': [
              {
                'id': 'dinner',
                'title': 'Sate dinner',
                'amount': '333000.00',
                'currency': 'IDR',
                'paid_by': 'p-2',
                'people': ['p-1', 'p-2', 'p-3'],
                'is_payback': false,
                'paid_at': DateTime(2026, 12, 20, 19).millisecondsSinceEpoch,
                'changed_by': 'p-2',
              },
            ],
          }),
        ),
      );
  return id;
}

void main() {
  testWidgets(
    'the owner adds a cost for two people and marks a debt as paid, with Undo',
    (tester) async {
      final s = await testServices(now: tripDay);
      final id = await sharedBandung(s);
      await openPage(tester, s, (c) => openTrip(c, id));
      expect(find.text('You owe Vin'), findsOneWidget);
      expect(find.text('Aaron owes Vin'), findsOneWidget);
      expect(find.text('RM 30.00'), findsNWidgets(2));

      await tapText(tester, 'Add a cost');
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '2000');
      await tester.enterText(
        find.widgetWithText(TextField, 'What was it for?'),
        'Tickets',
      );
      await tester.pump();
      // Aaron did not come along.
      await tester.tap(find.widgetWithText(FilterChip, 'Aaron'));
      await tester.pump();
      expect(find.text('Split evenly: RM 10.00 each'), findsOneWidget);
      await tapText(tester, 'Save for everyone');

      // You paid 20 for two: you owe Vin 30 - 10.
      expect(
        tester
            .widget<KobanRow>(find.widgetWithText(KobanRow, 'You owe Vin'))
            .subtitle,
        'RM 20.00',
      );
      final mine = (await payments(s))
          .singleWhere((e) => e.merchant == 'Tickets');
      expect((mine.amount, mine.countedAmount), (dec('20'), dec('10')));

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(KobanRow, 'You owe Vin'),
          matching: find.text('Mark as paid'),
        ),
      );
      await settle(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, 'Mark as paid'),
        ),
      );
      await settle(tester);
      expect(find.text('You owe Vin'), findsNothing);
      expect(find.text('You paid back Vin'), findsOneWidget);
      await tapText(tester, 'Undo');
      expect(find.text('You owe Vin'), findsOneWidget);
    },
  );

  testWidgets(
    'picked payments are shared, and a shared payment opens as the shared cost',
    (tester) async {
      final s = await testServices(now: tripDay);
      final id = await sharedBandung(s);
      await pay(s, 'Museum', '60.00', tripDay, tripId: id);
      await pay(s, 'Snacks', '5.00', tripDay, tripId: id);
      await openPage(tester, s, (c) => openTrip(c, id));
      await tapText(tester, 'Share my payments');
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Museum'));
      await tester.pump();
      await tapText(tester, 'Share 1');

      final byShop = {for (final e in await payments(s)) e.merchant: e};
      expect(byShop['Museum']!.countedAmount, dec('20'));
      expect(byShop['Snacks']!.countedAmount, isNull);

      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      final row = find.widgetWithText(KobanRow, 'Museum').last;
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await settle(tester);
      expect(find.text('Save for everyone'), findsOneWidget);
      // Taking it off gives the full amount back to this person.
      await tester.tap(find.byTooltip('Take it off the shared trip'));
      await settle(tester);
      final museum = (await payments(s))
          .singleWhere((e) => e.merchant == 'Museum');
      expect((museum.amount, museum.countedAmount), (dec('60'), null));
    },
  );

  test(
    'a cost of a friend does not hide a bank payment of the same amount',
    () async {
      final s = await testServices(now: tripDay);
      final id = await sharedBandung(s);
      Future<void> lunch(String source, String key) => s.db
          .into(s.db.expenses)
          .insert(
            Expense(
              id: key,
              amount: dec('12.50'),
              currency: 'MYR',
              merchant: 'Lunch',
              rawNotificationText: '',
              sourcePackage: source,
              notificationPostTime: tripDay.millisecondsSinceEpoch,
              createdAt: 0,
              dedupKey: key,
              status: ExpenseStatus.edited,
              confidence: ParseConfidence.high,
              transactionType: TransactionType.withdraw,
              privateToGroups: false,
              tripId: id,
            ),
          );
      const text = 'Payment of RM12.50 to Kedai Kopi was successful';
      final later = tripDay.add(const Duration(minutes: 1));
      await lunch('shared-trip', 'friend');
      expect(await capture(s, text, at: later), isNotNull);
      // The same payment that this person typed in is the same payment.
      await s.db.delete(s.db.pendingPayments).go();
      await lunch('shared-trip-mine', 'mine');
      expect(await capture(s, text, at: later), isNull);
    },
  );
}
