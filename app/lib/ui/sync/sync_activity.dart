import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/local_action.dart';
import '../../store/sync_tables.dart';
import '../../sync/engine/clashes.dart';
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

  /// The server's version replaced a value of the user's
  /// ([SyncRecordNotes.clashes] says which): Use mine brings it back, Keep
  /// ends the matter.
  changedElsewhere,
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
    this.clashes,
  });
  final SyncCollection collection;
  final String wireId;
  final SyncLocalRecord local;

  /// What [SyncNoteKind.changedElsewhere] is about; null without that note.
  final SyncRecordClashes? clashes;

  /// Most important first.
  final List<SyncNote> notes;

  SyncNote get headline => notes.first;
  SyncNote? of(SyncNoteKind kind) =>
      notes.where((n) => n.kind == kind).firstOrNull;

  /// The other notes, or null when a clash is all there is.
  SyncRecordNotes? get withoutClash {
    final others = [
      for (final note in notes)
        if (note.kind != SyncNoteKind.changedElsewhere) note,
    ];
    if (others.isEmpty) return null;
    return SyncRecordNotes(
      collection: collection,
      wireId: wireId,
      local: local,
      notes: others,
    );
  }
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

  /// Use mine and Keep what's there now, for what [shown] lists
  /// ([SyncRecordNotes.clashes]).
  Future<SyncRecordActionOutcome> useMine(
    SyncCollection collection,
    String wireId,
    SyncRecordClashes? shown,
  );
  Future<SyncRecordActionOutcome> keepCurrent(
    SyncCollection collection,
    String wireId,
    SyncRecordClashes? shown,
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
  Future<SyncRecordActionOutcome> useMine(
    SyncCollection collection,
    String wireId,
    SyncRecordClashes? shown,
  ) async {
    final outcome = await sync.engine.useMine(collection, wireId, shown);
    if (outcome == SyncRecordActionOutcome.done) _cycle();
    return outcome;
  }

  // Keep sends nothing, so no cycle follows it.
  @override
  Future<SyncRecordActionOutcome> keepCurrent(
    SyncCollection collection,
    String wireId,
    SyncRecordClashes? shown,
  ) => sync.engine.keepCurrent(collection, wireId, shown);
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
/// a rejection, and of every record whose current version replaced a value
/// of the user's ([SyncEngine.clashes]). Setting keys this app does not know
/// are left out, as are copies kept aside with no local record to show them
/// on.
Future<List<SyncRecordNotes>> syncRecordNotes<D>(
  SyncEngine<D> engine,
  SyncStatus status,
) async {
  final clashes = {
    for (final record in await engine.clashes())
      (record.collection, record.wireId): record,
  };
  final found = <(SyncCollection, String), (SyncLocalRecord, List<SyncNote>)>{};
  bool shown(SyncLocalRecord local) =>
      local.kind != SyncLocalKind.setting ||
      syncedSettingKeys.containsKey(local.id);
  void add(
    (SyncCollection, String) ref,
    SyncLocalRecord local,
    SyncNote note,
  ) => found.putIfAbsent(ref, () => (local, [])).$2.add(note);

  await engine.storage.read((sync) async {
    for (final mark in status.marks) {
      final local = mark.local;
      if (local == null || !shown(local)) continue;
      String? text;
      if (mark.kind == SyncMarkKind.rejected) {
        final state = await sync.record(
          engine.account,
          mark.collection,
          mark.wireId,
        );
        text = _detailText(state?.rejection?.detail);
      }
      add(
        (mark.collection, mark.wireId),
        local,
        SyncNote(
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
        ),
      );
    }
  });
  for (final MapEntry(key: ref, value: record) in clashes.entries) {
    if (!shown(record.local)) continue;
    add(
      ref,
      record.local,
      SyncNote(SyncNoteKind.changedElsewhere, since: record.since),
    );
  }
  return [
    for (final MapEntry(key: ref, value: (local, notes)) in found.entries)
      SyncRecordNotes(
        collection: ref.$1,
        wireId: ref.$2,
        local: local,
        notes: notes..sort((a, b) => a.kind.index.compareTo(b.kind.index)),
        clashes: clashes[ref],
      ),
  ];
}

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
  Future<SyncRecordActionOutcome> useMine(SyncRecordNotes record) =>
      _then((s) => s.useMine(record.collection, record.wireId, record.clashes));
  Future<SyncRecordActionOutcome> keepCurrent(SyncRecordNotes record) => _then(
    (s) => s.keepCurrent(record.collection, record.wireId, record.clashes),
  );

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
