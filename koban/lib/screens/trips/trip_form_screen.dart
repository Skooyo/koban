import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../data/database.dart';
import '../../data/trip_repository.dart';
import '../../data/user_error.dart';
import '../../theme/koban_theme.dart';
import '../../ui/amount_input.dart';
import '../../ui/dialogs.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';
import '../../ui/scene_band.dart';

final _longDay = DateFormat('EEE, d MMM yyyy', 'en_US');
final _shortDay = DateFormat('d MMM', 'en_US');

/// Starts a trip, or changes [trip]. It closes with true after the trip was deleted, and false after a save.
class TripFormScreen extends StatefulWidget {
  const TripFormScreen({super.key, this.trip, this.firstDay});

  final Trip? trip;

  /// The first day of a new trip. Null is today.
  final DateTime? firstDay;

  @override
  State<TripFormScreen> createState() => _TripFormScreenState();
}

class _TripFormScreenState extends State<TripFormScreen> {
  late final TripRepository _repo;
  StreamSubscription<List<Trip>>? _sub;
  List<Trip> _trips = const [];
  late final _name = TextEditingController(text: widget.trip?.name ?? '');
  late final _rate = TextEditingController(
    text: AmountInput.fromAmount(
      widget.trip?.rupiahRate ?? Decimal.zero,
      currency: 'IDR',
    ),
  );
  late DateTime _start;
  late DateTime _end;
  late bool _rupiah = widget.trip == null || widget.trip!.hasRupiah;
  late final Object _initial;
  bool _saving = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sub != null) return;
    final s = AppScope.of(context);
    _repo = s.trips;
    _sub = _repo.watchAll().listen((v) => setState(() => _trips = v));
    final trip = widget.trip;
    if (trip != null) {
      _start = dayOfKey(trip.startDay);
      _end = dayOfKey(trip.endDay);
    } else {
      final d = widget.firstDay ?? s.now();
      _start = DateTime.utc(d.year, d.month, d.day);
      _end = _start.add(const Duration(days: 4));
    }
    _initial = _form;
  }

  @override
  void dispose() {
    _sub?.cancel();
    _name.dispose();
    _rate.dispose();
    super.dispose();
  }

  Object get _form => (_name.text, _rate.text, _start, _end, _rupiah);

  Decimal? get _rateValue => AmountInput.toAmount(_rate.text, currency: 'IDR');

  /// Why Save is off, or null when it is on.
  String? get _blocker {
    if (_name.text.trim().isEmpty) return 'Type where you are going.';
    final days = TripRepository.blocker(
      _trips,
      id: widget.trip?.id,
      startDay: dayKey(_start),
      endDay: dayKey(_end),
    );
    if (days != null) return days;
    if (_rupiah && _rateValue == null) return 'Type the exchange rate.';
    return null;
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _repo.save(
        id: widget.trip?.id,
        name: _name.text,
        startDay: dayKey(_start),
        endDay: dayKey(_end),
        rupiahRate: _rupiah ? _rateValue : null,
      );
      if (mounted) Navigator.of(context).pop(false);
    } on KobanUserError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  Future<void> _delete() async {
    final trip = widget.trip!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          backgroundColor: theme.colorScheme.surfaceContainer,
          title: Text(
            'Delete ${trip.title}?',
            style: theme.textTheme.headlineSmall,
          ),
          content: Text(
            trip.hasRupiah
                ? 'Its payments move to their months. Rupiah amounts become '
                      'ringgit at your rate. You cannot undo this.'
                : 'Its payments move to their months. You cannot undo this.',
            style: theme.textTheme.bodyMedium,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep trip'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              child: const Text('Delete trip'),
            ),
          ],
        );
      },
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    await _repo.delete(trip.id);
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _leave() async {
    if (await showDiscardChangesDialog(context) && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _pickDay({required bool first}) async {
    final current = first ? _start : _end;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(current.year, current.month, current.day),
      firstDate: first
          ? DateTime(current.year - 5)
          : DateTime(_start.year, _start.month, _start.day),
      lastDate: DateTime(current.year + 5),
      confirmText: 'OK',
      cancelText: 'Cancel',
    );
    if (picked == null || !mounted) return;
    final day = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() {
      if (first) {
        // The trip keeps its length.
        _end = day.add(_end.difference(_start));
        _start = day;
      } else {
        _end = day;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final editing = widget.trip != null;
    final blocker = _blocker;
    final error = _error;
    return PopScope(
      canPop: _saving || _form == _initial,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              TaskHeader(
                title: editing ? 'Edit trip' : 'Start a trip',
                action: editing
                    ? SceneIconButton(
                        icon: Icons.delete,
                        tooltip: 'Delete trip',
                        onPressed: _saving ? null : _delete,
                      )
                    : null,
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: _fields(context, muted),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    if (error != null)
                      Text(
                        error,
                        textAlign: TextAlign.center,
                        style: muted.copyWith(color: theme.colorScheme.error),
                      )
                    else if (blocker != null)
                      Text(blocker, textAlign: TextAlign.center, style: muted),
                    FilledButton(
                      onPressed: blocker == null && !_saving ? _save : null,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(56),
                      ),
                      child: Text(editing ? 'Save trip' : 'Start trip'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fields(BuildContext context, TextStyle muted) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const shape = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
      borderSide: BorderSide.none,
    );
    InputDecoration decoration(String label, {String? prefix}) =>
        InputDecoration(
          labelText: label,
          prefixText: prefix,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          labelStyle: muted,
          filled: true,
          fillColor: scheme.surfaceContainer,
          border: shape,
          enabledBorder: shape,
          focusedBorder: shape,
          contentPadding: const EdgeInsets.all(14),
          constraints: const BoxConstraints(minHeight: 48),
        );
    final fieldStyle = theme.textTheme.titleMedium!.copyWith(
      color: scheme.onSurface,
    );
    final rate = _rateValue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        TextField(
          controller: _name,
          onChanged: (_) => setState(() {}),
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          style: fieldStyle,
          cursorColor: scheme.primary,
          decoration: decoration('Where are you going?'),
        ),
        ListGroup(
          children: [
            for (final (label, day, first) in [
              ('First day', _start, true),
              ('Last day', _end, false),
            ])
              KobanRow(
                title: _longDay.format(day),
                subtitle: label,
                leading: const Icon(Icons.calendar_month),
                showChevron: true,
                onTap: () => _pickDay(first: first),
                onTapLabel: 'Change',
              ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Semantics(
              header: true,
              child: Text(
                'Money you pay with there',
                style: weighted(theme.textTheme.titleSmall!, 700),
              ),
            ),
            SegmentedControl(
              labels: const ['Rupiah', 'Ringgit only'],
              selectedIndex: _rupiah ? 0 : 1,
              onPick: (i) => setState(() {
                _rupiah = i == 0;
                _error = null;
              }),
            ),
          ],
        ),
        if (_rupiah)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              TextField(
                controller: _rate,
                onChanged: (_) => setState(() {}),
                inputFormatters: [AmountInput.formatterFor('IDR')],
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                style: tabular(fieldStyle),
                cursorColor: scheme.primary,
                decoration: decoration('Exchange rate', prefix: 'RM 1 = Rp '),
              ),
              Text(
                rate == null
                    ? 'Type how many rupiah you get for RM 1.'
                    : 'Rp 50.000 is about '
                          '${rm((Decimal.fromInt(50000) / rate).toDecimal(scaleOnInfinitePrecision: 4))}. '
                          'You can change it later.',
                style: muted,
              ),
            ],
          ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            widget.trip == null
                ? 'From ${_shortDay.format(_start)} to ${_shortDay.format(_end)}, '
                      'new payments go into this trip. They stay out of your '
                      'month total and your budgets.'
                : 'New payments follow the new days. Payments you already '
                      'saved stay where they are.',
            style: theme.textTheme.bodyLarge!.copyWith(
              color: scheme.onPrimaryContainer,
            ),
          ),
        ),
      ],
    );
  }
}
