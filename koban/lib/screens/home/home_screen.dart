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
import '../../theme/mon.dart';
import '../../theme/tokens.dart';
import '../../ui/alerts_off_row.dart';
import '../../ui/kit.dart';
import '../../ui/listener_status_banner.dart';
import '../../ui/money.dart';
import '../../ui/payment_row.dart';
import '../../ui/scene_band.dart';
import '../../ui/undo_snack_bar.dart';
import '../activity/activity_screen.dart';
import '../subscriptions/subscription_text.dart';
import '../payment/payment_view_model.dart';
import '../trips/trip_card.dart';
import 'home_view_model.dart';

/// The Home tab: Mon's band, payments to check, this month, the week, and the latest payments.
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

  /// Shows the message that the payment page gives back.
  Future<void> _show(Future<PaymentResult?> page) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await page;
    if (result is PaymentClosed && result.message != null) {
      showUndoSnackBar(messenger, result.message!, undo: result.undo);
    }
  }

  void _add() => _show(openPaymentNew(context));

  void _edit(String id) => _show(openPaymentEdit(context, id));

  @override
  Widget build(BuildContext context) {
    final vm = _vm!;
    final theme = Theme.of(context);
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
        final say = vm.monSay;
        return Stack(
          children: [
            ListView(
              padding: EdgeInsets.zero,
              children: [
                SceneBand(
                  title: vm.title,
                  compact: true,
                  onCoins: false,
                  face: say.face,
                  line: say.line,
                  detail: vm.isAccessGranted ? 'Tracking on' : 'Tracking off',
                  detailDot: vm.isAccessGranted
                      ? MoneyColors.of(context).received
                      : null,
                  action: SceneIconButton(
                    icon: Icons.settings,
                    tooltip: 'Settings',
                    onPressed: () => openSettings(context),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 112),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!vm.isAccessGranted) ...[
                        ListenerStatusBanner(
                          onEnable: vm.openNotificationSettings,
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
                              _PeriodRow(
                                month,
                                () => _openActivity(withWeek: false),
                                budget: vm.budget,
                                withoutTrip: true,
                              ),
                            ],
                          ),
                          gap,
                        ],
                      ] else ...[
                        if (month != null && today != null) ...[
                          _MonthCard(
                            month: month,
                            budget: vm.budget,
                            today: today,
                            onOpen: () => _openActivity(withWeek: false),
                            onPick: (id) => _openActivity(
                              withWeek: false,
                              categoryFilter: id,
                            ),
                          ),
                          gap,
                        ],
                        if (week != null) ...[
                          ListGroup(
                            children: [
                              _PeriodRow(
                                week,
                                () => _openActivity(withWeek: true),
                              ),
                            ],
                          ),
                          gap,
                        ],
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
            Positioned(
              right: 16,
              bottom: 16,
              child: FloatingActionButton.extended(
                heroTag: null,
                onPressed: _add,
                icon: const Icon(Icons.add),
                label: const Text('Add payment'),
                extendedTextStyle: weighted(theme.textTheme.titleMedium!, 700),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// This month: the total, the budgets when there are limits, the month split by category, and today's total.
/// A tap opens the Activity tab on this month. A tap on a category opens it filtered to that category.
class _MonthCard extends StatelessWidget {
  const _MonthCard({
    required this.month,
    required this.budget,
    required this.today,
    required this.onOpen,
    required this.onPick,
  });

  final PeriodSummary month;
  final BudgetMonth? budget;
  final PeriodSummary today;
  final VoidCallback onOpen;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = scheme.onSurfaceVariant;
    final limits = budget;
    final nothingToday =
        today.breakdown.isEmpty && today.received <= Decimal.zero;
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
            padding: const EdgeInsets.all(18),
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
                    Flexible(
                      child: Text(
                        month.subtitle,
                        textAlign: TextAlign.end,
                        style: text.bodySmall!.copyWith(color: muted),
                      ),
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
                if (month.breakdown.any((b) => b.total > Decimal.zero)) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 8),
                    child: ExcludeSemantics(
                      child: NoteStrip(breakdown: month.breakdown, height: 12),
                    ),
                  ),
                  ByCategoryList(breakdown: month.breakdown, onPick: onPick),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: scheme.outlineVariant,
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: nothingToday
                      ? Text(
                          'No payments yet today.',
                          style: text.bodyMedium!.copyWith(color: muted),
                        )
                      : Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Spent today',
                                style: text.bodyMedium!.copyWith(color: muted),
                              ),
                            ),
                            MoneyText(
                              rm(today.total),
                              style: weighted(text.titleMedium!, 700),
                              color: scheme.onSurface,
                            ),
                          ],
                        ),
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

/// A week or a month in one row: the total on the right, the money received under it.
/// With [budget] limits it shows the budgets in place of the dates.
class _PeriodRow extends StatelessWidget {
  const _PeriodRow(
    this.summary,
    this.onTap, {
    this.budget,
    this.withoutTrip = false,
  });

  final PeriodSummary summary;
  final BudgetMonth? budget;
  final VoidCallback onTap;

  /// True says that the total leaves the trip out.
  final bool withoutTrip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final limits = budget;
    if (limits != null && !limits.isEmpty) {
      return KobanRow(
        title: summary.title,
        subtitle:
            '${withoutTrip ? 'Without the trip\n' : ''}${_budgetLine(limits)}',
        trailing: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            MoneyText(
              rm(summary.total),
              style: weighted(text.titleMedium!, 700),
              color: scheme.onSurface,
            ),
            if (limits.overCount > 0) _OverCount(limits.overCount),
          ],
        ),
        showChevron: true,
        onTap: onTap,
      );
    }
    return KobanRow(
      title: summary.title,
      subtitle: withoutTrip ? 'Without the trip' : summary.subtitle,
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          MoneyText(
            rm(summary.total),
            style: weighted(text.titleMedium!, 700),
            color: scheme.onSurface,
          ),
          if (summary.received > Decimal.zero)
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

/// The empty Home after setup: Mon waits.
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
          const Mon(MonFace.idle, size: 56),
          const SizedBox(height: 12),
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
