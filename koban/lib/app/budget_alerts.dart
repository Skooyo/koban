import 'dart:async';
import 'dart:developer' as developer;

import '../data/budget_repository.dart';
import '../data/settings_store.dart';
import '../device/device_control.dart';
import '../rules/subscription_reminders.dart';
import '../ui/money.dart';

/// Shows a notification when a category reaches 80% and 100% of its monthly limit,
/// once each per category per month.
///
/// The app listens to its own writes. The capture engine calls [check] after a save from a notification.
class BudgetAlerts {
  BudgetAlerts({
    required this._months,
    required this._settings,
    required this._device,
  });

  /// The budgets of the current month, again after each change.
  final Stream<BudgetMonth> _months;
  final KobanSettings _settings;
  final DeviceControl _device;

  StreamSubscription<void>? _sub;

  /// Starts to listen. One change is handled at a time, so no alert shows twice.
  void start() => _sub = _months.asyncMap(check).listen((_) {}, onError: _log);

  void dispose() => unawaited(_sub?.cancel());

  /// Shows the alerts that [month] is due, and remembers them.
  Future<void> check(BudgetMonth month) async {
    try {
      final stored = await _settings.budgetAlertsSent();
      // Only the marks of this month matter, so the list stays short.
      final sent = {
        for (final mark in stored ?? const <String>{})
          if (mark.startsWith('${month.month}|')) mark,
      };
      final due = <CategoryBudget>[];
      for (final b in month.items) {
        final near = '${month.month}|80|${b.category.id}';
        final full = '${month.month}|100|${b.category.id}';
        final isNew = switch (b.state) {
          BudgetState.under => false,
          BudgetState.warn => sent.add(near),
          // Straight to 100% uses up the 80% alert too.
          BudgetState.over => (sent..add(near)).add(full),
        };
        if (isNew) due.add(b);
      }
      // The first check ever only stores the marks: an app update must not
      // alert about budgets that were reached before it.
      if (stored != null) {
        if (due.isEmpty) return;
        // Turned off in Koban: stored as sent, so a later turn on brings no old alerts.
        if (_settings.alerts.value.contains(KobanAlert.budgets)) {
          // Not stored as sent, so the alert still shows at the next change
          // after the owner allows notifications.
          if (!await _device.notificationsAllowed()) return;
          for (final b in due) {
            await _show(b);
          }
        }
      }
      await _settings.setBudgetAlertsSent(sent);
    } catch (e, s) {
      _log(e, s);
    }
  }

  Future<void> _show(CategoryBudget b) {
    final name = b.category.name;
    final (title, note) = switch (b.state) {
      BudgetState.over when b.spent > b.limit => (
        '$name is over its limit',
        ' ${rm(b.over)} over.',
      ),
      BudgetState.over => ('$name reached its limit', ''),
      _ => ('$name is near its limit', ' ${rm(b.limit - b.spent)} left.'),
    };
    return _device.showBudgetAlert(
      // One number per category: the 100% alert replaces the 80% one.
      id: SubscriptionReminders.stableId('budget:${b.category.id}'),
      title: title,
      text: '${rm(b.spent)} of ${rm(b.limit)} this month.$note',
      categoryId: b.category.id,
    );
  }

  void _log(Object e, StackTrace s) => developer.log(
    'Budget alert failed',
    name: 'BudgetAlerts',
    error: e,
    stackTrace: s,
  );
}
