import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../data/subscription_repository.dart';
import '../../data/undoable.dart';
import '../../rules/subscription_rules.dart';
import '../../theme/koban_theme.dart';
import '../../ui/date_labels.dart';
import '../../ui/kit.dart';
import '../../ui/scene_band.dart';
import '../../ui/undo_snack_bar.dart';
import 'subscription_text.dart';
import 'subscription_view_model.dart';

/// One subscription: what it costs, what charges next, the charges so far, and the actions.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen(this.id, {super.key});

  final String id;

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  SubscriptionViewModel? _vm;
  // Read early: a page that closes after an action still shows its snackbar.
  late ScaffoldMessengerState _messenger;
  bool _closing = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The owner can turn the notifications on in the settings and come back.
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_vm?.refreshAlerts()),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
    if (_vm == null) {
      _vm = SubscriptionViewModel(AppScope.of(context), widget.id)
        ..addListener(_onChange);
      unawaited(_vm!.refreshAlerts());
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _vm
      ?..removeListener(_onChange)
      ..dispose();
    super.dispose();
  }

  void _onChange() {
    if (_vm!.gone) _close();
  }

  void _close() {
    if (_closing || !mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _closing = true;
    Navigator.of(context).pop();
  }

  Future<void> _leave(
    Future<Undoable?> Function() action,
    String Function(String name) message,
  ) async {
    final name = _vm!.subscription!.name;
    final undo = await action();
    if (undo == null) return;
    showUndoSnackBar(_messenger, message(name), undo: undo);
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final vm = _vm!;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final sub = vm.subscription;
        if (sub == null) {
          return Scaffold(
            body: Column(
              children: [
                const TaskHeader(title: 'Subscription'),
                if (vm.loadError case final error?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: WarningRow(error),
                  )
                else
                  const LoadingLine(),
              ],
            ),
          );
        }
        return Scaffold(
          body: Column(
            children: [
              const TaskHeader(title: 'Subscription'),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: _Details(sub: sub, vm: vm),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: _actions(context, sub),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _actions(BuildContext context, TrackedSubscription sub) {
    final vm = _vm!;
    final scheme = Theme.of(context).colorScheme;
    const tall = Size.fromHeight(56);
    final cancelled = sub.state == SubscriptionState.cancelled;
    final isTrial = sub is TrackedTrial;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (cancelled)
          OutlinedButton(
            onPressed: vm.markActive,
            style: OutlinedButton.styleFrom(
              minimumSize: tall,
              foregroundColor: scheme.onSurface,
              side: BorderSide(color: scheme.outline),
            ),
            child: const Text("It's still active"),
          )
        else
          FilledButton(
            onPressed: vm.markCancelled,
            style: FilledButton.styleFrom(minimumSize: tall),
            child: const Text('I cancelled it'),
          ),
        if (isTrial)
          TextButton(
            onPressed: () => _leave(vm.deleteTrial, (name) => '$name deleted'),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: scheme.onSurfaceVariant,
            ),
            child: const Text('Delete trial'),
          )
        else if (!cancelled)
          TextButton(
            onPressed: () => _leave(
              vm.stopTracking,
              (name) => "Koban won't ask about $name again.",
            ),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: scheme.onSurfaceVariant,
            ),
            child: const Text('Not a subscription'),
          ),
      ],
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({required this.sub, required this.vm});

  final TrackedSubscription sub;
  final SubscriptionViewModel vm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final money = MoneyColors.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final now = vm.now;
    final nowMs = vm.nowMs;
    final cancelled = sub.state == SubscriptionState.cancelled;
    final s = sub;

    // The big amount and the line under it.
    final String? amount;
    final String perLine;
    switch (s) {
      case TrackedCharges():
        final a = s.latestAmount;
        amount = a == null ? null : moneyIn(a, s.currency);
        perLine = a == null ? 'No payments found' : perPeriod(s.period);
      case TrackedTrial():
        final p = s.priceAfterTrial;
        amount = p == null ? null : moneyIn(p, s.currency);
        perLine = p == null
            ? 'Free trial, no price set'
            : '${perPeriod(s.period)} after the trial';
    }

    // "Remind me" says so when Android blocks the notifications, and a tap opens the settings.
    Widget remindFact(int days) => vm.alertsOff
        ? _Fact(
            'Remind me',
            'Off: notifications are off for Koban',
            onTap: vm.openAlertSettings,
          )
        : _Fact('Remind me', remindText(days));

    // The rows of facts.
    final facts = <Widget>[];
    switch (s) {
      case TrackedCharges():
        if (!cancelled && s.nextChargeAt != null) {
          facts.add(
            _Fact('Next charge', nextChargeText(s.nextChargeAt!, nowMs, now)),
          );
        }
        if (!cancelled) {
          facts.add(remindFact(s.remindDaysBefore));
        }
        if (s.charges.isNotEmpty) {
          facts.add(
            _Fact(
              'Paid so far',
              paidSoFarText(
                s.paidSoFar,
                s.currency,
                s.charges.length,
                s.period,
              ),
            ),
          );
        }
      case TrackedTrial():
        final ended = SubscriptionRules.daysBetween(nowMs, s.trialEndsAt) < 0;
        final on = shortDateLabel(s.trialEndsAt, now);
        if (!cancelled) {
          facts
            ..add(_Fact(ended ? 'Trial ended' : 'Trial ends', 'On $on'))
            ..add(remindFact(s.remindDaysBefore));
        }
    }

    final late = s is TrackedCharges ? s.chargesAfterCancel : const <Charge>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Column(
          children: [
            Text(
              s.name,
              style: weighted(theme.textTheme.titleMedium!, 700),
              textAlign: TextAlign.center,
            ),
            if (amount != null)
              MoneyText(
                amount,
                style: theme.textTheme.displayMedium!.copyWith(
                  color: scheme.onSurface,
                ),
              ),
            Text(perLine, style: muted, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            _StatusPill(
              label: cancelled
                  ? 'Cancelled on ${shortDateLabel(s.cancelledAt!, now)}'
                  : (s is TrackedTrial ? 'Free trial' : 'Active'),
              dot: cancelled ? scheme.outline : money.received,
            ),
          ],
        ),
        if (cancelled && s is TrackedCharges)
          _Note(
            late.isEmpty
                ? 'If ${s.name} charges you again, Koban alerts you at once.'
                : '${s.name} charged you ${moneyIn(SubscriptionRules.sum(late), s.currency)} '
                      'after you cancelled.',
            alarm: late.isNotEmpty,
          ),
        if (facts.isNotEmpty) ListGroup(children: facts),
        if (s is TrackedCharges && s.charges.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionHeading('Charges'),
              ListGroup(
                children: [
                  for (final c in s.charges)
                    _Fact(
                      shortDateLabel(c.timeMs, now),
                      moneyIn(c.amount, c.currency),
                      valueIsMoney: true,
                    ),
                ],
              ),
            ],
          ),
      ],
    );
  }
}

/// A label on the left and its value on the right. A long value wraps under large text.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {this.valueIsMoney = false, this.onTap});

  final String label;
  final String value;
  final bool valueIsMoney;

  /// Makes the row a button.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final valueStyle = weighted(theme.textTheme.bodyLarge!, 700);
    final row = MergeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            spacing: 12,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: theme.textTheme.bodyLarge!.copyWith(
                    color: valueIsMoney
                        ? scheme.onSurface
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  value,
                  textAlign: TextAlign.end,
                  style: valueIsMoney ? tabular(valueStyle) : valueStyle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.dot});

  final String label;
  final Color dot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: theme.colorScheme.surfaceContainerHigh,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            CategoryDot(dot, size: 8),
            Flexible(
              child: Text(
                label,
                style: weighted(theme.textTheme.bodyMedium!, 700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A short note in a soft box. [alarm] makes it an error note: money left after the cancel.
class _Note extends StatelessWidget {
  const _Note(this.text, {this.alarm = false});

  final String text;
  final bool alarm;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: alarm ? scheme.errorContainer : scheme.primaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodyLarge!.copyWith(
          color: alarm ? scheme.onErrorContainer : scheme.onPrimaryContainer,
        ),
      ),
    );
  }
}
