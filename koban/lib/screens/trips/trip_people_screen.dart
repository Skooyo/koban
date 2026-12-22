import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../data/shared_trip.dart';
import '../../online/shared_trips.dart';
import '../../ui/kit.dart';
import '../groups/group_dialogs.dart' show showConfirmDialog, showTextDialog;
import '../settings/settings_widgets.dart' show SettingsPage;
import 'shared_section.dart' show saySnack;

/// The people of a shared trip: the code for friends, who asks to join, and who is on it.
class TripPeopleScreen extends StatefulWidget {
  const TripPeopleScreen(this.tripId, {super.key});

  final String tripId;

  @override
  State<TripPeopleScreen> createState() => _TripPeopleScreenState();
}

class _TripPeopleScreenState extends State<TripPeopleScreen> {
  Stream<List<SharedTrip>>? _trips;
  late SharedTrips _repo;
  var _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repo = AppScope.of(context).sharedTrips;
    if (_trips == null) {
      _trips = _repo.watchAll();
      unawaited(_repo.sync());
    }
  }

  /// Runs [work] and shows its error. True when it worked.
  Future<bool> _run(Future<String?> Function() work) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final error = await work();
    if (!mounted) return false;
    setState(() => _busy = false);
    if (error != null) saySnack(context, error);
    return error == null;
  }

  Future<void> _addName(SharedTrip trip) => showTextDialog(
    context,
    title: 'Add someone without Koban',
    label: 'Name',
    start: '',
    confirm: 'Add',
    max: 30,
    submit: (name) async {
      final error = await _repo.addPerson(trip.id, name);
      return (worked: error == null, error: error);
    },
  );

  Future<void> _remove(TripPerson p) async {
    final yes = await showConfirmDialog(
      context,
      title: 'Take ${p.name} off the trip?',
      body: p.member
          ? '${p.name} no longer sees the trip. If they have shared costs, their '
                'name stays, so the sums stay right.'
          : '${p.name} goes away from the list.',
      confirm: 'Take off',
      destructive: true,
    );
    if (yes) await _run(() => _repo.removePerson(p.id));
  }

  Future<void> _leave(SharedTrip trip) async {
    final yes = await showConfirmDialog(
      context,
      title: 'Leave this shared trip?',
      body:
          'Your costs stay for the others. The trip and your payments stay on this '
          'phone, but new changes do not reach you.',
      confirm: 'Leave',
      destructive: true,
    );
    if (yes && await _run(() => _repo.leave(trip)) && mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _stop(SharedTrip trip) async {
    final yes = await showConfirmDialog(
      context,
      title: 'Stop sharing for everyone?',
      body:
          'Who owes whom goes away for everyone. Each person keeps the trip and '
          'their own payments. You cannot undo this.',
      confirm: 'Stop sharing',
      destructive: true,
    );
    if (yes && await _run(() => _repo.stopSharing(trip)) && mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return StreamBuilder(
      stream: _trips,
      builder: (context, snapshot) {
        final trip = snapshot.data
            ?.where((t) => t.id == widget.tripId)
            .firstOrNull;
        return SettingsPage(
          title: 'People on this trip',
          children: trip == null
              ? [
                  if (snapshot.hasData)
                    Text('This trip is not shared any more.', style: muted)
                  else
                    const LoadingLine(),
                ]
              : [
                  if (trip.requests.isNotEmpty) ...[
                    const SectionHeading('Wants to join'),
                    ListGroup(
                      children: [
                        for (final r in trip.requests)
                          KobanRow(
                            title: r.name,
                            leading: InitialsAvatar(r.name),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _run(
                                          () => _repo.answer(
                                            trip.id,
                                            r,
                                            approve: false,
                                          ),
                                        ),
                                  child: const Text('No'),
                                ),
                                FilledButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _run(
                                          () => _repo.answer(
                                            trip.id,
                                            r,
                                            approve: true,
                                          ),
                                        ),
                                  child: const Text('Let in'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),
                  ],
                  ListGroup(
                    children: [
                      KobanRow(
                        title: trip.code,
                        subtitle:
                            'Your friend types this code in Settings, Trips, Join a trip. '
                            '${trip.isOwner ? 'You' : 'The trip owner'} then let them in.',
                        leading: const Icon(Icons.key),
                        trailing: IconButton(
                          icon: const Icon(Icons.share),
                          tooltip: 'Send the code',
                          onPressed: () => AppScope.of(context).device.shareText(
                            'Join my trip ${trip.name} in Koban. Open Settings, '
                            'then Trips, then Join a trip, and type ${trip.code}',
                            chooserTitle: 'Send the code',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  const SectionHeading('On the trip'),
                  ListGroup(
                    children: [
                      for (final p in trip.people)
                        KobanRow(
                          title: trip.nameOf(p.id),
                          subtitle: p.member ? null : 'Without Koban',
                          leading: InitialsAvatar(p.name),
                          trailing: p.id != trip.me && trip.isOwner
                              ? IconButton(
                                  icon: const Icon(Icons.person_remove),
                                  tooltip: 'Take ${p.name} off the trip',
                                  onPressed: _busy ? null : () => _remove(p),
                                )
                              : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TonalButton(
                      'Add someone without Koban',
                      _busy ? null : () => _addName(trip),
                      icon: Icons.person_add,
                    ),
                  ),
                  const SizedBox(height: 24),
                  ListGroup(
                    children: [
                      KobanRow(
                        title: 'Leave this shared trip',
                        leading: const Icon(Icons.logout),
                        onTap: _busy ? null : () => _leave(trip),
                      ),
                      if (trip.isOwner)
                        KobanRow(
                          title: 'Stop sharing for everyone',
                          leading: Icon(
                            Icons.group_off,
                            color: theme.colorScheme.error,
                          ),
                          onTap: _busy ? null : () => _stop(trip),
                        ),
                    ],
                  ),
                ],
        );
      },
    );
  }
}
