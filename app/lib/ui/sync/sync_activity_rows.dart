import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../sync/engine/sync_engine.dart';
import '../../sync/scheduler.dart';
import '../../theme/alkion_icon.dart';
import '../../theme/app_theme.dart';
import '../../theme/motion.dart';
import '../../theme/typography.dart';
import '../../widgets/w_dialog.dart';
import '../alkion_recovery/recovery_format.dart';
import '../profile_rows.dart';
import 'sync_activity.dart';
import 'sync_record_mark.dart';

/// The Server group's label line with the state of sync at its end (sync
/// engine plan E-A31): the last successful sync, or the changes waiting with
/// it, or that a sync runs; then the button that syncs now. Never says that
/// everything is synced. A plain label while no engine runs.
class SyncGroupLabel extends StatefulWidget {
  const SyncGroupLabel(this.label, {super.key});

  final String label;

  @override
  State<SyncGroupLabel> createState() => _SyncGroupLabelState();
}

class _SyncGroupLabelState extends State<SyncGroupLabel> {
  bool _syncing = false;
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The shell keeps a hidden Profile mounted, so each time the group comes
    // into view, not only at its first, edits made since the last cycle count
    // at once.
    final shown = Visibility.of(context);
    if (shown && !_shown) {
      unawaited(context.read<SyncActivity?>()?.refresh());
    }
    _shown = shown;
  }

  Future<void> _syncNow(SyncActivity activity) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await activity.syncNow();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activity = context.watch<SyncActivity?>();
    if (activity == null || !activity.active) {
      return ProfileGroupLabel(widget.label);
    }
    final l = AppLocalizations.of(context);
    final running =
        _syncing || activity.state?.phase == SyncSchedulerPhase.running;
    return ProfileGroupLabel(
      widget.label,
      status: _status(l, activity, running),
      statusKey: const Key('sync-status'),
      action: ProfileLabelAction(
        key: const Key('sync-refresh'),
        label: l.syncSyncNow,
        icon: _RefreshIcon(turning: running),
        onTap: running ? null : () => _syncNow(activity),
      ),
    );
  }

  /// Null until the status is read: nothing is known to say yet.
  TextSpan? _status(AppLocalizations l, SyncActivity activity, bool running) {
    if (running) return TextSpan(text: l.syncStateSyncing);
    final last = activity.lastSuccessAt;
    final time = last == null ? null : fmtShortInstant(last, l.localeName);
    final waiting = activity.waiting ?? 0;
    if (waiting > 0) {
      return TextSpan(
        children: [
          TextSpan(
            text: l.syncChangesToSend(waiting),
            style: TextStyle(color: context.tokens.text),
          ),
          TextSpan(text: '\u00a0· ${time ?? l.syncNotSyncedYet}'),
        ],
      );
    }
    if (time != null) return TextSpan(text: l.syncLastSyncedAt(time));
    if (activity.status == null) return null;
    return TextSpan(text: l.syncNotSyncedYet);
  }
}

/// The refresh icon; while a sync runs it turns one step per [Motion.tick],
/// or stands still under reduced motion and in a hidden tab.
class _RefreshIcon extends StatefulWidget {
  const _RefreshIcon({required this.turning});

  final bool turning;

  @override
  State<_RefreshIcon> createState() => _RefreshIconState();
}

class _RefreshIconState extends State<_RefreshIcon>
    with SingleTickerProviderStateMixin {
  static final _steps = Motion.ticksIn(Motion.turn);
  late final AnimationController _turn;

  @override
  void initState() {
    super.initState();
    _turn = AnimationController(vsync: this, duration: Motion.turn);
  }

  void _follow() {
    // A hidden tab (IndexedStack) keeps its tickers running: a sync nobody
    // sees must not ask for frames.
    if (widget.turning &&
        Visibility.of(context) &&
        !MediaQuery.disableAnimationsOf(context)) {
      if (!_turn.isAnimating) _turn.repeat();
    } else {
      _turn.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(_RefreshIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    _follow();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return AnimatedBuilder(
      animation: _turn,
      builder: (context, icon) => Transform.rotate(
        angle:
            2 *
            math.pi *
            (Motion.tickAt(Motion.turn * _turn.value) % _steps) /
            _steps,
        child: icon,
      ),
      child: AlkionIcon(
        AlkionGlyph.refresh,
        size: ProfileLabelAction.iconSize,
        color: widget.turning ? tokens.accentText : tokens.text,
      ),
    );
  }
}

/// What sync needs the user to know, under the server row (sync engine plan
/// E-A31): a retry or the reason it paused, with the action that resolves
/// it, and the notes of settings. Nothing shows while there is none, or
/// while no engine runs.
class SyncActivityRows extends StatelessWidget {
  const SyncActivityRows({
    super.key,
    required this.onSignInAgain,
    required this.onChangeServer,
    required this.onDisconnect,
  });

  final VoidCallback onSignInAgain;
  final VoidCallback onChangeServer;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final activity = context.watch<SyncActivity?>();
    if (activity == null || !activity.active) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);
    final state = activity.state;
    final pause = state?.phase == SyncSchedulerPhase.paused
        ? state?.pause
        : null;
    return Column(
      key: const Key('sync-activity-rows'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_stateLine(l, state) case final line?) ...[
          _StateLine(text: line, message: state?.message),
          const ProfileHairline(),
        ],
        if (pause != null) ..._pauseActions(l, activity, pause),
        for (final notes in activity.settingNotes) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              profileInset,
              8,
              profileInset,
              8,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l.syncSettingsNotesTitle,
                    style: profileRowTitleStyle(context),
                  ),
                ),
                SyncNotesMark(notes: notes, padding: EdgeInsets.zero),
              ],
            ),
          ),
          const ProfileHairline(),
        ],
      ],
    );
  }

  /// Null while a sync runs too: the label line says so.
  String? _stateLine(AppLocalizations l, SyncSchedulerState? state) {
    if (state == null) return null;
    return switch (state.phase) {
      SyncSchedulerPhase.idle || SyncSchedulerPhase.running => null,
      SyncSchedulerPhase.waitingToRetry => switch (state.nextAt) {
        final at? => l.syncStateRetryAt(fmtNextInstant(at, l.localeName)),
        null => l.syncStateRetryLater,
      },
      SyncSchedulerPhase.paused => switch (state.pause) {
        SyncPauseReason.signInAgain || null => l.syncPausedSignIn,
        SyncPauseReason.notAllowed => l.syncPausedNotAllowed,
        SyncPauseReason.accountUnavailable => l.syncPausedAccountUnavailable,
        SyncPauseReason.otherAccount => l.syncPausedOtherAccount,
        SyncPauseReason.serverChanged => l.syncPausedServerChanged,
        SyncPauseReason.mergeQuestion => l.syncPausedMergeQuestion,
        SyncPauseReason.mergeDeclined => l.syncPausedMergeDeclined,
      },
    };
  }

  List<Widget> _pauseActions(
    AppLocalizations l,
    SyncActivity activity,
    SyncPauseReason pause,
  ) => switch (pause) {
    SyncPauseReason.signInAgain || SyncPauseReason.otherAccount => [
      ProfileRow(
        key: const Key('sync-paused-action'),
        title: l.syncSignInAgainTitle,
        opens: true,
        onTap: onSignInAgain,
      ),
    ],
    SyncPauseReason.serverChanged => [
      ProfileRow(
        key: const Key('sync-paused-action'),
        title: l.syncChangeServer,
        opens: true,
        onTap: onChangeServer,
      ),
    ],
    SyncPauseReason.mergeQuestion || SyncPauseReason.mergeDeclined => [
      ProfileRow(
        key: const Key('sync-paused-action'),
        title: l.syncMergeConfirm,
        onTap: () => activity.answerMerge(merge: true),
      ),
      ProfileRow(
        key: const Key('sync-paused-disconnect'),
        title: l.syncDisconnect,
        onTap: onDisconnect,
      ),
    ],
    // The refresh button on the label line asks the server again.
    SyncPauseReason.notAllowed || SyncPauseReason.accountUnavailable => [],
  };
}

class _StateLine extends StatelessWidget {
  const _StateLine({required this.text, this.message});
  final String text;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(profileInset, 12, profileInset, 12),
      child: Semantics(
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text,
              key: const Key('sync-state'),
              style: WorkoutType.body(size: 14, color: tokens.text),
            ),
            if (message case final m? when m.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                l.syncNoteServerSays(m.trim()),
                style: WorkoutType.body(size: 13, color: tokens.dim),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks once per engine, wherever the app is, when a cycle paused because
/// this phone holds data synced with another account or server (plan
/// E-A22): adding it merges and syncs; Not now disconnects and sends
/// nothing. Shows nothing itself.
class SyncMergePrompt extends StatefulWidget {
  const SyncMergePrompt({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<SyncMergePrompt> createState() => _SyncMergePromptState();
}

class _SyncMergePromptState extends State<SyncMergePrompt> {
  SyncActivity? _activity;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final activity = context.watch<SyncActivity?>();
    if (activity != null && activity.mergeQuestionPending) {
      activity.takeMergeQuestion();
      WidgetsBinding.instance.addPostFrameCallback((_) => _ask(activity));
    }
    _activity = activity;
  }

  Future<void> _ask(SyncActivity activity) async {
    final context = widget.navigatorKey.currentContext;
    if (context == null || !mounted || !identical(activity, _activity)) {
      return;
    }
    final l = AppLocalizations.of(context);
    final answer = await showWConfirm(
      context,
      title: l.syncMergeTitle,
      message: l.syncMergeBody,
      cancelLabel: l.syncMergeDecline,
      confirmLabel: l.syncMergeConfirm,
    );
    // Dismissed: Profile still offers both answers.
    if (answer == null || !activity.active) return;
    await activity.answerMerge(merge: answer);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
