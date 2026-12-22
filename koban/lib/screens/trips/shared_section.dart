import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../app/routes.dart';
import '../../data/database.dart';
import '../../data/shared_trip.dart';
import '../../data/trip_repository.dart';
import '../../online/shared_trips.dart';
import '../../rules/amount_formatter.dart';
import '../../rules/trip_shares.dart';
import '../../rules/types.dart';
import '../../ui/date_labels.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';
import '../../ui/undo_snack_bar.dart';
import '../groups/group_dialogs.dart' show showConfirmDialog;

/// Shows [text] at the bottom of the page.
void saySnack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));

/// The shared part of the trip page: who owes whom, the shared costs and the people.
/// A trip that is not shared shows only the row that shares it.
class SharedSection extends StatefulWidget {
  const SharedSection({super.key, required this.summary, required this.shared});

  final TripSummary summary;

  /// Null while the trip is not shared.
  final SharedTrip? shared;

  @override
  State<SharedSection> createState() => _SharedSectionState();
}

class _SharedSectionState extends State<SharedSection> {
  var _busy = false;

  SharedTrips get _repo => AppScope.of(context).sharedTrips;

  Future<void> _share() async {
    final yes = await showConfirmDialog(
      context,
      title: 'Share ${widget.summary.trip.title}?',
      body:
          'Friends who join see the trip, its rates and the costs that you share. '
          'Your other payments stay on this phone.',
      confirm: 'Share trip',
    );
    if (!yes || !mounted) return;
    setState(() => _busy = true);
    final error = await _repo.share(widget.summary.trip);
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) return saySnack(context, error);
    unawaited(openTripPeople(context, widget.summary.trip.id));
  }

  Future<void> _markPaid(SharedTrip trip, Transfer t) async {
    final from = trip.nameOf(t.from);
    final to = trip.nameOf(t.to);
    final yes = await showConfirmDialog(
      context,
      title: 'Mark ${rm(t.amount)} as paid?',
      body:
          '$from paid ${to == 'You' ? 'you' : to} back. Everyone on the trip sees it.'
          '${t.from == trip.me ? '\n\nIf Koban finds your bank transfer, choose '
                    'Not a payment. Your share of the costs already counts.' : ''}',
      confirm: 'Mark as paid',
    );
    if (!yes || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final undo = await _repo.markPaid(trip.id, t);
    showUndoSnackBar(messenger, 'Marked as paid', undo: undo);
  }

  /// The payments of this phone on the trip that are not shared yet. A payment that is split
  /// with friends already has its own split, so it is not here.
  List<Expense> _own(SharedTrip trip) {
    final shared = {for (final c in trip.costs) c.id};
    return [
      for (final e in widget.summary.expenses)
        if (e.transactionType == TransactionType.withdraw &&
            e.countedAmount == null &&
            !shared.contains(e.id) &&
            (e.currency == 'MYR' || trip.rates.containsKey(e.currency)))
          e,
    ];
  }

  Future<void> _sharePayments(SharedTrip trip, List<Expense> own) async {
    final picked = await showModalBottomSheet<List<Expense>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PickPayments(own),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    await _repo.sharePayments(trip.id, picked);
    if (mounted) {
      saySnack(
        context,
        'Shared with everyone. Tap a cost to change who shares it.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = widget.shared;
    if (trip == null) {
      return ListGroup(
        children: [
          KobanRow(
            title: _busy ? 'Sharing…' : 'Share this trip',
            subtitle: 'Split costs with friends and see who owes whom',
            leading: const Icon(Icons.group_add),
            showChevron: true,
            onTap: _busy ? null : _share,
          ),
        ],
      );
    }
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final transfers = trip.transfers;
    final own = _own(trip);
    final now = AppScope.of(context).now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder(
          valueListenable: _repo.problem,
          builder: (context, problem, _) => problem == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: WarningRow('A change was not shared. $problem'),
                ),
        ),
        ListGroup(
          children: [
            KobanRow(
              title: 'People on this trip',
              subtitle: trip.requests.isNotEmpty
                  ? '${trip.requests.first.name} wants to join'
                  : [for (final p in trip.people) trip.nameOf(p.id)].join(', '),
              subtitleColor: trip.requests.isEmpty
                  ? null
                  : theme.colorScheme.primary,
              leading: const Icon(Icons.group),
              showChevron: true,
              onTap: () => openTripPeople(context, trip.id),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const SectionHeading('Who owes whom'),
        if (transfers.isEmpty)
          Text(
            trip.costs.isEmpty
                ? 'Nothing is shared yet.'
                : 'Everyone is settled up.',
            style: muted,
          )
        else
          ListGroup(
            children: [
              for (final t in transfers)
                KobanRow(
                  title: t.from == trip.me
                      ? 'You owe ${trip.nameOf(t.to)}'
                      : '${trip.nameOf(t.from)} owes '
                            '${t.to == trip.me ? 'you' : trip.nameOf(t.to)}',
                  subtitle: rm(t.amount),
                  leading: const Icon(Icons.payments),
                  trailing: TextButton(
                    onPressed: () => _markPaid(trip, t),
                    child: const Text('Mark as paid'),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 20),
        const SectionHeading('Shared costs'),
        if (trip.costs.isNotEmpty) ...[
          ListGroup(
            children: [
              for (final c in trip.costs)
                KobanRow(
                  title: c.isPayback
                      ? '${trip.nameOf(c.paidBy)} paid back '
                            '${c.people.single == trip.me ? 'you' : trip.nameOf(c.people.single)}'
                      : c.title,
                  subtitle: [
                    dateLabel(c.paidAt, now),
                    if (!c.isPayback) ...[
                      '${trip.nameOf(c.paidBy)} paid',
                      c.people.contains(trip.me)
                          ? 'your share ${AmountFormatter.withSymbol(c.shareOf(trip.me), c.currency)}'
                          : 'not shared with you',
                    ],
                  ].join(' · '),
                  trailing: MoneyText(
                    AmountFormatter.withSymbol(c.amount, c.currency),
                    style: weighted(theme.textTheme.titleMedium!, 700),
                    color: theme.colorScheme.onSurface,
                  ),
                  onTap: () => openSharedCost(context, trip.id, cost: c),
                  onTapLabel: 'Open',
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            TonalButton(
              'Add a cost',
              () => openSharedCost(context, trip.id),
              icon: Icons.add,
            ),
            TonalButton(
              'Share my payments',
              own.isEmpty ? null : () => _sharePayments(trip, own),
              icon: Icons.ios_share,
            ),
          ],
        ),
        const SizedBox(height: 20),
        const SectionHeading('What you spent, with your share of the costs'),
      ],
    );
  }
}

/// Picks which payments to share. It gives the picked ones.
class _PickPayments extends StatefulWidget {
  const _PickPayments(this.payments);

  final List<Expense> payments;

  @override
  State<_PickPayments> createState() => _PickPaymentsState();
}

class _PickPaymentsState extends State<_PickPayments> {
  final _picked = <String>{};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Which payments do you share?',
                style: theme.textTheme.titleLarge,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final e in widget.payments)
                    CheckboxListTile(
                      value: _picked.contains(e.id),
                      onChanged: (on) => setState(
                        () => on! ? _picked.add(e.id) : _picked.remove(e.id),
                      ),
                      title: Text(e.merchant ?? 'Unknown shop'),
                      subtitle: Text(
                        '${dateTimeLabel(e.notificationPostTime)} · '
                        '${AmountFormatter.withSymbol(e.amount, e.currency)}',
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                onPressed: _picked.isEmpty
                    ? null
                    : () => Navigator.pop(context, [
                        for (final e in widget.payments)
                          if (_picked.contains(e.id)) e,
                      ]),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                ),
                child: Text(
                  _picked.isEmpty
                      ? 'Pick a payment'
                      : 'Share ${_picked.length}',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
