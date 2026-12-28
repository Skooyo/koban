import 'dart:async';
import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';

import '../../app/app_services.dart';
import '../../data/budget_repository.dart';
import '../../data/database.dart';
import '../../data/legacy_import.dart';
import '../../data/split_repository.dart' show PaybackQuestion;
import '../../data/subscription_alerts.dart';
import '../../data/subscription_repository.dart';
import '../../data/summaries.dart';
import '../../data/trip_repository.dart';
import '../../data/user_error.dart';
import '../../rules/periods.dart';
import '../../rules/subscription_rules.dart';
import '../../rules/types.dart';
import '../../ui/alerts_off_row.dart';
import '../../ui/money.dart';
import '../trips/trip_text.dart';
import 'home_mon.dart';

/// The state of the Home tab: the access status, the 3 period summaries and the category names.
class HomeViewModel extends ChangeNotifier with LoadErrors {
  HomeViewModel(this._s) {
    _watchPeriods();
    _subs.add(
      _s.categories.watchAll().listen((list) {
        _categoryNames = {for (final c in list) c.id: c.name};
        notifyListeners();
      }, onError: onLoadError),
    );
    _subs.add(
      _s.paymentChecks.watchVisible().listen((v) {
        _waitingCount = v.length;
        _waitingSpent = moneyList(
          sumByCurrency([
            for (final p in v)
              if (p.transactionType == TransactionType.withdraw &&
                  !p.directionUnclear)
                (p.currency, p.amount),
          ]),
        );
        notifyListeners();
      }, onError: onLoadError),
    );
    _subs.add(
      _s.subscriptions.watchSuggestions().listen((v) {
        _suggestionCount = v.length;
        notifyListeners();
      }, onError: onLoadError),
    );
    _subs.add(
      _s.people.watchPaybacks().listen((v) {
        _paybacks = v;
        notifyListeners();
      }, onError: onLoadError),
    );
    _subs.add(
      _s.subscriptions.watchTracked().listen((v) {
        _tracked = v;
        notifyListeners();
      }, onError: onLoadError),
    );
    _subs.add(
      _s.subscriptions.watchMarks().listen((v) {
        _marks = v;
        notifyListeners();
      }, onError: onLoadError),
    );
    _subs.add(
      _s.trips.watchSummaries().listen((v) {
        _trips = v;
        notifyListeners();
      }, onError: onLoadError),
    );
    // The settings notify after the payment apps picker saves.
    _s.settings.paymentAppsChosen.addListener(notifyListeners);
    _s.settings.paymentApps.addListener(notifyListeners);
    _subs.add(
      _s.expenses.watchHasAnyPayment().listen((v) {
        _hasAnyPayment = v;
        notifyListeners();
      }, onError: onLoadError),
    );
  }

  final AppServices _s;
  final List<StreamSubscription<Object?>> _subs = [];
  List<StreamSubscription<Object?>> _periodSubs = [];
  var _day = '';
  var _disposed = false;

  bool _isAccessGranted = false;
  PeriodSummary? _today;
  PeriodSummary? _week;
  PeriodSummary? _month;
  BudgetMonth? _budget;
  List<Expense> _lastWeekExpenses = const [];
  Map<String, String> _categoryNames = const {};
  bool _hasAnyPayment = true;
  int _waitingCount = 0;
  String _waitingSpent = '';
  List<TripSummary> _trips = const [];
  int _suggestionCount = 0;
  List<PaybackQuestion> _paybacks = const [];
  List<TrackedSubscription> _tracked = const [];
  SubscriptionMarks _marks = SubscriptionMarks.none;

  bool _alertsOff = false;

  bool get isAccessGranted => _isAccessGranted;

  /// True when Android blocks Koban's own notifications.
  bool get alertsOff => _alertsOff;
  PeriodSummary? get today => _today;
  PeriodSummary? get week => _week;
  PeriodSummary? get month => _month;

  /// The budget limits of this month. Null until the first read.
  BudgetMonth? get budget => _budget;

  /// The title of Home: today's date in Malaysia.
  String get title => dateTitle(_s.now());
  Map<String, String> get categoryNames => _categoryNames;

  /// The Monday of this week, local midnight, for the day of the clock.
  DateTime get weekStart => DateTime.fromMillisecondsSinceEpoch(
    PeriodCalculator.range(SpendingPeriod.week, anchor: _s.now()).$1,
  );

  /// 0 for Monday to 6 for Sunday.
  int get todayIndex => _s.now().weekday - DateTime.monday;

  /// What was spent last week from Monday to the same weekday as today.
  Decimal get lastWeekSoFar => spentPerDay(
    _lastWeekExpenses,
    DateTime(weekStart.year, weekStart.month, weekStart.day - 7),
  ).take(todayIndex + 1).fold(Decimal.zero, (a, b) => a + b);

  /// The trip that is on today. Home shows it in place of the month card. Null on every other day.
  TripSummary? get activeTrip {
    final now = _s.now().millisecondsSinceEpoch;
    return _trips.where((t) => t.trip.covers(now)).firstOrNull;
  }

  /// What the trip that is on cost today, in ringgit.
  Decimal get tripSpentToday {
    final (start, end) = PeriodCalculator.range(
      SpendingPeriod.day,
      anchor: _s.now(),
    );
    return activeTrip?.between(start, end).total ?? Decimal.zero;
  }

  String? get _tripLine {
    final t = activeTrip;
    if (t == null) return null;
    if (t.total == Decimal.zero) return 'Have a good trip.';
    final perDay = (t.total / Decimal.fromInt(t.trip.dayNumber(_s.now())))
        .toDecimal(scaleOnInfinitePrecision: 4);
    return '${t.trip.name} costs ${rm(perDay)} a day.';
  }

  /// Mon's face and line for the band.
  MonSay get monSay => homeMon(
    trackingOn: _isAccessGranted,
    listensToNoApp: listensToNoApp,
    waitingCount: _waitingCount,
    hasAnyPayment: _hasAnyPayment,
    weekSpent: _week?.total ?? Decimal.zero,
    lastWeekSoFar: lastWeekSoFar,
    tripLine: _tripLine,
  );

  /// Waiting payments. Home shows a row when there is one or more.
  int get waitingCount => _waitingCount;

  /// Shops that look like a subscription and wait for an answer in Check payments.
  int get suggestionCount => _suggestionCount;

  /// The questions about money paid back that wait for an answer in Check payments.
  List<PaybackQuestion> get paybacks => _paybacks;

  /// The subscriptions that need the owner now, the most urgent first. Empty most days.
  List<SubscriptionAlert> get subscriptionAlertList =>
      subscriptionAlerts(_tracked, nowMs: _s.now().millisecondsSinceEpoch);

  /// How often the shop of [e] charges when it is a tracked or cancelled subscription, else null.
  SubscriptionPeriod? subscriptionOf(Expense e) =>
      _marks.of(e.merchant)?.period;

  /// The sum of the waiting payments that are Spent, such as "Rp 22.200 and RM 17.90".
  /// Empty when none is known to be Spent.
  String get waitingSpent => _waitingSpent;

  /// True when the owner chose the payment apps and chose none.
  bool get listensToNoApp =>
      _s.settings.paymentAppsChosen.value &&
      _s.settings.paymentApps.value.isEmpty;

  /// True while loading, so the first-payment card stays hidden until the database answers.
  bool get hasAnyPayment => _hasAnyPayment;

  /// True when the 0.1.1 import failed at this app start.
  bool get importFailed => _s.importResult is ImportFailed;

  String _dayStamp() {
    final n = _s.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  /// Starts the 3 period streams and the budget stream for the day of the clock. A new day moves the ranges on.
  void _watchPeriods() {
    for (final sub in _periodSubs) {
      sub.cancel();
    }
    _day = _dayStamp();
    final (weekStart, _) = PeriodCalculator.range(
      SpendingPeriod.week,
      anchor: _s.now(),
    );
    final lastStart = DateTime.fromMillisecondsSinceEpoch(weekStart);
    final lastWeekStart = DateTime(
      lastStart.year,
      lastStart.month,
      lastStart.day - 7,
    ).millisecondsSinceEpoch;
    _periodSubs = [
      _s.expenses.watchInRange(lastWeekStart, weekStart).listen((v) {
        _lastWeekExpenses = v;
        notifyListeners();
      }, onError: onLoadError),
      _s.expenses.watchPeriodSummary(SpendingPeriod.day).listen((v) {
        _today = v;
        notifyListeners();
      }, onError: onLoadError),
      _s.expenses.watchPeriodSummary(SpendingPeriod.week).listen((v) {
        _week = v;
        notifyListeners();
      }, onError: onLoadError),
      _s.expenses.watchPeriodSummary(SpendingPeriod.month).listen((v) {
        _month = v;
        notifyListeners();
      }, onError: onLoadError),
      // The budget stream does not re-emit at the turn of the month. A new day starts it again.
      _s.budgets.watchMonth().listen((v) {
        _budget = v;
        notifyListeners();
      }, onError: onLoadError),
    ];
  }

  /// Reads the access status again and moves the day on. The screen calls it at the start and at each resume.
  Future<void> refresh() async {
    // The day moves first: a failed platform call must not freeze it.
    if (_dayStamp() != _day) _watchPeriods();
    final bool granted;
    final bool alertsOff;
    try {
      granted = await _s.listener.isAccessGranted();
      alertsOff = await alertsBlocked(_s.device);
    } catch (e) {
      // The screen calls refresh without a wait. A failed platform call keeps the last values.
      debugPrint('Koban: Home refresh failed (${e.runtimeType})');
      return;
    }
    if (_disposed) return;
    _isAccessGranted = granted;
    _alertsOff = alertsOff;
    notifyListeners();
  }

  /// Asks for the notification permission, then reads it again.
  Future<void> askForAlerts() async {
    await turnOnAlerts(_s.device);
    await refresh();
  }

  /// Points the Activity tab at the current month, with the current week when [withWeek],
  /// filtered to [categoryFilter] when one is given.
  void selectActivity({required bool withWeek, String? categoryFilter}) {
    final n = _s.now();
    // A week chip starts on the 1st when the week began in the month before.
    final weekStart = withWeek
        ? math.max(
            PeriodCalculator.range(SpendingPeriod.week, anchor: n).$1,
            PeriodCalculator.rangeForMonth(n.year, n.month - 1).$1,
          )
        : null;
    _s.activitySelection.show(
      YearMonth(n.year, n.month),
      weekStart: weekStart,
      categoryFilter: categoryFilter,
    );
  }

  Future<void> openNotificationSettings() => _s.listener.openAccessSettings();

  @override
  void dispose() {
    _disposed = true;
    _s.settings.paymentAppsChosen.removeListener(notifyListeners);
    _s.settings.paymentApps.removeListener(notifyListeners);
    for (final sub in [..._subs, ..._periodSubs]) {
      sub.cancel();
    }
    super.dispose();
  }
}
