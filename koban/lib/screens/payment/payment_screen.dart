import 'dart:async';
import 'dart:developer' as developer;

import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../app/routes.dart';
import '../../data/split_breakdown.dart';
import '../../data/split_repository.dart' show SplitDraft;
import '../../rules/subscription_rules.dart';
import '../../rules/amount_formatter.dart';
import '../../rules/currencies.dart';
import '../../rules/types.dart';
import '../../theme/koban_theme.dart';
import '../../ui/amount_input.dart';
import '../../ui/category_chips.dart';
import '../../ui/counts_in.dart';
import '../../ui/date_labels.dart';
import '../../ui/dialogs.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';
import '../../ui/header.dart';
import 'category_sheet.dart';
import 'debt_sheet.dart';
import 'payment_view_model.dart';
import '../trips/trip_text.dart';

/// The add and edit page of a payment. It closes with a [PaymentResult],
/// or with null when the owner leaves without saving.
class PaymentScreen extends StatefulWidget {
  const PaymentScreen({super.key, this.expenseId, this.receipt, this.spoken});

  final String? expenseId;

  /// The path of a receipt photo that fills the new payment.
  final String? receipt;

  /// A payment that the owner said, which fills the new payment.
  final SpokenFill? spoken;

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> {
  late final AppServices _s;
  late final PaymentViewModel _vm;
  bool _ready = false;
  bool _closing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_ready) {
      _ready = true;
      _s = AppScope.of(context);
      _vm = PaymentViewModel(_s, expenseId: widget.expenseId)
        ..addListener(_closeIfMissing);
      if (widget.receipt case final photo?) unawaited(_vm.readReceipt(photo));
      if (widget.spoken case final said?) unawaited(_vm.fillSpoken(said));
    }
  }

  @override
  void dispose() {
    _vm
      ..removeListener(_closeIfMissing)
      ..dispose();
    super.dispose();
  }

  void _closeIfMissing() {
    final r = _vm.closeNow;
    if (r != null) _close(r);
  }

  void _close(PaymentResult? result) {
    // Back during a save already popped the sheet. A second pop would close the page under it.
    if (_closing || !mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _closing = true;
    Navigator.of(context).pop(result);
  }

  Future<void> _save() async {
    final r = await _vm.save();
    if (r != null) _close(r);
  }

  Future<void> _saveAndSplit() async {
    final r = await _vm.saveAndSplit();
    if (r != null) _close(r);
  }

  Future<void> _sendSplit(SplitDraft split) async {
    try {
      await _s.device.shareText(breakdownText(split));
    } catch (e, s) {
      developer.log(
        'Share split failed',
        name: 'PaymentScreen',
        error: e,
        stackTrace: s,
      );
    }
  }

  Future<void> _delete() async {
    final r = await _vm.delete();
    if (r != null) _close(r);
  }

  /// Ask first when there is typed data. A save never asks: it sets `saving` first.
  Future<void> _leave() async {
    if (_vm.saving) return;
    if (!_vm.hasChanges || await showDiscardChangesDialog(context)) {
      _close(null);
    }
  }

  Future<void> _pickDebt() async {
    // Else the amount takes the focus back after the sheet and scrolls the debt out of view.
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showDebtSheet(
      context,
      people: _vm.people,
      current: _vm.debt,
    );
    if (picked != null) _vm.setDebt(picked);
  }

  Future<void> _pickDate(PaymentForm f) async {
    final picked = await showPastDatePicker(
      context,
      time: f.postTime,
      now: _s.now(),
    );
    if (picked != null) _vm.setDate(picked);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_vm, _s.inGroups]),
      builder: (context, _) {
        final f = _vm.form;
        // While an edited payment loads, or when it is missing, the page is empty.
        if (f == null) return _loadFailedPage(context);
        return PopScope(
          canPop: !_vm.hasChanges || _vm.saving,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _leave();
          },
          child: Scaffold(
            body: SafeArea(top: false, child: _content(context, f)),
          ),
        );
      },
    );
  }

  /// Empty while an edited payment loads. A failed load shows its text and a Close button.
  Widget _loadFailedPage(BuildContext context) {
    final error = _vm.loadError;
    if (error == null) return const Scaffold();
    return Scaffold(
      body: Column(
        children: [
          const KobanHeader(title: 'Payment'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 32, 16, 0),
            child: WarningRow(error),
          ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, PaymentForm f) {
    final income = f.type == TransactionType.receive;
    final editing = _vm.isEditing;
    final amount = _vm.amount;
    final valid = amount != null;
    final trip = _vm.trip;
    final foreign = _vm.currency != 'MYR';
    final debt = _vm.debt;
    final splitting = _vm.splitWithFriends && _vm.canSplit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KobanHeader(
                  title: editing ? 'Payment' : 'Add payment',
                  action: editing
                      ? SceneIconButton(
                          icon: Icons.delete,
                          tooltip: 'Delete payment',
                          onPressed: _vm.saving ? null : _delete,
                        )
                      : null,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      DirectionSegments(selected: f.type, onPick: _vm.setType),
                      if (_vm.currencies.isNotEmpty)
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final c in _vm.currencies)
                              ChoiceChip(
                                label: Text(AmountFormatter.currencySymbol(c)),
                                tooltip: c == 'MYR'
                                    ? 'Malaysian ringgit'
                                    : currencyName(c),
                                showCheckmark: false,
                                selected: c == _vm.currency,
                                onSelected: (_) => _vm.setCurrency(c),
                              ),
                          ],
                        ),
                      _AmountField(
                        value: f.amountText,
                        currency: _vm.currency,
                        autofocus:
                            !editing &&
                            widget.receipt == null &&
                            // With an amount there is nothing to type.
                            widget.spoken?.entry.amount == null,
                        income: income,
                        onChanged: _vm.setAmount,
                      ),
                      if (_vm.readingReceipt || _vm.fillNote != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _vm.readingReceipt
                                ? 'Reading the receipt…'
                                : _vm.fillNote!,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium!
                                .copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ),
                      if (foreign && amount != null && trip != null)
                        Text(
                          aboutRinggit(amount, _vm.currency, trip),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium!
                              .copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                      Center(
                        child: TextButton.icon(
                          onPressed: () => _pickDate(f),
                          icon: const Icon(Icons.calendar_month),
                          label: Text(dateTimeLabel(f.postTime)),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                        ),
                      ),
                      if (_vm.loadError case final error?) WarningRow(error),
                      if (_vm.tripChoices case final trips
                          when trips.isNotEmpty)
                        CountsIn(
                          trips: trips,
                          selected: trip,
                          postTime: f.postTime,
                          onPick: _vm.setTripChoice,
                        ),
                      if (!editing && _vm.recentShops.isNotEmpty)
                        _RecentShops(
                          shops: _vm.recentShops,
                          selected: f.merchant.trim().toLowerCase(),
                          onPick: _vm.pickRecentShop,
                        ),
                      CategoryChips(
                        chips: _vm.chipCategories,
                        selectedId: f.categoryId,
                        flagNotSet: false,
                        padding: EdgeInsets.zero,
                        onPick: _vm.setCategory,
                        onMore: () => showCategorySheet(
                          context,
                          categories: _vm.categories,
                          selectedId: f.categoryId,
                          onPick: _vm.setCategory,
                        ),
                      ),
                      _LabeledField(
                        label: 'Shop',
                        value: f.merchant,
                        onChanged: _vm.setMerchant,
                        singleLine: true,
                      ),
                      if (_vm.showShopChoice)
                        CheckboxListTile(
                          value: _vm.useForShop,
                          onChanged: (v) => _vm.setUseForShop(v ?? false),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            'Use ${_categoryName(f.categoryId)} for all '
                            '${f.merchant.trim()} payments',
                          ),
                          subtitle: Text(_shopChoiceHint(f)),
                        ),
                      if (_vm.subscription case final sub?)
                        ListGroup(
                          children: [
                            KobanRow(
                              title:
                                  'Part of a subscription: ${sub.name}, '
                                  '${sub.period == SubscriptionPeriod.monthly ? 'monthly' : 'yearly'}',
                              leading: Icon(
                                Icons.repeat,
                                color: MoneyColors.of(context).goldText,
                              ),
                              showChevron: true,
                              onTap: () => openSubscription(context, sub.id),
                            ),
                          ],
                        ),
                      _LabeledField(
                        label: 'Note (optional)',
                        value: f.notes,
                        onChanged: _vm.setNotes,
                        singleLine: false,
                      ),
                      // Group totals leave trips out.
                      if (_vm.inGroups && !income && trip == null)
                        ListGroup(
                          children: [
                            MergeSemantics(
                              child: Semantics(
                                toggled: !f.privateToGroups,
                                child: KobanRow(
                                  title: 'Count in group totals',
                                  subtitle: f.privateToGroups
                                      ? 'Group members do not see this payment'
                                      : 'Group members see this in your totals',
                                  trailing: ExcludeSemantics(
                                    child: IgnorePointer(
                                      child: Switch(
                                        value: !f.privateToGroups,
                                        onChanged: (_) {},
                                      ),
                                    ),
                                  ),
                                  onTap: () => _vm.setPrivateToGroups(
                                    !f.privateToGroups,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      if (!editing && _vm.canSplit)
                        ListGroup(
                          children: [
                            MergeSemantics(
                              child: Semantics(
                                toggled: splitting,
                                child: KobanRow(
                                  title: 'Split with friends',
                                  subtitle: 'Pick people after you save',
                                  trailing: ExcludeSemantics(
                                    child: IgnorePointer(
                                      child: Switch(
                                        value: splitting,
                                        onChanged: (_) {},
                                      ),
                                    ),
                                  ),
                                  onTap: () => _vm.setSplitWithFriends(
                                    !_vm.splitWithFriends,
                                  ),
                                ),
                              ),
                            ),
                            KobanRow(
                              title: debt?.label ?? 'Add as a debt',
                              subtitle: debt == null
                                  ? 'You owe someone, or someone owes you'
                                  : debtHint(debt),
                              showChevron: debt == null,
                              trailing: debt == null
                                  ? null
                                  : IconButton(
                                      onPressed: () => _vm.setDebt(null),
                                      tooltip: 'Remove the debt',
                                      icon: const Icon(Icons.close),
                                    ),
                              onTap: _pickDebt,
                              onTapLabel: debt == null ? null : 'Change',
                            ),
                          ],
                        ),
                      if (_vm.split case final split? when _vm.canSplit)
                        _SplitCard(
                          split: split,
                          onSend: () => _sendSplit(split),
                          onOpen: valid ? _saveAndSplit : null,
                        )
                      else if (editing && _vm.canSplit)
                        SizedBox(
                          height: 56,
                          child: TonalButton(
                            'Split this bill',
                            valid ? _saveAndSplit : null,
                            icon: Icons.groups,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            height: 56,
            width: double.infinity,
            child: FilledButton(
              onPressed: valid ? _save : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(splitting ? Icons.groups : Icons.check, size: 18),
                  const SizedBox(width: 8),
                  Text(splitting ? 'Save and split' : 'Save payment'),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _categoryName(String? id) {
    for (final c in _vm.categories) {
      if (c.id == id) return c.name;
    }
    return 'this category';
  }

  /// What the shop checkbox does, ticked or not.
  String _shopChoiceHint(PaymentForm f) {
    final shop = f.merchant.trim();
    final category = _categoryName(f.categoryId);
    if (!_vm.useForShop) {
      final shopDefault = _vm.shopDefaultId;
      return shopDefault == null
          ? 'Only this payment is $category.'
          : 'Only this payment is $category. $shop stays '
                '${_categoryName(shopDefault)}.';
    }
    final n = _vm.pastCount;
    return n == 0
        ? 'New $shop payments get $category.'
        : 'New $shop payments get $category, and $n past '
              '${n == 1 ? 'payment changes' : 'payments change'} too.';
  }
}

/// Up to four chips of recent shops. A tap fills Shop and its last category.
class _RecentShops extends StatelessWidget {
  const _RecentShops({
    required this.shops,
    required this.selected,
    required this.onPick,
  });

  final List<RecentShop> shops;
  final String selected;
  final ValueChanged<RecentShop> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            'Recent shops',
            style: theme.textTheme.bodyMedium!.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in shops)
                ChoiceChip(
                  label: Text(s.name),
                  showCheckmark: false,
                  selected: s.name.toLowerCase() == selected,
                  onSelected: (_) => onPick(s),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A text field with its label on top. Shop and Note.
class _LabeledField extends StatefulWidget {
  const _LabeledField({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.singleLine,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final bool singleLine;

  @override
  State<_LabeledField> createState() => _LabeledFieldState();
}

class _LabeledFieldState extends State<_LabeledField> {
  late final _controller = TextEditingController(text: widget.value);

  // A recent-shop chip changes the value from outside. Typing already matches it.
  @override
  void didUpdateWidget(_LabeledField old) {
    super.didUpdateWidget(old);
    if (widget.value != _controller.text) _controller.text = widget.value;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const shape = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
      borderSide: BorderSide.none,
    );
    return TextField(
      controller: _controller,
      onChanged: widget.onChanged,
      onSubmitted: (_) => FocusScope.of(context).unfocus(),
      style: theme.textTheme.titleMedium!.copyWith(color: scheme.onSurface),
      cursorColor: scheme.primary,
      minLines: 1,
      maxLines: widget.singleLine ? 1 : 4,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: widget.singleLine
          ? TextInputAction.done
          : TextInputAction.newline,
      keyboardType: widget.singleLine
          ? TextInputType.text
          : TextInputType.multiline,
      decoration: InputDecoration(
        labelText: widget.label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        labelStyle: theme.textTheme.bodyMedium!.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        filled: true,
        fillColor: scheme.surfaceContainer,
        border: shape,
        enabledBorder: shape,
        focusedBorder: shape,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        constraints: const BoxConstraints(minHeight: 48),
      ),
    );
  }
}

/// The big amount: the currency and a number field that opens the number keyboard.
/// A tap anywhere on it types. The text shrinks to fit, as the old amount text did.
class _AmountField extends StatefulWidget {
  const _AmountField({
    required this.value,
    required this.currency,
    required this.autofocus,
    required this.income,
    required this.onChanged,
  });

  final String value;
  final String currency;
  final bool autofocus;
  final bool income;
  final ValueChanged<String> onChanged;

  @override
  State<_AmountField> createState() => _AmountFieldState();
}

class _AmountFieldState extends State<_AmountField> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  // Another currency or another trip changes the text from outside. Typing already matches it.
  @override
  void didUpdateWidget(_AmountField old) {
    super.didUpdateWidget(old);
    if (widget.value != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = widget.income
        ? MoneyColors.of(context).received
        : scheme.onSurface;
    final style = tabular(theme.textTheme.displayLarge!.copyWith(color: color));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: _focus.requestFocus,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ExcludeSemantics(
                    child: Text(
                      '${widget.income ? '+ ' : ''}'
                      '${AmountFormatter.currencySymbol(widget.currency)} ',
                      style: style,
                    ),
                  ),
                  IntrinsicWidth(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 48),
                      child: Semantics(
                        label: 'Amount',
                        child: TextField(
                          controller: _controller,
                          focusNode: _focus,
                          autofocus: widget.autofocus,
                          onChanged: widget.onChanged,
                          onSubmitted: (_) => _focus.unfocus(),
                          inputFormatters: [
                            AmountInput.formatterFor(widget.currency),
                          ],
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.done,
                          style: style,
                          cursorColor: scheme.primary,
                          decoration: InputDecoration(
                            isCollapsed: true,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            hintText: '0',
                            hintStyle: style.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Who had what in the split of this payment, with Send summary and Open split under it.
class _SplitCard extends StatelessWidget {
  const _SplitCard({
    required this.split,
    required this.onSend,
    required this.onOpen,
  });

  final SplitDraft split;
  final VoidCallback onSend;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = tabular(theme.textTheme.bodyMedium!)
        .copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading('Split'),
        ListGroup(
          children: [
            for (final p in breakdownOf(split))
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KobanRow(
                    title: p.name,
                    leading: InitialsAvatar(p.name),
                    trailing: MoneyText(rm(p.total)),
                  ),
                  if (p.lines.isNotEmpty)
                    Padding(
                      // In line with the name.
                      padding: const EdgeInsets.fromLTRB(68, 0, 16, 12),
                      child: Column(
                        spacing: 4,
                        children: [
                          for (final (label, amount) in p.lines)
                            MergeSemantics(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 12,
                                children: [
                                  Expanded(child: Text(label, style: muted)),
                                  Text(
                                    AmountFormatter.formatGrouped(amount),
                                    style: muted,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onSend,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                icon: const Icon(Icons.share, size: 18),
                label: const Text('Send summary'),
              ),
            ),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onOpen,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                icon: const Icon(Icons.groups, size: 18),
                label: const Text('Open split'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
