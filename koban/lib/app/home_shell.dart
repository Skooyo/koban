import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:material_ui/material_ui.dart';

import '../rules/periods.dart';
import '../screens/activity/activity_screen.dart';
import '../screens/groups/groups_screen.dart';
import '../screens/home/home_screen.dart';
import '../screens/payment/payment_view_model.dart';
import '../screens/people/people_screen.dart';
import '../theme/koban_theme.dart';
import '../theme/tokens.dart';
import '../ui/undo_snack_bar.dart';
import '../update/update_dialog.dart';
import 'app_services.dart';
import 'auto_open.dart';
import 'open_target.dart';
import 'routes.dart';

/// The 4 tabs of the tab bar, in the bar order.
enum KobanTab {
  home(Icons.home, 'Home'),
  activity(Icons.receipt_long, 'Activity'),
  people(Icons.person, 'People'),
  groups(Icons.groups, 'Groups');

  const KobanTab(this.icon, this.label);

  final IconData icon;
  final String label;
}

/// The 4 tabs over the tab bar. A tab switch shows the new tab at once,
/// and each tab keeps its state.
/// After the first frame and each time the app comes to the front, it opens
/// onboarding, the payment apps picker or Check payments when one is due ([AutoOpen]).
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, this.autoOpen = true});

  /// False turns off the auto-open. Tests that start on Home use it.
  final bool autoOpen;

  static HomeShellState of(BuildContext context) =>
      context.findAncestorStateOfType<HomeShellState>()!;

  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell> {
  KobanTab _tab = KobanTab.home;
  AppLifecycleListener? _lifecycle;
  var _autoOpening = false;
  VoidCallback? _stopUpdateWatch;
  OpenTargets? _openTargets;

  /// How many people have an open balance. It drives the badge of the People tab.
  Stream<int>? _openPeople;

  @override
  void initState() {
    super.initState();
    // The group sign-in, the reads and the shared totals sync. The repository starts one time.
    final services = context
        .getInheritedWidgetOfExactType<AppScope>()!
        .services;
    services.online.groups.start();
    // After the first frame: the dialog opens over any page, then the start check runs.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _stopUpdateWatch = watchUpdateDialog(context, services.updates);
      services.updates.check(manual: false);
      unawaited(services.backups.backUpIfDue());
    });
    if (!widget.autoOpen) return;
    // As 0.1.1 on each activity start. A rotation does not restart the activity in Flutter.
    _lifecycle = AppLifecycleListener(
      onShow: () {
        // The listener keeps the process alive for days, so a check at the start only is not enough.
        // It runs at most once a day.
        services.updates.check(manual: false);
        unawaited(services.backups.backUpIfDue());
        unawaited(services.sharedTrips.sync());
        _refreshGroups();
        _autoOpen();
      },
    );
    // A tap on a Koban notification while the app runs.
    _openTargets = OpenTargets(onTarget: _openRequested);
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoOpen());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _openPeople ??= AppScope.of(context).people
        .watchPeople()
        .map((people) => people.where((p) => p.hasOpen).length);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _openTargets?.dispose();
    _stopUpdateWatch?.call();
    super.dispose();
  }

  /// Opens the due page when Home is the top page. One check at a time,
  /// so the first frame and a show at the same moment open one page.
  Future<void> _autoOpen() async {
    if (_autoOpening || !mounted) return;
    _autoOpening = true;
    try {
      // A tapped notification comes first: it opens its page and nothing else.
      if (await _openRequested() || !mounted) return;
      final target = await AutoOpen(AppScope.of(context)).decide();
      if (target == null ||
          !mounted ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      switch (target) {
        case AutoOpenTarget.onboarding:
          openOnboarding(context);
        case AutoOpenTarget.paymentApps:
          openPaymentApps(context);
        case AutoOpenTarget.checkPayments:
          openCheckPayments(context);
      }
    } catch (e, s) {
      developer.log(
        'Auto-open check failed',
        name: 'HomeShell',
        error: e,
        stackTrace: s,
      );
    } finally {
      _autoOpening = false;
    }
  }

  /// Opens the page of a tapped notification. True when it opened one.
  Future<bool> _openRequested() async {
    final target = await _openTargets?.take();
    if (target == null || !mounted) return false;
    switch (target) {
      case ('subscription', final id):
        // On top of any page. Not awaited: the page stays open and the auto-open
        // must not wait for it.
        unawaited(openSubscription(context, id));
      case ('budget', final id):
        final s = AppScope.of(context);
        s.activitySelection.show(s.budgets.currentMonth, categoryFilter: id);
        _backToTabs();
        select(KobanTab.activity);
      case ('spending', final period):
        // "2026-12", or "2026-12/<start of the week in ms>".
        final [month, ...week] = period.split('/');
        final [y, m] = month.split('-');
        AppScope.of(context).activitySelection.show(
          YearMonth(int.parse(y), int.parse(m)),
          weekStart: week.isEmpty ? null : int.parse(week.single),
        );
        _backToTabs();
        select(KobanTab.activity);
      case ('check', final id):
        _checkPayments(id);
      case ('restore', final json):
        final [app, time, text] = jsonDecode(json) as List<Object?>;
        await AppScope.of(context).pending.forceCapture(
          sourcePackage: app! as String,
          rawText: text! as String,
          notificationPostTime: time! as int,
        );
        if (mounted) _checkPayments('');
      case ('payment', final id):
        unawaited(_editPayment(id));
      case ('person', final id):
        unawaited(openPerson(context, id));
      case ('remind', final id):
        unawaited(openPerson(context, id, remind: true));
      case ('people', _):
        _backToTabs();
        select(KobanTab.people);
      default:
        return false;
    }
    return true;
  }

  /// Closes the pages over the tabs. A page that asks "Discard changes?" stays open.
  void _backToTabs() => Navigator.of(context).popUntil(
    (r) => r.isFirst || r.popDisposition == RoutePopDisposition.doNotPop,
  );

  /// Opens Check payments with the payment [id] first. An open Check payments page closes before,
  /// so there is only one.
  void _checkPayments(String id) {
    _backToTabs();
    unawaited(openCheckPayments(context, first: id.isEmpty ? null : id));
  }

  Future<void> _editPayment(String id) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await openPaymentEdit(context, id);
    if (result is PaymentClosed && result.message != null) {
      showUndoSnackBar(messenger, result.message!, undo: result.undo);
    }
  }

  /// The tab that shows.
  KobanTab get tab => _tab;

  /// Shows [tab], as a tap on the tab bar does.
  void select(KobanTab tab) {
    if (tab == KobanTab.groups && _tab != tab) _refreshGroups();
    setState(() => _tab = tab);
  }

  /// Nothing tells the phone about a new join request or an answer to one, so it reads them again.
  void _refreshGroups() {
    final groups = context
        .getInheritedWidgetOfExactType<AppScope>()!
        .services
        .online
        .groups;
    if (groups.state.value.userId == null) return;
    unawaited(groups.refresh(quiet: true));
  }

  @override
  Widget build(BuildContext context) {
    // As in 0.1.1, Back on another tab shows Home at once. Back on Home closes the app.
    return PopScope(
      canPop: _tab == KobanTab.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) select(KobanTab.home);
      },
      child: Scaffold(
        body: SafeArea(
          top: false,
          bottom: false,
          child: IndexedStack(
            index: _tab.index,
            children: const [
              HomeScreen(),
              ActivityScreen(),
              PeopleScreen(),
              GroupsScreen(),
            ],
          ),
        ),
        // The bar takes its own slot, so the tab pages end above it and their
        // Add buttons and last rows never go under it.
        bottomNavigationBar: StreamBuilder<int>(
          stream: _openPeople,
          initialData: 0,
          builder: (context, snapshot) => ValueListenableBuilder(
            valueListenable: AppScope.of(context).online.groups.state,
            builder: (context, groups, _) => KobanTabBar(
              selected: _tab,
              onSelect: select,
              openPeople: snapshot.data ?? 0,
              joinRequests: groups.requests.length,
            ),
          ),
        ),
      ),
    );
  }
}

/// The floating dark pill of the 4 tabs. Every tab shows its icon with its name under it.
/// The shown tab is a gold pill.
class KobanTabBar extends StatelessWidget {
  const KobanTabBar({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.openPeople,
    required this.joinRequests,
  });

  final KobanTab selected;
  final ValueChanged<KobanTab> onSelect;

  /// The badge count of the People tab. Zero hides the badge.
  final int openPeople;

  /// The badge count of the Groups tab: the people who wait for this owner's answer.
  final int joinRequests;

  @override
  Widget build(BuildContext context) {
    final scene = SceneColors.of(context);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Container(
        height: 64,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: ShapeDecoration(
          color: scene.tabBar,
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            for (final tab in KobanTab.values)
              Expanded(
                child: _TabItem(
                  tab: tab,
                  selected: tab == selected,
                  badge: switch (tab) {
                    KobanTab.people => openPeople,
                    KobanTab.groups => joinRequests,
                    _ => 0,
                  },
                  onTap: () => onSelect(tab),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.tab,
    required this.selected,
    required this.badge,
    required this.onTap,
  });

  final KobanTab tab;
  final bool selected;
  final int badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scene = SceneColors.of(context);
    final color = selected ? Color(KobanColors.light.onGold) : scene.onTabBar;
    Widget icon = Icon(tab.icon, color: color, size: 22);
    if (badge > 0) {
      icon = Badge(label: Text('$badge'), child: icon);
    }
    final face = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: ShapeDecoration(
        color: selected ? MoneyColors.of(context).gold : null,
        shape: const StadiumBorder(),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          icon,
          Text(
            tab.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium!.copyWith(color: color),
          ),
        ],
      ),
    );
    Widget target = InkResponse(
      onTap: onTap,
      containedInkWell: true,
      customBorder: const StadiumBorder(),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Center(widthFactor: 1, child: face),
      ),
    );
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      onTap: onTap,
      label: [
        if (badge > 0)
          tab != KobanTab.groups
              ? '$badge open'
              : badge == 1
              ? '1 join request'
              : '$badge join requests',
        tab.label,
        MaterialLocalizations.of(
          context,
        ).tabLabel(tabIndex: tab.index + 1, tabCount: KobanTab.values.length),
      ].join('\n'),
      excludeSemantics: true,
      child: target,
    );
  }
}
