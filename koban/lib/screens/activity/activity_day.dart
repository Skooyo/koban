import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../data/database.dart';
import '../../data/user_error.dart';
import '../../rules/amount_formatter.dart';
import '../../rules/periods.dart';
import '../../rules/types.dart';
import '../../theme/koban_theme.dart';
import '../../theme/tokens.dart';
import '../../ui/category_donut.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';

/// The calendar day of [t], as a UTC DateTime at 00:00 (as in [GroupPeriodMath]).
DateTime dateOf(DateTime t) => DateTime.utc(t.year, t.month, t.day);

DateTime _monday(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day - (d.weekday - DateTime.monday));

DateTime _lastOfMonth(DateTime d) => DateTime.utc(d.year, d.month + 1, 0);

int _localMs(DateTime d) =>
    DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;

DateTime _dayOf(Expense e) =>
    dateOf(DateTime.fromMillisecondsSinceEpoch(e.notificationPostTime));

/// Spent on each day, by category id (null is uncategorized). Money received is left out.
Map<DateTime, Map<String?, Decimal>> spentByDay(List<Expense> expenses) {
  final out = <DateTime, Map<String?, Decimal>>{};
  for (final e in expenses) {
    if (e.transactionType != TransactionType.withdraw) continue;
    final amount = e.countedAmount ?? e.amount;
    out
        .putIfAbsent(_dayOf(e), () => {})
        .update(e.categoryId, (v) => v + amount, ifAbsent: () => amount);
  }
  return out;
}

Decimal _sum(Iterable<Decimal> values) =>
    values.fold(Decimal.zero, (a, b) => a + b);

/// The Day view of Activity: one day, the bars of its week or month by category, and its payments.
/// The day and the category filter live in [ActivitySelection]. The zoom lives here.
class ActivityDayModel extends ChangeNotifier with LoadErrors {
  ActivityDayModel(this._s) {
    _s.activitySelection.addListener(_onSelection);
    _follow();
  }

  final AppServices _s;
  StreamSubscription<List<Expense>>? _sub;
  (int, int)? _span;
  List<Expense>? _expenses;
  Map<DateTime, Map<String?, Decimal>> _spent = const {};
  var _monthZoom = false;

  DateTime get today => dateOf(_s.now());

  /// The chosen day. Never after today.
  DateTime get day {
    final d = _s.activitySelection.value.day;
    final t = today;
    return d == null || d.isAfter(t) ? t : d;
  }

  String? get filter => _s.activitySelection.value.categoryFilter;

  /// The category id of the filter: null is uncategorized.
  String? get _filterId => filter == uncategorizedFilter ? null : filter;

  bool get monthZoom => _monthZoom;
  bool get loading => _expenses == null && loadError == null;

  void _onSelection() {
    _follow();
    notifyListeners();
  }

  /// Watches the month of the chosen day, widened to whole weeks, so the week of the 1st has its days of the month before.
  // ponytail: a day left on "today" does not move to a new month at midnight until the selection changes. Upgrade: a midnight timer.
  void _follow() {
    final d = day;
    final start = _monday(DateTime.utc(d.year, d.month, 1));
    final end = _monday(_lastOfMonth(d)).add(const Duration(days: 7));
    final span = (_localMs(start), _localMs(end));
    if (span == _span) return;
    _span = span;
    _sub?.cancel();
    _expenses = null;
    _sub = _s.expenses.watchInRange(span.$1, span.$2).listen((list) {
      _expenses = list;
      _spent = spentByDay(list);
      notifyListeners();
    }, onError: onLoadError);
  }

  /// Spent on [d] by category, after the category filter unless [all].
  Map<String?, Decimal> spentOn(DateTime d, {bool all = false}) {
    final byCategory = _spent[d] ?? const <String?, Decimal>{};
    if (all || filter == null) return byCategory;
    final id = _filterId;
    return {id: ?byCategory[id]};
  }

  Decimal totalOn(DateTime d, {bool all = false}) =>
      _sum(spentOn(d, all: all).values);

  /// Money received on the chosen day.
  Decimal get received => _sum([
    for (final e in _expenses ?? const <Expense>[])
      if (e.transactionType == TransactionType.receive && _dayOf(e) == day)
        e.amount,
  ]);

  /// The days of the bars: Monday to Sunday of the chosen day, or its whole month.
  List<DateTime> get columns {
    final d = day;
    if (_monthZoom) {
      return [
        for (var i = 1; i <= _lastOfMonth(d).day; i++)
          DateTime.utc(d.year, d.month, i),
      ];
    }
    final m = _monday(d);
    return [for (var i = 0; i < 7; i++) m.add(Duration(days: i))];
  }

  /// Spent per day in the month of the chosen day, from the 1st to today (or the month end).
  Decimal get dailyAverage {
    final d = day;
    final t = today;
    final days = d.year == t.year && d.month == t.month
        ? t.day
        : _lastOfMonth(d).day;
    final total = _sum([
      for (var i = 1; i <= days; i++)
        totalOn(DateTime.utc(d.year, d.month, i), all: true),
    ]);
    return (total / Decimal.fromInt(days)).toDecimal(
      scaleOnInfinitePrecision: 2,
    );
  }

  /// The categories spent on in the days of the bars, biggest first. A chosen filter stays in the list.
  List<String?> get categories {
    final sums = <String?, Decimal>{};
    for (final d in columns) {
      for (final MapEntry(:key, :value) in spentOn(d, all: true).entries) {
        sums.update(key, (v) => v + value, ifAbsent: () => value);
      }
    }
    final ids = sums.keys.toList()
      ..sort((a, b) => sums[b]!.compareTo(sums[a]!));
    if (filter != null && !ids.contains(_filterId)) ids.add(_filterId);
    return ids;
  }

  /// The payments of the chosen day, after the category filter. Newest first.
  List<Expense> get dayExpenses => [
    for (final e in _expenses ?? const <Expense>[])
      if (_dayOf(e) == day && matchesCategory(e, filter)) e,
  ];

  bool get canGoNextDay => day.isBefore(today);

  bool get canGoNextRange {
    final d = day;
    final next = _monthZoom
        ? DateTime.utc(d.year, d.month + 1, 1)
        : _monday(d).add(const Duration(days: 7));
    return !next.isAfter(today);
  }

  void _go(DateTime d) {
    final t = today;
    _s.activitySelection.setDay(d.isAfter(t) ? t : d);
  }

  void stepDay(int n) => _go(day.add(Duration(days: n)));

  /// One week, or one month in the month zoom, back (-1) or on (1). The day keeps its weekday or date.
  void stepRange(int n) {
    final d = day;
    if (!_monthZoom) return _go(d.add(Duration(days: 7 * n)));
    final last = DateTime.utc(d.year, d.month + n + 1, 0).day;
    _go(DateTime.utc(d.year, d.month + n, d.day > last ? last : d.day));
  }

  /// Picks [d]. From the month zoom it also zooms into the week of [d].
  void pickDay(DateTime d) {
    if (d.isAfter(today)) return;
    _monthZoom = false;
    _s.activitySelection.setDay(d);
    notifyListeners();
  }

  void setMonthZoom(bool on) {
    if (on == _monthZoom) return;
    _monthZoom = on;
    notifyListeners();
  }

  void setFilter(String? filter) =>
      _s.activitySelection.setCategoryFilter(filter);

  @override
  void dispose() {
    _s.activitySelection.removeListener(_onSelection);
    _sub?.cancel();
    super.dispose();
  }
}

final _dayTitle = DateFormat('EEE, d MMM', 'en_US');
final _dayTitleYear = DateFormat('EEE, d MMM yyyy', 'en_US');
final _spokenDay = DateFormat('EEEE d MMMM', 'en_US');
const _initials = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

/// "Today, Tue 17 Nov", "Yesterday, Mon 16 Nov" or "Sun, 15 Nov". Another year adds the year.
String dayTitle(DateTime d, DateTime today) {
  final local = DateTime(d.year, d.month, d.day);
  if (d == today) {
    return 'Today, ${_dayTitle.format(local).replaceFirst(',', '')}';
  }
  if (d == today.subtract(const Duration(days: 1))) {
    return 'Yesterday, ${_dayTitle.format(local).replaceFirst(',', '')}';
  }
  return (d.year == today.year ? _dayTitle : _dayTitleYear).format(local);
}

/// The card of the Day view: the day with its total, the bars of its week or month, and the category chips.
class ActivityDayCard extends StatelessWidget {
  const ActivityDayCard({
    super.key,
    required this.model,
    required this.categoryName,
  });

  final ActivityDayModel model;
  final String Function(String?) categoryName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final day = model.day;
    final today = model.today;
    final filter = model.filter;
    final filterName = filter == null
        ? null
        : categoryName(filter == uncategorizedFilter ? null : filter);
    final total = model.totalOn(day);
    final all = model.totalOn(day, all: true);
    final average = model.dailyAverage;
    final compare = filterName != null
        ? 'Out of ${rm(all)} that day'
        : all == Decimal.zero
        ? 'No spending on this day'
        : (all - average).abs() < Decimal.one
        ? 'About your daily average this month'
        : '${rm((all - average).abs())} ${all < average ? 'below' : 'above'} your daily average';
    final received = model.received;
    final cols = model.columns;
    final range = model.monthZoom
        ? MonthNav.label(YearMonth(day.year, day.month))
        : PeriodCalculator.weekLabel(
            _localMs(cols.first),
            _localMs(cols.last.add(const Duration(days: 1))),
          );
    final rangeTotal = _sum([for (final d in cols) model.totalOn(d)]);
    final current = model.monthZoom
        ? day.year == today.year && day.month == today.month
        : _monday(day) == _monday(today);
    final rangeName = model.monthZoom
        ? (current
              ? '${DateFormat('MMMM', 'en_US').format(DateTime(day.year, day.month))} so far'
              : range)
        : (current ? 'This week so far' : 'That week');
    final unit = model.monthZoom ? 'month' : 'week';

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(KobanRadius.r24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => model.stepDay(-1),
                color: scheme.onSurface,
                tooltip: 'Day before',
                icon: const Icon(Icons.keyboard_arrow_left),
              ),
              Expanded(
                child: Text(
                  dayTitle(day, today),
                  textAlign: TextAlign.center,
                  style: weighted(theme.textTheme.titleMedium!, 700),
                ),
              ),
              IconButton(
                onPressed: model.canGoNextDay ? () => model.stepDay(1) : null,
                color: scheme.onSurface,
                tooltip: 'Day after',
                icon: const Icon(Icons.keyboard_arrow_right),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  filterName == null ? 'Spent' : 'Spent on $filterName',
                  style: muted,
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: MoneyText(
                    rm(total),
                    style: theme.textTheme.displayMedium,
                    color: scheme.onSurface,
                  ),
                ),
                Text(compare, style: tabular(muted)),
                if (filterName == null && received > Decimal.zero)
                  MoneyText(
                    '+ ${rm(received)} received',
                    style: theme.textTheme.bodyMedium,
                    color: MoneyColors.of(context).received,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  filterName == null ? 'Spending by day' : '$filterName by day',
                  style: weighted(theme.textTheme.titleSmall!, 700),
                ),
              ),
              IntrinsicWidth(
                child: SegmentedControl(
                  labels: const ['Week', 'Month'],
                  selectedIndex: model.monthZoom ? 1 : 0,
                  onPick: (i) => model.setMonthZoom(i == 1),
                ),
              ),
            ],
          ),
          Row(
            children: [
              IconButton(
                onPressed: () => model.stepRange(-1),
                color: scheme.onSurface,
                tooltip: 'Previous $unit',
                icon: const Icon(Icons.keyboard_arrow_left),
              ),
              Expanded(
                child: Text(range, textAlign: TextAlign.center, style: muted),
              ),
              IconButton(
                onPressed: model.canGoNextRange
                    ? () => model.stepRange(1)
                    : null,
                color: scheme.onSurface,
                tooltip: 'Next $unit',
                icon: const Icon(Icons.keyboard_arrow_right),
              ),
            ],
          ),
          _Bars(model: model, order: model.categories),
          if (model.monthZoom)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4),
              child: Text('Tap a day to see its week.', style: muted),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('All'),
                showCheckmark: false,
                selected: filter == null,
                onSelected: (_) => model.setFilter(null),
              ),
              for (final id in model.categories)
                Builder(
                  builder: (context) {
                    final key = id ?? uncategorizedFilter;
                    final on = filter == key;
                    return ChoiceChip(
                      avatar: CategoryDot(categoryColor(context, id), size: 10),
                      label: Text(categoryName(id)),
                      showCheckmark: false,
                      selected: on,
                      onSelected: (_) => model.setFilter(on ? null : key),
                    );
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    filterName == null
                        ? rangeName
                        : '$filterName, ${rangeName[0].toLowerCase()}${rangeName.substring(1)}',
                    style: muted,
                  ),
                ),
                MoneyAmount(
                  amount: rangeTotal,
                  style: weighted(theme.textTheme.titleSmall!, 700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One bar for each day, split by category, biggest category at the bottom. The chosen day is gold-soft.
class _Bars extends StatelessWidget {
  const _Bars({required this.model, required this.order});

  final ActivityDayModel model;
  final List<String?> order;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final month = model.monthZoom;
    final cols = model.columns;
    final day = model.day;
    final today = model.today;
    final totals = [for (final d in cols) model.totalOn(d)];
    final top = totals.fold(Decimal.zero, (a, b) => b > a ? b : a);
    return SizedBox(
      height: month ? 132 : 156,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < cols.length; i++)
            Expanded(
              child: Builder(
                builder: (context) {
                  final d = cols[i];
                  final total = totals[i];
                  final on = d == day;
                  final future = d.isAfter(today);
                  final parts = model.spentOn(d);
                  // The share of the tallest bar. The bar takes it of the room the labels leave.
                  final share = total == Decimal.zero || top == Decimal.zero
                      ? 0.0
                      : (total / top).toDouble();
                  final label = month
                      ? (d.weekday == DateTime.monday ? '${d.day}' : '')
                      : '${d.day}';
                  return Semantics(
                    button: !future,
                    selected: on,
                    excludeSemantics: true,
                    label:
                        '${_spokenDay.format(DateTime(d.year, d.month, d.day))}, ${future ? 'not yet' : rm(total)}',
                    onTapHint: month ? 'Show this week' : 'Show this day',
                    onTap: future ? null : () => model.pickDay(d),
                    child: Material(
                      color: on ? scheme.primaryContainer : Colors.transparent,
                      borderRadius: BorderRadius.circular(month ? 4 : 14),
                      // A month column is thinner than its date, so the date may spill over.
                      clipBehavior: month ? Clip.none : Clip.antiAlias,
                      child: InkWell(
                        onTap: future ? null : () => model.pickDay(d),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            month ? 1 : 2,
                            0,
                            month ? 1 : 2,
                            6,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (!month)
                                Text(
                                  on && total > Decimal.zero
                                      ? AmountFormatter.formatGrouped(total)
                                      : '',
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.visible,
                                  style: tabular(
                                    weighted(theme.textTheme.labelSmall!, 800),
                                  ).copyWith(color: scheme.onPrimaryContainer),
                                ),
                              const SizedBox(height: 4),
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, box) => Align(
                                    alignment: Alignment.bottomCenter,
                                    child: _Stack(
                                      width: month ? double.infinity : 28,
                                      height: share == 0
                                          ? 4
                                          : 6 + (box.maxHeight - 6) * share,
                                      radius: month ? 3 : 6,
                                      parts: [
                                        for (final id in order)
                                          if (parts[id] case final v?)
                                            (categoryColor(context, id), v),
                                      ],
                                      empty: future
                                          ? Colors.transparent
                                          : scheme.surfaceContainerHigh,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                label,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.visible,
                                style:
                                    tabular(
                                      weighted(
                                        theme.textTheme.labelMedium!,
                                        on ? 800 : 600,
                                      ),
                                    ).copyWith(
                                      color: on
                                          ? scheme.onSurface
                                          : scheme.onSurfaceVariant,
                                    ),
                              ),
                              if (!month)
                                Text(
                                  d == today ? 'Today' : _initials[i],
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.visible,
                                  style:
                                      weighted(
                                        theme.textTheme.labelSmall!,
                                        d == today ? 800 : 500,
                                      ).copyWith(
                                        color: d == today
                                            ? scheme.onSurface
                                            : scheme.onSurfaceVariant,
                                      ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// A bar of [height] split into [parts], the first at the bottom. With no parts it is a thin [empty] line.
class _Stack extends StatelessWidget {
  const _Stack({
    required this.width,
    required this.height,
    required this.radius,
    required this.parts,
    required this.empty,
  });

  final double width;
  final double height;
  final double radius;
  final List<(Color, Decimal)> parts;
  final Color empty;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: parts.isEmpty
            ? ColoredBox(color: empty)
            : Column(
                verticalDirection: VerticalDirection.up,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (color, amount) in parts)
                    Expanded(
                      // Flex in cents, so each part is as tall as its share.
                      flex: (amount * Decimal.fromInt(100))
                          .toBigInt()
                          .toInt()
                          .clamp(1, 1 << 30),
                      child: ColoredBox(color: color),
                    ),
                ],
              ),
      ),
    );
  }
}
