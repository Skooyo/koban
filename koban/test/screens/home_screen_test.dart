import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:koban/app/app_services.dart';
import 'package:koban/app/home_shell.dart';
import 'package:koban/capture/listener_control.dart';
import 'package:koban/data/legacy_import.dart';
import 'package:koban/rules/receipt_rules.dart';
import 'package:koban/rules/types.dart';
import 'package:koban/theme/koban_theme.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_backend.dart';
import '../support/harness.dart';
import 'check_payments_view_model_test.dart' show addCard, addThreeCards;

Future<void> pay(
  AppServices s,
  String amount,
  DateTime at, {
  TransactionType type = TransactionType.withdraw,
  String merchant = 'Kedai Contoh',
  String categoryId = 'food',
}) => s.expenses.addManualExpense(
  amount: Decimal.parse(amount),
  merchant: merchant,
  postTime: at.millisecondsSinceEpoch,
  categoryId: categoryId,
  notes: null,
  type: type,
);

/// A listener with the access answer [granted].
FakeChannel listenerWith({required bool granted}) =>
    FakeChannel(ListenerControl.channelName, {'isAccessGranted': granted});

/// Pumps Home. At the end the tree goes first, so the streams end before the database closes.
Future<void> pumpHome(
  WidgetTester tester,
  AppServices s, {
  double textScale = 1,
  bool tall = true,
}) async {
  if (tall) {
    // A tall screen, so the lazy list builds all rows.
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  await pumpKoban(tester, s, textScale: textScale);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Home shows the date and the three totals', (tester) async {
    final s = await testServices();
    await pay(s, '12.50', DateTime(2026, 11, 13, 9));
    await pumpHome(tester, s);
    for (final t in [
      'Fri, 13 Nov',
      'Today',
      'RM 12.50',
      'Spent this month',
      'November 2026',
      'This week',
    ]) {
      expect(find.text(t), findsWidgets, reason: t);
    }
  });

  testWidgets('money received today shows under the total', (tester) async {
    final s = await testServices();
    await pay(
      s,
      '50.00',
      DateTime(2026, 11, 13, 10),
      type: TransactionType.receive,
    );
    await pumpHome(tester, s);
    expect(find.text('+ RM 50.00 received'), findsOneWidget);
    // The payment row.
    expect(find.text('+ RM 50.00'), findsOneWidget);
  });

  testWidgets(
    'tracking off shows the banner and Turn on opens the access settings',
    (tester) async {
      final listener = listenerWith(granted: false);
      await pumpHome(tester, await testServices(listener: listener));
      expect(find.text('Tracking is off'), findsOneWidget);
      await tester.tap(find.text('Turn on'));
      await tester.pump();
      expect(
        listener.calls.map((c) => c.method),
        contains('openAccessSettings'),
      );
    },
  );

  testWidgets('the first payment card shows only with access and no payment', (
    tester,
  ) async {
    await pumpHome(tester, await testServices());
    expect(find.text('Waiting for your first payment'), findsOneWidget);
    expect(find.text('Pay for anything. It shows up here.'), findsOneWidget);
    expect(find.text('Add one by hand'), findsOneWidget);
  });

  testWidgets('a payment hides the first payment card', (tester) async {
    final s = await testServices();
    await pay(s, '5.00', DateTime(2026, 11, 13, 9));
    await pumpHome(tester, s);
    expect(find.text('Waiting for your first payment'), findsNothing);
  });

  testWidgets('no access hides the first payment card', (tester) async {
    await pumpHome(
      tester,
      await testServices(listener: listenerWith(granted: false)),
    );
    expect(find.text('Waiting for your first payment'), findsNothing);
  });

  testWidgets('a failed import shows that the data is safe', (tester) async {
    final s = await testServices(
      importResult: const ImportFailed(['owed_items'], 'x'),
    );
    await pumpHome(tester, s);
    expect(find.text(importFailedMessage), findsOneWidget);
  });

  testWidgets(
    'Latest this month shows at most 5 payments with the day and time',
    (tester) async {
      final s = await testServices();
      for (var i = 0; i < 6; i++) {
        await pay(
          s,
          '${i + 1}.00',
          DateTime(2026, 11, 13, 12),
          merchant: 'Kedai $i',
        );
      }
      await pumpHome(tester, s);
      expect(find.text('Latest this month'), findsOneWidget);
      expect(find.textContaining('Kedai '), findsNWidgets(5));
      expect(find.text('13 Nov, 12:00 · Food & Dining'), findsNWidgets(5));
    },
  );

  testWidgets(
    'This week sets the Activity selection to the current week and selects the Activity tab',
    (tester) async {
      final s = await testServices();
      await pumpHome(tester, s);
      await tester.tap(find.text('This week'));
      await tester.pump();
      expect(
        s.activitySelection.value.weekStart,
        DateTime(2026, 11, 9).millisecondsSinceEpoch,
      );
      expect(
        tester.state<HomeShellState>(find.byType(HomeShell)).tab,
        KobanTab.activity,
      );
    },
  );

  testWidgets(
    'the month card lists the month by category, and a category opens Activity filtered to it',
    (tester) async {
      final s = await testServices();
      await pay(s, '12.50', DateTime(2026, 11, 13, 9));
      await pay(
        s,
        '37.50',
        DateTime(2026, 11, 2, 9),
        merchant: 'Grab',
        categoryId: 'transport',
      );
      // Last month is not in this month's categories.
      await pay(
        s,
        '99.00',
        DateTime(2026, 10, 31, 9),
        merchant: 'Shopee',
        categoryId: 'shopping',
      );
      await pumpHome(tester, s);
      expect(find.text('Transport'), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('Shopping'), findsNothing);
      await tester.tap(find.text('Transport'));
      await tester.pump();
      expect(s.activitySelection.value.categoryFilter, 'transport');
      expect(s.activitySelection.value.weekStart, isNull);
      expect(
        tester.state<HomeShellState>(find.byType(HomeShell)).tab,
        KobanTab.activity,
      );
    },
  );

  testWidgets('the waiting row sums the Spent payments in the review color', (
    tester,
  ) async {
    final s = await testServices();
    await addThreeCards(s);
    await pumpHome(tester, s);
    expect(find.text('3 payments to check'), findsOneWidget);
    // RM 15.00 + RM 8.00. The RM 50.00 received is not in the sum.
    expect(find.text('RM 23.00 found, not saved yet'), findsOneWidget);
    final icon = tester.widget<Icon>(find.byIcon(Icons.receipt).first);
    expect(
      icon.color,
      MoneyColors.of(tester.element(find.byIcon(Icons.receipt).first)).review,
    );
  });

  testWidgets('the waiting row with no Spent payment has no sum', (
    tester,
  ) async {
    final s = await testServices();
    await addCard(
      s,
      order: 0,
      amount: '50.00',
      merchant: 'ALI',
      type: TransactionType.receive,
      rawText: 'ALI has transferred RM 50.00 to you.',
    );
    await pumpHome(tester, s);
    expect(find.text('1 payment to check'), findsOneWidget);
    expect(find.text('Found by Koban, not saved yet'), findsOneWidget);
  });

  testWidgets('a tap on Today opens the month', (tester) async {
    final s = await testServices();
    await pay(s, '12.50', DateTime(2026, 11, 13, 9));
    await pumpHome(tester, s);
    await tester.tap(find.text('Today'));
    await tester.pump();
    expect(s.activitySelection.value.weekStart, isNull);
    expect(
      tester.state<HomeShellState>(find.byType(HomeShell)).tab,
      KobanTab.activity,
    );
  });

  testWidgets('a payment typed from the + list shows on Home', (tester) async {
    final s = await testServices();
    await pumpHome(tester, s);
    await tester.tap(find.byTooltip('Add payment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type it'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1250');
    await tester.pump();
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect(find.text('Payment saved'), findsOneWidget);
    expect(find.text('RM 12.50'), findsWidgets);
  });

  testWidgets('a scanned receipt fills the form, and Save payment saves it', (
    tester,
  ) async {
    final s = await testServices(
      photos: FakeReceiptPhotos(['/scan.jpg']),
      ocr: FakeReceiptOcr({
        '/scan.jpg': [
          const OcrLine('KEDAI KOPI CONTOH', 0, 0, 300, 20),
          const OcrLine('Nasi lemak 20.00', 0, 80, 300, 100),
          const OcrLine('Teh ais 4.00', 0, 120, 300, 140),
          const OcrLine('TOTAL 24.00', 0, 160, 300, 180),
        ],
      }),
    );
    await pumpHome(tester, s);
    await tester.tap(find.byTooltip('Add payment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan a receipt'));
    await tester.pumpAndSettle();
    expect(
      find.text('Filled in from the receipt. Check the amount.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect(find.text('Payment saved'), findsOneWidget);
    final saved = await s.db.select(s.db.expenses).getSingle();
    expect(saved.amount, Decimal.parse('24.00'));
    expect(saved.merchant, 'KEDAI KOPI CONTOH');
  });

  testWidgets(
    'a receipt that cannot be read says so, and a cancel does nothing',
    (tester) async {
      final photos = FakeReceiptPhotos([null, '/blank.jpg']);
      await pumpHome(tester, await testServices(photos: photos));
      Future<void> scan() async {
        await tester.tap(find.byTooltip('Add payment'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Scan a receipt'));
        await tester.pumpAndSettle();
      }

      await scan();
      expect(find.text('Save payment'), findsNothing);
      await scan();
      expect(
        find.text('Could not read this receipt. Type the amount.'),
        findsOneWidget,
      );
      expect(photos.scans, 2);
    },
  );

  /// Taps "Say it" while the phone answers with [heard]. Null is a cancel.
  Future<FakeChannel> sayIt(
    WidgetTester tester,
    List<String>? heard, {
    Future<void> Function(AppServices s)? before,
    required void Function(AppServices s) services,
    Map<String, Object> prefs = const {},
    FakeBackend? claude,
  }) async {
    final device = FakeChannel(deviceChannelName, {'hearSpeech': heard});
    // With [claude], the phone has an invite code, so Claude checks the words.
    final s = await testServices(
      device: device,
      prefs: prefs,
      http: claude?.client,
      secrets: claude == null
          ? const {}
          : {'device_token': 'test-device-token'},
    );
    services(s);
    await before?.call(s);
    await pumpHome(tester, s);
    await tester.tap(find.byTooltip('Add payment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Say it'));
    await tester.pumpAndSettle();
    return device;
  }

  testWidgets('one spoken payment fills the form, and Save payment saves it', (
    tester,
  ) async {
    late AppServices s;
    final device = await sayIt(
      tester,
      ['launch', 'semalam lunch at KFC 12 ringgit 50 sen'],
      services: (v) => s = v,
      prefs: {'voice_language': 'malay'},
      before: (s) => s.merchants.saveMapping('KFC', 'food'),
    );
    final call = device.calls.singleWhere((c) => c.method == 'hearSpeech');
    expect((call.arguments as Map)['language'], 'ms-MY');
    expect(
      find.text(
        'Koban heard “semalam lunch at KFC 12 ringgit 50 sen”. Check it before you save.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect(find.text('Payment saved'), findsOneWidget);
    final saved = await s.db.select(s.db.expenses).getSingle();
    expect(saved.amount, Decimal.parse('12.50'));
    expect(saved.currency, 'MYR');
    expect(saved.merchant, 'KFC');
    expect(saved.notes, 'Lunch');
    expect(saved.categoryId, 'food');
    expect(
      DateTime.fromMillisecondsSinceEpoch(saved.notificationPostTime),
      DateTime(2026, 11, 12, 12),
    );
  });

  testWidgets('several spoken payments wait in Check payments', (tester) async {
    late AppServices s;
    // The same amount twice: said on purpose, so both stay.
    await sayIt(tester, [
      'lunch 12 ringgit and parking 12 ringgit',
    ], services: (v) => s = v);
    expect(find.text('You said'), findsWidgets);
    final cards = await s.db.select(s.db.pendingPayments).get();
    expect([
      for (final c in cards) '${c.merchant} ${c.amount} ${c.currency}',
    ], unorderedEquals(['Lunch 12 MYR', 'Parking 12 MYR']));
    for (final c in cards) {
      expect(await s.expenses.saveConfirmed(c), true);
    }
    expect((await s.db.select(s.db.expenses).get()).length, 2);
  });

  testWidgets('on a trip day a spoken number is in the money of the trip', (
    tester,
  ) async {
    late AppServices s;
    await sayIt(
      tester,
      ['makan 50 ribu'],
      services: (v) => s = v,
      before: (s) => s.trips.save(
        name: 'Bandung',
        startDay: '2026-11-12',
        endDay: '2026-11-15',
        rates: {'IDR': Decimal.fromInt(3500)},
      ),
    );
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    final saved = await s.db.select(s.db.expenses).getSingle();
    expect('${saved.amount} ${saved.currency}', '50000 IDR');
  });

  testWidgets('on a trip day, ringgit said once counts for each payment', (
    tester,
  ) async {
    late AppServices s;
    await sayIt(
      tester,
      ['lunch 12 ringgit and parking 3'],
      services: (v) => s = v,
      before: (s) => s.trips.save(
        name: 'Bandung',
        startDay: '2026-11-12',
        endDay: '2026-11-15',
        rates: {'IDR': Decimal.fromInt(3500)},
      ),
    );
    final cards = await s.db.select(s.db.pendingPayments).get();
    expect([
      for (final c in cards) '${c.amount} ${c.currency}',
    ], unorderedEquals(['12 MYR', '3 MYR']));
  });

  testWidgets('foreign money with no rate waits as a card, not as ringgit', (
    tester,
  ) async {
    late AppServices s;
    await sayIt(tester, ['makan 50 ribu rupiah'], services: (v) => s = v);
    final card = await s.db.select(s.db.pendingPayments).getSingle();
    expect('${card.amount} ${card.currency}', '50000 IDR');
    // The card says "tap RM and type the ringgit amount".
    await tester.tap(find.widgetWithText(ChoiceChip, 'RM'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '1400');
    await tester.pumpAndSettle();
    final ringgit = await s.db.select(s.db.pendingPayments).getSingle();
    expect('${ringgit.amount} ${ringgit.currency}', '14 MYR');
  });

  testWidgets(
    'speech with no amount keeps the words, and a cancel does nothing',
    (tester) async {
      await sayIt(tester, ['lunch'], services: (_) {});
      expect(
        find.text('Koban heard “lunch”, but no amount. Type the amount.'),
        findsOneWidget,
      );
      expect(find.text('Lunch'), findsOneWidget);
    },
  );

  testWidgets('with Online features off, Say it does not open the speech box', (
    tester,
  ) async {
    final device = await sayIt(
      tester,
      ['lunch 12'],
      services: (_) {},
      prefs: {'online_features': false},
    );
    expect(
      find.text('Turn on Online features in Settings to say a payment.'),
      findsOneWidget,
    );
    expect(device.calls.where((c) => c.method == 'hearSpeech'), isEmpty);
    expect(find.text('Save payment'), findsNothing);
  });

  testWidgets('a cancel of the speech box stays on Home', (tester) async {
    await sayIt(tester, null, services: (_) {});
    expect(find.text('Save payment'), findsNothing);
    expect(find.text('Spent this month'), findsOneWidget);
  });

  /// Claude's check answers [payments], after [gate] when there is one.
  FakeBackend claudeSays(
    List<Map<String, Object?>> payments, {
    Completer<void>? gate,
    int status = 200,
  }) {
    const route = '/functions/v1/read-receipt';
    final claude = FakeBackend()
      ..on(
        'POST',
        route,
        (r) => http.Response(jsonEncode({'payments': payments}), status),
      );
    if (gate != null) claude.gates['POST $route'] = gate.future;
    return claude;
  }

  Map<String, Object?> heardPayment(
    String amount,
    String shop, {
    String notes = '',
    String? unit = 'ringgit',
    String? date,
    String? category,
  }) => {
    'amount': amount,
    'unit': unit,
    'shop': shop,
    'notes': notes,
    'type': 'out',
    'date': date,
    'category': category,
  };

  Future<List<String>> cardsOf(AppServices s) async => [
    for (final c in await s.db.select(s.db.pendingPayments).get())
      '${c.merchant} ${c.amount}',
  ];

  testWidgets(
    'the form does not wait for Claude, who changes what you did not',
    (tester) async {
      late AppServices s;
      final gate = Completer<void>();
      final claude = claudeSays([
        heardPayment(
          '13',
          'KFC Bangsar',
          notes: 'Lunch set',
          category: 'Health',
        ),
      ], gate: gate);
      const heard = 'lunch at KFC 3 ringgit';
      await sayIt(
        tester,
        [heard, 'b', 'c', 'd', 'e', 'f'],
        claude: claude,
        services: (v) => s = v,
        before: (s) async {
          await s.merchants.saveMapping('KFC', 'food');
          await s.merchants.saveMapping('KFC Bangsar', 'shopping');
        },
      );
      expect(
        find.text('Koban heard “$heard”. Claude is checking it…'),
        findsOneWidget,
      );
      expect(jsonDecode(claude.requests.single.body), {
        'today': '2026-11-13',
        'categories': [
          'Bills & Utilities',
          'Entertainment',
          'Food & Dining',
          'Health',
          'Other',
          'Shopping',
          'Transport',
        ],
        'heard': [heard, 'b', 'c', 'd', 'e'],
      });
      await tester.enterText(
        find.widgetWithText(TextField, 'Lunch'),
        'Team lunch',
      );
      gate.complete();
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Koban heard “$heard”. Claude changed the amount (it was RM 3.00) '
          'and the shop. Check it before you save.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();
      final saved = await s.db.select(s.db.expenses).getSingle();
      expect(saved.amount, Decimal.parse('13'));
      expect(saved.merchant, 'KFC Bangsar');
      expect(saved.notes, 'Team lunch');
      expect(saved.categoryId, 'shopping');
    },
  );

  const two = 'lunch 12 ringgit and parking 3 ringgit';

  testWidgets('several spoken payments wait for Claude and become its cards', (
    tester,
  ) async {
    late AppServices s;
    final gate = Completer<void>();
    await sayIt(
      tester,
      [two],
      claude: claudeSays([
        heardPayment(
          '12',
          'Lunch',
          notes: 'With Ali',
          date: '2026-11-09',
          category: 'Health',
        ),
        heardPayment('30', 'Parking', category: 'Shopping'),
      ], gate: gate),
      services: (v) => s = v,
      before: (s) => s.merchants.saveMapping('Parking', 'transport'),
    );
    expect(find.text('Claude is checking…'), findsOneWidget);
    expect(await cardsOf(s), isEmpty);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Claude is checking…'), findsNothing);
    expect(await cardsOf(s), unorderedEquals(['Lunch 12', 'Parking 30']));
    expect(find.text('Note: With Ali'), findsOneWidget);
    for (final c in await s.db.select(s.db.pendingPayments).get()) {
      expect(await s.expenses.saveConfirmed(c), true);
    }
    expect(
      {
        for (final e in await s.db.select(s.db.expenses).get())
          e.merchant: (
            e.categoryId,
            e.notes,
            DateTime.fromMillisecondsSinceEpoch(e.notificationPostTime),
          ),
      },
      {
        'Lunch': ('health', 'With Ali', DateTime(2026, 11, 9, 12)),
        'Parking': ('transport', null, DateTime(2026, 11, 13, 12)),
      },
    );
  });

  testWidgets('Skip gives the cards of the phone, and a late answer is lost', (
    tester,
  ) async {
    late AppServices s;
    final gate = Completer<void>();
    await sayIt(
      tester,
      [two],
      claude: claudeSays([heardPayment('99', 'Late')], gate: gate),
      services: (v) => s = v,
    );
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('You said'), findsWidgets);
    expect(await cardsOf(s), unorderedEquals(['Lunch 12', 'Parking 3']));
  });

  testWidgets(
    'two payments that Claude reads as one open the form and say so',
    (tester) async {
      await sayIt(
        tester,
        [two],
        claude: claudeSays([heardPayment('15', 'Lunch')]),
        services: (_) {},
      );
      expect(
        find.text(
          'Koban heard “$two”. Claude read it as one payment of RM 15.00. '
          'Check it before you save.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('a day outside the trip from Claude does not change the money', (
    tester,
  ) async {
    late AppServices s;
    await sayIt(
      tester,
      ['makan 50 ribu'],
      claude: claudeSays([
        heardPayment('50000.00', 'Makan', unit: null, date: '2026-11-12'),
      ]),
      services: (v) => s = v,
      before: (s) => s.trips.save(
        name: 'Bandung',
        startDay: '2026-11-13',
        endDay: '2026-11-15',
        rates: {'IDR': Decimal.fromInt(3500)},
      ),
    );
    expect(
      find.text(
        'Koban heard “makan 50 ribu”. Claude heard another day, so look at the date. '
        'Check it before you save.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    final saved = await s.db.select(s.db.expenses).getSingle();
    expect('${saved.amount} ${saved.currency}', '50000 IDR');
  });

  testWidgets('Claude picks the day and the category of a new shop', (
    tester,
  ) async {
    late AppServices s;
    await sayIt(
      tester,
      ['lunch at KFC 12 ringgit'],
      claude: claudeSays([
        heardPayment(
          '12',
          'KFC',
          notes: 'Lunch',
          date: '2026-11-09',
          category: 'Health',
        ),
      ]),
      services: (v) => s = v,
      // A past payment of the shop with no category.
      before: (s) => s.expenses.addManualExpense(
        amount: Decimal.parse('5'),
        merchant: 'KFC',
        postTime: DateTime(2026, 11, 2).millisecondsSinceEpoch,
        categoryId: null,
        notes: null,
        type: TransactionType.withdraw,
      ),
    );
    expect(
      find.text(
        'Koban heard “lunch at KFC 12 ringgit”. Claude changed the date. '
        'Claude picked the category. Check it before you save.',
      ),
      findsOneWidget,
    );
    // A pick of Claude does not offer to change past payments.
    expect(find.byType(CheckboxListTile), findsNothing);
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect([
      for (final e in await s.db.select(s.db.expenses).get())
        '${e.amount} ${e.categoryId}',
    ], unorderedEquals(['5 null', '12 health']));
    // The owner did not pick it, so the next bank payment of the shop does not get it.
    expect(await s.merchants.categoryIdForMerchant('KFC'), null);
    final saved = await (s.db.select(
      s.db.expenses,
    )..where((e) => e.categoryId.equals('health'))).getSingle();
    expect(
      DateTime.fromMillisecondsSinceEpoch(saved.notificationPostTime),
      DateTime(2026, 11, 9, 12),
    );
  });

  testWidgets('a shop that Claude corrects does not keep the old category', (
    tester,
  ) async {
    late AppServices s;
    await sayIt(
      tester,
      ['bata 8 ringgit'],
      claude: claudeSays([
        heardPayment('8', 'Mydin', category: 'Food & Dining'),
      ]),
      services: (v) => s = v,
      before: (s) => s.merchants.saveMapping('Bata', 'shopping'),
    );
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    final saved = await s.db.select(s.db.expenses).getSingle();
    expect('${saved.merchant} ${saved.categoryId}', 'Mydin food');
  });

  testWidgets('a day of the phone stays when Claude names none', (
    tester,
  ) async {
    late AppServices s;
    await sayIt(
      tester,
      ['lunch 12 ringgit yesterday'],
      claude: claudeSays([heardPayment('12', 'Lunch')]),
      services: (v) => s = v,
    );
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    final saved = await s.db.select(s.db.expenses).getSingle();
    expect(
      DateTime.fromMillisecondsSinceEpoch(saved.notificationPostTime),
      DateTime(2026, 11, 12, 12),
    );
  });

  testWidgets('Try again opens the speech box again', (tester) async {
    final device = await sayIt(tester, [''], services: (_) {});
    expect(find.text('Koban heard no payment.'), findsOneWidget);
    device.answers['hearSpeech'] = ['lunch 12'];
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(device.calls.where((c) => c.method == 'hearSpeech').length, 2);
    expect(
      find.text('Koban heard “lunch 12”. Check it before you save.'),
      findsOneWidget,
    );
  });

  testWidgets('cards say why Claude did not check them', (tester) async {
    late AppServices s;
    await sayIt(
      tester,
      [two],
      claude: claudeSays(const [], status: 401),
      services: (v) => s = v,
    );
    expect(find.text('Your invite code is no longer active.'), findsOneWidget);
    expect(await cardsOf(s), unorderedEquals(['Lunch 12', 'Parking 3']));
  });

  testWidgets('a cancelled invite code keeps what the phone read', (
    tester,
  ) async {
    late AppServices s;
    await sayIt(
      tester,
      ['lunch 12 ringgit'],
      claude: claudeSays(const [], status: 401),
      services: (v) => s = v,
    );
    expect(
      find.text(
        'Koban heard “lunch 12 ringgit”. Your invite code is no longer active. '
        'Check it before you save.',
      ),
      findsOneWidget,
    );
    expect(s.online.secrets.deviceToken.value, '');
  });

  testWidgets('the + list has equal rows, and x and Back close it', (
    tester,
  ) async {
    await pumpHome(tester, await testServices(), textScale: 1.3);
    Finder row(String t) =>
        find.ancestor(of: find.text(t), matching: find.byType(InkWell)).first;
    final add = tester.getRect(find.byTooltip('Add payment'));
    await tester.tap(find.byTooltip('Add payment'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(row('Scan a receipt')),
      tester.getSize(row('Type it')),
    );
    expect(tester.getSize(row('Say it')), tester.getSize(row('Type it')));
    expect(tester.getRect(find.byTooltip('Close')), add);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Type it'), findsNothing);
    await tester.tap(find.byTooltip('Add payment'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Type it'), findsNothing);
    expect(find.text('Spent this month'), findsOneWidget);
  });

  testWidgets('a resume reads the access again', (tester) async {
    final listener = listenerWith(granted: false);
    await pumpHome(tester, await testServices(listener: listener));
    expect(find.text('Tracking is off'), findsOneWidget);
    listener.answers['isAccessGranted'] = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Tracking on'), findsOneWidget);
    expect(find.text('Tracking is off'), findsNothing);
  });

  testWidgets('the header says Tracking on, and there is no card', (
    tester,
  ) async {
    await pumpHome(tester, await testServices());
    expect(find.text('Tracking on'), findsOneWidget);
    expect(find.text('Turn on'), findsNothing);
  });

  testWidgets('the payments to check row comes after the month card', (
    tester,
  ) async {
    final s = await testServices();
    await addThreeCards(s);
    await pumpHome(tester, s);
    expect(
      tester.getTopLeft(find.text('3 payments to check')).dy,
      greaterThan(tester.getTopLeft(find.text('Spent this month')).dy),
    );
    expect(find.textContaining(' to check'), findsOneWidget);
  });

  testWidgets('with limits, the month card says spent of limit and N over', (
    tester,
  ) async {
    final s = await testServices();
    await pay(s, '120.00', DateTime(2026, 11, 13, 9));
    await pay(
      s,
      '30.00',
      DateTime(2026, 11, 13, 10),
      merchant: 'Bus',
      categoryId: 'transport',
    );
    await s.budgets.setLimit('food', Decimal.parse('100'));
    await pumpHome(tester, s);
    expect(find.text('Budgets: RM 120.00 of RM 100.00'), findsOneWidget);
    // The month total stays: on the card, today, and this week.
    expect(find.text('RM 150.00'), findsNWidgets(3));
    final over = find.text('1 over');
    expect(over, findsOneWidget);
    expect(
      tester.widget<Text>(over).style!.color,
      Theme.of(tester.element(over)).colorScheme.error,
    );
    await tester.tap(find.text('Spent this month'));
    await tester.pump();
    expect(
      tester.state<HomeShellState>(find.byType(HomeShell)).tab,
      KobanTab.activity,
    );
  });

  testWidgets('spending only in an unbudgeted category is not counted', (
    tester,
  ) async {
    final s = await testServices();
    await pay(s, '520.00', DateTime(2026, 11, 13, 9), categoryId: 'shopping');
    await s.budgets.setLimit('food', Decimal.parse('100'));
    await pumpHome(tester, s);
    expect(find.text('Budgets: RM 0.00 of RM 100.00'), findsOneWidget);
    expect(find.textContaining(' over'), findsNothing);
  });

  testWidgets('with a limit not reached, there is no over mark', (
    tester,
  ) async {
    final s = await testServices();
    await pay(s, '20.00', DateTime(2026, 11, 13, 9));
    await s.budgets.setLimit('food', Decimal.parse('100'));
    await pumpHome(tester, s);
    expect(find.text('Budgets: RM 20.00 of RM 100.00'), findsOneWidget);
    expect(find.textContaining(' over'), findsNothing);
  });

  testWidgets('with no limits, the month card has no budget line', (
    tester,
  ) async {
    final s = await testServices();
    await pay(s, '20.00', DateTime(2026, 11, 13, 9));
    await pumpHome(tester, s);
    expect(find.text('November 2026'), findsOneWidget);
    expect(find.textContaining(' of RM'), findsNothing);
  });

  testWidgets('Home meets the tap target guidelines', (tester) async {
    final s = await testServices();
    await pay(s, '12.50', DateTime(2026, 11, 13, 9));
    await pumpHome(tester, s);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  testWidgets('Home works at text scale 1.3', (tester) async {
    final s = await testServices();
    await pay(s, '12.50', DateTime(2026, 11, 13, 9));
    await pumpHome(tester, s, textScale: 1.3);
    expect(tester.takeException(), isNull);
  });
}
