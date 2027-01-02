import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart' hide Category;

import '../../app/app_services.dart';
import '../../data/category_repository.dart';
import '../../data/database.dart';
import '../../data/payment_checks.dart';
import '../../data/split_repository.dart' show PaybackQuestion;
import '../../data/spoken_entry.dart' show voiceSource;
import '../../data/subscription_repository.dart';
import '../../data/trip_repository.dart';
import '../../data/user_error.dart';
import '../../rules/amount_formatter.dart';
import '../../rules/subscription_rules.dart';
import '../../ui/alerts_off_row.dart';
import '../../ui/category_chips.dart';
import '../../ui/date_labels.dart';

/// One card on the swipe screen. [categoryId] is the card's own category, or else the shop memory.
class CheckCard {
  const CheckCard({
    required this.payment,
    required this.appName,
    required this.categoryId,
    required this.categoryName,
    this.shopDefaultId,
    this.trips = const [],
    this.place = const TripPlace(null),
    this.tripOfDate,
  });

  final PendingPayment payment;
  final String appName;
  final String? categoryId;
  final String categoryName;

  /// The category the shop gets by default. Null when Koban has none for it.
  final String? shopDefaultId;

  /// The trips the payment can go into. Empty hides the choice.
  final List<Trip> trips;

  /// Where the payment goes when it is saved.
  final TripPlace place;

  /// The trip of the date of the payment, also when it has no rate.
  final Trip? tripOfDate;

  /// True for a foreign payment with no rate: it cannot be saved yet.
  bool get needsRate => place.blocks(payment.currency);
}

/// What the owner did with a "Looks like a subscription" card.
enum SuggestionAnswer { tracked, skipped }

/// One "Looks like a subscription" card. [answer] is null while the owner has not decided.
/// After an answer the card is a one-line result with Undo.
class SuggestionItem {
  const SuggestionItem(this.candidate, this.answer);

  final SubscriptionCandidate candidate;
  final SuggestionAnswer? answer;
}

/// The state of Check payments. A port of `CheckPaymentsViewModel.kt`.
class CheckPaymentsViewModel extends ChangeNotifier with LoadErrors {
  /// [first] is the id of the payment that shows first. The rest are oldest first.
  CheckPaymentsViewModel(this._s, {this._first}) {
    _subs
      ..add(
        _s.categories.watchAll().listen((list) {
          _categories = list;
          _build();
        }, onError: onLoadError),
      )
      ..add(
        _s.categories.watchMostUsedIds(chipCount).listen((ids) {
          _mostUsed = ids;
          notifyListeners();
        }, onError: onLoadError),
      )
      ..add(
        _s.paymentChecks.watchVisible().listen((rows) {
          _rows = rows;
          _build();
        }, onError: onLoadError),
      )
      ..add(
        _s.trips.watchAll().listen((list) {
          _trips = list;
          _build();
        }, onError: onLoadError),
      )
      ..add(
        _s.subscriptions.watchSuggestions().listen((list) {
          _suggestions = list;
          for (final c in list) {
            if (!_seen.containsKey(c.merchantKey)) _order.add(c.merchantKey);
            _seen[c.merchantKey] = c;
          }
          _notify();
        }, onError: onLoadError),
      )
      ..add(
        _s.people.watchPaybacks().listen((list) {
          _paybacks = list;
          _notify();
        }, onError: onLoadError),
      );
  }

  static const alreadySavedMessage =
      'Already saved, so it was not added again.';

  /// The longest time the pill waits for the card after Undo.
  static const _undoReturn = Duration(milliseconds: 1000);

  final AppServices _s;
  final String? _first;
  final List<StreamSubscription<Object?>> _subs = [];
  final Map<String, String> _appNames = {voiceSource: 'Say it'};
  List<Category>? _categories;
  List<Trip>? _trips;
  List<PendingPayment>? _rows;
  int _generation = 0;
  bool _disposed = false;

  List<SubscriptionCandidate>? _suggestions;
  List<PaybackQuestion>? _paybacks;

  /// The questions about money paid back that wait for an answer.
  List<PaybackQuestion> get paybacks => _paybacks ?? const [];

  /// The shops that showed a card on this visit, in the order they first showed. A card keeps
  /// its place after the owner answers it, so the one-line result stays where the card was.
  final List<String> _order = [];
  final Map<String, SubscriptionCandidate> _seen = {};
  final Map<String, SuggestionAnswer> _answers = {};

  List<CheckCard>? _cards;
  int _handled = 0;
  String? _undoLabel;
  Timer? _undoTimer;
  List<String> _heldIds = const [];

  /// The cards that Undo brought back. The pill goes when all are on the list again.
  Set<String> _returning = const {};

  /// Waiting payments, oldest first. Null until the first database read, so the screen does not close too early.
  List<CheckCard>? get cards => _cards;

  /// True once the first read of the suggestions is in.
  bool get suggestionsLoaded => _suggestions != null && _paybacks != null;

  /// The "Looks like a subscription" cards and their results, in the order they first showed.
  List<SuggestionItem> get suggestionItems {
    final open = {for (final c in _suggestions ?? const []) c.merchantKey};
    return [
      for (final key in _order)
        if (_answers.containsKey(key) || open.contains(key))
          SuggestionItem(_seen[key]!, _answers[key]),
    ];
  }

  /// How many cards wait for an answer.
  int get openSuggestions =>
      paybacks.length + suggestionItems.where((i) => i.answer == null).length;

  /// Cards swiped on this visit, for the "N of M" counter.
  int get handled => _handled;

  /// Text of the Undo pill, for example "Payment saved: Kedai Contoh · Undo". Null hides it.
  String? get undoLabel => _undoLabel;

  List<Category> get categories => _categories ?? const [];

  /// How many most used categories the sheet shows.
  static const chipCount = categoryChipCount;
  List<String> _mostUsed = const [];

  /// The most used category ids, for the top of the category sheet.
  List<String> get mostUsedIds => _mostUsed;

  /// The messages for a snackbar.
  Stream<String> get messages => _s.paymentChecks.results
      .where((r) => r == ConfirmResult.alreadySaved)
      .map((_) => alreadySavedMessage);

  Future<void> _build() async {
    final rows = _rows;
    final categories = _categories;
    final trips = _trips;
    if (rows == null || categories == null || trips == null) return;
    final generation = ++_generation;
    final names = {for (final c in categories) c.id: c.name};
    final missing = {
      for (final p in rows)
        if (!_appNames.containsKey(p.sourcePackage)) p.sourcePackage,
    };
    if (missing.isNotEmpty) {
      var labels = const <String, String>{};
      try {
        labels = await _s.device.appLabels(missing);
      } catch (e, s) {
        developer.log(
          'App names not read',
          name: 'CheckPayments',
          error: e,
          stackTrace: s,
        );
      }
      // The package name when Android does not let Koban see the app.
      for (final p in missing) {
        _appNames[p] = labels[p] ?? p;
      }
    }
    final cards = <CheckCard>[];
    for (final p in [
      ...rows.where((p) => p.id == _first),
      ...rows.where((p) => p.id != _first),
    ]) {
      final shopDefault = await _s.merchants.categoryIdForMerchant(p.merchant);
      final id = p.categoryId ?? shopDefault;
      final known = names.containsKey(id) ? id : null;
      cards.add(
        CheckCard(
          payment: p,
          appName: _appNames[p.sourcePackage]!,
          categoryId: known,
          categoryName: names[known] ?? CategoryRepository.uncategorizedName,
          shopDefaultId: shopDefault,
          trips: trips.choicesFor(
            p.notificationPostTime,
            now: _s.now(),
            currency: p.currency,
          ),
          place: await _s.trips.placeOfPending(
            p,
            _s.paymentChecks.tripChoiceOf(p.id),
          ),
          tripOfDate: trips.covering(p.notificationPostTime),
        ),
      );
    }
    if (_disposed || generation != _generation) return;
    _cards = cards;
    if (_returning.isNotEmpty &&
        _returning.every((id) => cards.any((c) => c.payment.id == id))) {
      _clearPill();
    }
    notifyListeners();
  }

  /// The owner tracks the shop of [c]. The card becomes a result line.
  Future<void> trackSuggestion(SubscriptionCandidate c) =>
      _answerSuggestion(c, SuggestionAnswer.tracked, _s.subscriptions.track);

  /// The owner says the shop of [c] is not a subscription. Koban stops asking.
  Future<void> skipSuggestion(SubscriptionCandidate c) =>
      _answerSuggestion(c, SuggestionAnswer.skipped, _s.subscriptions.ignore);

  Future<void> _answerSuggestion(
    SubscriptionCandidate c,
    SuggestionAnswer answer,
    Future<void> Function(SubscriptionCandidate) write,
  ) async {
    // Answered first, so the card never flashes back between the write and the next read.
    _answers[c.merchantKey] = answer;
    _notify();
    try {
      await write(c);
      // Reminders need the notification permission. A refusal leaves the tracking as it is.
      if (answer == SuggestionAnswer.tracked) {
        unawaited(askForAlerts(_s.device));
      }
    } catch (e, st) {
      _answers.remove(c.merchantKey);
      _notify();
      developer.log(
        'Subscription answer not saved',
        name: 'CheckPayments',
        error: e,
        stackTrace: st,
      );
    }
  }

  /// Takes the answer back: the card shows again.
  Future<void> undoSuggestion(SubscriptionCandidate c) async {
    await _s.subscriptions.undoDecision(c.merchantKey);
    // Read the list now, so the card is back in the same step the result goes. A later
    // stream answer would leave a moment with neither, and the screen would close.
    final list = await _s.subscriptions.getSuggestions();
    if (_disposed) return;
    _suggestions = list;
    _answers.remove(c.merchantKey);
    _notify();
  }

  /// The line of a result: "Tracking ChatGPT. Reminder on 12 Jan."
  String resultText(SuggestionItem item) {
    final c = item.candidate;
    if (item.answer == SuggestionAnswer.skipped) {
      return "Koban won't ask about ${c.displayName} again.";
    }
    final now = _s.now();
    final days = SubscriptionRules.daysBetween(
      now.millisecondsSinceEpoch,
      c.nextChargeAt,
    );
    if (days > SubscriptionRepository.defaultRemindDays) {
      final remindAt = SubscriptionRules.addDays(
        c.nextChargeAt,
        -SubscriptionRepository.defaultRemindDays,
      );
      return 'Tracking ${c.displayName}. Reminder on ${shortDateLabel(remindAt, now)}.';
    }
    return 'Tracking ${c.displayName}. Next charge ${days < 0 ? 'was due' : 'around'} '
        '${shortDateLabel(c.nextChargeAt, now)}.';
  }

  void _clearPill() {
    _undoTimer?.cancel();
    _returning = const {};
    _undoLabel = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// True when the owner picked a category on the card that is not the shop's default, so the
  /// card asks whether it is for new payments from the shop or only this one.
  /// A shop with no default asks nothing: it learns the category.
  static bool asksShop(CheckCard c) =>
      c.payment.edited &&
      c.categoryId != null &&
      c.shopDefaultId != null &&
      c.categoryId != c.shopDefaultId &&
      (c.payment.merchant ?? '').trim().isNotEmpty;

  /// The card's box "Use this category for new payments from the shop". On by default.
  bool useForShop(String id) => !_s.paymentChecks.isOneOff(id);

  void setUseForShop(String id, bool on) {
    _s.paymentChecks.setOneOff(id, !on);
    notifyListeners();
  }

  /// The owner picked where the card [id] counts: a trip id, or [monthChoice].
  void setTripChoice(String id, String choice) {
    _s.paymentChecks.setTripChoice(id, choice);
    _build();
  }

  /// See [PaymentChecks.isSure].
  static bool isSure(CheckCard c) =>
      PaymentChecks.isSure(c.payment, categoryId: c.categoryId, place: c.place);

  /// "Save all" shows when two or more cards wait and Koban is sure of each one.
  bool get canSaveAll {
    final cards = _cards;
    return cards != null && cards.length >= 2 && cards.every(isSure);
  }

  /// Holds the save ([save] true) or the drop of the card [id] for the Undo window.
  void swipe(String id, {required bool save}) {
    final payment = _cards
        ?.where((c) => c.payment.id == id)
        .firstOrNull
        ?.payment;
    if (payment == null) return;
    final what =
        payment.merchant ??
        AmountFormatter.withSymbol(payment.amount, payment.currency);
    _hold([id], '${save ? 'Payment saved' : 'Not a payment'}: $what', save);
  }

  /// Saves every waiting card as one hold, with one Undo.
  void saveAll() {
    final ids = [for (final c in _cards ?? const <CheckCard>[]) c.payment.id];
    if (ids.isEmpty) return;
    _hold(ids, '${ids.length} payments saved', true);
  }

  void _hold(List<String> ids, String what, bool save) {
    // Set the pill before the cards go, so the screen never sees an empty list with no pill.
    _clearPill();
    _undoLabel = '$what · Undo';
    _heldIds = ids;
    _s.paymentChecks.holdAll(ids, save: save);
    _handled += ids.length;
    _undoTimer = Timer(_s.paymentChecks.holdWindow, () {
      _undoLabel = null;
      _notify();
    });
    notifyListeners();
  }

  void undo() {
    _undoTimer?.cancel();
    final ids = _heldIds;
    _heldIds = const [];
    if (ids.isEmpty || !_s.paymentChecks.undo()) {
      _clearPill();
      notifyListeners();
      return;
    }
    _handled = (_handled - ids.length).clamp(0, _handled);
    // Keep the pill until the cards are back on the list, for the same reason as in swipe.
    _returning = ids.toSet();
    _undoTimer = Timer(_undoReturn, () {
      _clearPill();
      _notify();
    });
    notifyListeners();
  }

  /// Writes an edit of a card.
  Future<void> edit(PendingPayment p) async {
    try {
      await _s.paymentChecks.update(p);
    } catch (e, s) {
      developer.log(
        'Edit not saved',
        name: 'CheckPayments',
        error: e,
        stackTrace: s,
      );
    }
  }

  /// Commits the held swipe now. The screen calls it when the app goes to the background.
  void flushHold() {
    _heldIds = const [];
    _clearPill();
    _notify();
    _s.paymentChecks.flushHold();
  }

  @override
  void dispose() {
    _disposed = true;
    _undoTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _s.paymentChecks.flushHold();
    super.dispose();
  }
}
