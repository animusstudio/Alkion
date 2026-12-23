import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/records_in_use.dart';
import '../domain/catalog_execution.dart';
import '../domain/local_action.dart';
import '../settings/settings_service.dart';
import '../store/local_store.dart';
import '../store/sync_tables.dart';
import '../units/unit_service.dart';
import 'bodies/all_formats.dart';
import 'bodies/record_body_support.dart' show rebuiltPins, writePinRows;
import 'bodies/record_formats.dart' show SyncCatalog;
import 'adapters/store_sync_storage.dart' show StoreSyncStorage;
import 'connection.dart';
import 'connection_record.dart';
import 'core/server_address.dart';
import 'core/transport.dart';
import 'engine/body_format.dart';
import 'engine/sync_engine.dart';
import 'engine/sync_storage.dart';
import 'engine_binding.dart';
import 'scheduler.dart';

/// The newest local edit: the last revision a local action wrote and the
/// last setting a local save recorded. A server record writes neither (it
/// has no operation and its setting origin is `server`), so a download
/// does not count as an edit. Both reads walk back from the newest row.
const _localEditMarker =
    'SELECT '
    '(SELECT rowid FROM record_revisions WHERE profile_id=?1 '
    'AND operation_id IS NOT NULL ORDER BY rowid DESC LIMIT 1) AS revision, '
    '(SELECT position FROM sync_setting_revisions WHERE profile_id=?1 '
    "AND origin='local' ORDER BY position DESC LIMIT 1) AS setting";

/// The engine of the open profile with its scheduler (sync engine plan C3):
/// what the screens of the next task call.
final class ProfileSync {
  ProfileSync._(this.binding, this.scheduler, this.connection);

  final SyncEngineBinding binding;
  final SyncScheduler scheduler;

  /// The connection this engine syncs with.
  final SyncConnectionRecord connection;

  /// The engine, for `status`, `answerMerge`, `sendEverythingAgain`,
  /// `useServerVersion`, `clashes`, `useMine` and `keepCurrent`.
  SyncEngine<LocalTransaction> get engine => binding.engine;

  /// Every local record a cycle wrote from the server (plan E-A9).
  Stream<List<SyncAppliedRecord>> get applied => scheduler.applied;

  StreamSubscription<List<Map<String, dynamic>>>? _edits;
  StreamSubscription<List<SyncAppliedRecord>>? _appliedSettings;
  Future<void> _reloading = Future.value();

  Future<void> _dispose() async {
    final edits = _edits, applied = _appliedSettings;
    _edits = null;
    _appliedSettings = null;
    await edits?.cancel();
    await scheduler.dispose();
    await applied?.cancel();
    await _reloading;
  }
}

/// Keeps one [ProfileSync] for the open profile while its connection is
/// signed in (plan E12): made and started when the connection is (also at
/// app start), ended on Disconnect, Change server, another account and
/// profile close. With no signed-in connection, nothing is made and no timer
/// runs (E-A1).
///
/// [catalog] gives the bundled catalog the app validates selections
/// against. It is read when a format applies a record and when an engine
/// is made, never at construction, so nothing extra is loaded while there is no
/// connection; a catalog that changes is seen by the next apply without
/// rebuilding the engine. Without one, a downloaded selection whose muscle
/// pin this store lacks stays unusable for new work (`catalog_missing_pin`)
/// until its setup moves to the bundled catalog.
final class ProfileSyncHost {
  ProfileSyncHost({
    required this.controller,
    required this.database,
    required this.settings,
    required this.units,
    required this.inUse,
    SyncCatalog? catalog,
    @visibleForTesting
    Iterable<SyncBodyFormat<LocalTransaction>> Function(LocalDatabase)? formats,
    @visibleForTesting SyncTransport Function(ServerAddress)? transportFor,
    @visibleForTesting
    SyncScheduler Function(SyncCycleRunner runner)? scheduler,
  }) : _catalog = catalog,
       _formats = formats,
       _transportFor = transportFor ?? SyncTransport.new,
       _scheduler = scheduler ?? ((runner) => SyncScheduler(runner: runner));

  final SyncConnectionController controller;
  final LocalDatabase database;
  final SettingsService settings;
  final UnitService units;
  final RecordsInUse inUse;
  final SyncCatalog? _catalog;
  final Iterable<SyncBodyFormat<LocalTransaction>> Function(LocalDatabase)?
  _formats;
  final SyncTransport Function(ServerAddress) _transportFor;
  final SyncScheduler Function(SyncCycleRunner) _scheduler;

  final _current = ValueNotifier<ProfileSync?>(null);
  bool _attached = false, _closed = false, _foreground = true;
  SyncConnectionPhase? _lastPhase;
  Future<void> _ending = Future.value();

  /// The running engine and scheduler, or null.
  ValueListenable<ProfileSync?> get current => _current;

  /// Starts following the connection. Call once the profile is open.
  void attach() {
    if (_attached || _closed) return;
    _attached = true;
    controller.addListener(_follow);
    _follow();
  }

  /// The app came to the front (`resumed`) or left it.
  void lifecycle({required bool foreground}) {
    if (_closed || foreground == _foreground) return;
    _foreground = foreground;
    final scheduler = _current.value?.scheduler;
    if (foreground) {
      scheduler?.foreground();
    } else {
      scheduler?.background();
    }
  }

  /// The finish path's one call (plan E-A4).
  void workoutFinished() => _current.value?.scheduler.workoutFinished();

  void _follow() {
    if (_closed) return;
    final record = controller.connection;
    final phase = controller.phase;
    final previous = _lastPhase;
    _lastPhase = phase;
    final running = _current.value;
    if (record == null || !record.signedIn) {
      _end();
      return;
    }
    if (running != null && !_same(running.connection, record)) _end();
    switch (phase) {
      case SyncConnectionPhase.connected:
        final kept = _current.value;
        if (kept == null) {
          _open(record);
        } else if (previous != null &&
            previous != SyncConnectionPhase.connected) {
          // Signed in again, or a check found the sign-in working.
          kept.scheduler.signedInAgain();
        }
      case SyncConnectionPhase.signInAgain:
        _current.value?.scheduler.pause(SyncPauseReason.signInAgain);
      case SyncConnectionPhase.failed:
        // A check that failed leaves the connection as it was.
        break;
      case SyncConnectionPhase.disconnected ||
          SyncConnectionPhase.readingServer ||
          SyncConnectionPhase.choosingMethod ||
          SyncConnectionPhase.signingIn:
        // Change server or a new sign-in is running: this engine ends; the
        // connection that results makes a new one.
        _end();
    }
  }

  static bool _same(SyncConnectionRecord a, SyncConnectionRecord b) =>
      a.identity == b.identity &&
      a.accountId == b.accountId &&
      a.method == b.method;

  void _open(SyncConnectionRecord record) {
    final binding = syncEngineFor(
      database: database,
      connection: record,
      authorization: controller.syncAuthorization(record),
      formats:
          _formats?.call(database) ??
          syncBodyFormats(
            database,
            catalog: _catalog,
            restorer: _restoreSetting,
          ),
      transportFor: _transportFor,
      isBusy: _isBusy,
    );
    if (binding == null) return;
    // The first cycle waits until the engine this one replaces has ended
    // (Disconnect, then a quick sign-in), then rebuilds missing pins.
    final token = database.token;
    final scheduler = _scheduler(
      _BindingRunner(
        binding,
        previous: _ending,
        first: _catalog == null ? null : () => _rebuildMissingPins(token),
      ),
    );
    final sync = ProfileSync._(binding, scheduler, record);
    sync._appliedSettings = scheduler.applied.listen(
      (records) => _reloadSettings(sync, records),
    );
    // A cycle that lost the sign-in: the connection shows it too.
    scheduler.states.listen((state) {
      if (state.phase == SyncSchedulerPhase.paused &&
          state.pause == SyncPauseReason.signInAgain &&
          identical(_current.value, sync) &&
          !_closed) {
        controller.syncSignInLost(record);
      }
    });
    int? revision, setting;
    var first = true;
    sync._edits = database
        .watch(_localEditMarker, parameters: [database.profileId])
        .listen(
          (rows) {
            final row = rows.isEmpty ? const <String, dynamic>{} : rows.first;
            final r = row['revision'] as int?, s = row['setting'] as int?;
            final changed = !first && (r != revision || s != setting);
            first = false;
            revision = r;
            setting = s;
            if (changed) scheduler.localEdit();
          },
          onError: (Object _) {
            // A store in recovery: edits wait for the next trigger.
          },
        );
    _current.value = sync;
    scheduler.start();
    if (!_foreground) scheduler.background();
  }

  /// Before an engine's first cycle: the muscle pins that the exercise
  /// setups of this profile quote and this store lacks, rebuilt from
  /// [_catalog] where it rebuilds them exactly. A setup downloaded in an
  /// earlier run, without a catalog or with one that could not rebuild its
  /// pin, becomes usable once a catalog that can is there; a download is not
  /// applied again for it. Plan slots and sets quoting a pin that no setup
  /// quotes are not covered. A setup this build cannot read is passed over;
  /// a store fault ends that cycle as failed, and the next cycle tries again.
  Future<void> _rebuildMissingPins(StoreToken token) async {
    final catalog = _catalog;
    if (catalog == null) return;
    // The engine's own split: a failure of the store ends the cycle; any
    // other error of one setup (reading or rebuilding it) skips that setup,
    // which keeps its bytes and its pins.
    final storage = StoreSyncStorage(database);
    await database.writeTransaction((tx) async {
      final rows = <List<Object?>>[];
      final digests = <String>{};
      for (final row in await tx.getAll(
        'SELECT execution_bytes FROM exercise_tracking_contexts '
        'WHERE profile_id=? AND deleted=0',
        [tx.profileId],
      )) {
        try {
          final selection = CatalogSelectionEvidence.fromJson(
            decodeCatalogBytes(row['execution_bytes'] as Object),
          );
          final digest = selection.musclePinDigest;
          if (digest == null || !digests.add(digest)) continue;
          rows.addAll(await rebuiltPins(tx, [selection], catalog));
        } catch (error) {
          if (storage.isStoreFailure(error)) rethrow;
        }
      }
      if (rows.isNotEmpty) await writePinRows(tx, rows);
    }, expected: token);
  }

  void _end() {
    final sync = _current.value;
    if (sync == null) return;
    _current.value = null;
    final previous = _ending;
    _ending = () async {
      await previous;
      await sync._dispose();
    }();
  }

  /// A workout in progress and the exercises it uses, records open in an
  /// editor, and a setting whose save is owed (plan E8, E-A11).
  bool _isBusy(SyncLocalRecord local) {
    if (local.kind == SyncLocalKind.setting) {
      return switch (syncedSettingKeys[local.id]) {
        'settings' => settings.saveOwed,
        'units' => units.saveOwed,
        _ => false,
      };
    }
    return inUse.inUse(RecordKind.values.byName(local.kind.name), local.id);
  }

  /// Use mine for a setting goes through the preference service that holds
  /// its row, so the value shown, the base of its next save and the stored
  /// row agree. A change the user has just made there is not written over.
  Future<bool> _restoreSetting(
    String stateKey,
    String name,
    Object? value,
  ) async {
    if (_isBusy(SyncLocalRecord(SyncLocalKind.setting, name))) return false;
    await switch (stateKey) {
      'settings' => settings.restoreSynced(name, value),
      'units' => units.restoreSynced(name, value),
      _ => throw StateError('No preference service holds $stateKey'),
    };
    return true;
  }

  /// A cycle wrote a setting: the preferences read their row again, so
  /// the next save is built on it.
  void _reloadSettings(ProfileSync sync, List<SyncAppliedRecord> records) {
    final rows = {
      for (final record in records)
        if (record.local.kind == SyncLocalKind.setting)
          syncedSettingKeys[record.local.id],
    };
    if (rows.isEmpty) return;
    final previous = sync._reloading;
    sync._reloading = () async {
      await previous;
      try {
        if (rows.contains('settings')) await settings.reload();
        if (rows.contains('units')) await units.reload();
      } on Object {
        // The next start reads the row; nothing was lost.
      }
    }();
  }

  /// Ends the running engine and stops following the connection: profile
  /// close. Waits until the last cycle ended.
  Future<void> close() async {
    if (_closed) return _ending;
    _closed = true;
    if (_attached) controller.removeListener(_follow);
    _end();
    await _ending;
    _current.dispose();
  }
}

final class _BindingRunner implements SyncCycleRunner {
  _BindingRunner(
    this.binding, {
    required Future<void> previous,
    Future<void> Function()? first,
  }) : _previous = previous,
       _first = first;
  final SyncEngineBinding binding;

  /// The end of the engine this one replaced; the first cycle waits for it.
  Future<void>? _previous;

  /// Work before the first cycle, run again before each cycle until it
  /// succeeds.
  Future<void> Function()? _first;

  @override
  Future<SyncRunReport> runCycle({bool fullCheck = false}) async {
    if (_previous case final previous?) {
      try {
        await previous;
      } on Object {
        // How the old engine ended is not this one's to report.
      }
      _previous = null;
    }
    if (_first case final first?) {
      try {
        await first();
      } on Object {
        // A store fault: this cycle fails, as one inside the engine does.
        return const SyncRunReport(SyncCycleOutcome.failed);
      }
      _first = null;
    }
    return SyncRunReport.of(
      await binding.engine.runCycle(fullCheck: fullCheck),
    );
  }

  @override
  Stream<List<SyncAppliedRecord>> get applied => binding.engine.applied;

  @override
  Future<void> abort() => binding.abort();

  @override
  Future<void> close() => binding.close();
}
