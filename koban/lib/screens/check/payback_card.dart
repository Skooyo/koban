import 'package:material_ui/material_ui.dart';

import '../../data/people_repository.dart' show PeopleRepository;
import '../../data/split_repository.dart' show PaidBack, PaybackQuestion;
import '../../data/undoable.dart';
import '../../theme/koban_theme.dart';
import '../../ui/date_labels.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart' show rm;
import '../../ui/undo_snack_bar.dart';

/// "Did you pay Ali back?", or "Did Ali pay you back?" for money that came in.
String paybackTitle(PaybackQuestion q) => q is PaidBack
    ? 'Did ${q.person.name} pay you back?'
    : 'Did you pay ${q.person.name} back?';

/// The question about one payment. Only a yes changes something.
class PaybackCard extends StatelessWidget {
  const PaybackCard({
    super.key,
    required this.payback,
    required this.now,
    required this.onAnswer,
  });

  final PaybackQuestion payback;
  final DateTime now;
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final muted = text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);
    final name = payback.person.name;
    final e = payback.expense;
    final incoming = payback is PaidBack;
    final other = e.merchant?.trim() ?? '';
    final paid = payback.settlesAll
        ? 'settles everything with $name'
        : 'marks ${payback.what.join(' and ')} as paid';
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Semantics(
              header: true,
              child: Text(
                paybackTitle(payback),
                style: weighted(text.titleMedium!, 700),
              ),
            ),
            Text(
              '${rm(e.amount)}${other.isEmpty ? '' : ' ${incoming ? 'from' : 'to'} $other'}, '
              '${shortDateLabel(e.notificationPostTime, now)}',
              style: text.bodyLarge,
            ),
            Text(
              incoming
                  ? 'Yes $paid.'
                  : 'Yes $paid and takes this payment out of your spending.',
              style: muted,
            ),
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => onAnswer(false),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      foregroundColor: scheme.onSurface,
                      side: BorderSide(color: scheme.outline),
                    ),
                    child: const Text('No'),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: () => onAnswer(true),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    child: const Text('Yes'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The payments whose answer is being saved, so a double tap does not answer twice.
final _answering = <String>{};

/// Saves the answer and shows it with Undo.
Future<void> answerPayback(
  ScaffoldMessengerState messenger,
  PeopleRepository people,
  PaybackQuestion payback, {
  required bool yes,
}) async {
  final name = payback.person.name;
  final incoming = payback is PaidBack;
  if (!_answering.add(payback.expense.id)) return;
  final Undoable? undo;
  try {
    undo = await people.answerPayback(payback, yes: yes);
  } finally {
    _answering.remove(payback.expense.id);
  }
  showUndoSnackBar(
    messenger,
    undo == null
        ? 'That payment no longer matches, so nothing changed.'
        : switch ((incoming, yes)) {
            (true, true) => '$name paid you back',
            (true, false) => 'Kept open. $name still owes you.',
            (false, true) => 'Paid $name back',
            (false, false) => 'Kept as spending. You still owe $name.',
          },
    undo: undo,
  );
}
