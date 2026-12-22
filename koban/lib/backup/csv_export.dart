import 'dart:convert';

import '../data/database.dart';
import '../rules/types.dart';

/// Every saved payment as a CSV table, the oldest first. It starts with the mark that makes
/// Excel read it as UTF-8.
Future<List<int>> exportCsv(KobanDatabase db) async {
  final rows = await db.customSelect('''
SELECT e.id, c.name AS category, t.name AS trip
FROM expenses e
LEFT JOIN categories c ON c.id = e.categoryId
LEFT JOIN trips t ON t.id = e.tripId
ORDER BY e.notificationPostTime, e.id''').get();
  final payments = {
    for (final e in await db.select(db.expenses).get()) e.id: e,
  };
  final out = StringBuffer('\uFEFF')
    ..write(
      'Date,Time,Type,Shop,Category,Amount,Currency,Your share,Trip,Note\r\n',
    );
  for (final r in rows) {
    final e = payments[r.read<String>('id')];
    if (e == null) continue;
    final t = DateTime.fromMillisecondsSinceEpoch(e.notificationPostTime);
    String two(int n) => n.toString().padLeft(2, '0');
    out
      ..write(
        [
          '${t.year}-${two(t.month)}-${two(t.day)}',
          '${two(t.hour)}:${two(t.minute)}',
          e.transactionType == TransactionType.receive ? 'Received' : 'Spent',
          _text(e.merchant),
          _text(r.read<String?>('category')),
          e.amount.toStringAsFixed(2),
          e.currency,
          (e.countedAmount ?? e.amount).toStringAsFixed(2),
          _text(r.read<String?>('trip')),
          _text(e.notes),
        ].join(','),
      )
      ..write('\r\n');
  }
  return utf8.encode(out.toString());
}

/// A cell of free text. A shop name comes from a notification, so a text that a spreadsheet
/// would run as a formula gets a quote mark in front.
String _text(String? s) {
  if (s == null || s.isEmpty) return '';
  final safe = '=+-@\t\r'.contains(s[0]) ? "'$s" : s;
  return '"${safe.replaceAll('"', '""')}"';
}
