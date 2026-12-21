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

  /// The chosen day in ms, from its local midnight up to the next.
  int get startMs => _localMs(day);
  int get endMs => _localMs(day.add(const Duration(days: 1)));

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

  /// Picks [d]. The zoom stays as it is.
  void pickDay(DateTime d) {
    if (d.isAfter(today)) return;
    _s.activitySelection.setDay(d);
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
          if (model.monthZoom)
            _Calendar(model: model)
          else
            _Bars(model: model, order: model.categories),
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

/// One bar for each day of the week, split by category, biggest category at the bottom. The chosen day is gold-soft.
class _Bars extends StatelessWidget {
  const _Bars({required this.model, required this.order});

  final ActivityDayModel model;
  final List<String?> order;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cols = model.columns;
    final day = model.day;
    final today = model.today;
    final totals = [for (final d in cols) model.totalOn(d)];
    final top = totals.fold(Decimal.zero, (a, b) => b > a ? b : a);
    return SizedBox(
      height: 156,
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
                  return Semantics(
                    button: !future,
                    selected: on,
                    excludeSemantics: true,
                    label:
                        '${_spokenDay.format(DateTime(d.year, d.month, d.day))}, ${future ? 'not yet' : rm(total)}',
                    onTapHint: 'Show this day',
                    onTap: future ? null : () => model.pickDay(d),
                    child: Material(
                      color: on ? scheme.primaryContainer : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: future ? null : () => model.pickDay(d),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(2, 0, 2, 6),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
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
                                      width: 28,
                                      height: share == 0
                                          ? 4
                                          : 6 + (box.maxHeight - 6) * share,
                                      radius: 6,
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
                                '${d.day}',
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

/// The month of the chosen day as a calendar, Monday first. Each day shows what it spent,
/// in whole ringgit, on a gold shade: the darker, the more of the month's biggest day.
class _Calendar extends StatelessWidget {
  const _Calendar({required this.model});

  final ActivityDayModel model;

  static final _whole = NumberFormat('#,##0', 'en_US');
  static const _alphas = [0.3, 0.62, 1.0];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final gold = MoneyColors.of(context).gold;
    final muted = theme.textTheme.bodySmall!.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final days = model.columns;
    final day = model.day;
    final today = model.today;
    final totals = [for (final d in days) model.totalOn(d)];
    final top = totals.fold(Decimal.zero, (a, b) => b > a ? b : a);
    Color shade(Decimal total) {
      if (total == Decimal.zero || top == Decimal.zero) {
        return scheme.surfaceContainerHigh;
      }
      final share = (total / top).toDouble();
      return gold.withValues(
        alpha: _alphas[share < 1 / 3 ? 0 : (share < 2 / 3 ? 1 : 2)],
      );
    }

    // Text on a shade: dark ink on a light shade, light ink on a dark one, in both themes.
    Color inkOn(Color shade) =>
        ThemeData.estimateBrightnessForColor(
              Color.alphaBlend(shade, scheme.surfaceContainer),
            ) ==
            Brightness.light
        ? Color(KobanColors.light.ink)
        : Color(KobanColors.dark.ink);

    Widget cell(DateTime d, Decimal total) {
      final on = d == day;
      final future = d.isAfter(today);
      final fill = future ? Colors.transparent : shade(total);
      final ink = future ? scheme.onSurfaceVariant : inkOn(fill);
      return Semantics(
        button: !future,
        selected: on,
        excludeSemantics: true,
        label:
            '${_spokenDay.format(DateTime(d.year, d.month, d.day))}, ${future ? 'not yet' : rm(total)}',
        onTapHint: 'Show this day',
        onTap: future ? null : () => model.pickDay(d),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: future ? null : () => model.pickDay(d),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Ink(
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(10),
                  border: on
                      ? Border.all(color: scheme.onSurface, width: 2)
                      : null,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${d.day}',
                        style:
                            tabular(
                              weighted(
                                theme.textTheme.labelMedium!,
                                d == today ? 800 : 600,
                              ),
                            ).copyWith(
                              color: ink,
                              decoration: d == today
                                  ? TextDecoration.underline
                                  : null,
                              decorationColor: ink,
                            ),
                      ),
                      Text(
                        future
                            ? ''
                            : total == Decimal.zero
                            ? '–'
                            : _whole.format(total.round().toBigInt().toInt()),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        style: tabular(
                          weighted(theme.textTheme.labelSmall!, 600),
                        ).copyWith(color: ink),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Blank cells before the 1st and after the last day, so each row is Monday to Sunday.
    final slots = <Widget>[
      for (var i = 1; i < days.first.weekday; i++) const SizedBox.shrink(),
      for (var i = 0; i < days.length; i++) cell(days[i], totals[i]),
    ];
    while (slots.length % 7 != 0) {
      slots.add(const SizedBox.shrink());
    }
    Widget swatch(Color c) => Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(4),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              for (final w in _initials)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      w,
                      textAlign: TextAlign.center,
                      style: weighted(
                        theme.textTheme.labelMedium!,
                        700,
                      ).copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
            ],
          ),
        ),
        for (var r = 0; r < slots.length; r += 7)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final s in slots.sublist(r, r + 7)) Expanded(child: s),
            ],
          ),
        const SizedBox(height: 8),
        Semantics(
          label: 'A darker gold day spent more',
          excludeSemantics: true,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 6,
            children: [
              Text('Less', style: muted),
              swatch(scheme.surfaceContainerHigh),
              for (final a in _alphas) swatch(gold.withValues(alpha: a)),
              Text('More', style: muted),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4, left: 4),
          child: Text(
            'Tap a day to see its payments.',
            style: theme.textTheme.bodyMedium!.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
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
