import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/active_session_draft.dart';
import '../catalog_ui/catalog_scope.dart';
import '../data/day_template_repository.dart';
import '../data/exercise_repository.dart';
import '../data/models.dart';
import '../data/session_repository.dart';
import '../data/session_writer.dart';
import '../l10n/app_localizations.dart';
import '../session/active_session_controller.dart';
import '../session/active_session_screen.dart';
import '../session/resume.dart';
import '../session/session_manager.dart';
import '../settings/settings_service.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../units/unit_service.dart';
import '../util/dates.dart';
import '../util/timing_log.dart';
import '../widgets/w_dialog.dart';
import 'notification_explainer.dart';

/// Starts an active session, optionally pre-loaded from a [DayTemplate].
///
/// Builds an [ActiveSessionController], seeds it from [template] (or empty for
/// a custom session), guards [BuildContext.mounted], and pushes
/// [ActiveSessionScreen] on the **root** navigator wrapped in a
/// [ChangeNotifierProvider].
Future<void> startSession(
  BuildContext context, {
  DayTemplate? template,
  VoidCallback? onOpenPlan,
}) async {
  final manager = context.read<SessionManager>();
  final database = context.read<LocalDatabase>();
  final currentBundle = CatalogScope.maybeOf(context)?.bundle;
  // Read before any await so the context is still valid (used for the
  // localized custom-session name below).
  final customName = AppLocalizations.of(context).todayCustomSession;
  // Suggested weights round on the grid the user sees (5 lb in lb).
  final unit = context.read<UnitService?>()?.unit ?? Unit.kg;
  final settings = context.read<SettingsService?>();

  // A workout is already running → resume it instead of starting a new one.
  if (manager.hasActive) {
    await openActiveSession(context, manager);
    return;
  }

  // A second tap while this one is still building must not register a second
  // workout.
  if (!manager.tryBeginLaunch()) {
    return;
  }
  ActiveSessionController? unregisteredController;
  ActiveSessionController? registered;
  final sessionRepo = SessionRepository.local(database);
  var launchReleased = false;
  try {
    // This committed read is the fresh-launch admission. Once admitted, a later
    // Disable does not interrupt the pending build or its eventual workout.
    DayTemplate? admittedTemplate;
    if (template != null) {
      admittedTemplate = await DayTemplateRepository.local(
        database,
      ).byId(template.id);
      if (admittedTemplate == null || !admittedTemplate.isActive) {
        if (context.mounted) {
          await _showPlanRefusal(
            context,
            AppLocalizations.of(
              context,
            ).trainingDayStartUnavailable(template.name),
            onOpenPlan: onOpenPlan,
          );
        }
        return;
      }
    }
    final store = manager.draftStore;
    if (store == null) {
      throw const StoreException('local_store_required');
    }
    await store.load();
    final controller = ActiveSessionController(draftStore: store);
    unregisteredController = controller;

    if (admittedTemplate != null) {
      while (true) {
        try {
          await controller.buildFromTemplate(
            admittedTemplate,
            exerciseRepo: ExerciseRepository.local(database),
            sessionRepo: sessionRepo,
            currentBundle: currentBundle,
            unit: unit,
          );
          break;
        } on HistoryOrderReview catch (review) {
          if (!context.mounted) {
            return;
          }
          final chosen = await chooseHistoryOrder(context, review);
          if (chosen == null) {
            return;
          }
          await sessionRepo.resolveOrder(review, chosen);
        }
      }
    } else {
      controller.seedEmpty(name: customName, focus: '');
    }

    if (manager.hasActive) {
      return;
    }
    if (!context.mounted) return;
    // Admitted and built, not yet registered: the one-time notification
    // explainer (and any permission prompt) comes before the workout opens,
    // never in the middle of it.
    await explainNotificationsOnce(
      context,
      notifier: manager.notifier,
      settings: settings,
    );
    if (manager.hasActive || !context.mounted) return;
    await controller.flushPersistence();
    manager.register(controller);
    unregisteredController = null; // SessionManager now owns the controller.
    registered = controller;
  } on FreshPrescriptionUnavailableException catch (error) {
    if (context.mounted) {
      await showFreshPrescriptionUnavailable(
        context,
        error,
        onOpenPlan: onOpenPlan,
      );
    }
    return;
  } on FreshSessionLimitException catch (error) {
    manager.endLaunch();
    launchReleased = true;
    if (context.mounted) {
      await showFreshSessionLimit(context, error);
    }
    return;
  } catch (error) {
    if (context.mounted) {
      await showWriteFailed(context, error);
    }
    return;
  } finally {
    unregisteredController?.dispose();
    if (!launchReleased) manager.endLaunch();
  }

  // The selection upgrade the build left writes once the live screen is
  // open (or at once without a screen to open). A failed upgrade leaves the
  // workout as built and usable; the failure is reported, not shown.
  void upgrade() => unawaited(
    registered!
        .upgradeSelections(sessionRepo)
        .catchError(
          (Object error, StackTrace stack) => FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'alkion session',
              context: ErrorDescription(
                'while upgrading the catalog selections of a started workout',
              ),
            ),
          ),
        ),
  );
  if (!context.mounted) {
    upgrade();
    return;
  }
  await openActiveSession(context, manager, onOpened: upgrade);
}

Future<void> _showPlanRefusal(
  BuildContext context,
  String message, {
  VoidCallback? onOpenPlan,
}) async {
  if (!context.mounted) return;
  final l = AppLocalizations.of(context);
  final open = await showWDialog<bool>(
    context,
    title: l.trainingStartUnavailable,
    message: message,
    actions: [
      WDialogAction(label: l.commonOk, value: false),
      if (onOpenPlan != null)
        WDialogAction(label: l.trainingOpenPlan, value: true),
    ],
  );
  if (open == true && context.mounted) onOpenPlan?.call();
}

Future<void> showFreshPrescriptionUnavailable(
  BuildContext context,
  FreshPrescriptionUnavailableException error, {
  VoidCallback? onOpenPlan,
}) {
  final l = AppLocalizations.of(context);
  return _showPlanRefusal(
    context,
    error.rirPolicy
        ? l.trainingRirPolicyUnavailable(error.exerciseName)
        : l.trainingRepStartUnavailable(error.exerciseName),
    onOpenPlan: onOpenPlan,
  );
}

/// Explains a refused fresh prescription without changing its source.
Future<void> showFreshSessionLimit(
  BuildContext context,
  FreshSessionLimitException error,
) async {
  if (!context.mounted) return;
  final l = AppLocalizations.of(context);
  final detail = switch (error.limit) {
    FreshSessionLimit.workingSets => l.alkionFreshWorkingLimit(
      error.exerciseName!,
      error.count!,
    ),
    FreshSessionLimit.warmupSets => l.alkionFreshWarmupLimit(
      error.exerciseName!,
      error.count!,
    ),
    FreshSessionLimit.templateSlots => l.alkionFreshSlotLimit(error.count!),
    FreshSessionLimit.generatedSets => l.alkionFreshTotalLimit(
      error.exerciseName!,
    ),
  };
  await showWDialog<void>(
    context,
    title: l.alkionFreshLimitTitle,
    message: '$detail\n\n${l.alkionFreshLimitCorrection}',
    actions: [WDialogAction(label: l.commonOk, value: null)],
  );
}

/// Pushes the session route for the manager's active controller (no-op if
/// none, or a workout route is already open or still opening). Shared by
/// start, mini-bar tap and notification tap. The route reports its state to
/// [SessionManager.routeState] as it opens and closes. A request made while
/// the route is closing waits for it to close and then opens it, once: a
/// second request meanwhile does nothing, and the open is dropped if the
/// workout has ended or the context is gone by then.
/// [onOpened] runs at the end of the first frame after the route's opening
/// transition has finished (or ended early because the route closed), so
/// never before the screen's first frame, and at once when no route is
/// pushed.
Future<void> openActiveSession(
  BuildContext context,
  SessionManager manager, {
  VoidCallback? onOpened,
}) async {
  final controller = manager.active;
  if (controller != null &&
      manager.routeState.value == WorkoutRouteState.closing) {
    return _openAfterClose(context, manager, onOpened);
  }
  if (controller == null ||
      manager.screenOpen ||
      manager.routeState.value != WorkoutRouteState.closed) {
    onOpened?.call();
    return;
  }

  // Reduced motion opens and closes the workout at once: zero durations,
  // and the page at rest should a frame still run the transition.
  final route = _WorkoutRoute(
    manager: manager,
    transitionDuration: Motion.of(context, Motion.slow),
    reverseTransitionDuration: Motion.of(context, Motion.base),
    pageBuilder: (_, __, ___) =>
        ChangeNotifierProvider<ActiveSessionController>.value(
          value: controller,
          child: const ActiveSessionScreen(),
        ),
  );
  final popped = Navigator.of(context, rootNavigator: true).push<void>(route);
  if (onOpened != null) {
    // Under reduced motion the opening ends before the screen's first frame.
    unawaited(
      route.opened
          .then((_) => WidgetsBinding.instance.endOfFrame)
          .then((_) => onOpened()),
    );
  }
  await popped;
}

/// The managers with an open waiting for their route to close.
final _waitingToOpen = Expando<bool>('workout open waiting for the route');

/// Waits for the closing workout route of [manager] to report closed, then
/// opens the active workout. Dropped, with [onOpened] called at once, when a
/// request is already waiting, when the route is not closed next (it opened
/// again), or when the workout has ended or [context] is gone. A manager
/// disposed while the route closes never reports it closed (only the
/// teardown of the runtime does that, and nothing is left to open then).
Future<void> _openAfterClose(
  BuildContext context,
  SessionManager manager,
  VoidCallback? onOpened,
) async {
  if (_waitingToOpen[manager] == true) {
    onOpened?.call();
    return;
  }
  _waitingToOpen[manager] = true;
  final state = manager.routeState;
  final settled = Completer<void>();
  void changed() {
    if (state.value == WorkoutRouteState.closing || settled.isCompleted) return;
    settled.complete();
  }

  state.addListener(changed);
  try {
    await settled.future;
  } finally {
    state.removeListener(changed);
    _waitingToOpen[manager] = null;
  }
  // The closed route's screen is disposed in the next frame.
  await WidgetsBinding.instance.endOfFrame;
  if (state.value != WorkoutRouteState.closed ||
      manager.active == null ||
      !context.mounted) {
    onOpened?.call();
    return;
  }
  await openActiveSession(context, manager, onOpened: onOpened);
}

/// The live workout's route: it enters and leaves as a pushed page does
/// ([SurfacePageTransitionsBuilder]: in on [Motion.surfaceCurve] over
/// [Motion.slow], out on [Motion.exitCurve] over [Motion.base]), and tells
/// [manager] its state from its own animation. [opened] completes once its
/// opening transition has finished, or stopped because the route closed
/// first.
class _WorkoutRoute extends PageRouteBuilder<void> {
  _WorkoutRoute({
    required this.manager,
    required super.transitionDuration,
    required super.reverseTransitionDuration,
    required super.pageBuilder,
  });

  final SessionManager manager;

  final _opened = Completer<void>();
  Future<void> get opened => _opened.future;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => const SurfacePageTransitionsBuilder().buildTransitions(
    this,
    context,
    animation,
    secondaryAnimation,
    child,
  );

  @override
  AnimationController createAnimationController() =>
      super.createAnimationController()..addStatusListener(_report);

  /// The last state this route reported.
  WorkoutRouteState _state = WorkoutRouteState.closed;

  void _report(AnimationStatus status) {
    if (timingLogEnabled && status.isAnimating) {
      markTimingNavigation(
        status == AnimationStatus.forward ? 'workout-open' : 'workout-close',
      );
    }
    _state = switch (status) {
      AnimationStatus.forward => WorkoutRouteState.opening,
      AnimationStatus.completed => WorkoutRouteState.open,
      AnimationStatus.reverse => WorkoutRouteState.closing,
      AnimationStatus.dismissed => WorkoutRouteState.closed,
    };
    manager.setRouteState(_state);
  }

  @override
  TickerFuture didPush() => super.didPush()
    ..whenCompleteOrCancel(() {
      if (!_opened.isCompleted) _opened.complete();
    });

  /// A route replaced while open (Finish hands over to the summary) leaves
  /// without running its exit: it reports closed as it goes.
  @override
  void dispose() {
    if (_state != WorkoutRouteState.closed) {
      _state = WorkoutRouteState.closed;
      manager.setRouteState(_state);
    }
    super.dispose();
  }
}

/// Restores the finished workout [sessionId] as the live workout, without
/// navigating, and returns its controller — or null when it cannot be resumed
/// right now: another workout is active, a launch is already running (a
/// double tap), its snapshot is no longer resumable, or the session is gone.
///
/// Writes nothing to the database: the finished rows are replaced only when
/// the resumed workout is finished again, by the workout-replace action that
/// `WorkoutRepository.prepareFinish` prepares for a non-zero base revision.
Future<ActiveSessionController?> prepareResume(
  SessionManager manager,
  String sessionId, {
  required SessionRepository sessionRepo,
  required ExerciseRepository exerciseRepo,
  required DraftStore draftStore,
  DateTime? now,
}) async {
  final t = now ?? DateTime.now();
  final f = manager.lastFinished;
  // Every guard runs synchronously, before the first await: two taps must not
  // both get through and register two copies of the same session.
  if (manager.hasActive || f == null || !isResumable(f, sessionId, t)) {
    return null;
  }
  if (!manager.tryBeginLaunch()) {
    return null;
  }
  try {
    final session = await sessionRepo.sessionById(sessionId);
    if (session == null) {
      throw const StoreException('workout_recovery_review_required');
    }
    final rows = await sessionRepo.setsForSession(sessionId);
    final original = await restoreFinishedDraft(
      f,
      rows,
      durationMin: session.durationMin,
      exerciseRepo: exerciseRepo,
      sessionRepo: sessionRepo,
      now: t,
    );
    final payload = original.toJson()
      ..['sessionDate'] = session.date
      ..['sessionDateEvidence'] = session.dateEvidence?.toJson()
      ..['localRevision'] = session.localRevision
      ..['setBases'] = await sessionRepo.allSetBases(sessionId);
    final draft = SessionDraft.fromJson(payload);
    if (manager.hasActive) {
      return null;
    }
    await draftStore.load();
    await draftStore.save(draft);
    final controller = ActiveSessionController.fromDraft(
      draft,
      draftStore: draftStore,
    );
    manager.register(controller);
    return controller;
  } finally {
    manager.endLaunch();
  }
}

/// Finishes [controller]'s workout through its local repository workflow and
/// hands the committed snapshot to [manager] for History resume.
/// Prepare before awaiting, commit the local workflow, then adopt its already
/// durable finished snapshot. A failed/uncertain commit retains the same intent
/// for reconciliation rather than publishing a new successful finish.
Future<String> finishWorkout(
  ActiveSessionController controller,
  SessionManager? manager, {
  required WorkoutRepository repository,
}) async {
  // commitFinish installs its shared completion before synchronous preparation.
  final id = await controller.commitFinish(repository);
  final finished = controller.lastFinished;
  if (finished != null) {
    manager?.adoptCommitted(finished);
  }
  return id;
}

/// History's Resume action: restores the finished workout [sessionId] and
/// opens it. Callers handle "another workout is running" themselves (it needs
/// a dialog); here that case, like every other refusal, is a silent no-op.
Future<void> resumeFinishedSession(
  BuildContext context,
  String sessionId,
) async {
  final manager = context.read<SessionManager>();
  final controller = await prepareResume(
    manager,
    sessionId,
    sessionRepo: SessionRepository.local(context.read<LocalDatabase>()),
    exerciseRepo: ExerciseRepository.local(context.read<LocalDatabase>()),
    draftStore: manager.draftStore!,
  );
  if (controller == null || !context.mounted) {
    return;
  }
  await openActiveSession(context, manager);
}

/// Returns the next [DayTemplate] in position-based rotation, or null if there
/// are no day templates. The selection itself is [selectNextDay].
Future<DayTemplate?> nextInRotation(
  DayTemplateRepository dayRepo,
  SessionRepository sessionRepo,
) async {
  final days = await dayRepo.watchDays().first;
  return selectNextDay(days, await sessionRepo.lastDayForRotation());
}

Future<String?> chooseHistoryOrder(
  BuildContext context,
  HistoryOrderReview review,
) {
  final l = AppLocalizations.of(context);
  final localeName = Localizations.localeOf(context).toLanguageTag();
  // The workout's name and short date, never its stored date text or id.
  // Choices that would read the same are numbered so each stays distinct.
  final labels = [
    for (final row in review.choices) _orderChoiceLabel(l, row, localeName),
  ];
  final total = <String, int>{};
  for (final label in labels) {
    total[label] = (total[label] ?? 0) + 1;
  }
  final seen = <String, int>{};
  return showWDialog<String>(
    context,
    title: l.alkionOrderChoiceTitle,
    message: l.alkionOrderChoiceBody,
    actions: [
      for (var i = 0; i < review.choices.length; i++)
        WDialogAction(
          label: total[labels[i]]! > 1
              ? '${labels[i]} (${seen[labels[i]] = (seen[labels[i]] ?? 0) + 1})'
              : labels[i],
          value: review.choices[i]['session_id'] as String,
        ),
    ],
  );
}

String _orderChoiceLabel(
  AppLocalizations l,
  Map<String, dynamic> row,
  String localeName,
) {
  final name = row['split_label'];
  final date = row['date'];
  final day = date is String && qualifiedCalendarDate(date) != null
      ? fmtDate(date, localeName, weekday: true)
      : l.plainTodayNoDate;
  return name is String && name.isNotEmpty
      ? '$name · $day'
      : '${l.todayCustomSession} · $day';
}
