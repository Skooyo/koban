import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../data/database.dart';
import '../../data/ids.dart';
import '../../data/shared_trip.dart';
import '../../rules/amount_formatter.dart';
import '../../rules/currencies.dart';
import '../../theme/koban_theme.dart';
import '../../ui/amount_input.dart';
import '../../ui/date_labels.dart';
import '../../ui/dialogs.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';
import '../../ui/scene_band.dart';
import '../payment/category_sheet.dart';
import '../payment/payment_view_model.dart' show PaymentClosed;

/// Adds a shared cost, or changes [cost]. Anyone on the trip can do it.
/// It closes with a [PaymentClosed] after a delete, so the caller shows the Undo.
class SharedCostScreen extends StatefulWidget {
  const SharedCostScreen({super.key, required this.trip, this.cost});

  final SharedTrip trip;
  final SharedCost? cost;

  @override
  State<SharedCostScreen> createState() => _SharedCostScreenState();
}

class _SharedCostScreenState extends State<SharedCostScreen> {
  late final SharedTrip _trip = widget.trip;
  late final SharedCost? _cost = widget.cost;
  late String _currency = _cost?.currency ?? 'MYR';
  late final _title = TextEditingController(text: _cost?.title ?? '');
  late final _amount = TextEditingController(
    text: _cost == null
        ? ''
        : AmountInput.fromAmount(_cost.amount, currency: _currency),
  );
  late String _paidBy = _cost?.paidBy ?? _trip.me;
  late final Set<String> _people = {
    ...?_cost?.people,
    if (_cost == null)
      for (final p in _trip.people) p.id,
  };
  late int _paidAt = _cost?.paidAt ?? 0;
  late final Object _initial;

  /// The payment of this phone for the cost. It has the category, which only this person sees.
  Expense? _payment;
  var _saving = false;
  var _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    final s = AppScope.of(context);
    if (_cost == null) _paidAt = s.now().millisecondsSinceEpoch;
    _initial = _form;
    if (_cost case final c?) {
      s.expenses.getById(c.id).then((e) {
        if (mounted) setState(() => _payment = e);
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  Object get _form => (
    _title.text,
    _amount.text,
    _currency,
    _paidBy,
    (_people.toList()..sort()).join(','),
    _paidAt,
  );

  String? get _blocker {
    if (_title.text.trim().isEmpty) return 'Type what it was for.';
    final amount = AmountInput.toAmount(_amount.text, currency: _currency);
    if (amount == null || amount.sign <= 0) return 'Type the amount.';
    if (_people.isEmpty) return 'Pick who shares it.';
    return null;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    await AppScope.of(context).sharedTrips.saveCost(
      _trip.id,
      SharedCost(
        id: _cost?.id ?? newId(),
        title: _title.text.trim(),
        amount: AmountInput.toAmount(_amount.text, currency: _currency)!,
        currency: _currency,
        paidBy: _paidBy,
        people: _people.toList()..sort(),
        paidAt: _paidAt,
      ),
    );
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    setState(() => _saving = true);
    final undo = await AppScope.of(context).sharedTrips
        .deleteCost(_trip.id, _cost!);
    if (mounted) {
      Navigator.pop(
        context,
        PaymentClosed(
          _cost.isPayback
              ? 'Payment back deleted'
              : 'Taken off the shared trip',
          undo: undo,
        ),
      );
    }
  }

  Future<void> _pickCategory() async {
    final s = AppScope.of(context);
    final payment = _payment!;
    final categories = await s.categories.watchAll().first;
    if (!mounted) return;
    String? picked = payment.categoryId;
    await showCategorySheet(
      context,
      categories: categories,
      selectedId: payment.categoryId,
      onPick: (id) => picked = id,
    );
    if (picked == payment.categoryId) return;
    await s.expenses.setCategory(payment.id, picked);
    final e = await s.expenses.getById(payment.id);
    if (mounted) setState(() => _payment = e);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final blocker = _blocker;
    final payback = _cost?.isPayback ?? false;
    return PopScope(
      canPop: _saving || _form == _initial,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await showDiscardChangesDialog(context) && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              TaskHeader(
                title: payback
                    ? 'Paid back'
                    : _cost == null
                    ? 'Add a shared cost'
                    : 'Shared cost',
                action: _cost == null
                    ? null
                    : SceneIconButton(
                        icon: Icons.delete,
                        tooltip: 'Take it off the shared trip',
                        onPressed: _saving ? null : _delete,
                      ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: payback
                      ? [_paybackText(theme)]
                      : _fields(theme, muted),
                ),
              ),
              if (!payback)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      if (blocker != null)
                        Text(
                          blocker,
                          textAlign: TextAlign.center,
                          style: muted,
                        ),
                      FilledButton(
                        onPressed: blocker == null && !_saving ? _save : null,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                        ),
                        child: const Text('Save for everyone'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _paybackText(ThemeData theme) {
    final c = _cost!;
    final to = c.people.single;
    return Text(
      '${_trip.nameOf(c.paidBy)} paid ${to == _trip.me ? 'you' : _trip.nameOf(to)} '
      '${rm(c.amount)} back on ${dateTimeLabel(c.paidAt)}. '
      'Delete it if that did not happen.',
      style: theme.textTheme.bodyLarge,
    );
  }

  List<Widget> _fields(ThemeData theme, TextStyle muted) {
    final currencies = ['MYR', ..._trip.rates.keys];
    final amount = AmountInput.toAmount(_amount.text, currency: _currency);
    final each = amount == null || amount.sign <= 0 || _people.isEmpty
        ? null
        : SharedCost(
            id: '',
            title: '',
            amount: amount,
            currency: _currency,
            paidBy: _paidBy,
            people: _people.toList()..sort(),
            paidAt: 0,
          ).shareOf((_people.toList()..sort()).last);
    return [
      TextField(
        controller: _amount,
        autofocus: _cost == null,
        onChanged: (_) => setState(() {}),
        inputFormatters: [AmountInput.formatterFor(_currency)],
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: tabular(theme.textTheme.headlineMedium!),
        decoration: InputDecoration(
          labelText: 'Amount',
          prefixText: '${AmountFormatter.currencySymbol(_currency)} ',
          border: const OutlineInputBorder(),
        ),
      ),
      if (currencies.length > 1) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final c in currencies)
              ChoiceChip(
                label: Text(c == 'MYR' ? 'Ringgit' : currencyName(c)),
                selected: c == _currency,
                onSelected: (_) => setState(() {
                  final v = AmountInput.toAmount(
                    _amount.text,
                    currency: _currency,
                  );
                  _currency = c;
                  if (v != null) {
                    _amount.text = AmountInput.fromAmount(v, currency: c);
                  }
                }),
              ),
          ],
        ),
      ],
      const SizedBox(height: 16),
      TextField(
        controller: _title,
        onChanged: (_) => setState(() {}),
        maxLength: 60,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'What was it for?',
          border: OutlineInputBorder(),
          counterText: '',
        ),
      ),
      const SizedBox(height: 20),
      const SectionHeading('Who paid?'),
      Wrap(
        spacing: 8,
        children: [
          for (final p in _trip.people)
            ChoiceChip(
              label: Text(_trip.nameOf(p.id)),
              selected: p.id == _paidBy,
              onSelected: (_) => setState(() => _paidBy = p.id),
            ),
        ],
      ),
      const SizedBox(height: 20),
      const SectionHeading('Who shares it?'),
      Wrap(
        spacing: 8,
        children: [
          for (final p in _trip.people)
            FilterChip(
              label: Text(_trip.nameOf(p.id)),
              selected: _people.contains(p.id),
              onSelected: (on) =>
                  setState(() => on ? _people.add(p.id) : _people.remove(p.id)),
            ),
        ],
      ),
      if (each != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Split evenly: ${AmountFormatter.withSymbol(each, _currency)} each',
            style: muted,
          ),
        ),
      const SizedBox(height: 20),
      ListGroup(
        children: [
          KobanRow(
            title: dateTimeLabel(_paidAt),
            subtitle: 'Date',
            leading: const Icon(Icons.calendar_month),
            showChevron: true,
            onTap: () async {
              final t = await showPastDatePicker(
                context,
                time: _paidAt,
                now: AppScope.of(context).now(),
              );
              if (t != null && mounted) setState(() => _paidAt = t);
            },
          ),
          if (_payment != null)
            KobanRow(
              title: 'Category',
              subtitle: 'Only you see it',
              leading: const Icon(Icons.category),
              showChevron: true,
              onTap: _pickCategory,
            ),
        ],
      ),
      if (_cost?.changedBy case final by?)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            'Last changed by ${by == _trip.me ? 'you' : _trip.nameOf(by)}',
            style: muted,
          ),
        ),
    ];
  }
}
