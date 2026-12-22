import 'dart:convert';
import 'dart:developer' as developer;

import '../app/budget_alerts.dart';
import '../data/budget_repository.dart';
import '../data/category_repository.dart';
import '../data/database.dart';
import '../data/expense_repository.dart';
import '../data/merchant_category_repository.dart';
import '../data/payment_checks.dart';
import '../data/pending_payment_repository.dart';
import '../data/settings_store.dart';
import '../data/split_repository.dart';
import '../data/trip_repository.dart';
import '../device/device_control.dart';
import 'capture_host.dart';
import 'evening_messages.dart';

/// The notifications of the capture engine about payments: the question after each new payment,
/// the answer to its buttons, the evening message, and the number in the tracking notification.
/// A failure is logged and never stops the capture.
class PaymentNotices {
  PaymentNotices({
    required this._db,
    required this._settings,
    required this._device,
    required this._host,
    this._now = DateTime.now,
  });

  final KobanDatabase _db;
  final KobanSettings _settings;
  final DeviceControl _device;
  final CaptureHost _host;
  final DateTime Function() _now;

  /// A payment older than this gets no question: the capture was off, and the evening message lists it.
  static const _fresh = Duration(minutes: 15);

  /// An evening message that is later than this is not shown. It could come the next morning.
  static const _late = Duration(hours: 3);

  /// How long the answer to a button stays.
  static const _resultStays = Duration(minutes: 1);

  int _nowMs() => _now().millisecondsSinceEpoch;

  late final _categories = CategoryRepository(_db);
  late final _merchants = MerchantCategoryRepository(_db, now: _nowMs);
  late final _splits = SplitRepository(_db, now: _nowMs);
  late final _trips = TripRepository(_db);
  late final _budgets = BudgetRepository(_db, now: _now);
  late final _checks = PaymentChecks(
    db: _db,
    pending: PendingPaymentRepository(_db, now: _nowMs),
    expenses: ExpenseRepository(
      _db,
      categories: _categories,
      merchants: _merchants,
      splits: _splits,
      now: _now,
    ),
    now: _nowMs,
  );

  /// Asks about the new payment [id].
  Future<void> ask(String id, int postTimeMs) => _guard(() async {
    if (_nowMs() - postTimeMs > _fresh.inMilliseconds) return;
    if (!(await _on()).contains(KobanAlert.eachPayment)) return;
    final p = await _pending(id);
    if (p != null) await _device.showNotice(await _question(p));
  });

  /// Does what the notification buttons and the evening alarm asked for.
  Future<void> runTasks() => _guard(() async {
    for (final task in await _host.takeTasks()) {
      final colon = task.indexOf(':');
      final value = task.substring(colon + 1);
      await _guard(
        () => switch (task.substring(0, colon)) {
          'save' => _answer(value, save: true),
          'drop' => _answer(value, save: false),
          _ => _evening(int.parse(value)),
        },
      );
      await _host.finishTask(task);
    }
  });

  /// Tells the phone which payments wait now.
  Future<void> tellWaiting() => _guard(
    () async => _device.setWaiting([
      for (final p in await _db.observePending().get()) p.id,
    ]),
  );

  /// The app can change the settings while this engine runs, so it reads them again.
  Future<Set<KobanAlert>> _on() async {
    await _settings.reload();
    return _settings.alerts.value;
  }

  Future<PendingPayment?> _pending(String id) => (_db.select(
    _db.pendingPayments,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<KobanNotice> _question(PendingPayment p) async {
    final categoryId =
        p.categoryId ?? await _merchants.categoryIdForMerchant(p.merchant);
    final category = categoryId == null
        ? null
        : await _db.categoryById(categoryId).getSingleOrNull();
    final place = await _trips.placeOfPending(p, null);
    final trip = place.trip;
    final sure = PaymentChecks.isSure(
      p,
      categoryId: category?.id,
      place: place,
    );
    final drop = NoticeButton.run('Not a payment', 'drop:${p.id}');
    return KobanNotice(
      channel: NoticeChannel.payment,
      tag: 'payment:${p.id}',
      title: paymentLine(p),
      lines: [
        if (sure)
          'Save it in ${category!.name}${trip == null ? '' : ', for the ${trip.title}'}?'
        else if (p.directionUnclear)
          'Did you spend or receive it?'
        else if (place.blocks(p.currency))
          'It needs an exchange rate.'
        else if (category == null)
          'Which category is it?'
        else
          'Check it before you save it.',
      ],
      lockTitle: 'A payment to check',
      target: 'check:${p.id}',
      buttons: [
        if (sure) ...[
          NoticeButton.run('Save', 'save:${p.id}'),
          NoticeButton.open('Change', 'check:${p.id}'),
        ] else
          NoticeButton.open('Check', 'check:${p.id}'),
        drop,
      ],
      // The bank app already made a sound for this payment.
      silent: true,
    );
  }

  Future<void> _answer(String id, {required bool save}) async {
    final p = await _pending(id);
    // The owner did it in the app. [tellWaiting] takes the notification away.
    if (p == null) return;
    final ConfirmResult? result;
    try {
      result = await _checks.commitNow(id, save: save);
    } catch (_) {
      // The payment still waits, so the buttons come back.
      await _device.showNotice(await _question(p));
      rethrow;
    }
    switch (result) {
      case null:
        await _device.showNotice(await _question(p));
      case ConfirmResult.alreadySaved:
        break;
      case ConfirmResult.saved:
        final saved = await (_db.select(
          _db.expenses,
        )..where((t) => t.dedupKey.equals(p.dedupKey))).getSingle();
        final categoryId = saved.categoryId;
        final category = categoryId == null
            ? null
            : await _db.categoryById(categoryId).getSingleOrNull();
        await _result(
          p,
          'Saved: ${paymentLine(p)}',
          'In ${category?.name ?? CategoryRepository.uncategorizedName}. Tap to change it.',
          'payment:${saved.id}',
        );
        await BudgetAlerts(
          months: const Stream.empty(),
          settings: _settings,
          device: _device,
        ).check(await _budgets.getMonth());
      case ConfirmResult.dropped:
        await _result(
          p,
          'Not a payment: ${paymentLine(p)}',
          'Tap to bring it back.',
          'restore:${jsonEncode([p.sourcePackage, p.notificationPostTime, p.rawNotificationText])}',
        );
    }
  }

  Future<void> _result(
    PendingPayment p,
    String title,
    String line,
    String target,
  ) => _device.showNotice(
    KobanNotice(
      channel: NoticeChannel.payment,
      tag: 'payment:${p.id}',
      title: title,
      lines: [line],
      lockTitle: 'Done',
      target: target,
      silent: true,
      goneAfter: _resultStays,
    ),
  );

  Future<void> _evening(int atMs) async {
    if (_nowMs() - atMs > _late.inMilliseconds) return;
    final notice = await EveningMessages(
      _db,
      splits: _splits,
      budgets: _budgets,
      now: _now,
    ).compose(await _on());
    if (notice != null) await _device.showNotice(notice);
  }

  static Future<void> _guard(Future<void> Function() run) async {
    try {
      await run();
    } catch (e, s) {
      developer.log(
        'Notification failed',
        name: 'PaymentNotices',
        error: e,
        stackTrace: s,
      );
    }
  }
}
