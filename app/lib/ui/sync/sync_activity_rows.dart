import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../sync/engine/sync_engine.dart';
import '../../sync/scheduler.dart';
import '../../theme/app_theme.dart';
import '../../theme/typography.dart';
import '../../widgets/w_dialog.dart';
import '../alkion_recovery/recovery_format.dart';
import '../profile_rows.dart';
import 'sync_activity.dart';
import 'sync_record_mark.dart';

/// Profile's sync rows under the connection row (sync engine plan E-A31):
/// the last successful sync, the changes waiting, what sync is doing or why
/// it paused with the action that resolves it, Sync now and Send
/// everything again. Never says that everything is synced. Nothing shows
/// while no engine runs.
class SyncActivityRows extends StatefulWidget {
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
  State<SyncActivityRows> createState() => _SyncActivityRowsState();
}

class _SyncActivityRowsState extends State<SyncActivityRows> {
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    // Profile opened: edits made since the last cycle count at once.
    unawaited(context.read<SyncActivity?>()?.refresh());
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
    if (activity == null || !activity.active) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);
    final state = activity.state;
    final last = activity.lastSuccessAt;
    final waiting = activity.waiting;
    final running = _syncing || state?.phase == SyncSchedulerPhase.running;
    final pause = state?.phase == SyncSchedulerPhase.paused
        ? state?.pause
        : null;
    return Column(
      key: const Key('sync-activity-rows'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ProfileRow(
          key: const Key('sync-last-success'),
          title: l.syncLastSynced,
          value: last == null
              ? l.syncLastSyncedNever
              : fmtRecoveryDateTime(last, l.localeName),
        ),
        ProfileRow(
          key: const Key('sync-waiting'),
          title: l.syncWaitingTitle,
          value: waiting == null ? '—' : l.syncWaitingCount(waiting),
        ),
        if (_stateLine(l, state, running) case final line?)
          _StateLine(text: line, message: state?.message),
        if (pause != null) ..._pauseActions(l, activity, pause),
        for (final notes in activity.settingNotes)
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
        ProfileRow(
          key: const Key('sync-now'),
          title: l.syncSyncNow,
          trailing: running ? const SizedBox(width: 16) : null,
          onTap: running ? null : () => _syncNow(activity),
        ),
        ProfileRow(
          key: const Key('sync-send-everything'),
          title: l.syncSendEverythingAgain,
          opens: true,
          onTap: () => confirmSendEverythingAgain(context, activity),
        ),
      ],
    );
  }

  String? _stateLine(
    AppLocalizations l,
    SyncSchedulerState? state,
    bool running,
  ) {
    if (running) return l.syncStateSyncing;
    if (state == null) return null;
    return switch (state.phase) {
      SyncSchedulerPhase.idle || SyncSchedulerPhase.running => null,
      SyncSchedulerPhase.waitingToRetry => switch (state.nextAt) {
        final at? => l.syncStateRetryAt(fmtRecoveryDateTime(at, l.localeName)),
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
        onTap: widget.onSignInAgain,
      ),
    ],
    SyncPauseReason.serverChanged => [
      ProfileRow(
        key: const Key('sync-paused-action'),
        title: l.syncChangeServer,
        opens: true,
        onTap: widget.onChangeServer,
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
        onTap: widget.onDisconnect,
      ),
    ],
    // Sync now below asks the server again.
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
