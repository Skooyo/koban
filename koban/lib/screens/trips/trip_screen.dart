import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../app/routes.dart';
import '../../data/category_repository.dart';
import '../../data/database.dart';
import '../../data/shared_trip.dart';
import '../../data/trip_repository.dart';
import '../../data/user_error.dart';
import '../../ui/category_donut.dart';
import '../../ui/kit.dart';
import '../../ui/payment_row.dart';
import '../../ui/scene_band.dart';
import '../../ui/undo_snack_bar.dart';
import '../payment/payment_view_model.dart';
import 'shared_section.dart';
import 'trip_card.dart';
import 'trip_text.dart';

/// One trip: what it cost, its rate, and its payments by day. A tap on a category filters the payments.
class TripScreen extends StatefulWidget {
  const TripScreen(this.id, {super.key});

  final String id;

  @override
  State<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends State<TripScreen> {
  Stream<List<TripSummary>>? _trips;
  Stream<List<SharedTrip>>? _shared;
  String? _filter;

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

  Future<void> _editPayment(String id) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await openPaymentEdit(context, id);
    if (result is PaymentClosed && result.message != null) {
      showUndoSnackBar(messenger, result.message!, undo: result.undo);
    }
  }

  /// The form gives true when the owner deleted the trip, so this page closes with it.
  Future<void> _edit(Trip trip) async {
    final deleted = await openTripForm(context, trip: trip);
    if (deleted == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: _shared,
    builder: (context, shared) => _page(
      shared.hasData,
      shared.data?.where((t) => t.id == widget.id).firstOrNull,
    ),
  );

  /// [ready] is false until Koban knows if the trip is shared.
  Widget _page(bool ready, SharedTrip? shared) => StreamBuilder(
    stream: _trips,
    builder: (context, snapshot) {
      // Only the owner of a shared trip changes its days and rates.
      final canEdit = ready && (shared == null || shared.isOwner);
      final summary = snapshot.data
          ?.where((s) => s.trip.id == widget.id)
          .firstOrNull;
      return Scaffold(
        body: Column(
          children: [
            TaskHeader(
              title: summary?.trip.title ?? 'Trip',
              action: summary == null || !canEdit
                  ? null
                  : SceneIconButton(
                      icon: Icons.edit,
                      tooltip: 'Edit trip',
                      onPressed: () => _edit(summary.trip),
                    ),
            ),
            if (snapshot.hasError)
              const Padding(
                padding: EdgeInsets.all(16),
                child: WarningRow(loadFailedMessage),
              )
            else if (summary == null)
              const LoadingLine()
            else
              Expanded(
                child: _body(
                  context,
                  summary,
                  shared,
                  ready: ready,
                  canEdit: canEdit,
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _body(
    BuildContext context,
    TripSummary s,
    SharedTrip? shared, {
    required bool ready,
    required bool canEdit,
  }) {
    final now = AppScope.of(context).now();
    final trip = s.trip;
    final names = s.categoryNames;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        TripCard(
          summary: s,
          label: 'Spent, ${tripDates(trip, now)}',
          now: now,
          selected: _filter,
          // A tap on the chosen category clears the filter.
          onPick: (id) => setState(() => _filter = id == _filter ? null : id),
        ),
        if (trip.rates.isNotEmpty) ...[
          const SizedBox(height: 12),
          ListGroup(
            children: [
              for (final MapEntry(:key, :value) in trip.rates.entries)
                KobanRow(
                  title: rateText(value, key),
                  subtitle: shared == null
                      ? 'Your rate for the whole trip'
                      : 'The rate for everyone on the trip',
                  leading: const Icon(Icons.currency_exchange),
                  showChevron: canEdit,
                  onTap: canEdit ? () => _edit(trip) : null,
                  onTapLabel: 'Change the rate',
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        if (ready) SharedSection(summary: s, shared: shared),
        if (s.expenses.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text(
              'No payments on this trip yet.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ...expensesByDay(
          expenses: [
            for (final e in s.expenses)
              if (matchesCategory(e, _filter)) e,
          ],
          categoryName: (e) =>
              names[e.categoryId] ?? CategoryRepository.uncategorizedName,
          onEdit: (e) => _editPayment(e.id),
          now: now,
          tripOf: (_) => trip,
          tripPage: true,
        ),
      ],
    );
  }
}
