import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';

import '../../app/app_services.dart';
import '../../rules/periods.dart';
import '../../rules/subscription_rules.dart';
import '../../ui/alerts_off_row.dart';
import '../../ui/amount_input.dart';

/// How the trial end is chosen.
enum TrialEnd {
  in7Days('In 7 days'),
  in14Days('In 14 days'),
  in1Month('In 1 month'),
  pick('Pick date');

  const TrialEnd(this.label);

  final String label;
}

/// The state of the Add free trial form.
class TrialViewModel extends ChangeNotifier {
  TrialViewModel(this._s);

  final AppServices _s;

  /// The reminder choices, in the order the chips show.
  static const remindChoices = [1, 3, 0];
  static const _defaultRemind = 1;
  static const _defaultEnd = TrialEnd.in7Days;

  String _name = '';
  String _priceText = '';
  TrialEnd _end = _defaultEnd;
  DateTime? _picked;
  SubscriptionPeriod _period = SubscriptionPeriod.monthly;
  int _remind = _defaultRemind;
  bool _saving = false;

  String get name => _name;
  TrialEnd get end => _end;
  SubscriptionPeriod get period => _period;
  int get remind => _remind;

  /// The date the owner picked on the calendar, as a UTC date. Null before a pick.
  DateTime? get picked => _picked;

  void setName(String v) {
    _name = v;
    notifyListeners();
  }

  void setPrice(String v) {
    _priceText = v;
    notifyListeners();
  }

  void setPeriod(SubscriptionPeriod v) {
    _period = v;
    notifyListeners();
  }

  void setRemind(int days) {
    _remind = days;
    notifyListeners();
  }

  void setEnd(TrialEnd v) {
    _end = v;
    notifyListeners();
  }

  /// The owner picked [day] on the calendar (only the date counts).
  void pickDate(DateTime day) {
    _picked = DateTime.utc(day.year, day.month, day.day);
    _end = TrialEnd.pick;
    notifyListeners();
  }

  /// Today in Malaysia, as a UTC date.
  DateTime get today => GroupPeriodMath.malaysiaDay(_s.now().toUtc());

  /// The day the trial ends, as a UTC date. Null when "Pick date" has no date yet.
  DateTime? get endDay {
    final t = today;
    return switch (_end) {
      TrialEnd.in7Days => DateTime.utc(t.year, t.month, t.day + 7),
      TrialEnd.in14Days => DateTime.utc(t.year, t.month, t.day + 14),
      TrialEnd.in1Month => GroupPeriodMath.malaysiaDay(
        DateTime.fromMillisecondsSinceEpoch(
          SubscriptionRules.addMonths(_s.now().millisecondsSinceEpoch, 1),
          isUtc: true,
        ),
      ),
      TrialEnd.pick => _picked,
    };
  }

  /// The end of the trial in ms: noon on that day in Malaysia.
  int? get trialEndsAt {
    final day = endDay;
    return day == null
        ? null
        : GroupPeriodMath.malaysiaDayStartMs(day) +
              const Duration(hours: 12).inMilliseconds;
  }

  /// The price after the trial, or null when the owner typed none.
  Decimal? get price => AmountInput.toAmount(_priceText);

  /// The reminder day: the trial end less the days chosen, but not before today.
  DateTime? get remindDay {
    final day = endDay;
    if (day == null) return null;
    final r = DateTime.utc(day.year, day.month, day.day - _remind);
    return r.isBefore(today) ? today : r;
  }

  bool get canSave => _name.trim().isNotEmpty && endDay != null && !_saving;

  /// Why Save is off, or null when it is on.
  String? get saveBlocker {
    if (_name.trim().isEmpty) return 'Type a name to save the trial.';
    if (endDay == null) return 'Pick the day the trial ends.';
    return null;
  }

  /// True when the owner typed or chose something that closing would lose.
  bool get hasChanges =>
      _name.trim().isNotEmpty ||
      _priceText.isNotEmpty ||
      _end != _defaultEnd ||
      _period != SubscriptionPeriod.monthly ||
      _remind != _defaultRemind;

  /// Saves the trial. False when it cannot save.
  Future<bool> save() async {
    final ends = trialEndsAt;
    if (!canSave || ends == null) return false;
    _saving = true;
    notifyListeners();
    try {
      await _s.subscriptions.addTrial(
        name: _name,
        trialEndsAt: ends,
        priceAfterTrial: price,
        period: _period,
        remindDaysBefore: _remind,
      );
      // Reminders need the notification permission. A refusal leaves the trial saved.
      unawaited(askForAlerts(_s.device));
      return true;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }
}
