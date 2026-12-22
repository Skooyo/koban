import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../app/routes.dart';
import '../../data/database.dart';
import '../../data/shared_trip.dart';
import '../../data/trip_repository.dart';
import '../../data/user_error.dart';
import '../../online/shared_trips.dart';
import '../../rules/amount_formatter.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';
import '../../ui/scene_band.dart';
import '../groups/group_dialogs.dart' show showTextDialog;
import 'shared_section.dart' show saySnack;
import 'trip_text.dart';

/// All trips: the one that is on, the ones that come, and the finished ones.
class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key});

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  Stream<List<TripSummary>>? _trips;
  Stream<List<SharedTrip>>? _shared;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    _trips ??= s.trips.watchSummaries();
    if (_shared == null) {
      _shared = s.sharedTrips.watchAll();
      unawaited(s.sharedTrips.sync());
    }
  }

  Future<void> _join() async {
    final asked = await showTextDialog(
      context,
      title: 'Join a trip',
      label: 'Trip code',
      start: '',
      confirm: 'Ask to join',
      max: 10,
      helper: 'Your friend finds it under People on this trip',
      transform: (s) => s.toUpperCase(),
      submit: (code) async {
        final error = await AppScope.of(context).sharedTrips.join(code);
        return (worked: error == null, error: error);
      },
    );
    if (asked && mounted) {
      saySnack(
        context,
        'Asked. The trip shows here after your friend lets you in.',
      );
    }
  }

  /// The person has their own trip on the days of the shared trip [shared], and picks one.
  Future<void> _solveClash(SharedTrip shared, Trip own) async {
    final use = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
        title: Text('Use ${shared.name} or ${own.name}?'),
        content: Text(
          'Both trips are on the same days. With the shared trip, the payments of '
          '${own.name} move into it. They stay private until you share them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep mine and leave the shared one'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Use the shared trip'),
          ),
        ],
      ),
    );
    if (use == null || !mounted) return;
    final repo = AppScope.of(context).sharedTrips;
    if (!use) {
      final error = await repo.leave(shared);
      if (error != null && mounted) saySnack(context, error);
      return;
    }
    try {
      await repo.useShared(shared.id);
    } on KobanUserError catch (e) {
      if (mounted) saySnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          const TaskHeader(title: 'Trips'),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: StreamBuilder(
                stream: _trips,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const WarningRow(loadFailedMessage);
                  }
                  final trips = snapshot.data;
                  if (trips == null) return const LoadingLine();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      StreamBuilder(
                        stream: _shared,
                        builder: (context, shared) => _clashes([
                          for (final t in shared.data ?? const <SharedTrip>[])
                            if (SharedTrips.clashOf(t, [
                                  for (final s in trips) s.trip,
                                ])
                                case final own?)
                              (t, own),
                        ]),
                      ),
                      _list(context, trips),
                    ],
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => openTripForm(context),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('Start a trip'),
                ),
                TonalButton('Join a trip', _join, icon: Icons.group_add),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _clashes(List<(SharedTrip, Trip)> clashes) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (shared, own) in clashes)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: ListGroup(
            children: [
              KobanRow(
                title: '${shared.name} is on the same days as ${own.name}',
                subtitle: 'Choose which trip to use',
                leading: const Icon(Icons.group),
                showChevron: true,
                onTap: () => _solveClash(shared, own),
              ),
            ],
          ),
        ),
    ],
  );

  Widget _list(BuildContext context, List<TripSummary> trips) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    if (trips.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Column(
          spacing: 4,
          children: [
            Text('No trips yet', style: theme.textTheme.titleMedium),
            Text(
              'Start one before you go. What you spend on it stays out of '
              'your month and your budgets.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium!.copyWith(color: muted),
            ),
          ],
        ),
      );
    }
    final now = AppScope.of(context).now();
    final today = dayKey(now);
    bool isNext(TripSummary s) => s.trip.startDay.compareTo(today) > 0;
    bool isDone(TripSummary s) => s.trip.endDay.compareTo(today) < 0;
    final sections = {
      'Now': trips.where((s) => !isNext(s) && !isDone(s)).toList(),
      // The next trip first.
      'Coming up': trips.where(isNext).toList().reversed.toList(),
      'Finished': trips.where(isDone).toList(),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(:key, :value) in sections.entries)
          if (value.isNotEmpty) ...[
            SectionHeading(key),
            ListGroup(
              children: [
                for (final s in value)
                  KobanRow(
                    title: s.trip.name,
                    subtitle:
                        '${tripDates(s.trip, now)}\n${tripProgress(s.trip, now)}',
                    leading: const Icon(Icons.luggage),
                    trailing: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MoneyText(
                          rm(s.total),
                          style: weighted(theme.textTheme.titleMedium!, 700),
                          color: theme.colorScheme.onSurface,
                        ),
                        for (final MapEntry(:key, :value)
                            in s.paidAbroad.entries)
                          MoneyText(
                            AmountFormatter.withSymbol(value, key),
                            style: theme.textTheme.bodySmall,
                            color: muted,
                          ),
                      ],
                    ),
                    showChevron: true,
                    onTap: () => openTrip(context, s.trip.id),
                  ),
              ],
            ),
            const SizedBox(height: 24),
          ],
      ],
    );
  }
}
