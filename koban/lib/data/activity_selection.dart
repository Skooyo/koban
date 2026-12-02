import 'package:flutter/foundation.dart';

import '../rules/periods.dart';

/// The three views of the Activity tab.
enum ActivityView { day, month, all }

/// What the Activity tab shows: one day, a month, or all payments.
@immutable
class Selection {
  const Selection({
    required this.month,
    this.weekStart,
    this.categoryFilter,
    this.view = ActivityView.month,
    this.day,
  });

  final YearMonth month;
  final int? weekStart;
  final String? categoryFilter;
  final ActivityView view;

  /// The day of the Day view, as a UTC DateTime at 00:00. Null is today.
  final DateTime? day;

  bool get showAll => view == ActivityView.all;

  Selection _copy({
    ActivityView? view,
    DateTime? day,
    String? categoryFilter,
    bool clearFilter = false,
  }) => Selection(
    month: month,
    weekStart: weekStart,
    categoryFilter: clearFilter ? null : categoryFilter ?? this.categoryFilter,
    view: view ?? this.view,
    day: day ?? this.day,
  );

  @override
  bool operator ==(Object other) =>
      other is Selection &&
      other.month == month &&
      other.weekStart == weekStart &&
      other.categoryFilter == categoryFilter &&
      other.view == view &&
      other.day == day;

  @override
  int get hashCode => Object.hash(month, weekStart, categoryFilter, view, day);
}

/// The view, month (with an optional week), day and category filter of the Activity tab.
/// Home sets it. The Activity tab keeps it. A port of `ActivitySelection.kt`.
class ActivitySelection extends ValueNotifier<Selection> {
  ActivitySelection(YearMonth now)
    : super(Selection(month: now, view: ActivityView.day));

  /// Shows [month] and [weekStart] in the Month view. It clears the category filter unless one is given.
  void show(YearMonth month, {int? weekStart, String? categoryFilter}) {
    value = Selection(
      month: month,
      weekStart: weekStart,
      categoryFilter: categoryFilter,
      day: value.day,
    );
  }

  void setCategoryFilter(String? filter) =>
      value = value._copy(categoryFilter: filter, clearFilter: filter == null);

  void setView(ActivityView view) => value = value._copy(view: view);

  /// Picks the day of the Day view. [day] is a UTC DateTime at 00:00.
  void setDay(DateTime day) => value = value._copy(day: day);
}
