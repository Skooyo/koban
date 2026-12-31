import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../data/budget_repository.dart';
import '../../data/category_repository.dart';
import '../../data/undoable.dart';
import '../../online/group_repository.dart';
import '../../rules/periods.dart';
import '../../theme/koban_theme.dart';
import '../../theme/tokens.dart';
import '../../ui/budget_lines.dart';
import '../../ui/kit.dart';
import '../../ui/money.dart';
import '../../ui/header.dart';
import '../../ui/undo_snack_bar.dart';
import 'group_dialogs.dart';
import 'groups_view_model.dart';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// [n] with its English suffix: 1st, 2nd, 3rd, 4th, 11th.
String ordinal(int n) {
  final suffix = n % 100 >= 11 && n % 100 <= 13
      ? 'th'
      : switch (n % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return '$n$suffix';
}

/// The color of a category name: the color of the built-in category with this
/// name (case ignored), else the color of "other". A person's own categories use "other".
Color _categoryColor(BuildContext context, String name) {
  final id = CategoryRepository.defaults
      .where((c) => c.name.toLowerCase() == name.toLowerCase())
      .map((c) => c.id)
      .firstOrNull;
  return categoryColor(context, id ?? 'other');
}

/// The page of one group. A port of the 0.1.1 `GroupsScreen.kt` `GroupScreen` and `GroupBody`.
class GroupScreen extends StatefulWidget {
  const GroupScreen(this.groupId, {this.madeName, super.key});

  final String groupId;

  /// Set when the person just made this group: the page shows the group code
  /// and Share code first, and a snackbar says "[madeName] made".
  final String? madeName;

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  GroupsViewModel? _vm;
  var _closing = false;

  /// True while a dialog or an action of a dialog runs. A second tap does nothing.
  var _asking = false;
  var _pulling = false;

  /// The user id of the member whose categories show.
  String? _open;
  var _help = false;

  /// The join requests that the owner declined and that wait for the end of the
  /// Undo window. They stay hidden. The server call runs when the window ends.
  final _declined = <String>{};

  @override
  void initState() {
    super.initState();
    final made = widget.madeName;
    if (made != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$made made')));
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vm ??= GroupsViewModel(AppScope.of(context), groupId: widget.groupId)
      ..addListener(_onChange);
  }

  @override
  void dispose() {
    _vm
      ?..removeListener(_onChange)
      ..dispose();
    super.dispose();
  }

  /// Closes the page one time, and only when no dialog is over it.
  void _close() {
    if (_closing || !mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _closing = true;
    Navigator.of(context).pop();
  }

  void _onChange() {
    final vm = _vm!;
    if (!vm.groupExists) _close();
    if (vm.message != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showMessage());
    }
  }

  void _showMessage() {
    final vm = _vm!;
    final m = vm.message;
    if (!mounted || m == null) return;
    vm.messageShown();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  /// Runs [show] when no other dialog of this page is open.
  Future<void> _ask(Future<void> Function() show) async {
    if (_asking) return;
    _asking = true;
    try {
      await show();
    } finally {
      _asking = false;
    }
  }

  Future<void> _pull() async {
    setState(() => _pulling = true);
    try {
      await _vm!.refresh();
    } finally {
      if (mounted) setState(() => _pulling = false);
    }
  }

  Future<void> _rename(GroupSummary g) => _ask(
    () => askNameAndRun(
      context,
      _vm!,
      title: 'Rename group',
      label: 'Group name',
      start: g.name,
      confirm: 'Save',
      max: 40,
      action: (r, name) => r.rename(g.id, name),
    ),
  );

  Future<void> _newCode(GroupSummary g) => _ask(
    () => askConfirmAndRun(
      context,
      _vm!,
      title: 'Make a new code?',
      body: 'The old code stops working. Members stay in the group.',
      confirm: 'Make new code',
      action: (r) => r.newCode(g.id),
    ),
  );

  Future<void> _leave(GroupSummary g) => _ask(
    () => askConfirmAndRun(
      context,
      _vm!,
      title: 'Leave ${g.name}?',
      body: 'Members stop seeing your totals and budgets. To come back, ask the owner again with the group code.',
      confirm: 'Leave group',
      destructive: true,
      action: (r) => r.leave(g.id),
      onOk: _close,
    ),
  );

  Future<void> _remove(GroupSummary g, Member m) => _ask(
    () => askConfirmAndRun(
      context,
      _vm!,
      title: 'Remove ${m.alias}?',
      body:
          "${m.alias} stops seeing this group, and the members stop seeing ${m.alias}'s totals and budgets.",
      confirm: 'Remove',
      destructive: true,
      action: (r) => r.remove(g.id, m.userId),
    ),
  );

  Future<void> _handOver(GroupSummary g, Member m) => _ask(
    () => askConfirmAndRun(
      context,
      _vm!,
      title: 'Make ${m.alias} the owner?',
      body:
          '${m.alias} can then approve requests and remove members. You stay a member.',
      confirm: 'Make owner',
      action: (r) => r.handOver(g.id, m.userId),
    ),
  );

  Future<void> _share(GroupSummary g) async {
    final device = AppScope.of(context).device;
    try {
      await device.shareText(
        'Join my Koban group ${g.name}. In Koban, open Groups, tap Join with a group code, and type ${g.code}. No Koban yet? Ask me for an invite code.',
        chooserTitle: 'Share group code',
      );
    } catch (e) {
      // ONLINE LOGS rule R1: the type only.
      debugPrint('Koban: share failed (${e.runtimeType})');
    }
  }

  /// Hides the request at once, and tells the server only when the Undo window ends.
  void _decline(GroupsViewModel vm, JoinRequest r) {
    final messenger = ScaffoldMessenger.of(context);
    // ponytail: the decline is only held on this phone. If the app dies inside the
    // Undo window, the request stays open on the server. Upgrade: a server undecline
    // RPC, so the decline can run at once and Undo can take it back.
    setState(() => _declined.add(r.userId));
    showUndoSnackBar(
      messenger,
      'Request from ${r.alias} declined',
      undo: Undoable(
        undo: () async {
          if (mounted) setState(() => _declined.remove(r.userId));
        },
        commit: () async {
          // run() returns at once while another action runs, so wait for it.
          while (vm.busy) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          await vm.run(
            (x) => x.answer(r, false),
            onError: (e) => messenger.showSnackBar(SnackBar(content: Text(e))),
          );
          if (mounted) setState(() => _declined.remove(r.userId));
        },
      ),
    );
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Code copied')));
  }

  @override
  Widget build(BuildContext context) {
    final vm = _vm!;
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final d = vm.detail;
        final state = vm.state;
        final isOwner = d != null && d.group.ownerId == state.userId;
        final failed = d == null && vm.loadFailed && !state.loading;
        final theme = Theme.of(context);
        return Scaffold(
          body: Stack(
            children: [
              RefreshIndicator(
                onRefresh: _pull,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  children: [
                    KobanHeader(
                      title: d?.group.name ?? 'Group',
                      action: d != null && isOwner
                          ? PopupMenuButton<VoidCallback>(
                              tooltip: 'Group actions',
                              icon: const Icon(Icons.more_vert),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onSelected: (action) => action(),
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: () => _rename(d.group),
                                  child: const Text('Rename group'),
                                ),
                              ],
                            )
                          : null,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                      child: d != null
                          ? _body(context, vm, d, isOwner)
                          : failed
                          ? Column(
                              spacing: 12,
                              children: [
                                Icon(
                                  Icons.cloud_off,
                                  size: 48,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                Text(
                                  'Could not load the group.',
                                  style: theme.textTheme.titleMedium,
                                ),
                                Text(
                                  'Check the internet connection, then try again.',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium,
                                ),
                                TonalButton('Try again', _pull),
                              ],
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
              if (state.loading && !_pulling)
                const Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: EdgeInsets.only(top: 96),
                    child: RefreshProgressIndicator(),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _body(
    BuildContext context,
    GroupsViewModel vm,
    GroupDetail d,
    bool isOwner,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final s = AppScope.of(context);
    final now = s.now();
    final me = vm.state.userId;
    final period = vm.period;
    final mine = d.members.where((m) => m.userId == me).firstOrNull;
    final today = GroupPeriodMath.malaysiaDay(now);
    final ranked = [for (final (i, m) in d.members.indexed) (i, m)]
      ..sort(
        (a, b) => b.$2.total.compareTo(a.$2.total) != 0
            ? b.$2.total.compareTo(a.$2.total)
            : a.$1.compareTo(b.$1),
      );
    final top = ranked.fold(
      0.0,
      (t, r) => r.$2.total.toDouble() > t ? r.$2.total.toDouble() : t,
    );
    Widget card(Widget child, {Border? border}) => DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(KobanRadius.r24),
        border: border,
      ),
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );
    final made = widget.madeName != null;
    final requests = [
      for (final r in d.requests)
        if (!_declined.contains(r.userId)) r,
    ];
    final codeCard = card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Group code',
                      style: theme.textTheme.bodySmall!.copyWith(color: muted),
                    ),
                    Text(d.group.code, style: theme.textTheme.headlineSmall),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => _copy(d.group.code),
                tooltip: 'Copy code',
                icon: const Icon(Icons.copy),
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              TonalButton(
                'Share code',
                () => _share(d.group),
                icon: Icons.share,
              ),
              if (isOwner)
                TextButton(
                  onPressed: () => _newCode(d.group),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                  child: const Text('Make a new code'),
                ),
            ],
          ),
        ],
      ),
    );
    final requestsCard = isOwner && requests.isNotEmpty
        ? card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    '${requests.length} join ${requests.length == 1 ? 'request' : 'requests'}',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                for (final r in requests)
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      children: [
                        InitialsAvatar(r.alias, size: 36),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.alias, style: theme.textTheme.bodyLarge),
                                if (r.sentAt != null)
                                  Text(
                                    'Asked ${_asked(r.sentAt!)}',
                                    style: theme.textTheme.bodySmall!.copyWith(
                                      color: muted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _decline(vm, r),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            foregroundColor: scheme.onSurface,
                          ),
                          child: const Text('Decline'),
                        ),
                        TonalButton(
                          'Approve',
                          () => vm.run((x) => x.answer(r, true)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            border: Border.all(color: scheme.primary),
          )
        : null;
    final days = GroupPeriodMath.daysLeft(period, today: today);
    final back = vm.back;
    final month = period == Period.month;
    final start = vm.shownStart;
    // The server shows the others only from the week or month I joined, so stop there.
    final joined = mine == null
        ? null
        : GroupPeriodMath.start(
            GroupPeriodMath.malaysiaDay(mine.joinedAt),
            period,
          );
    final canGoBack = joined != null && start.isAfter(joined);
    String short(DateTime x) =>
        '${x.day} ${_months[x.month - 1].substring(0, 3)}';
    final shownLabel = month
        ? MonthNav.label(YearMonth(start.year, start.month))
        : '${short(start)} – ${short(start.add(const Duration(days: 6)))}';
    final summary = card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: canGoBack ? () => vm.setBack(back + 1) : null,
                color: scheme.onSurface,
                tooltip: month ? 'Previous month' : 'Previous week',
                icon: const Icon(Icons.keyboard_arrow_left),
              ),
              Expanded(
                child: Text(
                  shownLabel,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              IconButton(
                onPressed: back > 0 ? () => vm.setBack(back - 1) : null,
                color: scheme.onSurface,
                tooltip: month ? 'Next month' : 'Next week',
                icon: const Icon(Icons.keyboard_arrow_right),
              ),
            ],
          ),
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Text(
                      month
                          ? 'You spent in ${_months[start.month - 1]}'
                          : back == 0
                          ? 'You spent this week'
                          : 'You spent that week',
                      style: theme.textTheme.bodyMedium!.copyWith(color: muted),
                    ),
                    SegmentedControl(
                      labels: const ['Week', 'Month'],
                      selectedIndex: period == Period.week ? 0 : 1,
                      onPick: (i) => vm.setPeriod(Period.values[i]),
                    ),
                  ],
                ),
                if (mine != null) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: MoneyText(
                      rm(mine.total),
                      style: theme.textTheme.displayMedium,
                      color: scheme.onSurface,
                    ),
                  ),
                  Text(
                    '${ordinal(d.members.indexOf(mine) + 1)} most spent of ${d.members.length}.'
                    '${back > 0 ? '' : ' Resets in $days ${days == 1 ? 'day' : 'days'}.'}',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    final nothing = d.members.every((m) => m.total <= Decimal.zero);
    final items = <Widget>[
      if (made) codeCard,
      ?requestsCard,
      summary,
      card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Members, most spent first',
                      style: theme.textTheme.titleSmall!.copyWith(color: muted),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _help = !_help),
                  tooltip: _help
                      ? 'Hide how to read this list'
                      : 'How to read this list',
                  icon: const Icon(Icons.info_outline),
                ),
              ],
            ),
            if (nothing)
              Text(
                'Nothing to rank yet. Totals show after members send them.',
                style: theme.textTheme.bodyMedium,
              ),
            for (final (rank, (_, m)) in ranked.indexed)
              _MemberRow(
                key: ValueKey(m.userId),
                member: m,
                rank: rank + 1,
                isMe: m.userId == me,
                isGroupOwner: m.userId == d.group.ownerId,
                isOwner: isOwner,
                expanded: _open == m.userId,
                now: now,
                barFraction: top > 0
                    ? (m.total.toDouble() / top).clamp(0.02, 1.0)
                    : 1,
                onToggle: () =>
                    setState(() => _open = _open == m.userId ? null : m.userId),
                onRemove: () => _remove(d.group, m),
                onHandOver: () => _handOver(d.group, m),
              ),
            if (_help)
              Text(
                'Members are listed by total spending. A higher total is not a win. Tap a member to see their categories, in their own names.'
                '${month && back == 0 ? ' The ring shows the budget nearest its limit: green, amber from 80%, red at the limit.' : ''}',
                style: theme.textTheme.bodySmall!.copyWith(color: muted),
              ),
          ],
        ),
      ),
      if (!made) codeCard,
      card(
        Row(
          spacing: 12,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.surfaceContainerHigh,
              ),
              child: ExcludeSemantics(
                child: Icon(Icons.lock, size: 20, color: muted),
              ),
            ),
            Expanded(
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Only category totals and budgets are shared',
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      'Your shops, payments and notes stay on your phone.',
                      style: theme.textTheme.bodySmall!.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      Align(
        child: TextButton(
          onPressed: () => _leave(d.group),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 48),
            foregroundColor: scheme.error,
          ),
          child: const Text('Leave group'),
        ),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: items,
    );
  }

  /// "Tue, 24 Nov": the day of the request in Malaysia.
  String _asked(DateTime sentAt) {
    final day = GroupPeriodMath.malaysiaDay(sentAt);
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return '${weekdays[day.weekday - 1]}, ${day.day} ${_months[day.month - 1].substring(0, 3)}';
  }
}

/// A text that holds a relative time of the phone ("2 days ago"). It shows nothing
/// until the phone answers.
class _RelativeText extends StatefulWidget {
  const _RelativeText({
    required this.time,
    required this.now,
    required this.build,
  });

  final DateTime time;
  final DateTime now;
  final Widget Function(String relative) build;

  @override
  State<_RelativeText> createState() => _RelativeTextState();
}

class _RelativeTextState extends State<_RelativeText> {
  String? _text;
  DateTime? _for;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_for != widget.time) _load();
  }

  @override
  void didUpdateWidget(_RelativeText old) {
    super.didUpdateWidget(old);
    if (_for != widget.time) _load();
  }

  void _load() {
    final time = _for = widget.time;
    _text = null;
    final device = AppScope.of(context).device;
    unawaited(
      device
          .relativeTime(
            time.millisecondsSinceEpoch,
            widget.now.millisecondsSinceEpoch,
          )
          .then((t) {
            if (mounted && _for == time) setState(() => _text = t);
          })
          .catchError((Object e, StackTrace s) {
            debugPrint('Koban: relative time failed (${e.runtimeType})');
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = _text;
    return t == null ? const SizedBox.shrink() : widget.build(t);
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    super.key,
    required this.member,
    required this.rank,
    required this.isMe,
    required this.isGroupOwner,
    required this.isOwner,
    required this.expanded,
    required this.now,
    required this.barFraction,
    required this.onToggle,
    required this.onRemove,
    required this.onHandOver,
  });

  final Member member;
  final int rank;
  final bool isMe;

  /// True for the member who owns the group.
  final bool isGroupOwner;
  final bool isOwner;
  final bool expanded;
  final DateTime now;
  final double barFraction;
  final VoidCallback onToggle;
  final VoidCallback onRemove;
  final VoidCallback onHandOver;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final m = member;
    final updated = m.updatedAt;
    final budgets = m.budgets;
    final stale =
        updated == null ||
        updated.isBefore(now.subtract(const Duration(hours: 24)));
    final name = isMe ? '${m.alias} (you)' : m.alias;
    return Semantics(
      button: true,
      onTapHint: expanded ? 'Hide categories' : 'Show categories',
      value: expanded ? 'Expanded' : 'Collapsed',
      child: Material(
        color: isMe ? scheme.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Row(
                  children: [
                    ExcludeSemantics(
                      child: SizedBox(
                        width: 24,
                        child: Text(
                          '$rank',
                          style: tabular(
                            theme.textTheme.titleMedium!.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                    _BudgetRing(
                      budget: budgets.firstOrNull,
                      child: InitialsAvatar(
                        m.alias,
                        size: 36,
                        tint: isMe ? scheme.primary : null,
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              style:
                                  (isMe
                                          ? weighted(
                                              theme.textTheme.bodyLarge!,
                                              600,
                                            )
                                          : theme.textTheme.bodyLarge!)
                                      .copyWith(color: scheme.onSurface),
                            ),
                            if (isGroupOwner)
                              Text(
                                'Group owner',
                                style: theme.textTheme.bodySmall!.copyWith(
                                  color: muted,
                                ),
                              ),
                            // A member who sent nothing yet has unknown budgets, not none.
                            if (m.limits != null && updated != null)
                              _BudgetStatus(budgets),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: MoneyText(
                        rm(m.total),
                        style: theme.textTheme.titleMedium,
                        color: scheme.onSurface,
                      ),
                    ),
                  ],
                ),
                if (m.categories.isNotEmpty)
                  ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 24),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: barFraction,
                          child: SizedBox(
                            height: 8,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: Row(
                                spacing: 2,
                                children: [
                                  for (final (c, v) in m.categories)
                                    Expanded(
                                      flex:
                                          ((v.toDouble() < 0.01
                                                      ? 0.01
                                                      : v.toDouble()) *
                                                  100)
                                              .round()
                                              .clamp(1, 1 << 30),
                                      child: ColoredBox(
                                        color: _categoryColor(context, c),
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (stale)
                  updated == null
                      ? Text(
                          'No totals sent yet',
                          style: theme.textTheme.bodySmall!.copyWith(
                            color: muted,
                          ),
                        )
                      : _RelativeText(
                          time: updated,
                          now: now,
                          build: (rel) => Text(
                            'Updated $rel',
                            style: theme.textTheme.bodySmall!.copyWith(
                              color: muted,
                            ),
                          ),
                        ),
                if (expanded) ...[
                  if (m.categories.isEmpty && budgets.isEmpty)
                    Text(
                      'No spending in this period.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  for (final (c, v) in [
                    ...m.categories,
                    // A limit with no spending yet shows after the spent categories.
                    for (final b in budgets)
                      if (b.spent == Decimal.zero) (b.category, b.spent),
                  ])
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            CategoryDot(_categoryColor(context, c)),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(left: 12),
                                child: Text(
                                  c,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                            ),
                            MoneyText(rm(v), style: theme.textTheme.bodyMedium),
                          ],
                        ),
                        if (m.limits?[c] case final limit?)
                          BudgetLines(
                            spent: v,
                            limit: limit,
                            color: _categoryColor(context, c),
                          ),
                      ],
                    ),
                  if (isMe)
                    Text(
                      'This is what the other members see about you. Never shared: single payments, shops, times, notes and money in.'
                      '${budgets.isEmpty ? '' : ' A payment you keep out of the group totals does not count here, so your own budget can show more.'}',
                      style: theme.textTheme.bodySmall!.copyWith(color: muted),
                    ),
                  if (isOwner && !isMe)
                    Row(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: onHandOver,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 48),
                          ),
                          child: const Text('Make owner'),
                        ),
                        TextButton(
                          onPressed: onRemove,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            foregroundColor: scheme.error,
                          ),
                          child: const Text('Remove'),
                        ),
                      ],
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// [child] inside a ring that fills as [budget] nears its limit. With no budget, only the space of the ring.
class _BudgetRing extends StatelessWidget {
  const _BudgetRing({required this.budget, required this.child});

  final MemberBudget? budget;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final b = budget;
    return SizedBox.square(
      dimension: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // The status text says the same in words.
          if (b != null)
            Positioned.fill(
              child: ExcludeSemantics(
                child: CircularProgressIndicator(
                  value: b.fraction.clamp(0.0, 1.0),
                  strokeWidth: 3,
                  strokeAlign: BorderSide.strokeAlignInside,
                  color: _budgetColor(context, b.state),
                  backgroundColor: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }
}

Color _budgetColor(BuildContext context, BudgetState state) => switch (state) {
  BudgetState.under => MoneyColors.of(context).received,
  BudgetState.warn => MoneyColors.of(context).warn,
  BudgetState.over => Theme.of(context).colorScheme.error,
};

/// How a member stands against their budgets, in words with an icon: "Over Food limit", "Near 2 limits".
class _BudgetStatus extends StatelessWidget {
  const _BudgetStatus(this.budgets);

  /// Nearest to its limit first.
  final List<MemberBudget> budgets;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall!;
    if (budgets.isEmpty) {
      return Text(
        'No budgets set',
        style: style.copyWith(color: theme.colorScheme.onSurfaceVariant),
      );
    }
    final worst = budgets.first;
    final same = budgets.where((b) => b.state == worst.state).length;
    final (icon, text) = switch (worst.state) {
      BudgetState.over => (
        Icons.error,
        same > 1
            ? 'Over $same limits'
            // 100% exactly is in the over state, but nothing is over yet.
            : worst.spent == worst.limit
            ? 'At ${worst.category} limit'
            : 'Over ${worst.category} limit',
      ),
      BudgetState.warn => (
        Icons.warning,
        same > 1 ? 'Near $same limits' : 'Near ${worst.category} limit',
      ),
      BudgetState.under => (Icons.check_circle, 'Within budgets'),
    };
    final color = _budgetColor(context, worst.state);
    return Row(
      spacing: 4,
      children: [
        Icon(icon, size: 16, color: color),
        Flexible(
          child: Text(text, style: style.copyWith(color: color)),
        ),
      ],
    );
  }
}
