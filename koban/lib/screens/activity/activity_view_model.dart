import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart' hide Category;

import '../../app/app_services.dart';
import '../../data/budget_repository.dart';
import '../../data/activity_selection.dart';
import '../../data/category_repository.dart';
import '../../data/database.dart';
import '../../data/subscription_overview.dart';
import '../../data/subscription_repository.dart';
import '../../data/summaries.dart';
import '../../data/trip_repository.dart';
import '../../data/user_error.dart';
import '../../rules/periods.dart';
import '../../rules/subscription_rules.dart';
import '../../rules/types.dart';
import '../../ui/category_donut.dart';

/// What the Activity tab shows. A port of `ActivityUiState`.
@immutable
class ActivityUiState {
  ActivityUiState({
    required this.month,
    this.canGoNext = false,
    Decimal? monthTotal,
    Decimal? monthReceived,
    this.weeks = const [],
    this.selectedWeek,
    this.expenses = const [],
    this.slices = const [],
    this.breakdown = const [],
    this.categoryNames = const {},
    this.categoryFilter,
    this.query = '',
    this.showAll = false,
  }) : monthTotal = monthTotal ?? Decimal.zero,
       monthReceived = monthReceived ?? Decimal.zero;

  final YearMonth month;
  final bool canGoNext;
  final Decimal monthTotal;
  final Decimal monthReceived;
  final List<WeekSummary> weeks;

  /// The start of the chosen week, in ms. Null shows the whole month.
  final int? selectedWeek;
  final List<Expense> expenses;
  final List<DonutSlice> slices;
  final List<CategoryBreakdown> breakdown;
  final Map<String, String> categoryNames;
  final String? categoryFilter;

  /// The search text. The list shows payments whose shop or note holds it.
  final String query;
  final bool showAll;
}

/// True when [e] has [query] in its shop or its note. Case does not matter. A blank query matches all.
bool matchesSearch(Expense e, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return (e.merchant ?? '').toLowerCase().contains(q) ||
      (e.notes ?? '').toLowerCase().contains(q);
}

/// How many payments the view shows now, and what they add up to (spent only).
class ActivitySummary {
  const ActivitySummary(this.count, this.total);

  final int count;
  final Decimal total;
}

/// One month of the All view: its spent total (as the Month view total)
/// and its payments after the category filter.
class ActivityMonthGroup {
  const ActivityMonthGroup(
    this.month,
    this.total,
    this.received,
    this.expenses,
  );

  final YearMonth month;
  final Decimal total;
  final Decimal received;
  final List<Expense> expenses;
}

/// Spent in total and per category over the range the filter sheet shows.
class FilterTotals {
  FilterTotals([Decimal? total, this.breakdown = const []])
    : total = total ?? Decimal.zero;

  final Decimal total;
  final List<CategoryBreakdown> breakdown;
}

/// The payments, the totals, the weeks and the ring of one month (or week), before the category filter.
class _MonthData {
  const _MonthData(
    this.month,
    this.total,
    this.received,
    this.weeks,
    this.selectedWeek,
    this.expenses,
    this.breakdown,
  );

  final YearMonth month;
  final Decimal total;
  final Decimal received;
  final List<WeekSummary> weeks;
  final int? selectedWeek;
  final List<Expense> expenses;
  final List<CategoryBreakdown> breakdown;
}

/// The end of the all-time range. It is the largest 64-bit integer.
const _forever = 0x7fffffffffffffff;

/// The state of the Activity tab. A port of `ActivityViewModel.kt`.
/// The month, the week, the category filter and the All view live in [ActivitySelection].
class ActivityViewModel extends ChangeNotifier with LoadErrors {
  ActivityViewModel(this._s) {
    _watched = _s.activitySelection.value;
    _s.activitySelection.addListener(_onSelection);
    _watchMonth();
    _watchBudget();
    if (_watched.showAll) _watchAllTime();
    _subs.add(
      _s.categories.watchAll().listen((list) {
        _categories = list;
        notifyListeners();
      }, onError: onLoadError),
    );
    _subs.add(
      _s.trips.watchSummaries().listen((v) {
        _trips = v;
        notifyListeners();
      }, onError: onLoadError),
    );
    _subs.add(
      _s.subscriptions.watchTracked().listen((rows) {
        _subscriptions = SubscriptionOverview(rows);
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
      _s.expenses.watchMonthlySummaries().listen((list) {
        _monthly = list;
        _rebuildAll();
        notifyListeners();
      }, onError: onLoadError),
    );
    _subs.add(
      _s.expenses.watchAllActive().listen((list) {
        _allActive = list;
        _rebuildAll();
        notifyListeners();
      }, onError: onLoadError),
    );
  }

  final AppServices _s;
  final List<StreamSubscription<Object?>> _subs = [];
  List<StreamSubscription<Object?>> _monthSubs = [];
  List<StreamSubscription<Object?>> _allTimeSubs = [];
  StreamSubscription<BudgetMonth>? _budgetSub;
  BudgetMonth? _budget;
  late Selection _watched;
  var _generation = 0;
  _MonthData? _data;
  List<Category> _categories = const [];
  SubscriptionOverview _subscriptions = SubscriptionOverview(const []);
  List<TripSummary> _trips = const [];
  SubscriptionMarks _marks = SubscriptionMarks.none;
  String _query = '';
  List<MonthSummary>? _monthly;
  List<Expense>? _allActive;
  List<ActivityMonthGroup>? _allMonths;
  Decimal? _allTimeTotal;
  List<CategoryBreakdown>? _allTimeBreakdown;

  List<Category> get categories => _categories;

  /// The subscriptions the owner decided about. The Month view shows a row when there is one.
  SubscriptionOverview get subscriptions => _subscriptions;

  /// The trips with payments from [start] up to [end], with only those payments. The totals of
  /// the period leave them out.
  List<TripSummary> tripsBetween(int start, int end) => [
    for (final t in _trips)
      if (t.between(start, end) case final part when part.expenses.isNotEmpty)
        part,
  ];

  /// The trips of the shown month, or of the chosen week.
  List<TripSummary> get shownTrips {
    final d = _data;
    if (d == null) return const [];
    final week = d.weeks.where((w) => w.startMs == d.selectedWeek).firstOrNull;
    final (start, end) = week == null
        ? PeriodCalculator.rangeForMonth(d.month.year, d.month.month - 1)
        : (week.startMs, week.endMs);
    return tripsBetween(start, end);
  }

  TripSummary? _tripSummaryOf(Expense e) => e.tripId == null
      ? null
      : _trips.where((t) => t.trip.id == e.tripId).firstOrNull;

  /// The trip that [e] counts in, or null for the month.
  Trip? tripOf(Expense e) => _tripSummaryOf(e)?.trip;

  /// How often the shop of [e] charges when it is a tracked or cancelled subscription, else null.
  SubscriptionPeriod? subscriptionOf(Expense e) =>
      _marks.of(e.merchant)?.period;

  String get query => _query;

  /// The payments that the list shows now, after the category filter and the search.
  List<Expense> get _shown {
    if (_s.activitySelection.value.showAll) {
      return [for (final g in _allMonths ?? const []) ...g.expenses];
    }
    return state.expenses;
  }

  /// The count and the spent total of the shown payments, or null when no filter and no search is on.
  ActivitySummary? get summary {
    if (_s.activitySelection.value.categoryFilter == null &&
        _query.trim().isEmpty) {
      return null;
    }
    final shown = _shown;
    var total = Decimal.zero;
    var count = 0;
    for (final e in shown) {
      if (e.transactionType == TransactionType.withdraw) {
        total += _tripSummaryOf(e)?.ringgitOf(e) ?? e.countedAmount ?? e.amount;
        count++;
      }
    }
    return ActivitySummary(count, total);
  }

  YearMonth get _currentMonth {
    final n = _s.now();
    return YearMonth(n.year, n.month);
  }

  /// The budget of each category for the shown month, by category id. Empty for a week: a budget is monthly.
  Map<String, CategoryBudget> get budgets {
    final b = _budget;
    if (b == null || _watched.weekStart != null) return const {};
    return {for (final item in b.items) item.category.id: item};
  }

  /// The names of the categories over their limit this month.
  List<String> get overBudget => [
    for (final item in _budget?.items ?? const <CategoryBudget>[])
      if (item.state == BudgetState.over) item.category.name,
  ];

  /// True until the Month view has its first data. A failed load ends it: the error row shows.
  bool get loading => _data == null && loadError == null;

  ActivityUiState get state {
    final sel = _s.activitySelection.value;
    final d = _data;
    final names = {for (final c in _categories) c.id: c.name};
    if (d == null) {
      return ActivityUiState(
        month: sel.month,
        categoryNames: names,
        categoryFilter: sel.categoryFilter,
        showAll: sel.showAll,
      );
    }
    return ActivityUiState(
      month: d.month,
      canGoNext: MonthNav.next(d.month, _currentMonth) != null,
      monthTotal: d.total,
      monthReceived: d.received,
      weeks: d.weeks,
      selectedWeek: d.selectedWeek,
      expenses: [
        for (final e in d.expenses)
          if (matchesCategory(e, sel.categoryFilter) &&
              matchesSearch(e, _query))
            e,
      ],
      slices: donutSlices(d.breakdown),
      breakdown: d.breakdown,
      categoryNames: names,
      categoryFilter: sel.categoryFilter,
      query: _query,
      showAll: sel.showAll,
    );
  }

  /// Every payment, newest first, split by month. Null while loading or in the Month view.
  List<ActivityMonthGroup>? get allMonths =>
      _s.activitySelection.value.showAll ? _allMonths : null;

  /// Totals for the filter sheet: the range of the ring (month or week) in the Month view, all time in the All view.
  FilterTotals get filterTotals {
    if (_s.activitySelection.value.showAll) {
      final total = _allTimeTotal;
      final breakdown = _allTimeBreakdown;
      return total == null || breakdown == null
          ? FilterTotals()
          : FilterTotals(total, breakdown);
    }
    final d = _data;
    return d == null ? FilterTotals() : FilterTotals(d.total, d.breakdown);
  }

  /// The months with payments, newest first, and the current month even when it is empty.
  List<MonthSummary> get sheetMonths {
    final months = _monthly ?? const <MonthSummary>[];
    final now = _currentMonth;
    if (months.any((m) => m.year == now.year && m.month0 == now.month - 1)) {
      return months;
    }
    final current = MonthSummary(
      year: now.year,
      month0: now.month - 1,
      label: MonthNav.label(now),
      total: Decimal.zero,
      received: Decimal.zero,
    );
    return [...months, current]
      ..sort((a, b) => (b.year * 12 + b.month0) - (a.year * 12 + a.month0));
  }

  void _onSelection() {
    final sel = _s.activitySelection.value;
    final old = _watched;
    _watched = sel;
    if (sel.month != old.month || sel.weekStart != old.weekStart) {
      _watchMonth();
    }
    // watchMonth does not follow the clock, so the stream starts again for each month.
    if (sel.month != old.month) _watchBudget();
    if (sel.showAll != old.showAll) {
      if (sel.showAll) {
        _watchAllTime();
      } else {
        _cancelAll(_allTimeSubs);
        _allTimeSubs = [];
        _allTimeTotal = null;
        _allTimeBreakdown = null;
      }
    }
    _rebuildAll();
    notifyListeners();
  }

  /// Starts the streams of the shown month. Until all of them answer, the old data stays.
  void _watchMonth() {
    _cancelAll(_monthSubs);
    final generation = ++_generation;
    final month = _watched.month;
    final year = month.year;
    final month0 = month.month - 1;
    final (monthStart, monthEnd) = PeriodCalculator.rangeForMonth(year, month0);
    final weekRanges = PeriodCalculator.weeksInMonth(year, month0);
    final week = _watched.weekStart == null
        ? null
        : weekRanges.where((w) => w.$1 == _watched.weekStart).firstOrNull;
    final (listStart, listEnd) = week ?? (monthStart, monthEnd);

    Decimal? total;
    Decimal? received;
    ({List<WeekSummary> weeks, List<Expense> expenses})? span;
    List<CategoryBreakdown>? breakdown;
    void emit() {
      if (generation != _generation) return;
      if (total == null || received == null || span == null) return;
      if (breakdown == null) return;
      _data = _MonthData(
        month,
        total!,
        received!,
        span!.weeks,
        week?.$1,
        span!.expenses,
        breakdown!,
      );
      notifyListeners();
    }

    // The header totals follow the list range: the whole month, or the chosen full week.
    final e = _s.expenses;
    _monthSubs = [
      e.watchTotalForRange(listStart, listEnd).listen((v) {
        total = v;
        emit();
      }, onError: onLoadError),
      e.watchReceivedForRange(listStart, listEnd).listen((v) {
        received = v;
        emit();
      }, onError: onLoadError),
      e
          .watchInRange(monthStart, monthEnd)
          .asyncMap((list) async {
            final weeks = await e.weekSummariesForMonth(year, month0);
            return (
              weeks: weeks,
              expenses: [
                for (final x in list)
                  if (x.notificationPostTime >= listStart &&
                      x.notificationPostTime < listEnd)
                    x,
              ],
            );
          })
          .listen((v) {
            span = v;
            emit();
          }, onError: onLoadError),
      e.watchCategoryBreakdown(listStart, listEnd).listen((v) {
        breakdown = v;
        emit();
      }, onError: onLoadError),
    ];
  }

  void _watchBudget() {
    _budgetSub?.cancel();
    _budget = null;
    _budgetSub = _s.budgets.watchMonth(_watched.month).listen((v) {
      _budget = v;
      notifyListeners();
    }, onError: onLoadError);
  }

  void _watchAllTime() {
    final e = _s.expenses;
    _allTimeSubs = [
      e.watchTotalForRange(0, _forever).listen((v) {
        _allTimeTotal = v;
        notifyListeners();
      }, onError: onLoadError),
      e.watchCategoryBreakdown(0, _forever).listen((v) {
        _allTimeBreakdown = v;
        notifyListeners();
      }, onError: onLoadError),
    ];
  }

  void _rebuildAll() {
    final expenses = _allActive;
    final months = _monthly;
    if (!_s.activitySelection.value.showAll ||
        expenses == null ||
        months == null) {
      _allMonths = null;
      return;
    }
    final filter = _s.activitySelection.value.categoryFilter;
    final byMonth = {
      for (final m in months) YearMonth(m.year, m.month0 + 1): m,
    };
    final groups = <YearMonth, List<Expense>>{};
    for (final x in expenses) {
      if (!matchesCategory(x, filter) || !matchesSearch(x, _query)) continue;
      final d = DateTime.fromMillisecondsSinceEpoch(x.notificationPostTime);
      groups.putIfAbsent(YearMonth(d.year, d.month), () => []).add(x);
    }
    _allMonths = [
      for (final MapEntry(:key, :value) in groups.entries)
        ActivityMonthGroup(
          key,
          byMonth[key]?.total ?? Decimal.zero,
          byMonth[key]?.received ?? Decimal.zero,
          value,
        ),
    ];
  }

  static void _cancelAll(List<StreamSubscription<Object?>> subs) {
    for (final sub in subs) {
      sub.cancel();
    }
  }

  // Stepping inside the tab keeps the category filter. Only the deep link of Home clears it.
  void previousMonth() {
    final sel = _s.activitySelection.value;
    _s.activitySelection.show(
      MonthNav.previous(sel.month),
      categoryFilter: sel.categoryFilter,
    );
  }

  void nextMonth() {
    final sel = _s.activitySelection.value;
    final next = MonthNav.next(sel.month, _currentMonth);
    if (next != null) {
      _s.activitySelection.show(next, categoryFilter: sel.categoryFilter);
    }
  }

  void pickMonth(YearMonth month) => _s.activitySelection.show(
    month,
    categoryFilter: _s.activitySelection.value.categoryFilter,
  );

  void toggleWeek(int weekStart) {
    final sel = _s.activitySelection.value;
    _s.activitySelection.show(
      sel.month,
      weekStart: sel.weekStart == weekStart ? null : weekStart,
      categoryFilter: sel.categoryFilter,
    );
  }

  void setCategoryFilter(String? filter) =>
      _s.activitySelection.setCategoryFilter(filter);

  /// Filters the list on the device. A blank text shows every payment.
  void setQuery(String text) {
    if (text == _query) return;
    _query = text;
    _rebuildAll();
    notifyListeners();
  }

  ActivityView get view => _s.activitySelection.value.view;

  void setView(ActivityView view) => _s.activitySelection.setView(view);

  String categoryNameFor(Expense e) {
    for (final c in _categories) {
      if (c.id == e.categoryId) return c.name;
    }
    return CategoryRepository.uncategorizedName;
  }

  @override
  void dispose() {
    _s.activitySelection.removeListener(_onSelection);
    _cancelAll(_subs);
    _cancelAll(_monthSubs);
    _cancelAll(_allTimeSubs);
    _budgetSub?.cancel();
    super.dispose();
  }
}
