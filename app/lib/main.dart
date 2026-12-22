import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as paths;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'animus/connection.dart';
import 'animus/config.dart';
import 'animus/entry.dart';
import 'animus/runtime.dart';
import 'animus/workout_send.dart';
import 'animus/recovery_review.dart';
import 'data/active_session_draft.dart';
import 'data/finished_session_store.dart';
import 'data/local_state_adoption.dart';
import 'data/session_writer.dart';
import 'data/workflow_state_quarantine.dart';
import 'data/exercise_repository.dart' show DomainRecovery;
import 'data/records_in_use.dart';
import 'domain/local_action.dart' show RecordKind;
import 'identity/alkion_identity.dart';
import 'identity/alkion_flutter_identity.dart';
import 'files/publication_directory.dart';
import 'identity/identity_service.dart';
import 'identity/alkion_profile.dart';
import 'l10n/app_localizations.dart';
import 'recovery/backup.dart' as backup;
import 'recovery/profile_move_aside.dart';
import 'recovery/recovery_host.dart';
import 'recovery/restore.dart';
import 'recovery/stored_copies.dart';
import 'session/notification_envelope.dart' show notificationJournalDirectory;
import 'session/notification_journal.dart';
import 'session/session_manager.dart';
import 'session/workout_notification.dart';
import 'shell/session_launcher.dart';
import 'settings/settings_service.dart';
import 'shell/app_shell.dart';
import 'store/generation_selection.dart';
import 'store/local_store.dart';
import 'store/schema.dart';
import 'sync/adapters/os_secret_store.dart';
import 'sync/connection.dart';
import 'sync/connection_record.dart';
import 'sync/flag.dart';
import 'sync/profile_sync.dart';
import 'theme/app_theme.dart';
import 'ui/alkion_recovery/recovery_app.dart';
import 'ui/alkion_recovery/first_start_screen.dart';
import 'ui/alkion_recovery/legacy_profile_screen.dart';
import 'ui/sync/sync_activity.dart';
import 'ui/sync/sync_activity_rows.dart';
import 'ui/sync/sync_entry.dart';
import 'ui/launch_failure_app.dart';
import 'util/error_surface.dart';
import 'util/motion_frame_rate.dart';
import 'util/timing_log.dart';
import 'units/unit_service.dart';
import 'widgets/kept_data_notice.dart';
import 'widgets/pending_input.dart';
import 'widgets/storage_recovery_banner.dart';
import 'widgets/w_toast.dart';
import 'catalog/catalog.dart';
import 'catalog/catalog_loader.dart';
import 'catalog_ui/catalog_runtime_state.dart';
import 'catalog_ui/catalog_loading.dart';
import 'catalog_ui/catalog_scope.dart';

export 'ui/launch_failure_app.dart' show AlkionPreflightApp;

Future<LocalStore> openAlkionStore(AlkionProfile profile) => LocalStore.open(
  profile: profile,
  expectedProfileId: profile.profileId,
  schema: remoteRecoverySchemaRegistry(),
);
final appNavigatorKey = GlobalKey<NavigatorState>();

/// The production catalog loader: the bundled export, checked against the
/// approved pair.
Future<CatalogInput> _loadApprovedCatalog() =>
    loadBundledCatalog(approval: approvedPublicCatalog);

bool shouldConnectSync({required bool syncEnabled, required bool loggedIn}) =>
    false;

/// Explicit root injection lets tests exercise the real production composition.
class AlkionRuntime with WidgetsBindingObserver {
  AlkionRuntime._(
    this.supportRoot,
    this.store,
    this.settings,
    this.units,
    this.identity,
    this.sessions,
    this.animus,
    this.catalog, [
    this.sync,
  ]) {
    workoutSender = AnimusWorkoutSender(
      database: store,
      installationId: store.profile.installationId,
      connection: animus,
    );
    recoveryReview = AnimusRecoveryReview(
      database: store,
      installationId: store.profile.installationId,
      connection: animus,
      sender: workoutSender,
    );
  }
  final Directory supportRoot;
  final LocalStore store;
  final SettingsService settings;
  final UnitService units;
  final IdentityService identity;
  final SessionManager sessions;
  final AnimusConnectionController animus;

  /// The sync connection of this profile; null unless the build turns it on.
  final SyncConnectionController? sync;

  /// The sync engine and scheduler that follow [sync] (sync engine plan
  /// C3); null when [sync] is.
  ProfileSyncHost? syncHost;

  /// What the sync screens show of [syncHost] (sync engine plan C6); null
  /// when [syncHost] is.
  SyncActivity? syncActivity;

  /// Records that a sync download may not replace now: the workout in
  /// progress, and editors' holds (plan E8).
  final recordsInUse = RecordsInUse();
  late final AnimusWorkoutSender workoutSender;
  late final AnimusRecoveryReview recoveryReview;
  final CatalogRuntimeState? catalog;
  static Future<AlkionRuntime> open(
    Directory supportRoot, {
    WorkoutNotification? notifications,
    AnimusConnectionController Function(AlkionProfile, int)? connectionFactory,
    LocalStore? preparedStore,
    CatalogBundle? catalogBundle,
    Future<CatalogInput> Function()? catalogLoader,
    void Function(SettingsService settings)? onCatalogLoading,
    @visibleForTesting Future<void> Function(String phase)? openCheckpoint,
    @visibleForTesting void Function(SessionManager sessions)? onSessions,
    SyncConnectionRecord? syncRecord,
    @visibleForTesting
    SyncConnectionController Function(LocalStore store)? syncFactory,
    @visibleForTesting
    ProfileSyncHost Function(
      AlkionRuntime runtime,
      SyncConnectionController sync,
    )?
    syncHostFactory,
  }) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    final timing = OpenPhases.startIfEnabled()?..begin();
    late final AlkionProfile profile;
    try {
      final selected = preparedStore == null
          ? await AlkionProfile.open(supportRoot: supportRoot)
          : await AlkionProfile.existing(supportRoot: supportRoot);
      if (selected == null ||
          (preparedStore != null &&
              (preparedStore.profile.root.path != selected.root.path ||
                  preparedStore.profile.installationId !=
                      selected.installationId ||
                  preparedStore.profileId != selected.profileId))) {
        throw const StoreException('entry_profile_conflict');
      }
      profile = selected;
    } catch (_) {
      await preparedStore?.close();
      rethrow;
    }
    final store = preparedStore ?? await openAlkionStore(profile);
    timing?.end(OpenPhase.store);
    SessionManager? opening;
    SyncConnectionController? syncController;
    try {
      // Before anything reads or writes local state: a generation kept by
      // Keep current after a fence adopts its rows' stamps (spec D1), so
      // they are neither refused as stale nor left unwritable.
      await adoptKeptGenerationLocalState(store, checkpoint: openCheckpoint);
      final settings = SettingsService.local(store),
          units = UnitService.local(store),
          identity = IdentityService.local(store);
      await settings.load();
      await units.load();
      await identity.load();
      // Every launch loads the bundled public catalog unless a test injects
      // one; a refused bundle shows the "catalog not included" state.
      if (catalogBundle == null) onCatalogLoading?.call(settings);
      timing?.begin();
      final catalogInput = catalogBundle == null
          ? await (catalogLoader ?? _loadApprovedCatalog)()
          : CatalogInput(bundle: catalogBundle);
      timing?.end(OpenPhase.catalog);
      var catalog = catalogInput.bundle == null
          ? null
          : CatalogRuntimeState(catalogInput.bundle!, store);
      timing?.begin();
      try {
        await catalog?.initialize();
      } on Object {
        catalog?.dispose();
        catalog = null;
      }
      timing?.end(OpenPhase.catalogState);
      // Before any controller, autosave or notification owns the rows: copy
      // unreadable saved workout state into reviews and retire it, so it can
      // neither lock launch nor be overwritten. Storage failures propagate.
      await quarantineUnreadableWorkflowState(store, decoder: _decoderInfo);
      await openCheckpoint?.call('quarantined');
      final drafts = DraftStore.local(store);
      final sessions = opening = SessionManager(
        draftStore: drafts,
        finishedStore: FinishedSessionStore.local(store),
        notificationJournal: NotificationJournal(
          notificationJournalDirectory(supportRoot),
        ),
        notificationCheckpoint: openCheckpoint,
      );
      onSessions?.call(sessions);
      // The port exists before the first drain, so from here on the
      // background hands taps off instead of rendering; a wake-up during the
      // open only records an owed drain (spec D6).
      sessions.registerNotificationPort();
      // Drain #1, SQL only: taps journaled while no owner ran apply before
      // the draft is resumed.
      await sessions.drainNotificationIntents();
      await openCheckpoint?.call('drained');
      await sessions.resumeFromDraft();
      await sessions.loadLastFinished();
      sessions.init();
      final runtime = AlkionRuntime._(
        supportRoot,
        store,
        settings,
        units,
        identity,
        sessions,
        (connectionFactory ??
            (profile, generation) => createAnimusConnection(
              installationId: profile.installationId,
              profileId: profile.profileId,
              generation: generation,
              database: () => store,
            ))(profile, store.token.generation),
        catalog,
        syncController = await _openSync(store, syncRecord, syncFactory),
      );
      sessions
        ..onPersistenceError = runtime._reportPersistenceFailure
        ..onPersistenceCleared = runtime._clearPersistenceFailure;
      // A drain failure before the banner existed is shown now.
      if (sessions.persistenceError case final error?) {
        runtime._reportPersistenceFailure(error);
      }
      try {
        runtime.workflowNotices.value = await WorkflowStateQuarantine(
          store,
        ).pendingNotices();
      } on Object {
        // Informational, like the catalog above: a notice that cannot be
        // read never blocks launch. Nothing was acknowledged, so it comes
        // back at the next launch.
      }
      final notifier = notifications ?? WorkoutNotification();
      notifier.locale = settings.locale?.languageCode;
      await sessions.initializeNotifications(notifier);
      await openCheckpoint?.call('notifications-initialized');
      // Drain #2, through the controller if a workout was resumed.
      await sessions.drainNotificationIntents();
      // No workout: cancel any ghost mirror and its alert; otherwise
      // re-render from SQL, replacing any provisional mirror.
      await sessions.settleNotificationMirror();
      // Drain what was handed off during the open, then wake-ups drain
      // directly.
      await sessions.releaseOwedNotificationDrains();
      runtime._attachSync(syncHostFactory);
      WidgetsBinding.instance.addObserver(runtime);
      timing?.finish();
      return runtime;
    } catch (_) {
      // No owner port may outlive a failed open: the background then keeps
      // rendering provisionally behind the launch failure screen.
      // It drains nothing more and stops observing the lifecycle, so it never
      // reaches the closed store; the OS mirror stays posted.
      syncController?.dispose();
      opening?.unregisterNotificationPort();
      opening?.abandonAfterFailedOpen();
      await store.close();
      rethrow;
    }
  }

  /// The sync connection of the open profile, only with the build flag on:
  /// the connection made on the first page is attached first, then the saved
  /// one is read. The read is local (the record, the secret store); nothing
  /// touches the network before an explicit action.
  static Future<SyncConnectionController?> _openSync(
    LocalStore store,
    SyncConnectionRecord? pending,
    SyncConnectionController Function(LocalStore store)? factory,
  ) async {
    if (!alkionSyncEnabled && factory == null) return null;
    final records = LocalSyncConnectionRecords(store);
    if (pending != null) {
      try {
        await records.save(pending);
      } on Object {
        // No profile holds this connection: its tokens go, and the start
        // fails where the first page shows it, instead of a silent half.
        try {
          await OsSyncSecretStore().delete(pending.secretKey);
        } on Object {
          // Nothing more to do; the next sign-in to it overwrites them.
        }
        throw const StoreException('sync_connection_not_saved');
      }
    }
    final controller =
        factory?.call(store) ??
        SyncConnectionController(
          secrets: OsSyncSecretStore(),
          records: records,
        );
    unawaited(controller.restore());
    return controller;
  }

  /// The workout in progress is never changed by a download (plan E-A11):
  /// neither its own record (a resumed workout) nor the exercises it uses,
  /// and while a workout is being started or resumed, none of them.
  bool _inWorkout(RecordKind kind, String id) {
    if (kind != RecordKind.workout && kind != RecordKind.exercise) {
      return false;
    }
    if (sessions.launching) return true;
    final draft = sessions.active?.draftOrNull;
    if (draft == null) return false;
    return kind == RecordKind.workout
        ? draft.sessionId == id
        : draft.blocks.any((block) => block.exercise.id == id);
  }

  /// Follows the sync connection: with a signed-in connection (and the
  /// build flag on) the engine runs from now on, starting with a cycle.
  void _attachSync(
    ProfileSyncHost Function(AlkionRuntime, SyncConnectionController)? factory,
  ) {
    recordsInUse.addCheck(_inWorkout);
    final connection = sync;
    if (connection == null) return;
    final host = syncHost =
        factory?.call(this, connection) ??
        ProfileSyncHost(
          controller: connection,
          database: store,
          settings: settings,
          units: units,
          inUse: recordsInUse,
          // The bundle this runtime validates selections against: loaded
          // before the host exists and fixed for the runtime; read only when
          // the engine applies a record or opens.
          catalog: () => catalog?.bundle,
        );
    sessions.onWorkoutFinished = host.workoutFinished;
    syncActivity = SyncActivity(
      ProfileSyncSource.follow(host.current),
      disconnect: connection.disconnect,
    );
    host.attach();
  }

  final persistenceFailure = ValueNotifier<Object?>(null);

  /// Kept unreadable workout state whose one-time notice is not acknowledged
  /// yet; set once at open.
  final workflowNotices = ValueNotifier<List<KeptWorkflowState>>(const []);
  Future<void>? _acknowledging;

  /// The notice's OK: records that [reviewIds] were seen, then drops them
  /// from [workflowNotices]. A call while one is running joins it. A failed
  /// write drops them too, for this run only: nothing was recorded, so the
  /// notice shows again at the next launch. Never throws.
  Future<void> acknowledgeWorkflowNotices(Iterable<String> reviewIds) =>
      _acknowledging ??= _acknowledgeNow(
        reviewIds.toSet(),
      ).whenComplete(() => _acknowledging = null);

  Future<void> _acknowledgeNow(Set<String> shown) async {
    try {
      await WorkflowStateQuarantine(store).acknowledge(shown);
    } on Object {
      // The notice never blocks the app.
    }
    if (_closed) return;
    workflowNotices.value = [
      for (final notice in workflowNotices.value)
        if (!shown.contains(notice.reviewId)) notice,
    ];
  }

  Future<void> _flushTail = Future.value();
  Future<void>? _retry;
  bool _closing = false;
  bool _ownersDisposed = false, _closed = false;

  bool _teardownBegan = false;

  /// Whether [close] got past its flush barrier and disposed the sessions,
  /// notifications and catalog owners.
  bool get ownersDisposed => _ownersDisposed;

  /// Whether [close] got past its flush barrier and began tearing down: the
  /// lifecycle observer, the persistence callbacks and possibly notifications
  /// are gone. While false after a failed [close] (the barrier itself
  /// refused), the runtime still works and can be shown again.
  bool get teardownBegan => _teardownBegan;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_closing) {
      return;
    }
    // Sync runs only while the app is in front (plan E12): a cycle on
    // resume, no timer in the background.
    switch (state) {
      case AppLifecycleState.resumed:
        syncHost?.lifecycle(foreground: true);
      case AppLifecycleState.paused ||
          AppLifecycleState.hidden ||
          AppLifecycleState.detached:
        syncHost?.lifecycle(foreground: false);
      case AppLifecycleState.inactive:
        break;
    }
    // A sign-in field keeps its focus: a password manager's fill lands after
    // its picker returns the app to the foreground.
    commitPendingInputOnLifecycleChange();
    unawaited(
      // An open editor (a History set card under a pulled-down shade) owes
      // nothing yet, so only a write that failed to land fails this flush.
      _queueFlush(false).catchError((Object error) {
        // The barrier retains owed input; the visible failure remains reviewable
        // on resume. A lifecycle callback is never a successful export boundary.
      }),
    );
  }

  /// Flushes every owner's owed writes in order. The strict default, used by
  /// backup, restore and [close], also refuses with `unsaved_editor_input`
  /// while an open form holds unsaved input; that refusal is not a storage
  /// failure, so it leaves the storage banner as it was. Every other failure
  /// raises the banner, and a clean flush clears it.
  Future<void> flushPersistence({bool includeOpenForms = true}) {
    commitPendingInput();
    return _queueFlush(includeOpenForms);
  }

  Future<void> _queueFlush(bool includeOpenForms) {
    final result = _flushTail.then((_) => _flushNow(includeOpenForms));
    _flushTail = result.then<void>((_) {}, onError: (Object error) {});
    return result;
  }

  Future<void> _flushNow(bool includeOpenForms) async {
    // An owed editor write that keeps failing must not hold back the other
    // owners: record its failure, flush them anyway, then report the first.
    (Object, StackTrace)? failure;
    try {
      await UnsavedEditors.instance.drainOrThrow(includeOpenForms: false);
    } catch (error, stack) {
      failure = (error, stack);
    }
    try {
      await sessions.flushPersistence();
      await settings.flushPersistence();
      await units.flushPersistence();
      await identity.flushPersistence();
      await catalog?.flushPersistence();
    } catch (error, stack) {
      failure ??= (error, stack);
    }
    if (failure != null) {
      _reportPersistenceFailure(failure.$1);
      Error.throwWithStackTrace(failure.$1, failure.$2);
    }
    if (!_closed) persistenceFailure.value = null;
    // Strict barriers also refuse while a form holds unsaved input. Nothing
    // is owed, so this refusal leaves the (now clear) banner alone.
    if (includeOpenForms) await UnsavedEditors.instance.drainOrThrow();
  }

  void _reportPersistenceFailure(Object error) {
    if (!_closed) persistenceFailure.value = error;
  }

  /// A later successful autosave clears the banner only while it still shows
  /// the autosave failure it replaces; any other failure stays visible.
  void _clearPersistenceFailure(Object error) {
    if (!_closed && identical(persistenceFailure.value, error)) {
      persistenceFailure.value = null;
    }
  }

  /// The banner's Retry: recovers the store, then re-runs the lenient flush.
  /// A call while one is running joins it, so a double tap recovers once.
  Future<void> retryPersistence() =>
      _retry ??= _retryNow().whenComplete(() => _retry = null);

  Future<void> _retryNow() async {
    // Once close() has begun, its own barrier owns the final flush.
    if (_closing) return;
    try {
      await store.recover();
      if (_closing) return;
      await flushPersistence(includeOpenForms: false);
    } catch (error) {
      _reportPersistenceFailure(error);
    }
  }

  /// Flushes, disposes every owner and closes the store. A failure clears
  /// [_closing] on every path, so a later call retries the remaining steps:
  /// a flush that failed runs again, owners already disposed are not
  /// disposed twice.
  Future<void> close({
    @visibleForTesting Future<void> Function()? closeStore,
  }) async {
    if (_closed) return;
    _closing = true;
    try {
      await _closeNow(closeStore);
    } catch (_) {
      _closing = false;
      // The barrier refused before teardown: this runtime keeps running, so
      // its port listens again.
      if (!_teardownBegan) sessions.reopenNotificationPort();
      rethrow;
    }
  }

  Future<void> _closeNow(Future<void> Function()? closeStore) async {
    // The port stays registered, ignoring wake-ups, until the mirror is
    // cancelled and the store is closed: meanwhile the background never
    // renders, and taps wait in the journal for the next open.
    sessions.closeNotificationPort();
    // Fence remote callbacks synchronously, before any local barrier yields.
    // Drain covered API evidence before SQLite; provider cleanup is separate.
    final senderClose = workoutSender.close();
    final reviewClose = recoveryReview.close();
    unawaited(animus.close());
    unawaited(sync?.close());
    final apiDrain = animus.drainApi();
    if (!_ownersDisposed) await flushPersistence();
    _teardownBegan = true;
    WidgetsBinding.instance.removeObserver(this);
    sessions
      ..onPersistenceError = null
      ..onPersistenceCleared = null
      ..onWorkoutFinished = null;
    // No cycle starts from here; the running one ends before the store
    // closes. Waiting changes stay for the next start.
    final syncStop = syncHost?.close();
    await senderClose;
    await reviewClose;
    await apiDrain;
    if (!_ownersDisposed) {
      await sessions.closeNotifications();
      sessions.dispose();
      catalog?.dispose();
      _ownersDisposed = true;
    }
    await syncStop;
    await (closeStore ?? store.close)();
    sessions.unregisterNotificationPort();
    settings.dispose();
    units.dispose();
    identity.dispose();
    persistenceFailure.dispose();
    workflowNotices.dispose();
    workoutSender.dispose();
    recoveryReview.dispose();
    animus.dispose();
    syncActivity?.dispose();
    sync?.dispose();
    _closed = true;
  }
}

const _decoderTimeout = Duration(seconds: 2);

/// The running build for the quarantine's decoder record. A version that
/// cannot be read is recorded as `unknown`; it never fails the quarantine.
/// Only called once damage is found, so a clean launch calls no plugin; a
/// platform that does not answer within [_decoderTimeout] counts as unknown.
Future<DecoderInfo> _decoderInfo() async {
  try {
    final info = await PackageInfo.fromPlatform().timeout(_decoderTimeout);
    return DecoderInfo(
      appVersion: info.version.isEmpty ? 'unknown' : info.version,
      buildNumber: info.buildNumber.isEmpty ? 'unknown' : info.buildNumber,
    );
  } on Object {
    return DecoderInfo();
  }
}

Future<void> main() async {
  // First, so even a failure while starting never shows the bare gray box.
  installReleaseErrorSurface();
  // Timing hooks exist only in the opt-in timing build.
  if (timingLogEnabled) markTimingMain();
  WidgetsFlutterBinding.ensureInitialized();
  if (timingLogEnabled) installFrameTimingLog();
  // Android only: the display's highest rate while the app moves.
  MotionFrameRate.install();
  // Before anything renders, including the launch failure screen.
  GoogleFonts.config.allowRuntimeFetching = false;
  // The bundled catalog check needs only the assets, so it starts before the
  // support root and the store and runs while they open; the first runtime
  // open takes its result. The timing build logs its own duration.
  final catalog = StartedCatalogLoad(
    timeStartedCatalogLoadIfEnabled(_loadApprovedCatalog),
  );
  await startAlkion(startedCatalog: catalog);
}

/// The body of [main]: finds the checked support root and launches with
/// [startedCatalog]. A failure before [launchAlkion] can present its own
/// screen shows the launch failure screen, whose Try again re-runs this whole
/// body with a fresh catalog load.
Future<void> startAlkion({
  @visibleForTesting Future<Directory> Function()? supportRoot,
  @visibleForTesting
  Future<void> Function(Directory root, StartedCatalogLoad? startedCatalog)?
  launch,
  @visibleForTesting void Function(Widget app) present = runApp,
  StartedCatalogLoad? startedCatalog,
}) async {
  try {
    final root = await (supportRoot ?? checkedAlkionSupportRoot)();
    await (launch ?? _launchStarted)(root, startedCatalog);
  } catch (error) {
    present(
      AlkionPreflightApp(
        error: error,
        relaunch: () => startAlkion(
          supportRoot: supportRoot,
          launch: launch,
          present: present,
        ),
      ),
    );
  }
}

Future<void> _launchStarted(Directory root, StartedCatalogLoad? catalog) =>
    launchAlkion(root, startedCatalog: catalog);

/// Identity is checked before even asking the platform for a storage directory.
Future<Directory> checkedAlkionSupportRoot({
  Future<AlkionAndroidStorage?> Function()? verifyIdentity,
  Future<Directory> Function()? supportDirectory,
}) async {
  final storage =
      await (verifyIdentity ?? AlkionFlutterIdentity.verifyPlatformIdentity)();
  final supplied = await (supportDirectory ?? getApplicationSupportDirectory)();
  final support = storage?.checkedSupportDirectory(supplied) ?? supplied;
  return paths.basename(support.path) == AlkionIdentity.applicationId
      ? support
      : Directory(paths.join(support.path, AlkionIdentity.applicationId));
}

/// Opens the selected store generation. An interrupted restore keeps every
/// store closed and shows its explicit complete/keep-current choice instead.
///
/// [startedCatalog] is the catalog load begun at process start: the first
/// runtime open of this launch takes it in place of [catalogLoader]. A
/// relaunch (Try again, after a restore) loads afresh.
Future<void> launchAlkion(
  Directory root, {
  void Function(Widget app) present = runApp,
  Future<CatalogInput> Function()? catalogLoader,
  StartedCatalogLoad? startedCatalog,
}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  // Never hands on [startedCatalog]: this launch can fail before any runtime
  // open took it (an unreadable root, an interrupted move or restore), and
  // Try again or a restore must then load afresh, not get this launch's
  // catalog.
  Future<void> relaunch() =>
      launchAlkion(root, present: present, catalogLoader: catalogLoader);
  try {
    // An interrupted Start new finishes before any profile is resolved.
    await ProfileMoveAside(root).resume();
    final service = RestoreService(root);
    final entry = AnimusEntryLifecycle(root);
    await entry.recover();
    final fresh = await service.freshState();
    if (fresh != null) {
      // With the sync connection on, the first page can sign in before any
      // profile exists; the connection waits in memory for its profile.
      final pendingSync = alkionSyncEnabled ? PendingSyncRecords() : null;
      AnimusConfig? entryConfig;
      var entryMisconfigured = false;
      try {
        entryConfig = readAnimusEntryConfig();
      } on Object {
        entryMisconfigured = true;
      }
      Future<void> startLocal({SyncConnectionRecord? syncRecord}) async {
        await entry.abandonAuthentication();
        final current = await service.freshState();
        if (current == null || !current.canStartLocal) {
          throw const StoreException('fresh_restore_interrupted');
        }
        await _launchAlkionRuntime(
          root,
          present: present,
          relaunch: relaunch,
          catalogLoader: catalogLoader,
          startedCatalog: startedCatalog,
          syncRecord: syncRecord,
        );
      }

      present(
        AlkionFirstStartApp(
          service: service,
          state: fresh,
          entryConfig: entryConfig,
          entryMisconfigured: entryMisconfigured,
          prepareConnection: entry.prepareConnection,
          abandonAuthentication: entry.abandonAuthentication,
          hasLocalProfile: () => entry.hasLocalProfile,
          continueOffline: () async {
            await entry.continueOffline();
            await _launchAlkionRuntime(
              root,
              present: present,
              relaunch: relaunch,
              catalogLoader: catalogLoader,
              startedCatalog: startedCatalog,
              preparedStore: entry.takePreparedStore(),
            );
          },
          confirmConnection: () async {
            final connection = await entry.confirmConnection();
            if (connection != null) {
              await _launchAlkionRuntime(
                root,
                present: present,
                relaunch: relaunch,
                catalogLoader: catalogLoader,
                startedCatalog: startedCatalog,
                connection: connection,
                preparedStore: entry.takePreparedStore(),
              );
            }
          },
          startLocal: () => startLocal(),
          syncEntry: pendingSync == null
              ? null
              : SyncEntry(
                  controller: SyncConnectionController(
                    secrets: OsSyncSecretStore(),
                    records: pendingSync,
                  ),
                  start: () => startLocal(syncRecord: pendingSync.record),
                ),
          relaunch: relaunch,
        ),
      );
      return;
    }
    await _launchAlkionRuntime(
      root,
      present: present,
      relaunch: relaunch,
      catalogLoader: catalogLoader,
      startedCatalog: startedCatalog,
    );
  } catch (error) {
    await _presentLaunchFailure(
      root,
      error,
      present: present,
      relaunch: relaunch,
    );
  }
}

Future<void> _presentLaunchFailure(
  Directory root,
  Object error, {
  required void Function(Widget) present,
  required Future<void> Function() relaunch,
}) async {
  if (error is GenerationSelectionException &&
      error.category == 'restore_interrupted') {
    final service = RestoreService(root);
    // Restores an older build began from a pre-8 backup are abandoned first
    // (spec D7): a plain notice, never the interrupted screen; any that stay
    // pending are never offered for completion.
    // A malformed intent refuses both: shown like any launch failure.
    final List<String> abandoned;
    final List<PendingRestore> pending;
    try {
      abandoned = await service.abandonUnrestorable();
      pending = await service.pending();
    } catch (failure) {
      present(AlkionPreflightApp(error: failure, relaunch: relaunch));
      return;
    }
    final stuck = pending
        .where((r) => !pendingRestorable(service, r))
        .firstOrNull;
    present(
      abandoned.isNotEmpty
          ? AlkionLegacyProfileApp.setAside(
              relaunch: relaunch,
              restoreIds: abandoned,
            )
          : stuck != null
          ? AlkionLegacyProfileApp(
              supportRoot: root,
              relaunch: relaunch,
              present: present,
              reason: LegacyProfileReason.olderRestore,
              service: service,
              pending: stuck,
            )
          : AlkionRecoveryApp.interrupted(
              relaunch: relaunch,
              service: service,
              pending: pending,
            ),
    );
  } else if (error is StoreException &&
      (error.category == legacyProfilePreserved ||
          error.category == backup.backupTooOld)) {
    // Spec D2: a legacy profile, or a first-start restore an older build
    // prepared from a pre-8 backup; Start new moves either aside.
    present(
      AlkionLegacyProfileApp(
        supportRoot: root,
        relaunch: relaunch,
        present: present,
        reason: error.category == legacyProfilePreserved
            ? LegacyProfileReason.olderData
            : LegacyProfileReason.olderRestore,
      ),
    );
  } else {
    present(AlkionPreflightApp(error: error, relaunch: relaunch));
  }
}

Future<void> _launchAlkionRuntime(
  Directory root, {
  required void Function(Widget) present,
  required Future<void> Function() relaunch,
  AnimusConnectionController? connection,
  LocalStore? preparedStore,
  Future<CatalogInput> Function()? catalogLoader,
  StartedCatalogLoad? startedCatalog,
  SyncConnectionRecord? syncRecord,
}) async {
  var displayedCatalogLoad = false;
  // Taken by this open whether or not it reaches the catalog, so no later
  // open uses it: a first-start choice retried after this open failed loads
  // afresh.
  final loader = startedCatalog?.take() ?? catalogLoader;
  late final AlkionRuntime runtime;
  try {
    runtime = await AlkionRuntime.open(
      root,
      onCatalogLoading: (settings) {
        displayedCatalogLoad = true;
        // The real root's first frame waits (briefly) for the arm artwork,
        // so the native splash hands over to the same mark without a gap.
        if (identical(present, runApp)) holdFirstFrameForStartupMark();
        present(
          CatalogLoadingApp(accent: settings.accent, locale: settings.locale),
        );
      },
      connectionFactory: connection == null ? null : (_, _) => connection,
      preparedStore: preparedStore,
      catalogLoader: loader,
      syncRecord: syncRecord,
    );
  } catch (error) {
    // Once loading replaces first-start, its action handler is disposed and
    // cannot present a failure. Before takeover, keep its inline error handling.
    if (!displayedCatalogLoad) rethrow;
    await _presentLaunchFailure(
      root,
      error,
      present: present,
      relaunch: relaunch,
    );
    return;
  }
  present(
    AlkionApp(
      runtime: runtime,
      revealCatalog: displayedCatalogLoad && runtime.catalog != null,
      recovery: RuntimeRecoveryHost(
        runtime,
        relaunch: relaunch,
        present: present,
      ),
    ),
  );
  if (timingLogEnabled) logShellFirstFrame();
}

/// Manual backup/restore for the running runtime. Backup flushes owed input
/// and snapshots the open store. Restore verifies first, flushes, replaces the
/// UI, closes the runtime (all owners, timers and watches), and only then
/// stages and selects; the next runtime opens the selected generation.
final class RuntimeRecoveryHost implements RecoveryHost {
  RuntimeRecoveryHost(
    this.runtime, {
    required this.relaunch,
    this.present = runApp,
    Future<Directory> Function()? backupDirectory,
    Future<StoredCopyRoots> Function()? copyRoots,
    @visibleForTesting this.closeStore,
  }) : backupDirectory = backupDirectory ?? _privateBackupDirectory,
       copyRoots =
           copyRoots ??
           (backupDirectory == null
               ? platformStoredCopyRoots
               : () async => StoredCopyRoots(backups: await backupDirectory()));
  final AlkionRuntime runtime;
  final Future<void> Function() relaunch;
  final void Function(Widget app) present;
  final Future<Directory> Function() backupDirectory;

  /// Where the private copies are, for the read-only last-backup date and
  /// stored-copy sizes. Resolving them creates nothing.
  final Future<StoredCopyRoots> Function() copyRoots;

  /// Test seam for [AlkionRuntime.close]'s store step; null in the app.
  final Future<void> Function()? closeStore;

  static Future<Directory> _privateBackupDirectory() async {
    if (!Platform.isAndroid) return getApplicationDocumentsDirectory();
    return checkedAndroidPublicationDirectory('document-backups');
  }

  @override
  String get profileId => runtime.store.profileId;

  @override
  Future<backup.BackupReceipt> createBackup() async {
    await runtime.flushPersistence();
    return backup.createBackup(runtime.store, await backupDirectory());
  }

  @override
  Future<backup.VerifiedBackup> verifyBackup(String path) =>
      backup.verifyBackupFile(File(path), schema: runtime.store.schema);

  @override
  Future<DateTime?> lastBackupCreated() async =>
      newestBackupCreated((await copyRoots()).backups, profileId);

  @override
  Future<StoredCopySizes> storedCopies() async =>
      measureStoredCopies(await copyRoots());

  @override
  bool get workoutActive =>
      runtime.sessions.hasActive || runtime.sessions.launching;

  @override
  Future<void> restoreBackup(String path) async {
    final sessions = runtime.sessions;
    // Synchronously, before the first await: a running workout refuses the
    // restore, and holding the launch fence keeps one from starting or
    // resuming while the backup is verified. Released on every path.
    if (sessions.hasActive || !sessions.tryBeginLaunch()) {
      throw const StoreException('workout_active');
    }
    try {
      await _restoreHoldingLaunch(path);
    } finally {
      sessions.endLaunch();
    }
  }

  Future<void> _restoreHoldingLaunch(String path) async {
    final verified = await verifyBackup(path);
    verified.requireWriterVariant();
    if (verified.profileId != profileId) {
      throw const StoreException('foreign_profile');
    }
    if (runtime.sessions.hasActive) {
      throw const StoreException('workout_active');
    }
    await runtime.flushPersistence();
    // Read before close() disposes the settings owner.
    final (locale, brightness, accent) = (
      runtime.settings.locale,
      runtime.settings.brightness,
      runtime.settings.accent,
    );
    present(
      AlkionRestoringApp(
        locale: locale,
        brightness: brightness,
        accent: accent,
      ),
    );
    try {
      await runtime.close(closeStore: closeStore);
    } catch (error) {
      // Relaunching now would meet this runtime's still-open store as
      // `profile_in_use`; Reopen first resolves the failed close.
      present(
        AlkionRecoveryApp.failed(
          relaunch: _reopenAfterFailedClose,
          error: error,
          locale: locale,
          brightness: brightness,
          accent: accent,
        ),
      );
      return;
    }
    try {
      await RestoreService(
        runtime.supportRoot,
        schema: runtime.store.schema,
      ).restore(File(path));
      present(
        AlkionRecoveryApp.restored(
          relaunch: relaunch,
          locale: locale,
          brightness: brightness,
          accent: accent,
        ),
      );
    } catch (error) {
      present(
        AlkionRecoveryApp.failed(
          relaunch: relaunch,
          error: error,
          locale: locale,
          brightness: brightness,
          accent: accent,
        ),
      );
    }
  }

  /// Reopen after the runtime failed to close for a restore (nothing was
  /// restored). When the flush barrier itself refused, before any teardown,
  /// the same runtime still works and is shown again (its Animus connection,
  /// workout sender and recovery review stay closed until the next launch).
  /// Once teardown began, the close is retried and the app relaunched; a
  /// retry that fails again throws, which the screen shows as a retryable
  /// error. Never relaunches over a store this runtime still holds.
  Future<void> _reopenAfterFailedClose() async {
    if (!runtime.teardownBegan) {
      present(AlkionApp(runtime: runtime, recovery: this));
      return;
    }
    await runtime.close(closeStore: closeStore);
    await relaunch();
  }
}

class AlkionApp extends StatelessWidget {
  const AlkionApp({
    super.key,
    required this.runtime,
    this.revealCatalog = false,
    this.recovery,
    @visibleForTesting this.databaseOverride,
  });
  final AlkionRuntime runtime;
  final bool revealCatalog;
  final RecoveryHost? recovery;
  final LocalDatabase? databaseOverride;
  @override
  Widget build(BuildContext context) {
    final app = MultiProvider(
      providers: [
        Provider<LocalDatabase>.value(value: databaseOverride ?? runtime.store),
        Provider<RecoveryHost?>.value(value: recovery),
        ListenableProvider<AnimusWorkoutSendPort?>.value(
          value: runtime.workoutSender,
        ),
        ListenableProvider<AnimusRecoveryReviewPort?>.value(
          value: runtime.recoveryReview,
        ),
        ChangeNotifierProvider<AnimusConnectionController?>.value(
          value: runtime.animus,
        ),
        ListenableProvider<SyncConnectionController?>.value(
          value: runtime.sync,
        ),
        ChangeNotifierProvider<SyncActivity?>.value(
          value: runtime.syncActivity,
        ),
        Provider<RecordsInUse?>.value(value: runtime.recordsInUse),
        Provider<DomainRecovery>.value(
          value: DomainRecovery(runtime.store.recover),
        ),
        ChangeNotifierProvider.value(value: runtime.settings),
        ChangeNotifierProvider.value(value: runtime.units),
        ChangeNotifierProvider.value(value: runtime.identity),
        ChangeNotifierProvider.value(value: runtime.sessions),
      ],
      child: Builder(
        builder: (context) {
          // Only the theme and language inputs: every other setting is read
          // where it is shown, and a rebuild here with a new theme would
          // animate the whole app.
          final (brightness, accent, locale) = context
              .select<SettingsService, (Brightness, Color, Locale?)>(
                (s) => (s.brightness, s.accent, s.locale),
              );
          return MaterialApp(
            navigatorKey: appNavigatorKey,
            scaffoldMessengerKey: appScaffoldMessengerKey,
            title: AlkionIdentity.displayName,
            builder: (context, child) => _RuntimeNotificationNavigation(
              runtime: runtime,
              child: SyncMergePrompt(
                navigatorKey: appNavigatorKey,
                child: Stack(
                  children: [
                    if (child != null)
                      CatalogReadyReveal.startup(
                        enabled: revealCatalog,
                        child: child,
                      ),
                    // One self-contained notice child; later notices are
                    // siblings here, never folded into this banner.
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: StorageRecoveryBanner(
                        failure: runtime.persistenceFailure,
                        onRetry: runtime.retryPersistence,
                      ),
                    ),
                    // Built only while no storage error holds the top slot:
                    // the banner takes it, and the notice stays pending
                    // until Retry clears the error. Never two overlays.
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: ValueListenableBuilder<Object?>(
                        valueListenable: runtime.persistenceFailure,
                        builder: (context, failure, _) => failure != null
                            ? const SizedBox.shrink()
                            : KeptDataNotice(
                                notices: runtime.workflowNotices,
                                onAcknowledge:
                                    runtime.acknowledgeWorkflowNotices,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            theme: buildTheme(brightness, accent),
            locale: locale,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: const AppShell(),
          );
        },
      ),
    );
    return runtime.catalog == null
        ? app
        : CatalogScope(state: runtime.catalog!, child: app);
  }
}

final appScaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Defers cold-launch navigation and feedback until the selected app exists.
class _RuntimeNotificationNavigation extends StatefulWidget {
  const _RuntimeNotificationNavigation({
    required this.runtime,
    required this.child,
  });
  final AlkionRuntime runtime;
  final Widget child;
  @override
  State<_RuntimeNotificationNavigation> createState() =>
      _RuntimeNotificationNavigationState();
}

class _RuntimeNotificationNavigationState
    extends State<_RuntimeNotificationNavigation> {
  bool _scheduled = false, _opening = false;
  NotificationLimitation? _shown;
  @override
  void initState() {
    super.initState();
    widget.runtime.sessions.addListener(_changed);
    _changed();
  }

  @override
  void didUpdateWidget(_RuntimeNotificationNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.runtime, widget.runtime)) {
      oldWidget.runtime.sessions.removeListener(_changed);
      widget.runtime.sessions.addListener(_changed);
      _shown = null;
      _changed();
    }
  }

  void _changed() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final sessions = widget.runtime.sessions;
      final limitation = sessions.notificationLimitation;
      final navigation = appNavigatorKey.currentContext;
      if (limitation != null && limitation != _shown && navigation != null) {
        _shown = limitation;
        final l = AppLocalizations.of(navigation);
        final message = switch (limitation) {
          NotificationLimitation.denied => l.alkionNotificationsDenied,
          NotificationLimitation.unavailable =>
            l.alkionNotificationsUnavailable,
        };
        showWToast(
          navigation,
          message,
          duration: const Duration(seconds: 8),
          action: WToastAction(label: l.commonOk, onPressed: () {}),
        );
      } else if (limitation == null) {
        _shown = null;
      }
      if (sessions.takeNotificationOpenRequest() &&
          !_opening &&
          navigation != null) {
        _opening = true;
        unawaited(
          openActiveSession(
            navigation,
            sessions,
          ).whenComplete(() => _opening = false),
        );
      }
    });
  }

  @override
  void dispose() {
    widget.runtime.sessions.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<void> logOutAndForget({
  Object? auth,
  SettingsService? settings,
  Object? syncHealth,
}) async => AlkionIdentity.unavailable('account connection');
