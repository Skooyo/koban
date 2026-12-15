import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../app/routes.dart';
import '../../data/subscription_repository.dart';
import '../../rules/subscription_rules.dart';
import '../../theme/koban_theme.dart';
import '../../ui/date_labels.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';
import '../../ui/scene_band.dart';
import 'subscription_text.dart';
import 'subscriptions_view_model.dart';

/// The subscriptions the owner tracks: what they pay each month, what charges next,
/// the free trials and the cancelled ones.
class SubscriptionsScreen extends StatefulWidget {
  const SubscriptionsScreen({super.key});

  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  SubscriptionsViewModel? _vm;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vm ??= SubscriptionsViewModel(AppScope.of(context));
  }

  @override
  void dispose() {
    _vm?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = _vm!;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: () => openTrialNew(context),
        icon: const Icon(Icons.add),
        label: const Text('Add free trial'),
        extendedTextStyle: weighted(
          Theme.of(context).textTheme.titleMedium!,
          700,
        ),
      ),
      body: ListenableBuilder(
        listenable: vm,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.only(bottom: 112),
          children: [
            const TaskHeader(title: 'Subscriptions'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: _body(context, vm),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, SubscriptionsViewModel vm) {
    if (vm.loadError case final error?) return WarningRow(error);
    if (!vm.loaded) return const LoadingLine();
    if (vm.isEmpty) return const _Empty();
    final theme = Theme.of(context);
    final money = MoneyColors.of(context);
    final nowMs = vm.nowMs;
    final now = vm.now;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 24,
      children: [
        if (vm.countedCount > 0 || vm.hasOtherCurrency) _Total(vm: vm),
        if (vm.comingUp.isNotEmpty)
          _Section('Coming up', [
            for (final r in vm.comingUp) _comingUpRow(context, r, nowMs, now),
          ]),
        if (vm.trials.isNotEmpty)
          _Section('Free trials', [
            for (final t in vm.trials)
              _SubRow(
                key: ValueKey(t.id),
                date: _dateTile(t.trialEndsAt),
                title: t.name,
                subtitle: _trialNote(t, nowMs, now),
                subtitleColor:
                    SubscriptionRules.daysBetween(nowMs, t.trialEndsAt) < 0
                    ? money.warn
                    : null,
                onTap: () => openSubscription(context, t.id),
              ),
          ]),
        if (vm.cancelled.isNotEmpty)
          _Section('Cancelled', [
            for (final c in vm.cancelled) _cancelledRow(context, c, now),
          ]),
        if (vm.hasOtherCurrency)
          Text(
            'Subscriptions in another currency are listed but not in the total.',
            style: theme.textTheme.bodyMedium!.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  Widget _comingUpRow(
    BuildContext context,
    TrackedCharges r,
    int nowMs,
    DateTime now,
  ) {
    final note = nextChargeNote(r, nowMs);
    final amount = r.latestAmount;
    return _SubRow(
      key: ValueKey(r.id),
      date: r.nextChargeAt == null ? null : _dateTile(r.nextChargeAt!),
      title: r.name,
      subtitle: note.text,
      subtitleColor: note.warn ? MoneyColors.of(context).warn : null,
      trailing: amount == null
          ? null
          : _Amount(
              moneyIn(amount, r.currency),
              r.period == SubscriptionPeriod.yearly ? 'a year' : null,
            ),
      onTap: () => openSubscription(context, r.id),
    );
  }

  Widget _cancelledRow(
    BuildContext context,
    TrackedSubscription c,
    DateTime now,
  ) {
    final money = MoneyColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final on = shortDateLabel(c.cancelledAt!, now);
    final late = c is TrackedCharges ? c.chargesAfterCancel : const <Charge>[];
    final String text;
    final Color color;
    if (late.isEmpty) {
      text = c is TrackedTrial
          ? 'Cancelled on $on'
          : 'No charge since you cancelled on $on';
      color = c is TrackedTrial ? scheme.onSurfaceVariant : money.received;
    } else {
      final paid = SubscriptionRules.sum(late);
      text = late.length == 1
          ? 'Charged ${moneyIn(paid, c.currency)} after you cancelled'
          : 'Charged ${late.length} times after you cancelled, '
                '${moneyIn(paid, c.currency)} in all';
      color = scheme.error;
    }
    return _SubRow(
      key: ValueKey(c.id),
      title: c.name,
      titleMuted: late.isEmpty,
      subtitle: text,
      subtitleColor: color,
      onTap: () => openSubscription(context, c.id),
    );
  }

  String _trialNote(TrackedTrial t, int nowMs, DateTime now) {
    if (SubscriptionRules.daysBetween(nowMs, t.trialEndsAt) < 0) {
      return 'Trial ended on ${shortDateLabel(t.trialEndsAt, now)}';
    }
    final price = t.priceAfterTrial;
    if (price == null) return 'Trial ends';
    return 'Trial ends, then ${moneyIn(price, t.currency)} '
        '${perPeriod(t.period)}';
  }

  Widget _dateTile(int ms) {
    final (day, month) = dayAndMonth(ms);
    return _DateTile(day: day, month: month);
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        const SizedBox(height: 24),
        Text(
          'No subscriptions yet',
          style: theme.textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          'Koban finds subscriptions in your payments. You can also add a free trial.',
          style: theme.textTheme.bodyMedium!.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// "You pay each month", the total, and what it comes to in a year.
class _Total extends StatelessWidget {
  const _Total({required this.vm});

  final SubscriptionsViewModel vm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final n = vm.countedCount;
    final year = vm.monthlyTotal * Decimal.fromInt(12);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('You pay each month', style: muted),
          MoneyText(
            rm(vm.monthlyTotal),
            style: theme.textTheme.displayMedium!.copyWith(
              color: scheme.onSurface,
            ),
          ),
          Text(
            '$n ${n == 1 ? 'subscription' : 'subscriptions'}, '
            '${rm(year)} a year',
            style: muted,
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.rows);

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeading(title),
      ListGroup(children: rows),
    ],
  );
}

class _DateTile extends StatelessWidget {
  const _DateTile({required this.day, required this.month});

  final String day;
  final String month;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 48,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(day, style: weighted(theme.textTheme.titleMedium!, 700)),
          Text(
            month,
            style: theme.textTheme.bodySmall!.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Amount extends StatelessWidget {
  const _Amount(this.amount, this.unit);

  final String amount;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          amount,
          style: tabular(weighted(theme.textTheme.titleMedium!, 700)),
        ),
        if (unit != null)
          Text(
            unit!,
            style: theme.textTheme.bodySmall!.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

/// One subscription row: an optional date tile, the name, a line under it, and the amount.
class _SubRow extends StatelessWidget {
  const _SubRow({
    super.key,
    this.date,
    required this.title,
    this.titleMuted = false,
    this.subtitle,
    this.subtitleColor,
    this.trailing,
    required this.onTap,
  });

  final Widget? date;
  final String title;
  final bool titleMuted;
  final String? subtitle;
  final Color? subtitleColor;
  final Widget? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                spacing: 12,
                children: [
                  ?date,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: weighted(theme.textTheme.titleMedium!, 700)
                              .copyWith(
                                color: titleMuted
                                    ? scheme.onSurfaceVariant
                                    : scheme.onSurface,
                              ),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: theme.textTheme.bodyMedium!.copyWith(
                              color: subtitleColor ?? scheme.onSurfaceVariant,
                              fontWeight: subtitleColor == null
                                  ? null
                                  : FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                  ?trailing,
                  Icon(
                    Icons.keyboard_arrow_right,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
