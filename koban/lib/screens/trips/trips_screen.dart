import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../app/routes.dart';
import '../../data/trip_repository.dart';
import '../../data/user_error.dart';
import '../../rules/amount_formatter.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';
import '../../ui/scene_band.dart';
import 'trip_text.dart';

/// All trips: the one that is on, the ones that come, and the finished ones.
class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key});

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  Stream<List<TripSummary>>? _trips;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _trips ??= AppScope.of(context).trips.watchSummaries();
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
                  return trips == null
                      ? const LoadingLine()
                      : _list(context, trips);
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton.icon(
              onPressed: () => openTripForm(context),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Start a trip'),
            ),
          ),
        ],
      ),
    ),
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
