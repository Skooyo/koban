import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../rules/subscription_rules.dart';
import '../../ui/amount_input.dart';
import '../../theme/koban_theme.dart';
import '../../ui/date_labels.dart';
import '../../ui/dialogs.dart';
import '../../ui/kit.dart';
import '../../ui/scene_band.dart';
import '../../ui/undo_snack_bar.dart';
import 'subscription_text.dart';
import 'trial_view_model.dart';

/// The Add free trial form, as a sheet. It closes with true after a save.
class TrialScreen extends StatefulWidget {
  const TrialScreen({super.key});

  @override
  State<TrialScreen> createState() => _TrialScreenState();
}

class _TrialScreenState extends State<TrialScreen> {
  TrialViewModel? _vm;
  late ScaffoldMessengerState _messenger;
  bool _closing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
    _vm ??= TrialViewModel(AppScope.of(context));
  }

  @override
  void dispose() {
    _vm?.dispose();
    super.dispose();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  Future<void> _leave() async {
    if (await showDiscardChangesDialog(context) && mounted) _close();
  }

  Future<void> _save() async {
    final name = _vm!.name.trim();
    if (await _vm!.save()) {
      showUndoSnackBar(_messenger, '$name added to free trials.');
      if (mounted) _close();
    }
  }

  Future<void> _pickDate() async {
    final vm = _vm!;
    final today = vm.today;
    final first = DateTime(today.year, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: vm.picked == null
          ? first
          : DateTime(vm.picked!.year, vm.picked!.month, vm.picked!.day),
      firstDate: first,
      lastDate: DateTime(today.year + 5, today.month, today.day),
      confirmText: 'OK',
      cancelText: 'Cancel',
    );
    if (picked != null) vm.pickDate(picked);
  }

  @override
  Widget build(BuildContext context) {
    final vm = _vm!;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) => PopScope(
        canPop: !vm.hasChanges,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leave();
        },
        child: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const TaskHeader(title: 'Add free trial'),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: _form(context, vm),
                      ),
                    ],
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      if (vm.saveBlocker case final why?)
                        Text(
                          why,
                          style: Theme.of(context).textTheme.bodyMedium!
                              .copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                          textAlign: TextAlign.center,
                        ),
                      FilledButton(
                        onPressed: vm.canSave ? _save : null,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                        ),
                        child: const Text('Save trial'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _decoration(
    BuildContext context,
    String label, {
    String? prefix,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const shape = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
      borderSide: BorderSide.none,
    );
    return InputDecoration(
      labelText: label,
      prefixText: prefix,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      labelStyle: theme.textTheme.bodyMedium!.copyWith(
        color: scheme.onSurfaceVariant,
      ),
      filled: true,
      fillColor: scheme.surfaceContainer,
      border: shape,
      enabledBorder: shape,
      focusedBorder: shape,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      constraints: const BoxConstraints(minHeight: 48),
    );
  }

  Widget _chips(
    BuildContext context, {
    required List<(String, bool, VoidCallback)> chips,
  }) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final (label, on, tap) in chips)
        ChoiceChip(
          label: Text(label),
          selected: on,
          showCheckmark: false,
          onSelected: (_) => tap(),
        ),
    ],
  );

  Widget _form(BuildContext context, TrialViewModel vm) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final heading = weighted(theme.textTheme.titleSmall!, 700);
    final endsAt = vm.trialEndsAt;
    final now = _vm!.today;
    final remindDay = vm.remindDay;
    final name = vm.name.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        TextField(
          onChanged: vm.setName,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          style: theme.textTheme.titleMedium!.copyWith(color: scheme.onSurface),
          cursorColor: scheme.primary,
          decoration: _decoration(context, 'What is it?'),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Semantics(header: true, child: Text('Trial ends', style: heading)),
            _chips(
              context,
              chips: [
                for (final e in TrialEnd.values)
                  (
                    e == TrialEnd.pick && vm.picked != null
                        ? DateFormat('d MMM', 'en_US').format(vm.picked!)
                        : e.label,
                    vm.end == e,
                    () => e == TrialEnd.pick ? _pickDate() : vm.setEnd(e),
                  ),
              ],
            ),
            Text(
              endsAt == null
                  ? 'Opens a calendar'
                  : 'Ends ${weekdayDateLabel(endsAt)}',
              style: muted,
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Semantics(
              header: true,
              child: Text('Price after the trial (optional)', style: heading),
            ),
            TextField(
              onChanged: vm.setPrice,
              inputFormatters: [AmountInput.formatter],
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              style: tabular(
                theme.textTheme.titleMedium!.copyWith(color: scheme.onSurface),
              ),
              cursorColor: scheme.primary,
              decoration: _decoration(context, 'Amount', prefix: 'RM '),
            ),
            SegmentedControl(
              labels: const ['Monthly', 'Yearly'],
              selectedIndex: vm.period == SubscriptionPeriod.monthly ? 0 : 1,
              onPick: (i) => vm.setPeriod(
                i == 0 ? SubscriptionPeriod.monthly : SubscriptionPeriod.yearly,
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Semantics(header: true, child: Text('Remind me', style: heading)),
            _chips(
              context,
              chips: [
                for (final d in TrialViewModel.remindChoices)
                  (remindText(d), vm.remind == d, () => vm.setRemind(d)),
              ],
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            _summary(name, remindDay, now),
            style: theme.textTheme.bodyLarge!.copyWith(
              color: scheme.onPrimaryContainer,
            ),
          ),
        ),
      ],
    );
  }

  String _summary(String name, DateTime? remindDay, DateTime today) {
    final about = name.isEmpty ? '' : ' about $name';
    if (remindDay == null) return 'Pick the day the trial ends first.';
    if (remindDay == today) return 'Koban reminds you$about today.';
    final on = DateFormat('d MMM', 'en_US').format(remindDay);
    return 'Koban reminds you$about on $on.';
  }
}
