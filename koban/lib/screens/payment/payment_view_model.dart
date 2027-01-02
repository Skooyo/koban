import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart'
    show ChangeNotifier, debugPrint, immutable;
import 'package:material_ui/material_ui.dart' show DateUtils;

import '../../app/app_services.dart';
import '../../data/database.dart';
import '../../data/expense_repository.dart' show ShopUpdate;
import '../../data/split_repository.dart' show DraftItem, SplitDraft;
import '../../data/spoken_entry.dart';
import '../../data/subscription_repository.dart'
    show SubscriptionMark, SubscriptionMarks;
import '../../data/trip_repository.dart';
import '../../data/undoable.dart';
import '../../data/user_error.dart';
import '../../online/receipt_cloud_client.dart';
import '../../receipts/receipt_photos.dart' show deleteIfCache;
import '../../rules/amount_formatter.dart';
import '../../rules/split_math.dart' show SplitCharges;
import '../../rules/types.dart';
import '../../ui/amount_input.dart';
import '../../ui/category_chips.dart';

/// What the payment page shows. [amountText] is the raw typed text, as `AmountInput.formatter` keeps it.
@immutable
class PaymentForm {
  const PaymentForm({
    required this.amountText,
    required this.type,
    required this.categoryId,
    required this.postTime,
    required this.merchant,
    required this.notes,
    this.privateToGroups = false,
    this.tripChoice,
    this.currency,
  });

  final String amountText;
  final TransactionType type;
  final String? categoryId;
  final int postTime;
  final String merchant;
  final String notes;

  /// True: the payment stays out of the shared totals that group members see.
  final bool privateToGroups;

  /// Where the payment counts: a trip id, or [monthChoice]. Null lets the date decide.
  final String? tripChoice;

  /// The currency of [amountText]. Null while no amount is typed: the trip decides.
  final String? currency;

  PaymentForm copyWith({
    String? amountText,
    TransactionType? type,
    Object? categoryId = _keep,
    int? postTime,
    String? merchant,
    String? notes,
    bool? privateToGroups,
    String? tripChoice,
    Object? currency = _keep,
  }) => PaymentForm(
    amountText: amountText ?? this.amountText,
    type: type ?? this.type,
    categoryId: identical(categoryId, _keep)
        ? this.categoryId
        : categoryId as String?,
    postTime: postTime ?? this.postTime,
    merchant: merchant ?? this.merchant,
    notes: notes ?? this.notes,
    privateToGroups: privateToGroups ?? this.privateToGroups,
    tripChoice: tripChoice ?? this.tripChoice,
    currency: identical(currency, _keep) ? this.currency : currency as String?,
  );

  static const _keep = Object();

  @override
  bool operator ==(Object other) =>
      other is PaymentForm &&
      other.amountText == amountText &&
      other.type == type &&
      other.categoryId == categoryId &&
      other.postTime == postTime &&
      other.merchant == merchant &&
      other.notes == notes &&
      other.privateToGroups == privateToGroups &&
      other.tripChoice == tripChoice &&
      other.currency == currency;

  @override
  int get hashCode => Object.hash(
    amountText,
    type,
    categoryId,
    postTime,
    merchant,
    notes,
    privateToGroups,
    tripChoice,
    currency,
  );
}

/// A payment that the owner said, as the form gets it.
class SpokenFill {
  const SpokenFill(
    this.entry,
    this.heard, {
    this.check,
    this.fromClaude = false,
  });

  final SpokenEntry entry;

  /// The words that the phone heard.
  final String heard;

  /// Claude's check of the words when it can still change [entry], else null.
  final Future<SpeechCheck>? check;

  /// True: [entry] is what Claude read, not what the rules read.
  final bool fromClaude;
}

/// A shop from a recent payment, and the category its latest payment had.
@immutable
class RecentShop {
  const RecentShop(this.name, this.categoryId);

  final String name;
  final String? categoryId;
}

const _recentShopCount = 4;

/// The payment page shows six category chips, then More.
const paymentChipCount = 6;

/// The distinct shops of [newestFirst], by name without case, at most [_recentShopCount].
List<RecentShop> _recentShopsOf(List<Expense> newestFirst) {
  final shops = <String, RecentShop>{};
  for (final e in newestFirst) {
    final name = e.merchant?.trim() ?? '';
    final key = name.toLowerCase();
    if (name.isEmpty) continue;
    final seen = shops[key];
    if (seen == null) {
      if (shops.length == _recentShopCount) continue;
      shops[key] = RecentShop(name, e.categoryId);
    } else if (seen.categoryId == null && e.categoryId != null) {
      shops[key] = RecentShop(seen.name, e.categoryId);
    }
  }
  return shops.values.toList();
}

/// The whole payment as a debt with one person.
@immutable
class PaymentDebt {
  const PaymentDebt({required this.person, required this.iOwe});

  final String person;

  /// True: the owner owes [person]. False: [person] owes the owner.
  final bool iOwe;

  String get label => iOwe ? 'You owe $person' : '$person owes you';
}

/// How the payment page ends.
sealed class PaymentResult {
  const PaymentResult();
}

/// The page closes. [message] shows as a snackbar under the page. Null shows nothing.
/// With [undo], the snackbar has an Undo button.
final class PaymentClosed extends PaymentResult {
  const PaymentClosed(this.message, {this.undo});

  final String? message;
  final Undoable? undo;
}

/// The payment is saved and the split editor opens for it.
final class PaymentOpenSplit extends PaymentResult {
  const PaymentOpenSplit(this.expenseId, {this.message, this.undo});

  final String expenseId;

  /// The snackbar text for [undo].
  final String? message;

  /// The Undo for past payments the save changed. The caller shows it after the split editor closes.
  final Undoable? undo;
}

/// The state and the rules of the payment page: add a payment, or edit one.
class PaymentViewModel extends ChangeNotifier with LoadErrors {
  PaymentViewModel(this._s, {String? expenseId}) : _expenseId = expenseId {
    _categorySub = _s.categories.watchAll().listen((list) {
      _categories = list;
      notifyListeners();
    }, onError: onLoadError);
    _mostUsedSub = _s.categories.watchMostUsedIds(paymentChipCount).listen((
      ids,
    ) {
      _mostUsed = ids;
      notifyListeners();
    }, onError: onLoadError);
    _shopDefaultsSub = _s.merchants.watchAll().listen((map) {
      _shopDefaults = map;
      notifyListeners();
    }, onError: onLoadError);
    // ponytail: reads every saved payment to find 4 shops. Fine for a personal log.
    _recentSub = _s.expenses.watchAllActive().listen((list) {
      _recentShops = _recentShopsOf(list);
      notifyListeners();
    }, onError: onLoadError);
    _marksSub = _s.subscriptions.watchMarks().listen((v) {
      _marks = v;
      notifyListeners();
    }, onError: onLoadError);
    _tripsSub = _s.trips.watchAll().listen((v) {
      _trips = v;
      notifyListeners();
    }, onError: onLoadError);
    if (expenseId == null) {
      _peopleSub = _s.splits.watchRecentPeople().listen((v) {
        _people = v;
        notifyListeners();
      }, onError: onLoadError);
      _setLoaded(
        PaymentForm(
          amountText: '',
          type: TransactionType.withdraw,
          categoryId: null,
          postTime: _s.now().millisecondsSinceEpoch,
          merchant: '',
          notes: '',
        ),
      );
      ready = Future.value();
    } else {
      ready = _load(expenseId);
    }
  }

  final AppServices _s;
  final String? _expenseId;
  StreamSubscription<List<Category>>? _categorySub;
  StreamSubscription<List<String>>? _mostUsedSub;
  StreamSubscription<List<Expense>>? _recentSub;
  StreamSubscription<SubscriptionMarks>? _marksSub;
  SubscriptionMarks _marks = SubscriptionMarks.none;
  StreamSubscription<List<Trip>>? _tripsSub;
  List<Trip> _trips = const [];

  StreamSubscription<List<SplitPeopleData>>? _peopleSub;
  List<SplitPeopleData> _people = const [];
  PaymentDebt? _debt;

  /// The payment is part of a split or a repayment, which are in ringgit.
  bool _inSplit = false;

  SplitDraft? _split;

  /// The saved split of the edited payment, or null.
  SplitDraft? get split => _split;
  List<String> _mostUsed = const [];
  List<RecentShop> _recentShops = const [];

  /// Completes when the form shows. An edit of a missing payment sets [closeNow] first.
  late final Future<void> ready;

  PaymentForm? _form;
  PaymentForm? _initial;
  String? _loadedCategoryId;
  List<Category> _categories = const [];

  /// The amount as the owner typed it or as it was saved. A change of the currency can round or
  /// convert the field, so the way back starts from this.
  (Decimal, String)? _typed;
  bool _saving = false;
  bool _readingReceipt = false;
  String? _fillNote;

  /// The words that filled the form, null when it was not filled from speech.
  String? _heard;
  bool _checking = false;

  /// What the note says about Claude's answer.
  String _claude = '';

  /// The category that Claude put in the form. It is not a pick of the owner.
  String? _claudeCategory;
  bool _disposed = false;
  bool _splitWithFriends = false;
  bool _useForShop = true;
  int _pastCount = 0;
  String _pastKey = '';
  StreamSubscription<Map<String, String>>? _shopDefaultsSub;

  /// Every shop's default category, kept live, so no choice waits on a read.
  Map<String, String> _shopDefaults = const {};
  PaymentResult? _closeNow;

  bool get isEditing => _expenseId != null;

  /// The category the payment had when the page opened. Null when adding.
  String? get loadedCategoryId => _loadedCategoryId;

  /// Null while an edited payment loads.
  PaymentForm? get form => _form;

  /// True when the form is not what the page first showed. The currency only says how to read the amount.
  bool get hasChanges =>
      _debt != null ||
      _form?.copyWith(currency: _initial?.currency) != _initial;

  /// True after the first save or delete, so a double tap cannot act twice.
  bool get saving => _saving;

  List<Category> get categories => _categories;

  /// The category chips: the most used six, with the chosen category on the last chip if needed.
  List<Category> get chipCategories => chipCategoriesFor(
    _categories,
    _mostUsed,
    _form?.categoryId,
    count: paymentChipCount,
  );

  /// The subscription of the shop this payment was saved with, or null. The page links to it.
  /// A shop typed in the form does not count until it is saved.
  SubscriptionMark? get subscription =>
      isEditing ? _marks.of(_initial?.merchant) : null;

  /// Up to four recent shops, newest first, for the chips above the categories.
  List<RecentShop> get recentShops => _recentShops;

  Trip? _tripOf(PaymentForm f) => _trips
      .placeOf(
        postTime: f.postTime,
        type: f.type,
        currency: f.currency ?? 'MYR',
        isSubscription: _marks.of(f.merchant) != null,
        choice: f.tripChoice,
      )
      .trip;

  /// A foreign currency needs a trip with a rate for it. With no amount typed yet, a day of a trip
  /// starts in the first foreign currency of the trip.
  String _currencyOf(PaymentForm f) {
    final trip = _tripOf(f);
    final c =
        f.currency ??
        (trip != null && trip.covers(f.postTime)
            ? trip.rates.keys.firstOrNull
            : null);
    return c != null && trip != null && trip.takes(c) ? c : 'MYR';
  }

  /// The trip the payment counts in, or null for the month.
  Trip? get trip => switch (_form) {
    final f? => _tripOf(f),
    null => null,
  };

  /// The currency of the amount: MYR, or a currency that the trip has a rate for.
  String get currency => switch (_form) {
    final f? => _currencyOf(f),
    null => 'MYR',
  };

  /// The typed amount, or null when there is none.
  Decimal? get amount =>
      AmountInput.toAmount(_form?.amountText ?? '', currency: currency);

  /// The trips this payment can go into. Empty hides the choice.
  List<Trip> get tripChoices => switch (_form) {
    final f? => _trips.choicesFor(
      f.postTime,
      now: _s.now(),
      current: _tripOf(f)?.id,
      currency: _currencyOf(f),
    ),
    null => const [],
  };

  /// The currencies the owner can choose from. Empty hides the choice.
  List<String> get currencies => switch (trip?.rates.keys) {
    final codes? when codes.isNotEmpty && !_inSplit => [...codes, 'MYR'],
    _ => const [],
  };

  /// A split is in ringgit, and only money out can be split.
  bool get canSplit =>
      _form?.type != TransactionType.receive && currency == 'MYR';

  /// True when the owner is in a group.
  bool get inGroups => _s.inGroups.value;

  /// True: Save opens the split editor for the new payment. Only when adding a payment.
  bool get splitWithFriends => _splitWithFriends;

  /// The debt that Save adds for the new payment, or null. Only when adding a payment.
  PaymentDebt? get debt => canSplit ? _debt : null;

  /// The people for the debt, the last used first.
  List<SplitPeopleData> get people => _people;

  /// How many past payments from this shop the picked category would change.
  int get pastCount => _pastCount;

  /// The category the shop gets by default. Null when Koban has none for it.
  String? get shopDefaultId => _defaultOf(_form?.merchant);

  String? _defaultOf(String? shop) =>
      _shopDefaults[_s.merchants.normalizeKey(shop)];

  /// True when the owner picked a category that is not the shop's default, so the page asks
  /// whether it is for all payments from the shop or only this one. A new shop asks nothing.
  bool get showShopChoice {
    final f = _form;
    return f != null && _asksShop(f);
  }

  bool _asksShop(PaymentForm f) {
    final shopDefault = _defaultOf(f.merchant);
    return f.categoryId != null &&
        f.categoryId != _claudeCategory &&
        f.categoryId != _loadedCategoryId &&
        f.merchant.trim().isNotEmpty &&
        f.categoryId != shopDefault &&
        (shopDefault != null || _pastCount > 0);
  }

  /// The checkbox "Use this category for all payments from the shop". On by default.
  bool get useForShop => _useForShop;

  /// What a save of [f] does to the shop. Past payments change only when the box showed and
  /// was ticked. Unticked: only this payment. A shop with no default learns the category when
  /// the category or the shop changed. A payment left as it was never touches the shop.
  ShopUpdate _shopUpdate(PaymentForm f) {
    if (_asksShop(f)) {
      return _useForShop ? ShopUpdate.setDefaultAndPast : ShopUpdate.none;
    }
    // A guess that the owner only saved is for this payment.
    if (f.categoryId == _claudeCategory) return ShopUpdate.none;
    String shop(PaymentForm? f) => f?.merchant.trim().toLowerCase() ?? '';
    final changed =
        f.categoryId != _loadedCategoryId || shop(f) != shop(_initial);
    return changed && _defaultOf(f.merchant) == null
        ? ShopUpdate.setDefault
        : ShopUpdate.none;
  }

  /// Set when the page must close at once: the edited payment does not exist.
  PaymentResult? get closeNow => _closeNow;

  void _setLoaded(PaymentForm f) {
    _initial = f;
    _form = f;
  }

  Future<void> _load(String id) async {
    final Expense? e;
    try {
      e = await _s.expenses.getById(id);
      _trips = await _s.trips.getAll();
      final bill = await _s.splits.billForExpense(id);
      _split = bill == null ? null : await _s.splits.loadDraft(bill.id);
    } catch (error, stack) {
      if (!_disposed) onLoadError(error, stack);
      return;
    }
    if (_disposed) return;
    if (e == null) {
      _closeNow = const PaymentClosed(null);
    } else {
      _loadedCategoryId = e.categoryId;
      _inSplit = e.countedAmount != null;
      _typed = (e.amount, e.currency);
      _setLoaded(
        PaymentForm(
          amountText: AmountInput.fromAmount(e.amount, currency: e.currency),
          type: e.transactionType,
          categoryId: e.categoryId,
          postTime: e.notificationPostTime,
          merchant: e.merchant ?? '',
          notes: e.notes ?? '',
          privateToGroups: e.privateToGroups,
          tripChoice: e.tripId ?? monthChoice,
          currency: e.currency,
        ),
      );
    }
    notifyListeners();
  }

  void _edit(PaymentForm Function(PaymentForm) change) {
    final f = _form;
    if (f == null) return;
    var next = change(f);
    final was = _currencyOf(f);
    final before = AmountInput.toAmount(f.amountText, currency: was);
    if (before != null &&
        was != 'MYR' &&
        next.currency == f.currency &&
        _currencyOf(next) != was) {
      // The payment left its trip, so it becomes ringgit at the rate of that trip.
      next = next.copyWith(
        amountText: AmountInput.fromAmount(_tripOf(f)!.toRinggit(before, was)),
        currency: 'MYR',
      );
    }
    _form = next;
    notifyListeners();
    _countPast();
  }

  /// Counts the past payments the picked category would change, when the shop, category or direction changed.
  Future<void> _countPast() async {
    final f = _form;
    final category = f?.categoryId;
    if (f == null || category == null) return;
    final key = '${f.merchant.trim().toLowerCase()}|${f.type.dbName}|$category';
    if (key == _pastKey) return;
    _pastKey = key;
    _pastCount = 0;
    _useForShop = true;
    final count = await _s.expenses.countPastForShop(
      f.merchant,
      f.type,
      category,
      excludeId: _expenseId,
    );
    if (_disposed || key != _pastKey) return;
    _pastCount = count;
    notifyListeners();
  }

  void setAmount(String text) {
    _edit((f) => f.copyWith(amountText: text, currency: _currencyOf(f)));
    final typed = amount;
    _typed = typed == null ? null : (typed, currency);
  }

  /// Keeps the typed number, now in [currency]. A saved foreign payment becomes ringgit at the
  /// rate of its trip, as on a card of Check payments.
  void setCurrency(String currency) {
    final was = this.currency;
    if (currency == was) return;
    final (typed, typedIn) = _typed ?? (Decimal.zero, 'MYR');
    final convert = isEditing && currency == 'MYR' && typedIn != 'MYR';
    _edit(
      (f) => f.copyWith(
        amountText: AmountInput.fromAmount(
          convert ? trip!.toRinggit(typed, was) : typed,
          currency: currency,
        ),
        currency: currency,
      ),
    );
  }

  void setTripChoice(String choice) =>
      _edit((f) => f.copyWith(tripChoice: choice));
  void setType(TransactionType t) => _edit((f) => f.copyWith(type: t));
  void setCategory(String? id) {
    _claudeCategory = null;
    _edit((f) => f.copyWith(categoryId: id));
  }

  void setDate(int ms) => _edit((f) => f.copyWith(postTime: ms));

  /// A recent-shop chip: fills Shop, and the shop's default category, else the one it last had.
  /// Not only the last one: that may be a one-off, and would offer to become the default.
  void pickRecentShop(RecentShop shop) => _edit(
    (f) => f.copyWith(
      merchant: shop.name,
      categoryId: _defaultOf(shop.name) ?? shop.categoryId ?? f.categoryId,
    ),
  );

  /// True while Koban reads the photo of a receipt.
  bool get readingReceipt => _readingReceipt;

  /// What Koban filled in from a receipt or from speech, or null when the owner types it all.
  String? get fillNote {
    final heard = _heard;
    if (heard == null) return _fillNote;
    final none = amount == null;
    final start = 'Koban heard “$heard”${none ? ', but no amount' : ''}. ';
    if (_checking) return '${start}Claude is checking it…';
    final end = none ? 'Type the amount.' : 'Check it before you save.';
    return '$start$_claude$end';
  }

  /// Fills the form from the receipt photo at [path]. What the owner typed in the meantime stays.
  // ponytail: the phone read only. The split editor also asks Claude, which costs a read of the day
  // and sends the photo out. Do the same here if the phone misses too many totals.
  Future<void> readReceipt(String path) async {
    _readingReceipt = true;
    notifyListeners();
    final draft = (await _s.receiptReader.read(path))?.draft;
    try {
      await deleteIfCache(path, (await _s.cacheDir()).path);
    } catch (e) {
      debugPrint('Koban: receipt photo not deleted (${e.runtimeType})');
    }
    if (_disposed) return;
    _readingReceipt = false;
    final total = draft?.printedTotal;
    _fillNote = draft == null
        ? 'Could not read this receipt. Type the amount.'
        : total == null
        ? 'No total found on the receipt. Type the amount.'
        : 'Filled in from the receipt. Check the amount.';
    final typed = _form!.amountText.isNotEmpty;
    final shop = draft?.merchant?.trim() ?? '';
    final date = draft?.dateMillis;
    _edit((f) {
      final merchant = f.merchant.isEmpty ? shop : f.merchant;
      return f.copyWith(
        merchant: merchant,
        categoryId: f.categoryId ?? _defaultOf(merchant),
        // A receipt of today keeps the time of now.
        postTime: date == null || _isToday(date) ? f.postTime : date,
      );
    });
    if (total != null && !typed) {
      setAmount(AmountInput.fromAmount(total, currency: currency));
    }
  }

  /// Fills the form from what the owner [said], then from Claude's check of it.
  Future<void> fillSpoken(SpokenFill said) async {
    final e = said.entry;
    // The currency of a trip and the category of the shop need these, and the streams can be later.
    _trips = await _s.trips.getAll();
    final category = await _s.merchants.categoryIdForMerchant(e.shop);
    if (_disposed) return;
    final amount = e.amount;
    _heard = said.heard;
    _checking = said.check != null;
    if (said.fromClaude) {
      if (category == null) _claudeCategory = e.categoryId;
      _claude =
          'Claude read it as one payment of ${AmountFormatter.withSymbol(amount!, e.currency)}. ';
    }
    _edit(
      (f) => f.copyWith(
        type: e.type,
        merchant: e.shop,
        notes: e.notes,
        categoryId: category ?? e.categoryId,
        postTime: e.postTime,
        currency: amount == null ? f.currency : e.currency,
      ),
    );
    if (amount != null) {
      setAmount(AmountInput.fromAmount(amount, currency: currency));
    }
    final check = said.check;
    if (check == null) return;
    final filled = _form!;
    final answer = await check;
    switch (answer) {
      case SpeechNotChecked(:final why):
        _claude = '$why ';
      case SpeechChecked(:final payments) when payments.length != 1:
        _claude = payments.isEmpty
            ? 'Claude found no payment in it. '
            : 'Claude heard ${payments.length} payments, and this form has one. ';
      case SpeechChecked(:final payments):
        final categories = await _s.categories.getAll();
        final claude = spokenEntries(
          payments,
          _trips,
          categories,
          _s.now(),
        ).single;
        final shopDefault = await _s.merchants.categoryIdForMerchant(
          claude.shop,
        );
        if (_disposed || _saving) return;
        _claude = _takeClaude(claude, filled, shopDefault);
    }
    if (_disposed || _saving) return;
    _checking = false;
    notifyListeners();
  }

  /// Puts the values of [c] in each field that still has the value of [filled], and gives
  /// the text about it. A value that Claude did not hear clears nothing.
  String _takeClaude(SpokenEntry c, PaymentForm filled, String? shopDefault) {
    final f = _form!;
    bool differs(String heard, String now, String was) =>
        heard.isNotEmpty &&
        now == was &&
        heard.toLowerCase() != was.toLowerCase();
    DateTime day(int ms) =>
        DateUtils.dateOnly(DateTime.fromMillisecondsSinceEpoch(ms));

    final shop = differs(c.shop, f.merchant, filled.merchant);
    final note = differs(c.notes, f.notes, filled.notes);
    // Claude gives today when it heard no day. That must not undo a day that the phone heard.
    final otherDay =
        f.postTime == filled.postTime &&
        !_isToday(c.postTime) &&
        day(c.postTime) != day(f.postTime);
    // A day in or out of a trip can change the currency, and the amount with it. The owner decides that.
    final movesMoney =
        otherDay &&
        _currencyOf(f.copyWith(postTime: c.postTime)) != _currencyOf(f);
    final date = otherDay && !movesMoney;
    final type = f.type == filled.type && c.type != f.type;
    final wasCurrency = _currencyOf(filled);
    final was = AmountInput.toAmount(filled.amountText, currency: wasCurrency);
    final untouched =
        f.amountText == filled.amountText && f.currency == filled.currency;
    // Claude's category, only when the owner picked none and the shop has no saved one.
    final guess =
        f.categoryId == filled.categoryId &&
            (shop ? shopDefault : f.categoryId ?? _defaultOf(f.merchant)) ==
                null
        ? c.categoryId
        : null;
    if (guess != null) _claudeCategory = guess;
    _edit(
      (f) => f.copyWith(
        merchant: shop ? c.shop : f.merchant,
        categoryId:
            guess ??
            (shop && f.categoryId == filled.categoryId
                ? shopDefault
                : f.categoryId),
        notes: note ? c.notes : f.notes,
        postTime: date ? c.postTime : f.postTime,
        type: type ? c.type : f.type,
      ),
    );
    var money = false;
    final heard = c.amount;
    // The owner can have moved the payment to a day or trip that does not take this money.
    if (heard != null &&
        !c.needsRate &&
        !movesMoney &&
        untouched &&
        (heard != was || c.currency != wasCurrency) &&
        _currencyOf(_form!.copyWith(currency: c.currency)) == c.currency) {
      money = true;
      _edit((f) => f.copyWith(currency: c.currency));
      setAmount(AmountInput.fromAmount(heard, currency: c.currency));
    }

    final changed = [
      if (money)
        was == null
            ? 'the amount'
            : 'the amount (it was ${AmountFormatter.withSymbol(was, wasCurrency)})',
      if (shop) 'the shop',
      if (note) 'the note',
      if (date) 'the date',
      if (type) 'Spent or Received',
    ];
    final list = changed.length < 2
        ? changed.join()
        : '${changed.sublist(0, changed.length - 1).join(', ')} and ${changed.last}';
    final text = [
      if (changed.isNotEmpty) 'Claude changed $list. ',
      if (guess != null) 'Claude picked the category. ',
      if (movesMoney)
        'Claude heard another day, so look at the date. '
      else if (c.needsRate)
        'Claude heard ${AmountFormatter.withSymbol(heard!, c.currency)}, which needs a trip with a rate. ',
    ].join();
    return text.isEmpty ? 'Claude read it too. ' : text;
  }

  bool _isToday(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final n = _s.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  void setMerchant(String s) => _edit((f) => f.copyWith(merchant: s));
  void setNotes(String s) => _edit((f) => f.copyWith(notes: s));

  void setSplitWithFriends(bool on) {
    _splitWithFriends = on;
    if (on) _debt = null;
    notifyListeners();
  }

  /// A payment is a debt or a split, not both.
  void setDebt(PaymentDebt? debt) {
    _debt = debt;
    if (debt != null) _splitWithFriends = false;
    notifyListeners();
  }

  void setUseForShop(bool on) {
    _useForShop = on;
    notifyListeners();
  }

  void setPrivateToGroups(bool on) =>
      _edit((f) => f.copyWith(privateToGroups: on));

  /// Saves the payment. Returns null when there is no valid amount or a save is under way.
  /// With [splitWithFriends] on, the split editor opens for the new payment.
  Future<PaymentResult?> save() =>
      _persist(split: _splitWithFriends && canSplit);

  /// Saves the edited payment, then asks for the split editor of it.
  /// Returns null when adding, when there is no valid amount, or when a save is under way.
  Future<PaymentResult?> saveAndSplit() async {
    if (_expenseId == null) return null;
    return _persist(split: true);
  }

  Future<PaymentResult?> _persist({required bool split}) async {
    final f = _form;
    final amount = this.amount;
    if (f == null || amount == null || _saving) return null;
    _saving = true;
    notifyListeners();
    final shop = _shopUpdate(f);
    final merchant = f.merchant.trim().isEmpty ? null : f.merchant;
    final notes = f.notes.trim().isEmpty ? null : f.notes;
    final id = _expenseId;
    final currency = this.currency;
    final tripId = trip?.id;
    final debt = id == null ? this.debt : null;
    final Undoable? undo;
    if (id == null) {
      final added = await _s.db.transaction(() async {
        final added = await _s.expenses.addManualExpense(
          amount: amount,
          merchant: merchant,
          postTime: f.postTime,
          categoryId: f.categoryId,
          notes: notes,
          type: f.type,
          privateToGroups: f.privateToGroups,
          currency: currency,
          tripId: tripId,
          shop: shop,
        );
        if (debt != null) await _addDebt(debt, added.id, amount, f);
        return added;
      });
      undo = added.undo;
      if (split) {
        return PaymentOpenSplit(
          added.id,
          message: _savedMessage(undo, f),
          undo: undo,
        );
      }
    } else {
      undo = await _s.expenses.updateExpense(
        id,
        amount: amount,
        merchant: merchant,
        postTime: f.postTime,
        categoryId: f.categoryId,
        notes: notes,
        type: f.type,
        privateToGroups: f.privateToGroups,
        currency: currency,
        tripId: Value(tripId),
        shop: shop,
      );
      if (split) {
        return PaymentOpenSplit(
          id,
          message: _savedMessage(undo, f),
          undo: undo,
        );
      }
    }
    return PaymentClosed(
      id != null && undo == null
          ? null
          : [
              _savedMessage(undo, f),
              if (debt != null)
                '${debt.label} ${AmountFormatter.withSymbol(amount, currency)}',
            ].join('. '),
      undo: undo,
    );
  }

  /// "I owe" is an item on the page of the person, and the payment stays spending.
  /// "They owe me" is a split where the other person has everything, so none of it is spending.
  Future<void> _addDebt(
    PaymentDebt debt,
    String expenseId,
    Decimal amount,
    PaymentForm f,
  ) async {
    final what = [
      f.merchant.trim(),
      f.notes.trim(),
    ].where((s) => s.isNotEmpty).firstOrNull;
    if (debt.iOwe) {
      final person = await _s.people.addPerson(debt.person);
      await _s.people.addOwedItem(
        person,
        what ?? 'Payment',
        amount,
        f.postTime,
      );
      return;
    }
    // The save finds the person by name, or adds one.
    const id = 'debtor';
    await _s.splits.saveSplit(
      SplitDraft(
        billId: null,
        merchant: what,
        billTime: f.postTime,
        currency: 'MYR',
        printedTotal: amount,
        items: [
          DraftItem(
            name: what ?? 'Payment',
            quantity: 1,
            price: amount,
            sharedBy: const {id},
          ),
        ],
        charges: SplitCharges(),
        people: [
          SplitPeopleData(
            id: id,
            name: debt.person,
            lastUsedAt: 0,
            archived: false,
          ),
        ],
        linkedExpenseId: expenseId,
      ),
    );
  }

  /// With past payments changed, the message says what Undo puts back.
  String _savedMessage(Undoable? undo, PaymentForm f) {
    final n = undo?.changed ?? 0;
    if (n == 0) return 'Payment saved';
    final category = _categories.where((c) => c.id == f.categoryId);
    final name = category.isEmpty ? 'this category' : category.first.name;
    return 'Payment saved. $n past ${f.merchant.trim()} '
        '${n == 1 ? 'payment' : 'payments'} now $name';
  }

  /// The payment no longer counts in totals. Returns null when a save or delete is under way.
  Future<PaymentResult?> delete() async {
    final id = _expenseId;
    if (id == null || _saving) return null;
    _saving = true;
    notifyListeners();
    final e = await _s.expenses.getById(id);
    final undo = await _s.expenses.dismissExpense(id);
    final shop = e?.merchant?.trim() ?? '';
    final what = [
      if (shop.isNotEmpty) shop,
      if (e != null) AmountFormatter.withSymbol(e.amount, e.currency),
    ];
    return PaymentClosed(
      what.isEmpty ? 'Payment deleted' : 'Payment deleted: ${what.join(', ')}',
      undo: undo,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _categorySub?.cancel();
    _shopDefaultsSub?.cancel();
    _mostUsedSub?.cancel();
    _recentSub?.cancel();
    _marksSub?.cancel();
    _tripsSub?.cancel();
    _peopleSub?.cancel();
    super.dispose();
  }
}
