import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../app/routes.dart';
import '../../theme/koban_theme.dart';
import '../../theme/mon.dart';
import '../../ui/kit.dart';
import '../../ui/scene_band.dart';
import '../payment_apps/payment_apps_screen.dart';
import 'onboarding_rules.dart';
import 'onboarding_view_model.dart';

const _stepNames = {
  OnboardingStep.access: 'Notifications',
  OnboardingStep.blocked: 'Notifications',
  OnboardingStep.apps: 'Payment apps',
  OnboardingStep.running: 'Keep it running',
  OnboardingStep.ready: 'Ready',
};

/// First-start flow (`OnboardingScreen.kt` of 0.1.1): welcome, notifications,
/// payment apps, keep-alive settings, ready. Back goes one step back.
/// Back on Welcome closes the app and keeps onboarding due. Go to Home stores the done flag.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  OnboardingViewModel? _vm;
  late final AppLifecycleListener _lifecycle;
  var _finishing = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => _vm?.onResume());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vm ??= OnboardingViewModel(AppScope.of(context));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _vm?.dispose();
    super.dispose();
  }

  /// Saves the done flag first, then shows the first page. Leaving first could lose the write.
  Future<void> _finish() async {
    if (_finishing) return;
    _finishing = true;
    try {
      await _vm!.finish();
    } finally {
      _finishing = false;
    }
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// After a restore the setup goes on: the phone still has to allow notifications.
  Future<void> _restore() async {
    if (await openBackup(context, restoreOnly: true) == true) _vm!.next();
  }

  void _openAccessSettings() {
    _vm!.openedSettings();
    AppScope.of(context).listener.openAccessSettings();
  }

  @override
  Widget build(BuildContext context) {
    final vm = _vm!;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final step = vm.step;
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (vm.step == OnboardingStep.welcome) {
              SystemNavigator.pop();
            } else {
              vm.back();
            }
          },
          // The picker keeps its own top bar and Save button.
          child: step == OnboardingStep.apps
              ? PaymentAppsScreen(
                  onSaved: vm.appsSaved,
                  progress: StepProgress(
                    number: OnboardingRules.stepNumber(step)!,
                    total: OnboardingRules.stepCount,
                    name: _stepNames[step]!,
                  ),
                )
              : _page(context, vm, step),
        );
      },
    );
  }

  Widget _page(
    BuildContext context,
    OnboardingViewModel vm,
    OnboardingStep step,
  ) {
    final number = OnboardingRules.stepNumber(step);
    final s = AppScope.of(context);
    final (face, line, detail) = _mon(step, vm);
    return Scaffold(
      body: Column(
        children: [
          SceneBand(
            title: 'Set up Koban',
            face: face,
            line: line,
            detail: detail,
            compact: true,
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                20,
                SceneBand.overlap + 16,
                20,
                16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  if (number != null)
                    StepProgress(
                      number: number,
                      total: OnboardingRules.stepCount,
                      name: _stepNames[step]!,
                    ),
                  ...switch (step) {
                    OnboardingStep.welcome => _welcome(context),
                    OnboardingStep.access => _access(context),
                    OnboardingStep.blocked => _blocked(context),
                    OnboardingStep.running => _runningStep(context, vm),
                    OnboardingStep.ready => _ready(context, vm),
                    OnboardingStep.apps => const <Widget>[],
                  },
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: switch (step) {
                  OnboardingStep.welcome => [
                    _MainButton('Get started', vm.next),
                    TextButton(
                      onPressed: _restore,
                      child: const Text('Restore a backup'),
                    ),
                  ],
                  OnboardingStep.access => [
                    _MainButton(
                      'Open notification settings',
                      _openAccessSettings,
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'In the list, tap Koban, then turn on Allow.',
                        style: _small(context),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    Text(
                      'Koban checks again when you come back.',
                      style: _small(context),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  OnboardingStep.blocked => [
                    _MainButton('Open app info', s.device.openAppInfo),
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: OutlinedButton(
                        onPressed: _openAccessSettings,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        child: const Text('Try again'),
                      ),
                    ),
                  ],
                  OnboardingStep.running => [_MainButton('Next', vm.next)],
                  OnboardingStep.ready when vm.listensToNoApp => [
                    _MainButton('Choose apps', vm.chooseApps),
                    Center(
                      child: TextButton(
                        onPressed: _finish,
                        child: const Text('Skip for now'),
                      ),
                    ),
                  ],
                  OnboardingStep.ready => [_MainButton('Go to Home', _finish)],
                  OnboardingStep.apps => const <Widget>[],
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  (MonFace, String, String?) _mon(
    OnboardingStep step,
    OnboardingViewModel vm,
  ) => switch (step) {
    OnboardingStep.welcome => (MonFace.idle, 'Hello. I count the money.', null),
    OnboardingStep.access => (
      MonFace.idle,
      'I need to see your notifications.',
      'Only the payment ones.',
    ),
    OnboardingStep.blocked => (
      MonFace.worry,
      'Android said no. Fixable.',
      null,
    ),
    OnboardingStep.running => (
      MonFace.idle,
      'Keep me awake. I keep counting.',
      null,
    ),
    OnboardingStep.ready when vm.listensToNoApp => (
      MonFace.worry,
      'I have nothing to listen to.',
      null,
    ),
    OnboardingStep.ready => (
      MonFace.happy,
      'Ready. Go pay for something.',
      null,
    ),
    OnboardingStep.apps => (MonFace.idle, '', null),
  };

  TextStyle _small(BuildContext context) {
    final theme = Theme.of(context);
    return theme.textTheme.bodySmall!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
  }

  TextStyle _body(BuildContext context) =>
      Theme.of(context).textTheme.bodyLarge!;

  List<Widget> _welcome(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Text(
        'Koban counts your spending for you.',
        style: theme.textTheme.displaySmall,
        textAlign: TextAlign.center,
      ),
      const _InfoRow(
        Icons.notifications_active,
        'Reads payment notifications from the apps you pick.',
      ),
      const _InfoRow(
        Icons.touch_app,
        'You check each payment before it counts.',
      ),
      const _InfoRow(
        Icons.lock,
        'Payments stay on this phone. Online features are your choice.',
      ),
    ];
  }

  List<Widget> _access(BuildContext context) => [
    Text(
      'Let Koban read payment notifications',
      style: Theme.of(context).textTheme.headlineSmall,
    ),
    Text(
      'When your bank or e-wallet sends a payment notification, Koban turns it into a payment for you to check.',
      style: _body(context),
    ),
    const _InfoRow(
      Icons.check_circle,
      'Koban reads only the apps you pick in step 2.',
    ),
    const _InfoRow(
      Icons.check_circle,
      'It ignores chats and all other notifications.',
    ),
  ];

  List<Widget> _blocked(BuildContext context) {
    final body = _body(context);
    return [
      Text(
        'Android blocked this',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      Text(
        'Koban was installed from a file, so Android wants one more step.',
        style: body,
      ),
      Text('1  Tap Open app info below', style: body),
      Text(
        '2  Tap ⋮ at the top right — Then tap Allow restricted settings',
        style: body,
      ),
      Text('3  Come back and tap Try again', style: body),
      Text(
        'Android shows this item only after it blocks an app once.',
        style: _small(context),
      ),
    ];
  }

  List<Widget> _runningStep(BuildContext context, OnboardingViewModel vm) {
    final rows = vm.running;
    return [
      Text(
        'Keep Koban running',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      Text(
        'Phones stop apps in the background to save battery. These settings keep tracking on.',
        style: _body(context),
      ),
      if (rows != null) ...[
        if (rows.showAlerts)
          _SettingRow(
            title: 'Notifications',
            action: 'Tell me when tracking stops',
            done: rows.alertsAllowed,
            buttonLabel: 'Allow',
            onPressed: vm.allowAlerts,
          ),
        _SettingRow(
          title: 'Battery',
          action: 'No restrictions',
          done: rows.batteryIgnored,
          buttonLabel: 'Open settings',
          onPressed: AppScope.of(context)
              .listener
              .openBatteryOptimizationSettings,
        ),
        if (rows.xiaomi)
          _SettingRow(
            title: 'Autostart',
            action: 'Start Koban after a restart',
            done: vm.autostartChecked,
            doneText: 'Checked by you',
            buttonLabel: 'Open settings',
            onPressed: vm.openAutostart,
          ),
      ],
      Text(
        'Only the settings your phone needs show here.',
        style: _small(context),
      ),
    ];
  }

  List<Widget> _ready(BuildContext context, OnboardingViewModel vm) =>
      vm.listensToNoApp
      ? [
          Text(
            'Koban listens to no app yet.',
            style: Theme.of(context).textTheme.headlineMedium,
            textAlign: TextAlign.center,
          ),
          Text(
            'Choose the bank and wallet apps you pay with. Koban finds payments only in those apps.',
            style: _body(context),
            textAlign: TextAlign.center,
          ),
        ]
      : [
          Text(
            'Koban is ready',
            style: Theme.of(context).textTheme.headlineMedium,
            textAlign: TextAlign.center,
          ),
          Text(
            'Pay with a card or e-wallet. The payment shows up in Koban within a few seconds.',
            style: _body(context),
            textAlign: TextAlign.center,
          ),
        ];
}

class _MainButton extends StatelessWidget {
  const _MainButton(this.text, this.onPressed);

  final String text;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: onPressed,
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
    child: Text(text),
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      spacing: 16,
      children: [
        Icon(icon, color: theme.colorScheme.onSurfaceVariant),
        Expanded(child: Text(text, style: theme.textTheme.bodyLarge)),
      ],
    );
  }
}

/// One row of Keep Koban running: a check icon when done, else a button.
class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.title,
    required this.action,
    required this.done,
    required this.buttonLabel,
    required this.onPressed,
    this.doneText,
  });

  final String title;
  final String action;
  final bool done;
  final String buttonLabel;
  final VoidCallback onPressed;

  /// Words next to the check when the phone cannot tell the state, such as 'Checked by you'.
  final String? doneText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(
        spacing: 16,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                Text(
                  action,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (done && doneText != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Icon(
                  Icons.check_circle,
                  color: MoneyColors.of(context).received,
                ),
                Text(doneText!, style: theme.textTheme.labelLarge),
              ],
            )
          else if (done)
            Icon(
              Icons.check_circle,
              semanticLabel: '$title done',
              color: MoneyColors.of(context).received,
            )
          else
            TonalButton(buttonLabel, onPressed),
        ],
      ),
    );
  }
}
