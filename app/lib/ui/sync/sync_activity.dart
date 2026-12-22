import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/local_action.dart';
import '../../store/sync_tables.dart';
import '../../sync/engine/sync_engine.dart';
import '../../sync/engine/sync_storage.dart';
import '../../sync/profile_sync.dart';
import '../../sync/scheduler.dart';

/// Why a record carries a mark or a note (sync engine plan E-A31, E-A18).
enum SyncNoteKind {
  /// The server did not accept its change ([SyncNote.reason] says why).
  rejected,

  /// Once synced, the server no longer has it.
  missing,

  /// A server copy waits on the phone ([SyncNote.reason] is the
  /// [KeptAsideReason] name).
  keptAside,

  /// Its change waits for a record the server did not accept.
  heldBack,

  /// Its change has waited more than a day.
  waitingLong,

  /// What the phone shows came from the server after both sides changed
  /// it: Restore my version brings the phone's own back.
  updatedFromServer,
}

final class SyncNote {
  const SyncNote(this.kind, {this.reason, this.serverText, this.since});
  final SyncNoteKind kind;
  final String? reason;

  /// The server's own text for the user, when it sent one.
  final String? serverText;
  final DateTime? since;
}

/// Every note of one synced record.
final class SyncRecordNotes {
  const SyncRecordNotes({
    required this.collection,
    required this.wireId,
    required this.local,
    required this.notes,
  });
  final SyncCollection collection;
  final String wireId;
  final SyncLocalRecord local;

  /// Most important first.
  final List<SyncNote> notes;

  SyncNote get headline => notes.first;
  SyncNote? of(SyncNoteKind kind) =>
      notes.where((n) => n.kind == kind).firstOrNull;
}

/// What the screens read of sync at one time.
final class SyncActivitySnapshot {
  const SyncActivitySnapshot({required this.status, required this.records});
  final SyncStatus status;
  final List<SyncRecordNotes> records;
}

/// The running engine and scheduler as the sync screens use them. One per
/// [ProfileSync]; a test gives its own.
abstract interface class SyncActivitySource {
  SyncSchedulerState get state;
  Stream<SyncSchedulerState> get states;
  Stream<List<SyncAppliedRecord>> get applied;

  /// The status and every record's notes. Local only.
  Future<SyncActivitySnapshot> read();
  Future<SyncSchedulerState> syncNow();
  Future<void> answerMerge(SyncMergeAnswer answer);
  Future<void> sendEverythingAgain();
  Future<SyncRecordActionOutcome> useServerVersion(
    SyncCollection collection,
    String wireId,
  );
  Future<SyncRecordActionOutcome> restoreMyVersion(
    SyncCollection collection,
    String wireId,
  );
}

/// [SyncActivitySource] over the open profile's engine. Engine operations
/// run outside the scheduler, so each is followed by a cycle.
final class ProfileSyncSource implements SyncActivitySource {
  ProfileSyncSource(this.sync);
  final ProfileSync sync;

  /// Follows [host]: a source while an engine runs, null otherwise.
  static ValueListenable<SyncActivitySource?> follow(
    ValueListenable<ProfileSync?> host,
  ) => _Following(host);

  @override
  SyncSchedulerState get state => sync.scheduler.state;
  @override
  Stream<SyncSchedulerState> get states => sync.scheduler.states;
  @override
  Stream<List<SyncAppliedRecord>> get applied => sync.applied;

  @override
  Future<SyncActivitySnapshot> read() async {
    final status = await sync.engine.status();
    return SyncActivitySnapshot(
      status: status,
      records: await syncRecordNotes(sync.engine, status),
    );
  }

  @override
  Future<SyncSchedulerState> syncNow() => sync.scheduler.syncNow();

  void _cycle() => unawaited(sync.scheduler.syncNow());

  @override
  Future<void> answerMerge(SyncMergeAnswer answer) async {
    await sync.engine.answerMerge(answer);
    if (answer == SyncMergeAnswer.merge) _cycle();
  }

  @override
  Future<void> sendEverythingAgain() async {
    await sync.engine.sendEverythingAgain();
    _cycle();
  }

  @override
  Future<SyncRecordActionOutcome> useServerVersion(
    SyncCollection collection,
    String wireId,
  ) async {
    final outcome = await sync.engine.useServerVersion(collection, wireId);
    _cycle();
    return outcome;
  }

  @override
  Future<SyncRecordActionOutcome> restoreMyVersion(
    SyncCollection collection,
    String wireId,
  ) async {
    final outcome = await sync.engine.restoreMyVersion(collection, wireId);
    if (outcome == SyncRecordActionOutcome.done) _cycle();
    return outcome;
  }
}

final class _Following extends ChangeNotifier
    implements ValueListenable<SyncActivitySource?> {
  _Following(this.host) {
    host.addListener(_changed);
    _changed();
  }
  final ValueListenable<ProfileSync?> host;
  ProfileSyncSource? _value;

  void _changed() {
    final sync = host.value;
    if (identical(_value?.sync, sync)) return;
    _value = sync == null ? null : ProfileSyncSource(sync);
    notifyListeners();
  }

  @override
  SyncActivitySource? get value => _value;

  @override
  void dispose() {
    host.removeListener(_changed);
    super.dispose();
  }
}

/// The notes of every record [status] marks, with the server's own text of
/// a rejection, and the records whose shown version came from the server
/// while a version of the phone's own was lost (E-A18): the newest revision
/// is the server's, nothing was edited since, the phone's own newest
/// revision of a row (or value of a setting) differs and is not one the
/// server holds as it was in this epoch (`SyncRecordState.matched`), and
/// the server's version that replaced it is still the current one. That
/// covers `merged` and `superseded` answers and Use the server's version. Setting keys this app does not know are left
/// out, as are copies kept aside with no local record to show them on.
Future<List<SyncRecordNotes>> syncRecordNotes<D>(
  SyncEngine<D> engine,
  SyncStatus status,
) => engine.storage.read((sync) async {
  final account = engine.account;
  final found = <(SyncCollection, String), (SyncLocalRecord, List<SyncNote>)>{};
  bool shown(SyncLocalRecord local) =>
      local.kind != SyncLocalKind.setting ||
      syncedSettingKeys.containsKey(local.id);
  for (final mark in status.marks) {
    final local = mark.local;
    if (local == null || !shown(local)) continue;
    String? text;
    if (mark.kind == SyncMarkKind.rejected) {
      final state = await sync.record(account, mark.collection, mark.wireId);
      text = _detailText(state?.rejection?.detail);
    }
    final note = SyncNote(
      switch (mark.kind) {
        SyncMarkKind.rejected => SyncNoteKind.rejected,
        SyncMarkKind.keptAside => SyncNoteKind.keptAside,
        SyncMarkKind.missing => SyncNoteKind.missing,
        SyncMarkKind.waitingLong => SyncNoteKind.waitingLong,
        SyncMarkKind.heldBack => SyncNoteKind.heldBack,
      },
      reason: mark.reason,
      serverText: text,
      since: mark.since,
    );
    found.putIfAbsent((mark.collection, mark.wireId), () => (local, []));
    found[(mark.collection, mark.wireId)]!.$2.add(note);
  }
  void updated(
    (SyncCollection, String) ref,
    SyncLocalRecord local,
    DateTime? since,
  ) {
    found.putIfAbsent(ref, () => (local, []));
    found[ref]!.$2.add(SyncNote(SyncNoteKind.updatedFromServer, since: since));
  }

  // A server copy replaced a version of the phone's own that the server
  // does not hold as it was: a merged or superseded answer, Use the
  // server's version over a rejected or unsent edit, a first connection
  // after the server went back. Restore my version brings it back. What
  // the server holds of the phone's own is with the record's state
  // (`matched`: an applied answer, or the same content when the two first
  // met, in this epoch). The note goes once the server's version has moved
  // past the one that replaced the user's: restoring then would undo a
  // later edit made elsewhere.
  for (final state in await sync.records(account)) {
    final local = state.local;
    final ref = (state.collection, state.wireId);
    if (local == null || !shown(local)) continue;
    if (await sync.openChange(account, ref.$1, ref.$2) != null) continue;
    final copy = await sync.serverCopyOf(local);
    if (copy == null) continue;
    final held = {...?state.matched};
    var lost = false;
    if (local.kind == SyncLocalKind.setting) {
      // A setting's history names its own origins: the value before the
      // server's current one is the user's.
      final history = await sync.settingHistory(local.id);
      if (history.length >= 2) {
        final now = history.last, before = history[history.length - 2];
        lost =
            now.serverVersion != null &&
            now.serverVersion == state.serverVersion &&
            before.serverVersion == null &&
            !held.contains(LocalRevision('setting', local.id, before.position));
      }
    } else {
      for (final row in await sync.revisionsOf(local)) {
        final own = await sync.latestOwnRevision(row.kind, row.id);
        if (own == null || own == row.revision) continue;
        if (held.contains(LocalRevision(row.kind, row.id, own))) continue;
        // The server record that replaced it is the next revision.
        final replacedBy = await sync.originOf(
          LocalRevision(row.kind, row.id, own + 1),
        );
        if (replacedBy?.serverVersion == state.serverVersion) {
          lost = true;
          break;
        }
      }
    }
    if (lost) updated(ref, local, state.settledAt);
  }
  return [
    for (final MapEntry(key: ref, value: (local, notes)) in found.entries)
      SyncRecordNotes(
        collection: ref.$1,
        wireId: ref.$2,
        local: local,
        notes: notes..sort((a, b) => a.kind.index.compareTo(b.kind.index)),
      ),
  ];
});

Map<String, Object?>? _json(Uint8List? bytes) {
  if (bytes == null) return null;
  try {
    final value = jsonDecode(utf8.decode(bytes));
    return value is Map<String, Object?> ? value : null;
  } on FormatException {
    return null;
  }
}

String? _detailText(Uint8List? bytes) {
  final detail = _json(bytes)?['detail'];
  return detail is String && detail.trim().isNotEmpty ? detail.trim() : null;
}

/// The record kind the screens know a synced local record by; null for a
/// setting.
RecordKind? syncRecordKind(SyncLocalRecord local) =>
    local.kind == SyncLocalKind.setting
    ? null
    : RecordKind.values.byName(local.kind.name);

/// What the sync screens show (sync engine plan C6): the scheduler's state,
/// the status, and each record's notes, read again after every cycle,
/// every applied record and every action. With no engine running
/// ([active] false) nothing is shown.
class SyncActivity extends ChangeNotifier {
  SyncActivity(this._sources, {required this.disconnect}) {
    _sources.addListener(_follow);
    _follow();
  }

  final ValueListenable<SyncActivitySource?> _sources;

  /// Ends the connection; what declining the merge question does.
  final Future<void> Function() disconnect;

  SyncActivitySource? _source;
  StreamSubscription<SyncSchedulerState>? _states;
  StreamSubscription<List<SyncAppliedRecord>>? _applied;
  SyncSchedulerState? _state;
  SyncActivitySnapshot? _snapshot;
  var _notes = <(RecordKind, String), SyncRecordNotes>{};
  var _settings = <SyncRecordNotes>[];
  bool _mergeAsked = false, _disposed = false;
  Future<void>? _reading;
  bool _readAgain = false;

  bool get active => _source != null;
  SyncSchedulerState? get state => _state;
  SyncStatus? get status => _snapshot?.status;

  /// Changes waiting to go: the frozen ones and the edits not read yet.
  int? get waiting => switch (_snapshot?.status) {
    final s? => s.waiting + s.unread,
    null => null,
  };

  /// The later of the stored last success and the scheduler's.
  DateTime? get lastSuccessAt {
    final stored = _snapshot?.status.lastSuccessAt;
    final now = _state?.lastSuccessAt;
    if (stored == null) return now;
    if (now == null) return stored;
    return now.isAfter(stored) ? now : stored;
  }

  SyncRecordNotes? notesFor(RecordKind kind, String id) => _notes[(kind, id)];

  /// The notes of synced settings this app knows.
  List<SyncRecordNotes> get settingNotes => _settings;

  /// The merge question is open and was not asked yet for this engine.
  bool get mergeQuestionPending =>
      !_mergeAsked && _state?.pause == SyncPauseReason.mergeQuestion;

  /// Marks the merge question asked: it is asked once per engine; Profile
  /// keeps offering the answer.
  void takeMergeQuestion() => _mergeAsked = true;

  void _follow() {
    final source = _sources.value;
    if (identical(source, _source)) return;
    unawaited(_states?.cancel());
    unawaited(_applied?.cancel());
    _states = _applied = null;
    _source = source;
    _state = source?.state;
    _snapshot = null;
    _notes = {};
    _settings = [];
    _mergeAsked = false;
    if (source != null) {
      _states = source.states.listen(_onState);
      _applied = source.applied.listen((_) => refresh());
      refresh();
    }
    _notify();
  }

  void _onState(SyncSchedulerState state) {
    final before = _state;
    _state = state;
    // A cycle ended: what it did shows.
    if (before?.phase == SyncSchedulerPhase.running &&
        state.phase != SyncSchedulerPhase.running) {
      refresh();
    }
    _notify();
  }

  /// Reads the status and the notes again; a call during a read reads once
  /// more afterwards.
  Future<void> refresh() {
    if (_reading != null) {
      _readAgain = true;
      return _reading!;
    }
    return _reading = _read().whenComplete(() => _reading = null);
  }

  Future<void> _read() async {
    do {
      _readAgain = false;
      final source = _source;
      if (source == null || _disposed) return;
      try {
        final snapshot = await source.read();
        if (!identical(source, _source) || _disposed) return;
        _snapshot = snapshot;
        final notes = <(RecordKind, String), SyncRecordNotes>{};
        final settings = <SyncRecordNotes>[];
        for (final record in snapshot.records) {
          if (record.notes.isEmpty) continue;
          final kind = syncRecordKind(record.local);
          if (kind == null) {
            settings.add(record);
          } else {
            notes[(kind, record.local.id)] = record;
          }
        }
        _notes = notes;
        _settings = settings;
        _notify();
      } catch (_) {
        // A store in recovery: the next cycle reads again.
      }
    } while (_readAgain);
  }

  Future<T> _then<T>(Future<T> Function(SyncActivitySource) action) async {
    final source = _source;
    if (source == null) throw StateError('sync_not_running');
    try {
      return await action(source);
    } finally {
      unawaited(refresh());
    }
  }

  Future<SyncSchedulerState> syncNow() => _then((s) => s.syncNow());
  Future<void> sendEverythingAgain() => _then((s) => s.sendEverythingAgain());
  Future<SyncRecordActionOutcome> useServerVersion(SyncRecordNotes record) =>
      _then((s) => s.useServerVersion(record.collection, record.wireId));
  Future<SyncRecordActionOutcome> restoreMyVersion(SyncRecordNotes record) =>
      _then((s) => s.restoreMyVersion(record.collection, record.wireId));

  /// Merge: the engine merges and syncs. Decline: the answer is kept and
  /// the connection ends, so nothing is sent.
  Future<void> answerMerge({required bool merge}) async {
    _mergeAsked = true;
    await _then(
      (s) => s.answerMerge(
        merge ? SyncMergeAnswer.merge : SyncMergeAnswer.decline,
      ),
    );
    if (!merge) await disconnect();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sources.removeListener(_follow);
    unawaited(_states?.cancel());
    unawaited(_applied?.cancel());
    final sources = _sources;
    if (sources is _Following) sources.dispose();
    super.dispose();
  }
}
