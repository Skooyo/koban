import '../data/subscription_repository.dart';
import '../screens/subscriptions/subscription_text.dart';
import '../ui/date_labels.dart';
import 'periods.dart';
import 'subscription_rules.dart';

/// One phone notification that Koban asks Android to show at [atMs].
class Reminder {
  const Reminder({
    required this.id,
    required this.atMs,
    required this.title,
    required this.text,
    required this.subscriptionId,
  });

  /// The number of the notification and of its alarm. It stays the same for one subscription.
  final int id;
  final int atMs;
  final String title;
  final String text;
  final String subscriptionId;

  @override
  bool operator ==(Object other) =>
      other is Reminder &&
      other.id == id &&
      other.atMs == atMs &&
      other.title == title &&
      other.text == text &&
      other.subscriptionId == subscriptionId;

  @override
  int get hashCode => Object.hash(id, atMs, title, text, subscriptionId);

  @override
  String toString() => 'Reminder($id, $atMs, $title)';
}

/// What Koban reminds the owner of, and when. Pure: no database, no clock, no phone.
abstract final class SubscriptionReminders {
  /// The hour of a reminder, Malaysia time.
  static const hour = 9;

  /// The reminders to schedule for [subs] at time [nowMs], at most one for each subscription.
  /// A reminder in the past is left out. A cancelled or ignored subscription has none.
  static List<Reminder> plan(Iterable<TrackedSubscription> subs, int nowMs) {
    final out = <Reminder>[];
    for (final s in subs) {
      if (s.state != SubscriptionState.tracking) continue;
      final r = switch (s) {
        TrackedCharges() => _charge(s),
        TrackedTrial() => _trial(s),
      };
      if (r != null && r.atMs > nowMs) out.add(r);
    }
    return out;
  }

  /// A stable positive 31-bit number for [text] (FNV-1a). The same text always gives the same number.
  static int stableId(String text) {
    var h = 0x811c9dc5;
    for (final unit in text.codeUnits) {
      h = ((h ^ unit) * 0x01000193) & 0xffffffff;
    }
    return h & 0x7fffffff;
  }

  static Reminder? _charge(TrackedCharges s) {
    final next = s.nextChargeAt;
    final amount = s.latestAmount;
    if (next == null || amount == null) return null;
    final at = _remindAt(next, s.remindDaysBefore);
    return Reminder(
      id: stableId(s.id),
      atMs: at,
      title: '${s.name} renews ${_when(s.remindDaysBefore)}',
      text:
          'About ${wholeMoneyIn(amount, s.currency)} on ${_date(next, at)}. '
          "Cancel before then if you don't use it.",
      subscriptionId: s.id,
    );
  }

  static Reminder _trial(TrackedTrial s) {
    final at = _remindAt(s.trialEndsAt, s.remindDaysBefore);
    final price = s.priceAfterTrial;
    return Reminder(
      id: stableId(s.id),
      atMs: at,
      title: '${s.name} trial ends ${_when(s.remindDaysBefore)}',
      text: price == null
          ? "Cancel it before then if you don't want it."
          : 'Then ${moneyIn(price, s.currency)} ${perPeriod(s.period)}. '
                'Cancel today to pay nothing.',
      subscriptionId: s.id,
    );
  }

  /// 09:00 Malaysia time on the day [days] days before the day of [eventMs].
  static int _remindAt(int eventMs, int days) {
    final day = GroupPeriodMath.malaysiaDay(
      DateTime.fromMillisecondsSinceEpoch(
        SubscriptionRules.addDays(eventMs, -days),
        isUtc: true,
      ),
    );
    return GroupPeriodMath.malaysiaDayStartMs(day) +
        const Duration(hours: hour).inMilliseconds;
  }

  /// "today", "tomorrow" or "in 3 days".
  static String _when(int days) => dueText(days).toLowerCase();

  /// The date of [ms]. The year shows only when it is not the year of the reminder at [atMs].
  static String _date(int ms, int atMs) => shortDateLabel(
    ms,
    DateTime.fromMillisecondsSinceEpoch(atMs, isUtc: true),
  );
}
