import '../catalog_ui/catalog_picker.dart';
import '../catalog_ui/catalog_scope.dart';
import '../catalog_ui/catalog_runtime_state.dart';
import '../catalog_ui/catalog_set_format.dart';
import '../domain/catalog_execution.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../data/exercise_repository.dart';
import '../data/day_template_repository.dart';
import '../data/catalog_execution_repository.dart';
import '../data/body_workload_projection.dart';
import '../ui/body_figure.dart';
import '../data/session_repository.dart';
import '../data/session_writer.dart';
import '../l10n/app_localizations.dart';
import '../settings/settings_service.dart';
import '../shell/session_launcher.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/workout_canvas.dart';
import '../theme/alkion_icon.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../util/dates.dart';
import '../util/error_message.dart';
import '../widgets/fit_label.dart';
import '../widgets/pending_input.dart';
import '../widgets/w_action_sheet.dart';
import '../widgets/w_dialog.dart';
import '../widgets/w_toast.dart';
import 'active_session_controller.dart';
import 'confirmed_set_feedback.dart';
import 'exercise_block.dart';
import 'catalog_set_values_editor.dart';
import 'exercise_picker_sheet.dart';
import 'keep_built.dart';
import 'log_set_bar.dart';
import 'reorder_exercises_sheet.dart';
import 'resume.dart';
import '../widgets/glyph_loading.dart';
import 'session_header.dart';
import 'session_manager.dart';
import 'session_summary_screen.dart';
import 'weekly_volume_sheet.dart';

/// Full-bleed overlay for an active workout session.
///
/// Visual spec: `docs/design_handoff_workout_tracker/design/app/screen-log.jsx`
/// `ActiveSession`.
///
/// - Sticky [SessionHeader]: minimize, title/focus, sets progress + elapsed,
///   the workout ⋯ menu, and — while resting — a draining rest bar with a
///   countdown, "Next · …" line and +30s / Skip chips (no floating card
///   covers the list anymore).
/// - Body: the list of [ExerciseBlock]s + dashed "Add exercise".
/// - Pinned [LogSetBar] in `bottomNavigationBar`: logs the live set (starting
///   rest afterward) or finishes the workout when nothing is live.
/// - Finish prepares and commits a revisioned local workout action.
class ActiveSessionScreen extends StatefulWidget {
  const ActiveSessionScreen({super.key});

  /// The wall clock the screen's elapsed time, rest countdown, rest haptics
  /// and "days ago" labels read. Tests replace it to move time without
  /// waiting.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @override
  State<ActiveSessionScreen> createState() => _ActiveSessionScreenState();
}

class _ActiveSessionScreenState extends State<ActiveSessionScreen> {
  Timer? _ticker;

  /// Fires once a second, for what shows the time: the header's clocks and
  /// the logged-set confirmation's checks. Nothing else rebuilds per second.
  final _ticks = _SecondTicks();

  /// The calendar day of [ActiveSessionScreen.clock], checked on each tick:
  /// the blocks' "days ago" labels follow it.
  final _day = ValueNotifier<String>(isoDate(ActiveSessionScreen.clock()));

  // Captured references so the ticker/dispose can reach the manager and
  // controller without a BuildContext.
  SessionManager? _manager;
  ActiveSessionController? _controller;

  /// The app-level messenger the live workout's Undo toasts go to; they act
  /// on this screen, so they leave with it ([_leaving]).
  ScaffoldMessengerState? _messenger;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _undoToast;

  /// The latest log for the confirmation line: a count of logs and the set.
  final _logFeedback = ValueNotifier<({int event, SetState? set})>((
    event: 0,
    set: null,
  ));

  // Haptic guards: fire once per countdown. Re-armed (cleared) when +30s pushes
  // remaining back above the respective threshold.
  bool _tickHapticFired = false; // 3s remaining → selectionClick
  bool _buzzHapticFired = false; // 0s remaining → vibrate

  /// On the live card, so logging can scroll the next live set into view.
  final GlobalKey _liveCardKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // 1-second ticker for the elapsed counter, the rest timer and its haptics.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        return;
      }
      // In the background the scheduled rest-end notification alerts
      // instead: no haptics here (one buzz, not two), and the rest is left
      // for the resume reconciliation, so stopping it cannot replace that
      // alert. Guards consumed here re-arm if the rest is still running.
      // Still tick: a screen visible but not resumed (notification shade,
      // split screen) keeps its countdown and elapsed time moving.
      _day.value = isoDate(ActiveSessionScreen.clock());
      if (!(_manager?.appForeground ?? true)) {
        _tickHapticFired = _buzzHapticFired = true;
        _ticks.tick();
        return;
      }
      _handleRestHaptics();
      // Screen-open rest revert: when remaining hits 0 while the screen is
      // open, stop the rest here (the OS alarm covers the backgrounded case;
      // the deleted SessionManager Dart timer used to cover this one).
      // stopRest is a guarded no-op if already stopped.
      // While a Finish or notification action is pending the rest is not
      // stopped here; the controller refuses rest changes until it settles.
      final c = _controller;
      final start = c?.restStart;
      if (c != null && start != null && !c.callbacksFrozen) {
        final remaining =
            c.restTotal -
            ActiveSessionScreen.clock().difference(start).inSeconds;
        if (remaining <= 0) {
          c.stopRest();
        }
      }
      _ticks.tick();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<SessionManager>().screenOpen = true;
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _manager = context.read<SessionManager>();
    _controller = context.read<ActiveSessionController>();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  /// Back or minimize: an Undo left up (set logged or set removed) would
  /// show over Today and act on a workout no longer on screen. Called as the
  /// route pops, never from dispose (the messenger may be going away too).
  void _leaving() {
    if (_undoToast != null) _messenger?.clearSnackBars();
  }

  /// Tracks an Undo toast until it closes, so [_leaving] can take it down.
  void _trackUndoToast(
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? toast,
  ) {
    if (toast == null) return;
    _undoToast = toast;
    toast.closed.then((_) {
      // A replaced toast closes after its successor is shown; only the
      // latest tracked toast clears the marker.
      if (mounted && identical(_undoToast, toast)) _undoToast = null;
    });
  }

  /// Fires countdown haptics at the 3s and 0s thresholds, once each, and
  /// re-arms the guards if +30s lifts remaining back above a threshold.
  void _handleRestHaptics() {
    final c = _controller;
    final start = c?.restStart;
    if (c == null || start == null) {
      return;
    }
    final elapsed = ActiveSessionScreen.clock().difference(start).inSeconds;
    final remaining = c.restTotal - elapsed;

    // Re-arm guards when +30s pushes remaining back above the thresholds.
    if (remaining > 3) {
      _tickHapticFired = false;
    }
    if (remaining > 0) {
      _buzzHapticFired = false;
    }

    if (remaining <= 3 && remaining > 0 && !_tickHapticFired) {
      _tickHapticFired = true;
      HapticFeedback.selectionClick();
    }
    if (remaining <= 0 && !_buzzHapticFired) {
      _buzzHapticFired = true;
      // A rest that ended well before this tick (timers frozen while the
      // phone was locked, or the screen opened late) was already marked by
      // the rest-end notification: no late buzz or announcement.
      if (remaining < -_lateRestEndSeconds) return;
      HapticFeedback.vibrate();
      _announce(AppLocalizations.of(context).sessionRestOver);
    }
  }

  /// How long after the end of a rest the open screen still marks it.
  static const _lateRestEndSeconds = 2;

  /// Speaks [message] through the platform screen reader (no-op without one).
  void _announce(String message) {
    SemanticsService.sendAnnouncement(
      View.of(context),
      message,
      Directionality.of(context),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _manager?.screenOpen = false;
    _ticks.dispose();
    _day.dispose();
    _logFeedback.dispose();
    super.dispose();
  }

  // ── Back / close handling ─────────────────────────────────────────────────

  Future<void> _handleClose(
    BuildContext context,
    ActiveSessionController controller,
  ) async {
    // A pristine draft (nothing done, touched, added, removed or moved) has
    // nothing to lose: it leaves without asking.
    if (!controller.hasEdits) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      if (!await _discard(context, controller)) {
        return;
      }
      if (context.mounted) {
        Navigator.of(context).pop();
      }
      return;
    }

    final l = AppLocalizations.of(context);
    final copy = discardDialogCopy(l, controller.draft);
    final confirmed = await showWConfirm(
      context,
      title: copy.title,
      message: copy.message,
      cancelLabel: l.sessionKeepGoing,
      confirmLabel: l.commonDiscard,
      destructive: true,
    );

    if (confirmed == true) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
      }
      if (!context.mounted || !await _discard(context, controller)) {
        return;
      }
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  /// Discards the workout, including its draft file. False (with the error
  /// shown, the workout left running when nothing was discarded) if that
  /// failed — e.g. while a notification action or a Finish is still pending
  /// ("try again"), or while the store needs recovery.
  Future<bool> _discard(
    BuildContext context,
    ActiveSessionController controller,
  ) async {
    final l = AppLocalizations.of(context);
    try {
      await controller.discard();
      return true;
    } catch (error) {
      debugPrint('discard failed: $error');
      if (context.mounted) {
        showWToast(context, userMessage(l, error).message, error: true);
      }
      // Discarded in memory but its file survived: leave the empty screen.
      return !controller.hasSession;
    }
  }

  // ── Finish handling ───────────────────────────────────────────────────────

  bool _finishing = false;

  Future<void> _handleFinish(
    BuildContext context,
    ActiveSessionController controller,
  ) async {
    if (_finishing) return;
    // A retry finishes the already prepared workout as it is: no question.
    if (!controller.finishPending) {
      final unlogged = controller.unloggedWorkingSets;
      if (unlogged > 0) {
        final l = AppLocalizations.of(context);
        final confirmed = await showWConfirm(
          context,
          title: l.sessionUnloggedSetsTitle(unlogged),
          message: l.sessionUnloggedSetsMessage,
          cancelLabel: l.sessionKeepGoing,
          confirmLabel: l.sessionFinishAnyway,
        );
        if (confirmed != true ||
            !context.mounted ||
            _finishing ||
            !controller.hasSession) {
          return;
        }
      }
    }
    setState(() => _finishing = true);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    try {
      // Adopts the finish snapshot only after the transaction commits.
      final sessionId = await finishWorkout(
        controller,
        _manager,
        repository: WorkoutRepository.local(context.read<LocalDatabase>()),
      );
      if (context.mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => SessionSummaryScreen(sessionId: sessionId),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _finishing = false);
      if (context.mounted) {
        showWToast(
          context,
          AppLocalizations.of(context).sessionSaveFailedMessage,
          error: true,
          duration: const Duration(seconds: 3),
        );
      }
    }
  }

  /// Why Finish is unavailable: nothing logged yet, or a logged set misses
  /// its required measurements.
  void _explainFinishUnavailable(ActiveSessionController c) {
    final l = AppLocalizations.of(context);
    showWToast(
      context,
      c.doneWork == 0 ? l.sessionFinishNeedsSet : l.catalogRequired,
    );
  }

  // ── Rest / log-bar handling ───────────────────────────────────────────────

  int _restSecondsFor(BlockState b) {
    final settings = context.read<SettingsService>();
    return b.exercise.defaultRestSeconds ??
        (b.exercise.compound
            ? settings.restCompoundSeconds
            : settings.restIsolationSeconds);
  }

  /// The log bar: logs the live set (the bar has already committed any
  /// in-flight typed value), starts rest after a newly logged working set,
  /// and scrolls the next live set into view.
  void _logLive(ActiveSessionController c) {
    // Settling may synchronously report the ruler's final value. Read the
    // immutable evidence only after the barrier, never from a stale snapshot.
    commitPendingInput();
    final live = c.liveSet;
    if (live?.set.catalog case final evidence?) {
      if (!evidence.validForLogging) {
        showWToast(context, AppLocalizations.of(context).catalogRequired);
        return;
      }
    }
    final r = c.logLiveSet(
      showRir: context.read<SettingsService>().rirControls == RirControls.show,
    );
    if (r == null) {
      return;
    }
    _logFeedback.value = (event: _logFeedback.value.event + 1, set: r.set);
    if (r.newlyDone) {
      catalogTopForSet(r.block, r.set).isPr
          ? HapticFeedback.heavyImpact()
          : HapticFeedback.mediumImpact();
      if (!r.set.isWarmup) {
        c.startRestAfterLog(r.set, _restSecondsFor(r.block));
        _offerUndo(c, r.block, r.set);
      } else {
        // A working set's toast is a live region and speaks for itself.
        _announce(AppLocalizations.of(context).sessionWarmupLogged);
      }
    } else {
      HapticFeedback.selectionClick();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _liveCardKey.currentContext;
      if (ctx == null || !mounted) {
        return;
      }
      Scrollable.ensureVisible(
        ctx,
        duration: Motion.of(context, Motion.base),
        curve: Motion.curve,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  /// "Set N logged · Undo" for about three seconds after a newly logged
  /// working set. It replaces any earlier toast, so only the latest log can
  /// be undone from here.
  void _offerUndo(ActiveSessionController c, BlockState block, SetState set) {
    final l = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    _trackUndoToast(
      showWToast(
        context,
        l.sessionSetLogged(block.workingSets.indexOf(set) + 1),
        duration: const Duration(seconds: 3),
        action: WToastAction(
          label: l.commonUndo,
          onPressed: () => _undo(c, set),
        ),
      ),
    );
  }

  /// Un-logs [set] (Undo, or "Mark as not done"): it becomes the live set
  /// again and the rest its log started stops. A no-op once the set is gone,
  /// already not done, or a Finish is pending.
  void _undo(ActiveSessionController c, SetState set) {
    if (!mounted) return;
    // Switching the live set: settle any in-flight value first.
    commitPendingInput();
    c.undoLog(set);
  }

  void _removeSet(ActiveSessionController c, BlockState b, SetState s) {
    final index = c.removeSet(b, s);
    final l = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    _trackUndoToast(
      showWToast(
        context,
        l.sessionSetRemoved,
        // Removal is the more destructive action: a longer Undo window than
        // the 3 s logged-set toast.
        duration: const Duration(seconds: 5),
        action: WToastAction(
          label: l.commonUndo,
          onPressed: () => c.restoreSet(b, s, index),
        ),
      ),
    );
  }

  Future<void> _openWorkoutMenu(ActiveSessionController c) async {
    commitPendingInput();
    final l = AppLocalizations.of(context);
    final picked = await showWActionSheet<String>(
      context,
      title: l.sessionWorkoutOptions,
      actions: [
        WSheetAction(
          label: l.bodyWorkload,
          value: 'workload',
          icon: AlkionGlyph.accessibility,
        ),
        WSheetAction(
          label: l.todayWeeklyVolume,
          value: 'volume',
          icon: AlkionGlyph.progress,
        ),
        // Always tappable: when the workout cannot finish yet, the tap
        // explains why instead of a silently faint row.
        WSheetAction(
          label: l.sessionFinishWorkout,
          value: 'finish',
          icon: AlkionGlyph.check,
        ),
        WSheetAction(
          label: l.sessionDiscardWorkout,
          value: 'discard',
          icon: AlkionGlyph.delete,
          destructive: true,
        ),
      ],
    );
    if (!mounted || picked == null) {
      return;
    }
    if (picked == 'workload') {
      commitPendingInput();
      final projection = ActiveWorkloadProjection(
        c,
        context.read<LocalDatabase?>(),
      );
      try {
        await showBodyWorkloadSheet(
          context,
          workload: () => projection.workload,
          changes: projection,
        );
      } finally {
        projection.dispose();
      }
      return;
    }
    if (picked == 'volume') {
      commitPendingInput();
      await showWeeklyVolumeSheet(
        context,
        controller: c,
        database: context.read<LocalDatabase?>(),
      );
      return;
    }
    if (picked == 'finish') {
      if (!c.canFinish && !c.finishPending) {
        _explainFinishUnavailable(c);
        return;
      }
      await _handleFinish(context, c);
    }
    if (picked == 'discard' && mounted) {
      await _handleClose(context, c);
    }
  }

  Future<void> _openSetMenu(
    ActiveSessionController c,
    BlockState block,
    SetState set,
  ) async {
    commitPendingInput();
    final l = AppLocalizations.of(context);
    final picked = await showWActionSheet<String>(
      context,
      title: set.isWarmup
          ? l.sessionLiveWarmup
          : l.sessionLiveSet(block.workingSets.indexOf(set) + 1),
      actions: [
        if (set.done)
          WSheetAction(label: l.sessionMarkNotDone, value: 'undone'),
        WSheetAction(
          label: l.sessionAddWarmupSet,
          value: 'warmup',
          icon: AlkionGlyph.flame,
        ),
        WSheetAction(
          label: l.commonDelete,
          value: 'remove',
          icon: AlkionGlyph.delete,
          destructive: true,
        ),
      ],
    );
    if (!mounted || picked == null) return;
    switch (picked) {
      case 'undone':
        _undo(c, set);
      case 'warmup':
        _addWarmupSet(c, block);
      case 'remove':
        if (await confirmRemoveSessionSet(context, set) && mounted) {
          _removeSet(c, block, set);
        }
    }
  }

  Future<void> _openBlockMenu(
    ActiveSessionController c,
    BlockState b, {
    SetState? contextSet,
  }) async {
    commitPendingInput();
    final l = AppLocalizations.of(context);
    final blocks = c.draft.blocks;
    final catalog = CatalogScope.maybeOf(context);
    final typedSelection = contextSet?.catalog?.selection ?? b.catalogSelection;
    CatalogChoice? contextChoice;
    if (catalog != null && typedSelection != null) {
      contextChoice = catalog.choiceForSelection(typedSelection);
    } else if (catalog != null &&
        catalog.exercises.containsKey(b.exercise.id)) {
      contextChoice = contextSet == null
          ? catalog.blockContexts[b] ?? catalog.exercises[b.exercise.id]!
          : _choiceFor(catalog, b, contextSet);
    }
    final locale = Localizations.localeOf(context).languageCode;
    final picked = await showWActionSheet<String>(
      context,
      title: contextChoice == null
          ? typedSelection?.displayLabel ?? b.exercise.name
          : _contextLabel(catalog!, contextChoice, locale),
      actions: [
        if (typedSelection != null ||
            catalog?.exercises[b.exercise.id] != null) ...[
          if (contextChoice?.variantId != null)
            WSheetAction(label: l.catalogChangeSetup, value: 'setup'),
          WSheetAction(label: l.catalogAddAgain, value: 'again'),
          WSheetAction(label: l.catalogRoutineUse, value: 'routine'),
        ],
        WSheetAction(
          label: l.sessionAddSet,
          value: 'set',
          icon: AlkionGlyph.add,
        ),
        WSheetAction(
          label: l.sessionMoveUp,
          value: 'up',
          icon: AlkionGlyph.chevronUp,
          enabled: !identical(b, blocks.first),
        ),
        WSheetAction(
          label: l.sessionMoveDown,
          value: 'down',
          icon: AlkionGlyph.chevronDown,
          enabled: !identical(b, blocks.last),
        ),
        WSheetAction(
          label: l.sessionReorderExercises,
          value: 'reorder',
          icon: AlkionGlyph.reorder,
          enabled: blocks.length > 1,
        ),
        WSheetAction(
          label: l.sessionRemoveExercise,
          value: 'remove',
          icon: AlkionGlyph.delete,
          destructive: true,
        ),
      ],
    );
    if (!mounted || picked == null) {
      return;
    }
    switch (picked) {
      case 'setup':
        await _changeSetup(c, b, catalog!, currentChoice: contextChoice);
      case 'routine':
        final origin = b.originSlotId;
        final templateId = c.draft.templateId;
        if (origin == null || templateId == null) {
          showWToast(context, l.catalogRoutineNotice);
        } else if (typedSelection == null) {
          // No block the app builds lacks one (catalog send follow-ups D3).
          showWToast(context, l.catalogSaveFailed, error: true);
        } else {
          final template = await DayTemplateRepository.local(
            context.read<LocalDatabase>(),
          ).byId(templateId);
          if (!mounted) return;
          final slot = template?.slots.where((s) => s.id == origin).firstOrNull;
          if (template != null &&
              slot != null &&
              slot.localRevision == b.originSlotRevision &&
              slot.exerciseId == b.exercise.id &&
              template.localRevision != null) {
            final repo = DayTemplateRepository.local(
              context.read<LocalDatabase>(),
            );
            final dependencies = await CatalogExecutionRepository.local(
              context.read<LocalDatabase>(),
            ).dependenciesForSelection(typedSelection);
            if (!mounted || !c.hasSession) return;
            final intent = repo.prepareSlotContext(
              slotId: origin,
              slotRevision: slot.localRevision!,
              dayId: templateId,
              dayRevision: template.localRevision!,
              expectedExerciseId: b.exercise.id,
              selection: typedSelection,
              dependencies: dependencies,
              targets: {
                for (final entry in slot.catalogTargets.entries)
                  if (entry.key != 'reported_load' &&
                      typedSelection.profile.metrics.contains(entry.key))
                    entry.key: entry.value,
              },
            );
            try {
              await repo.commitPrepared(intent);
            } catch (_) {
              if (mounted) {
                showWToast(context, l.catalogSaveFailed, error: true);
              }
            }
            return;
          }
          showWToast(context, l.catalogRoutineNotice);
        }
      case 'again':
        if (typedSelection == null) {
          // No block the app builds lacks one (catalog send follow-ups D3).
          showWToast(context, l.catalogSaveFailed, error: true);
          return;
        }
        final exercise = await ExerciseRepository.local(
          context.read<LocalDatabase>(),
        ).byId(typedSelection.exerciseId);
        if (!mounted || exercise == null) return;
        await c.addCatalogBlock(
          exercise,
          typedSelection,
          sessionRepo: SessionRepository.local(context.read<LocalDatabase>()),
          allowRepeat: true,
        );
      case 'set':
        if (typedSelection == null) {
          // No block the app builds lacks one (catalog send follow-ups D3).
          showWToast(context, l.catalogSaveFailed, error: true);
        } else {
          c.appendCatalogSet(b, typedSelection);
        }
      case 'undone':
        _undo(c, contextSet!);
      case 'remove-set':
        _removeSet(c, b, contextSet!);
      case 'warmup':
        _addWarmupSet(c, b);
      case 'up':
        c.moveBlock(b, -1);
      case 'down':
        c.moveBlock(b, 1);
      case 'reorder':
        await showReorderExercisesSheet(context, controller: c);
      case 'remove':
        if (b.allSets.any((s) => s.done)) {
          final confirmed = await showWConfirm(
            context,
            title: l.sessionRemoveExerciseTitle,
            message: l.sessionRemoveExerciseMessage,
            confirmLabel: l.commonRemove,
            destructive: true,
          );
          if (confirmed == true) {
            c.removeBlock(b);
          }
        } else {
          c.removeBlock(b);
        }
    }
  }

  /// Appends a warm-up set to [b] in its selection's context. Every block
  /// the app builds has a selection (catalog send follow-ups D3); one
  /// without shows the existing save failure and changes nothing.
  void _addWarmupSet(ActiveSessionController c, BlockState b) {
    if (b.catalogSelection == null) {
      showWToast(
        context,
        AppLocalizations.of(context).catalogSaveFailed,
        error: true,
      );
      return;
    }
    c.addWarmupSet(b);
  }

  CatalogChoice _choiceFor(
    CatalogRuntimeState state,
    BlockState b,
    SetState s,
  ) {
    if (s.catalog != null) {
      return state.choiceForSelection(s.catalog!.selection);
    }
    final blockChoice = state.blockContexts.putIfAbsent(
      b,
      () => state.exercises[b.exercise.id]!,
    );
    return state.setContexts.putIfAbsent(s.id, () => blockChoice);
  }

  Set<String> _inDayChoiceKeys(
    CatalogRuntimeState state,
    ActiveSessionController controller,
  ) => {
    for (final block in controller.draft.blocks)
      if (state.exercises.containsKey(block.exercise.id))
        for (final set in block.allSets) _choiceFor(state, block, set).key,
  };

  String _contextLabel(
    CatalogRuntimeState state,
    CatalogChoice choice,
    String locale,
  ) => [
    state.identifyingLabel(choice, locale),
    if (choice.setupId != 'default') state.distinction(choice, locale),
  ].where((part) => part.isNotEmpty).join(' · ');

  String _typedSetLabel(
    CatalogRuntimeState? state,
    CatalogSelectionEvidence selection,
  ) {
    if (state != null &&
        selection.bundleDigest == state.bundle.digest &&
        state.bundle.variants.containsKey(selection.variantId)) {
      return state.identifyingLabel(
        state.choiceForSelection(selection),
        Localizations.localeOf(context).languageCode,
      );
    }
    return selection.displayLabel;
  }

  /// "Next · …" for the rest row ([restNextLabel]), classic and catalog. A
  /// catalog-backed workout leaves the final rest without a Finish target.
  String _restNextLabel(
    CatalogRuntimeState? catalog,
    ActiveSessionController controller,
    AppLocalizations l,
    UnitService unit,
  ) {
    final next = controller.nextPendingSet;
    if (catalog != null && next == null) return '';
    return restNextLabel(l, unit, next);
  }

  Future<void> _changeSetup(
    ActiveSessionController c,
    BlockState b,
    CatalogRuntimeState catalog, {
    CatalogChoice? currentChoice,
  }) async {
    commitPendingInput();
    final current =
        currentChoice ??
        catalog.blockContexts[b] ??
        catalog.exercises[b.exercise.id]!;
    if (current.variantId == null) return;
    for (final s in b.allSets) {
      _choiceFor(catalog, b, s);
    }
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final choice = await showWActionSheet<String>(
      context,
      title:
          '${l.catalogCurrentSetup(_contextLabel(catalog, current, locale))}\n${l.catalogNewSetNotice}',
      scrollableTitle: true,
      actions: [
        WSheetAction(label: l.catalogChooseExecution, value: 'execution'),
        for (final known
            in catalog.setups[current.variantId] ?? <CatalogChoice>[])
          WSheetAction(
            label: catalog.distinction(known, locale),
            value: known.setupId,
            selected: known.setupId == current.setupId,
          ),
        WSheetAction(label: l.catalogNewMachine, value: 'new'),
      ],
    );
    if (!mounted || choice == null) return;
    CatalogChoice? selected;
    if (choice == 'execution') {
      final variant = catalog.bundle.variants[current.variantId]!;
      final choices = await showCatalogPicker(
        context,
        state: catalog,
        familyId: variant.familyId,
        currentChoice: current,
        setupIntent: true,
        inDayChoiceKeys: _inDayChoiceKeys(catalog, c),
      );
      selected = choices?.firstOrNull;
    } else if (choice == 'new') {
      final name = await showCatalogSetupNickname(context);
      if (name != null) selected = catalog.newSetup(current, name);
    } else {
      selected = catalog.setups[current.variantId]!.firstWhere(
        (s) => s.setupId == choice,
      );
    }
    if (!mounted || selected == null) return;
    try {
      await catalog.materialize(
        selected,
        ExerciseRepository.local(context.read<LocalDatabase>()),
        locale: locale,
      );
      if (!mounted || !catalog.active || !c.hasSession) return;
      final selection = catalog.selectionFor(selected)!;
      final reference =
          await SessionRepository.local(
            context.read<LocalDatabase>(),
          ).catalogLoadReference(
            selection,
            excludeSessionId: c.draft.sessionId,
            includeLastSets: true,
          );
      if (!mounted || !catalog.active || !c.hasSession) return;
      // Attach first: the appended set prefills from this context's last
      // session.
      attachCatalogReference(b, selection, reference);
      final added = c.appendCatalogSet(
        b,
        selection,
        dependencies: catalog.dependenciesFor(selected),
      );
      c.focusSet(added);
    } catch (_) {
      if (mounted) {
        showWToast(context, l.catalogSaveFailed, error: true);
      }
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  // The screen itself rebuilds only when the workout ends, a Finish starts
  // or settles, or an inherited input changes. The header, the exercise list,
  // each exercise block and the log bar listen to the controller themselves
  // and rebuild only when what they show changes; the clocks follow [_ticks].
  @override
  Widget build(BuildContext context) {
    final hasSession = context.select<ActiveSessionController, bool>(
      (c) => c.hasSession,
    );

    if (!hasSession) {
      // Should not normally be seen; the screen is only pushed when a session
      // is already built.
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            // Header, the live set panel, then the exercise rows. Static: no
            // load is pending here (e.g. the pop after finish or discard).
            child: GlyphSkeleton.blocks(active: false, const [
              GlyphBlock(22, widthFactor: .55),
              GlyphBlock(12, widthFactor: .35, gap: 8),
              GlyphBlock(220, gap: 24),
              GlyphBlock(14, widthFactor: .7, gap: 24),
              GlyphBlock(14, widthFactor: .5, gap: 16),
              GlyphBlock(14, widthFactor: .62, gap: 16),
            ]),
          ),
        ),
      );
    }

    // Back (like minimize) cannot leave while a Finish is in flight, so the
    // summary it opens is never skipped. A failed Finish awaiting a retry
    // can still be left; the workout is kept until Finish commits.
    return PopScope(
      canPop: !_finishing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _leaving();
      },
      child: Scaffold(
        body: WorkoutCanvas(
          child: Column(
            children: [
              _LiveHeader(host: this, finishing: _finishing),
              Expanded(child: _LiveList(host: this)),
            ],
          ),
        ),
        // In bottomNavigationBar (not the body) so the undo snackbar floats above it.
        bottomNavigationBar: _LiveLogBar(host: this, finishing: _finishing),
      ),
    );
  }
}

/// Notifies its listeners once per tick of the screen's one-second timer.
class _SecondTicks extends ChangeNotifier {
  void tick() => notifyListeners();
}

/// Calls [onChange] on every change of the screen's controller while the
/// workout is open, from [ActiveSessionController] above it.
mixin _ControllerListener<T extends StatefulWidget> on State<T> {
  late final ActiveSessionController controller = context
      .read<ActiveSessionController>();

  @override
  void initState() {
    super.initState();
    controller.addListener(_heard);
  }

  @override
  void dispose() {
    controller.removeListener(_heard);
    super.dispose();
  }

  void _heard() {
    // The screen swaps to its placeholder in the same frame.
    if (mounted && controller.hasSession) onChange();
  }

  void onChange();
}

/// The sticky header: rebuilt when the set counts, the PR count, the rest or
/// the workout's state change. Its Next line follows [_next] and its clocks
/// the screen's ticks, so neither rebuilds the rest of it.
class _LiveHeader extends StatefulWidget {
  const _LiveHeader({required this.host, required this.finishing});

  final _ActiveSessionScreenState host;
  final bool finishing;

  @override
  State<_LiveHeader> createState() => _LiveHeaderState();
}

class _LiveHeaderState extends State<_LiveHeader>
    with _ControllerListener<_LiveHeader> {
  final _next = ValueNotifier<String>('');
  List<Object?>? _shown;

  /// The inherited inputs of the Next label, read in [didChangeDependencies]
  /// (which runs before the first build and before any controller change).
  late AppLocalizations _l;
  late UnitService _unit;
  CatalogRuntimeState? _catalog;

  // Methods, so each tear-off equals the last and the header's buttons can
  // be kept between rebuilds.
  void _onMinimize() {
    // A Finish in flight must reach its summary.
    if (widget.host._finishing) return;
    commitPendingInput();
    Navigator.of(context).pop();
  }

  void _onMenu() {
    if (!controller.finishPending) {
      widget.host._openWorkoutMenu(controller);
    }
  }

  void _onAdd30s() {
    HapticFeedback.lightImpact();
    controller.addRestTime(30);
  }

  void _onSkip() => controller.stopRest();

  @override
  void dispose() {
    _next.dispose();
    super.dispose();
  }

  List<Object?> _inputs() => [
    controller.draft,
    controller.doneWork,
    controller.totalWork,
    controller.prCount,
    controller.restStart,
    controller.restTotal,
    controller.restEndedAt,
    controller.hasLoggedSet,
    controller.finishPending,
  ];

  void _updateNext() =>
      _next.value = widget.host._restNextLabel(_catalog, controller, _l, _unit);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _l = AppLocalizations.of(context);
    _unit = Provider.of<UnitService>(context);
    // A seeded load opens in the displayed unit (live workout usability D1).
    controller.loadUnit = _unit.uLabel;
    _catalog = CatalogScope.maybeOf(context);
    _updateNext();
  }

  @override
  void onChange() {
    _updateNext();
    if (!sameValues(_shown, _inputs())) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    _shown = _inputs();
    final host = widget.host;
    // +30s and Skip are unavailable until a pending save settles.
    return ValueListenableBuilder<bool>(
      valueListenable: c.callbacksFrozenListenable,
      builder: (context, frozen, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SessionHeader(
            draft: c.draft,
            doneWork: c.doneWork,
            totalWork: c.totalWork,
            prCount: c.prCount,
            restStart: c.restStart,
            restTotal: c.restTotal,
            restEndedAt: c.restEndedAt,
            showRestRow: c.hasLoggedSet,
            nextLabel: _next,
            ticks: host._ticks,
            now: ActiveSessionScreen.clock,
            onMinimize: _onMinimize,
            onMenu: _onMenu,
            onAdd30s: _onAdd30s,
            onSkip: _onSkip,
            restExtensionAvailable: !frozen,
          ),
          // Persistent while a Finish failed and awaits a retry: the
          // workout is kept unchanged until Finish commits.
          if (c.finishPending && !widget.finishing)
            const FinishNotSavedBanner(),
        ],
      ),
    );
  }
}

/// The exercise list: rebuilt when blocks are added, removed or moved, or a
/// Finish starts or settles. Each block keeps its own listener.
class _LiveList extends StatefulWidget {
  const _LiveList({required this.host});

  final _ActiveSessionScreenState host;

  @override
  State<_LiveList> createState() => _LiveListState();
}

class _LiveListState extends State<_LiveList>
    with _ControllerListener<_LiveList> {
  List<Object?>? _shown;

  /// Exercises added while the screen is open enter; those it opened with
  /// come in with the route.
  final _entrances = LiveEntrances<BlockState>();

  List<Object?> _inputs() => [
    controller.finishPending,
    ...controller.draft.blocks,
  ];

  @override
  void onChange() {
    if (!sameValues(_shown, _inputs())) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final host = widget.host;
    _shown = _inputs();
    final blocks = controller.draft.blocks;
    _entrances.build(blocks);
    return AbsorbPointer(
      absorbing: controller.finishPending,
      // The exercises are full-width sections on the page; their rows
      // bleed to the screen edges and keep a 16dp content inset.
      child: ListView(
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
        children: [
          if (blocks.isEmpty) ...[
            const SizedBox(height: 40),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _EmptySessionPlaceholder(tokens: tokens, l: l),
            ),
            const SizedBox(height: 20),
          ],
          for (final block in blocks)
            LiveEntrance(
              key: ObjectKey(block),
              claim: () => _entrances.claim(block),
              child: _LiveBlock(
                host: host,
                block: block,
                reorderable: blocks.length >= 2,
              ),
            ),
          const SizedBox(height: 10),
          _AddExerciseButton(
            height: 48,
            icon: AlkionGlyph.add,
            label: l.sessionAddExercise,
            tokens: tokens,
            onTap: () async {
              final catalog = CatalogScope.maybeOf(context);
              final sessionRepo = SessionRepository.local(
                context.read<LocalDatabase>(),
              );
              CatalogChoice? catalogChoice;
              CatalogSelectionEvidence? executionSelection;
              final picked = await showExercisePicker(
                context,
                onCatalogChoice: (choice) => catalogChoice = choice,
                onExecutionSelection: (selection) =>
                    executionSelection = selection,
                inDayChoiceKeys: catalog == null
                    ? const {}
                    : host._inDayChoiceKeys(catalog, controller),
              );
              if (picked != null) {
                try {
                  await controller.addBlock(
                    picked,
                    sessionRepo: sessionRepo,
                    allowRepeat: catalogChoice != null,
                    catalogSelection: executionSelection,
                  );
                } on StoreException catch (error) {
                  // The picker reports a selection with every exercise it
                  // returns (catalog send follow-ups D3).
                  if (error.category != catalogBytesRequired) rethrow;
                  if (context.mounted) {
                    showWToast(context, l.catalogSaveFailed, error: true);
                  }
                } on FreshSessionLimitException catch (error) {
                  if (context.mounted) {
                    await showFreshSessionLimit(context, error);
                  }
                }
              }
            },
          ),
        ],
      ),
    );
  }
}

/// One exercise block. It keeps its built [ExerciseBlock] until something
/// the block shows changes ([_inputs]) or an inherited input it reads does
/// (theme, language, unit, the RIR and rep-range preferences, the catalog).
///
/// A value change on the live set of a catalog block leaves the block alone:
/// its values editor follows the set itself ([_LiveCatalogEditor]).
class _LiveBlock extends StatefulWidget {
  const _LiveBlock({
    required this.host,
    required this.block,
    required this.reorderable,
  });

  final _ActiveSessionScreenState host;
  final BlockState block;

  /// Whether a long press on the header opens exercise reordering.
  final bool reorderable;

  @override
  State<_LiveBlock> createState() => _LiveBlockState();
}

class _LiveBlockState extends State<_LiveBlock>
    with _ControllerListener<_LiveBlock> {
  List<Object?>? _shown;
  Widget? _built;

  @override
  void initState() {
    super.initState();
    widget.host._day.addListener(onChange);
  }

  @override
  void dispose() {
    widget.host._day.removeListener(onChange);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _built = null;
  }

  @override
  void didUpdateWidget(_LiveBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.host, widget.host)) {
      oldWidget.host._day.removeListener(onChange);
      widget.host._day.addListener(onChange);
    }
    if (!identical(oldWidget.block, widget.block) ||
        !identical(oldWidget.host, widget.host) ||
        oldWidget.reorderable != widget.reorderable) {
      _built = null;
    }
  }

  /// Everything the block's widgets read from the workout, and the day its
  /// "days ago" labels count from.
  List<Object?> _inputs() {
    final block = widget.block;
    final live = controller.liveSet?.set;
    final prompt = controller.rirPromptSetId;
    return [
      widget.host._day.value,
      controller.finishPending,
      block.expanded,
      block.catalogSelection,
      block.bestKg,
      block.lastTop,
      block.lastTopUnavailable,
      block.catalogBaselines.length,
      for (final MapEntry(:key, :value) in block.catalogBaselines.entries) ...[
        key,
        value,
      ],
      block.catalogLastMetrics.length,
      for (final MapEntry(:key, :value)
          in block.catalogLastMetrics.entries) ...[key, value],
      block.warmupSets.length,
      block.workingSets.length,
      for (final set in block.allSets) ...[
        set,
        set.done,
        set.rir,
        set.weightTouched,
        set.weightUnavailable,
        set.weightAvailable,
        set.repsAvailable,
        identical(set, live),
        set.id == prompt,
        // A catalog live set still to log shows its values only in its
        // values editor, which follows the set itself.
        if (identical(set, live) && !set.done && set.catalog != null)
          set.catalog!.selection
        else ...[
          set.weightKg,
          set.reps,
          set.catalog,
        ],
      ],
    ];
  }

  @override
  void onChange() {
    if (!sameValues(_shown, _inputs())) setState(() => _built = null);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogScope.maybeOf(context);
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final unit = context.watch<UnitService>();
    final showRir = context.select<SettingsService, bool>(
      (s) => s.rirControls == RirControls.show,
    );
    final showRepRange = context.select<SettingsService, bool>(
      (s) => s.repEntry == RepEntry.range,
    );
    final inputs = _inputs();
    final built = _built;
    if (built != null && sameValues(_shown, inputs)) return built;
    _shown = inputs;
    final controller = this.controller;
    final host = widget.host;
    final block = widget.block;
    final now = ActiveSessionScreen.clock();
    return _built = ExerciseBlock(
      block: block,
      now: now,
      showRir: showRir,
      showRepRange: showRepRange,
      unit: unit,
      liveSetId: controller.liveSet?.set.id,
      rirPromptSetId: controller.rirPromptSetId,
      liveCardKey: host._liveCardKey,
      onLongPressHeader: !widget.reorderable
          ? null
          : () {
              HapticFeedback.mediumImpact();
              showReorderExercisesSheet(context, controller: controller);
            },
      onFocusSet: (_, s) {
        // Settle in-flight edits first (same rule as the log bar): a gliding
        // ruler would otherwise keep writing into the set being left.
        commitPendingInput();
        controller.focusSet(s);
      },
      valuesEditorBuilder: (set) => _LiveCatalogEditor(set: set, unit: unit),
      selectionLabel: (set) {
        final selection = set.catalog!.selection;
        final header =
            block.catalogSelection ??
            block.allSets
                .firstWhere((candidate) => candidate.catalog != null)
                .catalog!
                .selection;
        final label = host._typedSetLabel(catalog, selection);
        if (sameCatalogCompatibilityKey(
              selection.compatibilityKey,
              header.compatibilityKey,
            ) &&
            label == header.displayLabel &&
            selection.contextLabel == header.contextLabel) {
          return '';
        }
        return [
          label,
          selection.contextLabel,
        ].where((part) => part.isNotEmpty).join(' · ');
      },
      referenceBuilder: (set) {
        final selection = set.catalog!.selection;
        final metrics = block.catalogLastMetrics[selection.compatibilityKey];
        final values = metrics == null
            ? ''
            : catalogSetCompact(
                CatalogSetEvidence(selection: selection, metrics: metrics),
                l,
              );
        if (values.isEmpty) {
          return const SizedBox.shrink();
        }
        // One dim line, like the classic card's:
        // "last 18 kg × 11 · 3d ago".
        final date = block.lastTop?.date;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FitLabel(
            key: const Key('catalog-last-reference'),
            [
              l.catalogLastRef(values),
              if (date != null) localizedDaysAgo(l, date, now: now),
            ].join(' · '),
            maxLines: 2,
            style: WorkoutType.body(size: 12, color: tokens.dim),
          ),
        );
      },
      onSetMenu: (set) {
        commitPendingInput();
        host._openSetMenu(controller, block, set);
      },
      // A ruler, typed value or RIR chip of the live card: a value change of
      // that set, saved on the timed save while the set is not logged.
      onSetChanged: (_, set) => controller.valueChanged(set),
      onRir: (_, s, v) => controller.setRirFromPrompt(s, v),
      onMarkNotDone: (_, s) => host._undo(controller, s),
      onRemoveSet: (b, s) => host._removeSet(controller, b, s),
      onMenu: (b) => host._openBlockMenu(controller, b),
    );
  }
}

/// The values editor of a catalog live set: rebuilt when the set's evidence
/// changes or a Finish starts or settles, without its block.
class _LiveCatalogEditor extends StatefulWidget {
  const _LiveCatalogEditor({required this.set, required this.unit});

  final SetState set;
  final UnitService unit;

  @override
  State<_LiveCatalogEditor> createState() => _LiveCatalogEditorState();
}

class _LiveCatalogEditorState extends State<_LiveCatalogEditor>
    with _ControllerListener<_LiveCatalogEditor> {
  CatalogSetEvidence? _evidence;
  bool _enabled = true;

  @override
  void onChange() {
    if (!identical(widget.set.catalog, _evidence) ||
        controller.finishPending == _enabled) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    final set = widget.set;
    _evidence = set.catalog;
    _enabled = !controller.finishPending;
    return CatalogSetValuesEditor(
      evidence: set.catalog!,
      unit: widget.unit,
      enabled: _enabled,
      onMetricChanged: (metric, text, quantityUnit) =>
          controller.updateCatalogMetric(
            set,
            metric,
            text,
            unit: quantityUnit,
            asValueChange: true,
          ),
    );
  }
}

/// The pinned log bar under the logged-set confirmation line. The
/// confirmation re-checks the save state on every change of the workout and
/// every second; the bar itself is rebuilt only when its label or action
/// changes.
class _LiveLogBar extends StatefulWidget {
  const _LiveLogBar({required this.host, required this.finishing});

  final _ActiveSessionScreenState host;
  final bool finishing;

  @override
  State<_LiveLogBar> createState() => _LiveLogBarState();
}

class _LiveLogBarState extends State<_LiveLogBar>
    with _ControllerListener<_LiveLogBar> {
  List<Object?>? _shown;
  Widget? _bar;

  @override
  void initState() {
    super.initState();
    widget.host._ticks.addListener(onChange);
    widget.host._logFeedback.addListener(onChange);
  }

  @override
  void dispose() {
    widget.host._ticks.removeListener(onChange);
    widget.host._logFeedback.removeListener(onChange);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bar = null;
  }

  @override
  void onChange() {
    if (mounted && controller.hasSession) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    final host = widget.host;
    final unit = context.watch<UnitService>();
    final live = controller.finishPending ? null : controller.liveSet;
    final canFinish = controller.canFinish || controller.finishPending;
    final inputs = [
      live?.block,
      live?.set,
      live?.set.done,
      live?.block.workingSets.indexOf(live.set),
      canFinish,
      widget.finishing,
      unit,
    ];
    if (_bar == null || !sameValues(_shown, inputs)) {
      _shown = inputs;
      _bar = LogSetBar(
        live: live,
        canFinish: canFinish,
        busy: widget.finishing,
        unit: unit,
        onLog: () => host._logLive(controller),
        onFinish: () => host._handleFinish(host.context, controller),
      );
    }
    final feedback = host._logFeedback.value;
    return ConfirmedSetFeedback(
      controller: controller,
      event: feedback.event,
      loggedSet: feedback.set,
      child: _bar!,
    );
  }
}

// ── Sub-widgets ───────────────────────────────────────────────────────────────

class _EmptySessionPlaceholder extends StatelessWidget {
  const _EmptySessionPlaceholder({required this.tokens, required this.l});

  final WorkoutTokens tokens;
  final AppLocalizations l;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          width: 56,
          height: 56,
          child: Center(
            child: AlkionIcon(
              AlkionGlyph.workout,
              size: 26,
              color: tokens.faint,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          l.sessionEmptyTitle,
          style: WorkoutType.display(
            size: 18,
            weight: FontWeight.w500,
            color: tokens.text,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          l.sessionEmptySubtitle,
          style: WorkoutType.body(size: 14, color: tokens.dim),
        ),
      ],
    );
  }
}

class _AddExerciseButton extends StatelessWidget {
  const _AddExerciseButton({
    required this.height,
    required this.icon,
    required this.label,
    required this.tokens,
    required this.onTap,
  });

  final double height;
  final AlkionGlyph icon;
  final String label;
  final WorkoutTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // A full-width row on the page, like History's actions: no fill, the
    // shared press state, square so the highlight reaches the edges.
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: Size(double.infinity, height),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        foregroundColor: tokens.text,
        alignment: AlignmentDirectional.centerStart,
        shape: const RoundedRectangleBorder(),
      ),
      child: Row(
        children: [
          AlkionIcon(icon, size: 20, color: tokens.dim),
          const SizedBox(width: 8),
          Flexible(
            child: FitLabel(
              label,
              maxLines: 2,
              style: WorkoutType.body(
                size: 14,
                weight: FontWeight.w500,
                color: tokens.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The live workout's notice after a Finish failed: the workout is not saved
/// yet, is kept as it is (editing stays blocked) and Finish retries the same
/// prepared workout.
class FinishNotSavedBanner extends StatelessWidget {
  const FinishNotSavedBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // Text on the page over a danger rule, not a filled band.
    return Container(
      key: const Key('finish-not-saved-banner'),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.danger)),
      ),
      child: Semantics(
        liveRegion: true,
        child: Text(
          AppLocalizations.of(context).finishNotSavedBanner,
          style: WorkoutType.body(size: 13, color: tokens.text),
        ),
      ),
    );
  }
}
