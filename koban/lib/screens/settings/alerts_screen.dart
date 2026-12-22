import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../data/settings_store.dart';
import '../../ui/alerts_off_row.dart';
import '../../ui/kit.dart';
import 'settings_view_model.dart';
import 'settings_widgets.dart';

/// "9 pm" for 21.
String hourLabel(int hour) => '${hour - 12} pm';

/// Reminders and alerts: the evening time, and a switch for each notification that Koban sends.
class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key, required this.vm});

  final SettingsViewModel vm;

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  /// The hours to pick from, on the phone clock.
  static const _hours = [19, 20, 21, 22];

  late final AppLifecycleListener _lifecycle;
  bool _blocked = false;

  @override
  void initState() {
    super.initState();
    // The owner can come back from the Android settings with the permission changed.
    _lifecycle = AppLifecycleListener(onResume: _readBlocked);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _readBlocked();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _readBlocked() async {
    final blocked = await alertsBlocked(AppScope.of(context).device);
    if (mounted && blocked != _blocked) setState(() => _blocked = blocked);
  }

  Future<void> _turnOn() async {
    await turnOnAlerts(AppScope.of(context).device);
    if (mounted) await _readBlocked();
  }

  Future<void> _set(KobanAlert alert, bool on) async {
    await widget.vm.setAlert(alert, on);
    if (mounted) await _readBlocked();
  }

  SwitchRow _row(
    KobanAlert alert,
    IconData icon,
    String title,
    String subtitle,
  ) => SwitchRow(
    title: title,
    subtitle: subtitle,
    icon: icon,
    value: widget.vm.alertOn(alert),
    onChanged: (on) => _set(alert, on),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    Widget heading(String s) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(header: true, child: Text(s, style: text.titleMedium)),
    );
    return ListenableBuilder(
      listenable: widget.vm,
      builder: (context, _) => SettingsPage(
        title: 'Reminders and alerts',
        children: [
          if (_blocked) ...[
            AlertsOffRow(onTurnOn: _turnOn),
            const SizedBox(height: 16),
          ],
          heading('In the evening'),
          ListGroup(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final hour in _hours)
                      ChoiceChip(
                        label: Text(hourLabel(hour)),
                        selected: widget.vm.eveningHour == hour,
                        onSelected: (_) => widget.vm.setEveningHour(hour),
                      ),
                  ],
                ),
              ),
              _row(
                KobanAlert.check,
                Icons.more_horiz,
                'Payments to check',
                'Every day, when some wait',
              ),
              _row(
                KobanAlert.owed,
                Icons.person,
                'Money people owe you',
                'Saturdays, after 7 days',
              ),
              _row(KobanAlert.week, Icons.bar_chart, 'Week summary', 'Sundays'),
              _row(
                KobanAlert.month,
                Icons.calendar_today,
                'Month summary',
                'On the 1st of each month',
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 24),
            child: Text(
              'You get one message an evening at most. Android can send it a little late.',
              style: text.bodySmall!.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          heading('Other alerts'),
          ListGroup(
            children: [
              _row(
                KobanAlert.eachPayment,
                Icons.payments,
                'Each new payment',
                'After you pay, with no sound',
              ),
              _row(
                KobanAlert.budgets,
                Icons.category,
                'Budget limits',
                'At 80% and 100% of a limit',
              ),
              _row(
                KobanAlert.subscriptions,
                Icons.repeat,
                'Subscriptions',
                'At 9 am, before a charge',
              ),
              const KobanRow(
                title: 'Tracking stopped',
                subtitle: 'Always on, so no payment is missed',
                leading: RowIcon(Icons.notifications),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
