import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../rules/people_math.dart';
import '../../ui/kit.dart';
import '../../ui/sheets.dart';
import '../split/split_editor_steps.dart' show PersonChip;
import 'payment_view_model.dart';

/// What a debt does to the spending of the owner.
String debtHint(PaymentDebt debt) => debt.iOwe
    ? 'Counts as your spending now. When you pay ${debt.person} back, '
          'Koban asks, so it does not count twice.'
    : 'Does not count as your spending';

/// A sheet that asks who owes who for the whole payment. Null when it closes without Done.
Future<PaymentDebt?> showDebtSheet(
  BuildContext context, {
  required List<SplitPeopleData> people,
  PaymentDebt? current,
}) => showKobanSheet<PaymentDebt>(
  context: context,
  builder: (context) => _DebtSheet(people: people, current: current),
);

class _DebtSheet extends StatefulWidget {
  const _DebtSheet({required this.people, this.current});

  final List<SplitPeopleData> people;
  final PaymentDebt? current;

  @override
  State<_DebtSheet> createState() => _DebtSheetState();
}

class _DebtSheetState extends State<_DebtSheet> {
  late final _name = TextEditingController(text: widget.current?.person);
  late bool _iOwe = widget.current?.iOwe ?? true;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  PaymentDebt? get _debt {
    final name = _name.text.trim();
    return name.isEmpty ? null : PaymentDebt(person: name, iOwe: _iOwe);
  }

  void _done() {
    final debt = _debt;
    if (debt != null) Navigator.pop(context, debt);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: ListenableBuilder(
          listenable: _name,
          builder: (context, _) {
            final debt = _debt;
            final typed = PeopleMath.normalizedName(_name.text);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Add as a debt',
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
                SegmentedControl(
                  labels: const ['I owe them', 'They owe me'],
                  selectedIndex: _iOwe ? 0 : 1,
                  onPick: (i) => setState(() => _iOwe = i == 0),
                ),
                if (widget.people.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in widget.people.take(8))
                        PersonChip(
                          p.name,
                          selected: PeopleMath.normalizedName(p.name) == typed,
                          onTap: () => _name.text = p.name,
                        ),
                    ],
                  ),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _done(),
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    border: OutlineInputBorder(),
                  ),
                ),
                Text(
                  debt == null
                      ? 'Pick a person or type a name.'
                      : debtHint(debt),
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                SizedBox(
                  height: 56,
                  child: FilledButton(
                    onPressed: debt == null ? null : _done,
                    child: const Text('Done'),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
