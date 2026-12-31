import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../app/home_shell.dart';
import '../../app/routes.dart';
import '../../data/budget_repository.dart';
import '../../data/category_repository.dart';
import '../../data/database.dart';
import '../../data/legacy_import.dart';
import '../../data/split_repository.dart' show PaybackQuestion;
import '../check/payback_card.dart' show paybackTitle;
import '../../data/subscription_alerts.dart';
import '../../data/summaries.dart';
import '../../data/trip_repository.dart';
import '../../theme/koban_theme.dart';
import '../../theme/coin.dart';
import '../../theme/tokens.dart';
import '../../ui/add_payment_button.dart';
import '../../ui/alerts_off_row.dart';
import '../../ui/kit.dart';
import '../../ui/listener_status_banner.dart';
import '../../ui/money.dart';
import '../../ui/payment_row.dart';
import '../../ui/header.dart';
import '../activity/activity_screen.dart';
import '../subscriptions/subscription_text.dart';
import '../trips/trip_card.dart';
import 'home_view_model.dart';

/// The Home tab: this month, payments to check, the top categories, and the latest payments.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  HomeViewModel? _vm;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => _vm?.refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_vm == null) {
      _vm = HomeViewModel(AppScope.of(context));
      _vm!.refresh();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _vm?.dispose();
    super.dispose();
  }

  void _openActivity({required bool withWeek, String? categoryFilter}) {
    _vm!.selectActivity(withWeek: withWeek, categoryFilter: categoryFilter);
    HomeShell.of(context).select(KobanTab.activity);
  }

  void _add() => showPaymentResult(context, openPaymentNew(context));

  void _edit(String id) =>
      showPaymentResult(context, openPaymentEdit(context, id));

  @override
  Widget build(BuildContext context) {
    final vm = _vm!;
    const gap = SizedBox(height: 12);
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final today = vm.today;
        final week = vm.week;
        final month = vm.month;
        final trip = vm.activeTrip;
        final recent = trip != null
            ? trip.expenses.take(5).toList()
            : month?.recentExpenses ?? const <Expense>[];
        return Stack(
          children: [
            ListView(
              padding: EdgeInsets.zero,
              children: [
                KobanHeader(
                  title: vm.title,
                  back: false,
                  leading: const KobanCoin(height: 34),
                  detail: vm.isAccessGranted ? 'Tracking on' : 'Tracking off',
                  detailDot: vm.isAccessGranted
                      ? MoneyColors.of(context).received
                      : Theme.of(context).colorScheme.error,
                  action: SceneIconButton(
                    icon: Icons.settings,
                    tooltip: 'Settings',
                    onPressed: () => openSettings(context),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!vm.isAccessGranted) ...[
                        ListenerStatusBanner(
                          onEnable: vm.openNotificationSettings,
                        ),
                        gap,
                      ],
                      // The 0.1.1 data did not move and is safe.
                      if (vm.importFailed) ...[
                        const WarningRow(importFailedMessage),
                        gap,
                      ],
                      if (vm.loadError case final error?) ...[
                        WarningRow(error),
                        gap,
                      ],
                      if (vm.alertsOff) ...[
                        AlertsOffRow(onTurnOn: vm.askForAlerts),
                        gap,
                      ],
                      if (vm.listensToNoApp) ...[
                        ListGroup(
                          children: [
                            KobanRow(
                              title: 'Koban listens to no app. Choose your payment apps.',
                              showChevron: true,
                              onTap: () => openPaymentApps(context),
                            ),
                          ],
                        ),
                        gap,
                      ],
                      if (vm.isAccessGranted &&
                          !vm.hasAnyPayment &&
                          vm.waitingCount == 0 &&
                          !vm.listensToNoApp) ...[
                        _FirstPaymentCard(
                          onAdd: _add,
                          onOpenSettings: () => openSettings(context),
                        ),
                        gap,
                      ],
                      if (trip != null) ...[
                        TripCard(
                          summary: trip,
                          label: 'Spent on ${trip.trip.title}',
                          now: AppScope.of(context).now(),
                          spentToday: vm.tripSpentToday,
                          onOpen: () => openTrip(context, trip.trip.id),
                          onPick: (_) => openTrip(context, trip.trip.id),
                        ),
                        gap,
                        if (month != null) ...[
                          ListGroup(
                            children: [
                              _MonthRow(
                                month,
                                () => _openActivity(withWeek: false),
                                budget: vm.budget,
                              ),
                            ],
                          ),
                          gap,
                        ],
                      ] else if (month != null &&
                          today != null &&
                          week != null) ...[
                        _MonthCard(
                          month: month,
                          budget: vm.budget,
                          today: today,
                          week: week,
                          onOpen: () => _openActivity(withWeek: false),
                          onOpenWeek: () => _openActivity(withWeek: true),
                        ),
                        gap,
                      ],
                      if (vm.waitingCount > 0 ||
                          vm.suggestionCount > 0 ||
                          vm.paybacks.isNotEmpty) ...[
                        ListGroup(
                          children: [
                            KobanRow(
                              title: _toCheckTitle(
                                vm.waitingCount,
                                vm.suggestionCount,
                                vm.paybacks,
                              ),
                              subtitle: vm.waitingCount == 0
                                  ? vm.paybacks.isNotEmpty
                                        ? 'Koban asks before it changes anything'
                                        : (vm.suggestionCount == 1
                                              ? 'Looks like a subscription'
                                              : 'Look like subscriptions')
                                  : vm.waitingSpent.isNotEmpty
                                  ? '${vm.waitingSpent} found, not saved yet'
                                  : 'Found by Koban, not saved yet',
                              leading: Icon(
                                Icons.receipt,
                                color: MoneyColors.of(context).review,
                              ),
                              showChevron: true,
                              onTap: () => openCheckPayments(context),
                            ),
                          ],
                        ),
                        gap,
                      ],
                      if (vm.subscriptionAlertList case final alerts
                          when alerts.isNotEmpty) ...[
                        _SubscriptionAlertRow(
                          alerts: alerts,
                          now: AppScope.of(context).now(),
                        ),
                        gap,
                      ],
                      if (trip == null &&
                          month != null &&
                          month.breakdown.any(
                            (b) => b.total > Decimal.zero,
                          )) ...[
                        Material(
                          color: Theme.of(context).colorScheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(KobanRadius.r24),
                          clipBehavior: Clip.antiAlias,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 2,
                            ),
                            child: ByCategoryList(
                              breakdown: month.breakdown,
                              rows: 3,
                              lineAbove: false,
                              onPick: (id) => _openActivity(
                                withWeek: false,
                                categoryFilter: id,
                              ),
                            ),
                          ),
                        ),
                        gap,
                      ],
                      if (recent.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: SectionHeading(
                            trip != null
                                ? 'Latest on the trip'
                                : 'Latest this month',
                          ),
                        ),
                        ListGroup(
                          children: [
                            for (final e in recent)
                              ExpenseListCard(
                                key: ValueKey(e.id),
                                expense: e,
                                categoryName:
                                    vm.categoryNames[e.categoryId] ??
                                    CategoryRepository.uncategorizedName,
                                timePattern: 'd MMM, HH:mm',
                                subscription: vm.subscriptionOf(e),
                                trip: trip?.trip,
                                showTrip: false,
                                onEdit: () => _edit(e.id),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const Positioned(right: 16, bottom: 16, child: AddPaymentButton()),
          ],
        );
      },
    );
  }
}

/// This month: the total, the budgets when there are limits, the category bar, today and this week.
/// A tap opens the Activity tab on this month. A tap on This week opens it on the week.
class _MonthCard extends StatelessWidget {
  const _MonthCard({
    required this.month,
    required this.budget,
    required this.today,
    required this.week,
    required this.onOpen,
    required this.onOpenWeek,
  });

  final PeriodSummary month;
  final BudgetMonth? budget;
  final PeriodSummary today;
  final PeriodSummary week;
  final VoidCallback onOpen;
  final VoidCallback onOpenWeek;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = scheme.onSurfaceVariant;
    final limits = budget;
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(KobanRadius.r24),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        onTapHint: 'Open Activity',
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Spent this month',
                        style: text.bodyMedium!.copyWith(color: muted),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      month.subtitle,
                      style: text.bodySmall!.copyWith(color: muted),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: MoneyText(
                    rm(month.total),
                    style: text.displayLarge,
                    color: scheme.onSurface,
                  ),
                ),
                if (month.received > Decimal.zero)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: MoneyText(
                      '+ ${rm(month.received)} received',
                      style: text.bodyMedium,
                      color: MoneyColors.of(context).received,
                    ),
                  ),
                if (limits != null && !limits.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _budgetLine(limits),
                            style: text.bodyMedium!.copyWith(color: muted),
                          ),
                        ),
                        if (limits.overCount > 0) _OverCount(limits.overCount),
                      ],
                    ),
                  ),
                if (month.breakdown.any((b) => b.total > Decimal.zero))
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: ExcludeSemantics(
                      child: NoteStrip(breakdown: month.breakdown, height: 12),
                    ),
                  ),
                const SizedBox(height: 14),
                Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: MoneyStat('Today', today.total)),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Semantics(
                        container: true,
                        button: true,
                        onTapHint: 'Open this week in Activity',
                        child: InkWell(
                          onTap: onOpenWeek,
                          borderRadius: BorderRadius.circular(KobanRadius.r12),
                          child: MoneyStat('This week', week.total),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Budgets: RM spent of RM limit", both for the budgeted categories only.
String _budgetLine(BudgetMonth b) =>
    'Budgets: ${rm(b.totalSpent)} of ${rm(b.totalLimit)}';

/// How many categories are over their limit, in red.
class _OverCount extends StatelessWidget {
  const _OverCount(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      '$count over',
      style: weighted(
        theme.textTheme.labelLarge!,
        800,
      ).copyWith(color: theme.colorScheme.error),
    );
  }
}

/// This month in one row on a trip day: the total leaves the trip out. The money received shows
/// under it, or the budgets that are over.
class _MonthRow extends StatelessWidget {
  const _MonthRow(this.summary, this.onTap, {required this.budget});

  final PeriodSummary summary;
  final BudgetMonth? budget;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final limits = budget;
    final hasLimits = limits != null && !limits.isEmpty;
    return KobanRow(
      title: summary.title,
      subtitle: hasLimits
          ? 'Without the trip\n${_budgetLine(limits)}'
          : 'Without the trip',
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          MoneyText(
            rm(summary.total),
            style: weighted(text.titleMedium!, 700),
            color: scheme.onSurface,
          ),
          if (hasLimits) ...[
            if (limits.overCount > 0) _OverCount(limits.overCount),
          ] else if (summary.received > Decimal.zero)
            MoneyText(
              '+ ${rm(summary.received)}',
              style: text.bodySmall,
              color: MoneyColors.of(context).received,
            ),
        ],
      ),
      showChevron: true,
      onTap: onTap,
    );
  }
}

/// The one row for what a subscription needs now: the most urgent, and "and 1 more" for the rest.
/// With one alert a tap opens that subscription. With more, it opens the list.
class _SubscriptionAlertRow extends StatelessWidget {
  const _SubscriptionAlertRow({required this.alerts, required this.now});

  final List<SubscriptionAlert> alerts;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final first = alerts.first;
    final more = alerts.length - 1;
    final scheme = Theme.of(context).colorScheme;
    final charged = first.kind == SubscriptionAlertKind.chargedAfterCancel;
    return ListGroup(
      children: [
        KobanRow(
          title: alertTitle(first),
          subtitle: [
            alertSubtitle(first, now),
            if (more > 0) 'and $more more',
          ].join(', '),
          leading: Icon(
            charged ? Icons.error : Icons.repeat,
            color: charged ? scheme.error : MoneyColors.of(context).warn,
          ),
          showChevron: true,
          onTap: () => more == 0
              ? openSubscription(context, first.subscription.id)
              : openSubscriptions(context),
        ),
      ],
    );
  }
}

/// The Check payments row: "2 payments to check", "1 subscription to check",
/// or "2 payments and 1 subscription to check".
String _toCheckTitle(
  int payments,
  int subscriptions,
  List<PaybackQuestion> paybacks,
) {
  if (payments == 0 && subscriptions == 0 && paybacks.length == 1) {
    return paybackTitle(paybacks.single);
  }
  final parts = [
    for (final (n, one) in [
      (payments, 'payment'),
      (subscriptions, 'subscription'),
      (paybacks.length, 'payback'),
    ])
      if (n > 0) '$n $one${n == 1 ? '' : 's'}',
  ];
  final last = parts.removeLast();
  return '${parts.isEmpty ? '' : '${parts.join(', ')} and '}$last to check';
}

/// The empty Home after setup.
class _FirstPaymentCard extends StatelessWidget {
  const _FirstPaymentCard({required this.onAdd, required this.onOpenSettings});

  final VoidCallback onAdd;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final card = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(
            'Waiting for your first payment',
            style: text.titleMedium,
            textAlign: TextAlign.center,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 16),
            child: Text(
              'Pay for anything. It shows up here.',
              style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: TonalButton('Add one by hand', onAdd),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        const Padding(
          padding: EdgeInsets.only(top: 24),
          child: SectionHeading('Set up later'),
        ),
        ListGroup(
          children: [
            KobanRow(
              title: 'Online features',
              subtitle: 'Read receipts, join groups',
              showChevron: true,
              onTap: onOpenSettings,
            ),
          ],
        ),
      ],
    );
  }
}
