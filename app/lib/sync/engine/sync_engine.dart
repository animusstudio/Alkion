// Flutter-free: dart: libraries only (sync engine plan E1).

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'body_format.dart';
import 'canonical_json.dart';
import 'sync_api.dart';
import 'sync_storage.dart';

enum SyncCycleOutcome {
  /// The whole cycle ran: session, push, feed and the checks that were due.
  completed,

  /// The server's epoch changed during the cycle (protocol 11). Nothing
  /// local was deleted; the next cycle is a first connection.
  epochChanged,

  /// Sync waits for the user; [SyncCycleResult.pause] says for what.
  paused,

  /// The server asked to come back later (429, 5xx).
  retryLater,

  /// No answer from the server.
  unreachable,

  /// The cycle could not finish; [SyncCycleResult.failure] names why.
  failed,

  /// Another cycle is running; this call did nothing.
  busy,
}

enum SyncPauseReason {
  /// 401 after one refresh: "Sign in again". Waiting changes are kept.
  signInAgain,

  /// 403 `forbidden`: this account is not allowed on this server.
  notAllowed,

  /// 403 `account_unavailable`.
  accountUnavailable,

  /// The session names another account than the connection's.
  otherAccount,

  /// Discovery names another server at the connection's address.
  serverChanged,

  /// The phone holds data synced with another server or account and the
  /// user was not asked yet (plan E-A22): [SyncEngine.answerMerge].
  mergeQuestion,

  /// The user declined to merge: nothing is sent.
  mergeDeclined,
}

/// A local record a cycle wrote from the server's record: what the running
/// app reloads (plan E-A9).
final class SyncAppliedRecord {
  const SyncAppliedRecord({
    required this.collection,
    required this.wireId,
    required this.local,
    required this.deleted,
  });
  final SyncCollection collection;
  final String wireId;
  final SyncLocalRecord local;
  final bool deleted;

  @override
  String toString() =>
      'SyncAppliedRecord(${collection.name}/$wireId -> ${local.id})';
}

/// What one call of [SyncEngine.runCycle] did.
final class SyncCycleResult {
  const SyncCycleResult._({
    required this.outcome,
    this.pause,
    this.failure,
    this.message,
    this.retryAfter,
    this.error,
    this.stackTrace,
    this.firstConnection = false,
    this.fullCheck = false,
    this.sent = 0,
    this.applied = 0,
    this.merged = 0,
    this.superseded = 0,
    this.rejected = 0,
    this.downloaded = 0,
    this.keptAside = 0,
    this.missing = 0,
    this.heldBack = 0,
    this.unsendable = 0,
    this.waiting = 0,
    this.records = const [],
  });

  final SyncCycleOutcome outcome;
  final SyncPauseReason? pause;

  /// For [SyncCycleOutcome.failed]: `invalid_response`, `invalid_request`,
  /// `not_found`, `response_too_large` or `internal`.
  final String? failure;

  /// The server's own text for the user, when it sent one.
  final String? message;
  final Duration? retryAfter;

  /// For an `internal` failure: what was thrown.
  final Object? error;
  final StackTrace? stackTrace;

  /// The cycle ran the first connection (protocol 15).
  final bool firstConnection;

  /// The cycle listed every usable collection.
  final bool fullCheck;

  /// Changes sent, and how their answers came back. A change rejected
  /// without being sent (too large) counts as [rejected] only.
  final int sent;
  final int applied;
  final int merged;
  final int superseded;
  final int rejected;

  /// Server records written to local records.
  final int downloaded;

  /// Server copies kept aside in this cycle.
  final int keptAside;

  /// Records newly found missing on the server (kept, marked).
  final int missing;

  /// Changes held back: a record they reference was rejected, or the
  /// server holds their own record with a body this app cannot read in
  /// full (protocol 7.8).
  final int heldBack;

  /// Local records a format could not read; they were not sent.
  final int unsendable;

  /// Changes without an answer when the cycle ended.
  final int waiting;

  /// Every local record the cycle wrote from the server.
  final List<SyncAppliedRecord> records;

  bool get ok => outcome == SyncCycleOutcome.completed;
}

enum SyncMarkKind {
  /// The server rejected the record's change; [SyncMark.reason] is why.
  rejected,

  /// A server copy is kept aside; [SyncMark.reason] is the reason's name.
  keptAside,

  /// Once synced, now missing on the server.
  missing,

  /// Its change has waited more than a day.
  waitingLong,

  /// Its change waits for a referenced record that was rejected.
  heldBack,
}

/// Why a record is marked (plan E-A31).
final class SyncMark {
  const SyncMark({
    required this.kind,
    required this.collection,
    required this.wireId,
    this.local,
    this.reason,
    this.since,
  });
  final SyncMarkKind kind;
  final SyncCollection collection;
  final String wireId;
  final SyncLocalRecord? local;
  final String? reason;
  final DateTime? since;
}

/// What Profile shows (plan E-A31): never "everything is synced".
final class SyncStatus {
  const SyncStatus({
    this.lastSuccessAt,
    this.lastFullCheckAt,
    required this.waiting,
    this.unread = 0,
    required this.marks,
  });
  final DateTime? lastSuccessAt;
  final DateTime? lastFullCheckAt;

  /// Changes without an answer.
  final int waiting;

  /// Local records edited since a cycle last read the history, without a
  /// change yet: what an offline phone still has to send. Counted before
  /// the session says which collections travel.
  final int unread;
  final List<SyncMark> marks;
}

enum SyncRecordActionOutcome {
  done,

  /// The engine holds no such record.
  unknownRecord,

  /// The record has a change without an answer: run a cycle first.
  pendingChange,

  /// Use the server's version: the server holds no such record.
  noServerRecord,

  /// Use the server's version: the server's copy cannot be applied now; it
  /// is kept aside.
  refused,

  /// Restore my version: no revision of this phone to go back to, or the
  /// record changed meanwhile.
  nothingToRestore,

  /// The server could not be reached or refused; nothing changed.
  failed,
}

final class _Paused implements Exception {
  const _Paused(this.reason);
  final SyncPauseReason reason;
}

/// What one committed step did; merged into the cycle after its commit.
final class _Step {
  int sent = 0, applied = 0, merged = 0, superseded = 0, rejected = 0;
  int downloaded = 0, keptAside = 0, missing = 0, unsendable = 0;
  final records = <SyncAppliedRecord>[];
}

final class _Run extends _Step {
  late SyncSessionInfo session;
  late Map<SyncCollection, bool> usable;
  bool firstConnection = false, fullCheck = false, limitsReread = false;
  int heldBack = 0;
  String get epoch => session.epoch;
  SyncSessionLimits get limits => session.limits;

  void add(_Step step) {
    sent += step.sent;
    applied += step.applied;
    merged += step.merged;
    superseded += step.superseded;
    rejected += step.rejected;
    downloaded += step.downloaded;
    keptAside += step.keptAside;
    missing += step.missing;
    unsendable += step.unsendable;
    records.addAll(step.records);
  }
}

/// The sync engine core (plan E1, task C2): one cycle at a time for one
/// server and account. It finds what changed on the phone from the revision
/// history, freezes each change before sending it, adopts the server's
/// answers, reads the feed, and checks the server's listing when due. It
/// never decides a conflict: it sends its change with its edit time and
/// adopts what the server answers (E9). Bodies are opaque: each collection's
/// [SyncBodyFormat] reads and writes them. It makes requests only through
/// [api], and only inside [runCycle] and [useServerVersion]; it schedules
/// nothing.
final class SyncEngine<D> {
  SyncEngine({
    required this.account,
    required this.storage,
    required this.api,
    required Iterable<SyncBodyFormat<D>> formats,
    DateTime Function()? now,
    bool Function(SyncLocalRecord local)? isBusy,
    String Function()? newChangeId,
    this.feedLimit = 50,
    this.listingLimit = 500,
    this.batchSize = 50,
    this.fullCheckEvery = const Duration(days: 1),
  }) : _now = now ?? DateTime.now,
       _isBusy = isBusy ?? ((_) => false),
       _newChangeId = newChangeId ?? _uuid4 {
    for (final format in formats) {
      if (_byCollection.containsKey(format.collection) ||
          _byKind.containsKey(format.localKind)) {
        throw ArgumentError('Two formats for one collection or kind');
      }
      _byCollection[format.collection] = format;
      _byKind[format.localKind] = format;
    }
  }

  /// The connection's server and account: all state is kept under it.
  final SyncAccountKey account;
  final SyncStorage<D> storage;
  final SyncApi api;

  /// The records asked for per feed page; each page is one transaction.
  final int feedLimit;
  final int listingLimit;

  /// How many local records one transaction reads and freezes.
  final int batchSize;

  /// How often the listing is compared while connected (protocol 10.1).
  final Duration fullCheckEvery;

  final DateTime Function() _now;

  /// Whether a local record may not be replaced now: open in an editor, or
  /// a workout in progress (plan E8). Its server copy is kept aside.
  final bool Function(SyncLocalRecord local) _isBusy;
  final String Function() _newChangeId;
  final _byCollection = <SyncCollection, SyncBodyFormat<D>>{};
  final _byKind = <SyncLocalKind, SyncBodyFormat<D>>{};
  late final SyncIds<D> _ids = _Ids(this);

  /// The ID translation of this engine's formats, for a caller that reads
  /// a body outside a cycle.
  SyncIds<D> get ids => _ids;
  final _applied = StreamController<List<SyncAppliedRecord>>.broadcast();

  bool _running = false;
  bool _reauthorized = false;
  bool _firstCycle = true;

  /// What a format could not apply or read without an error. Such a record
  /// is kept aside (or not sent) for the life of this engine, so one bad
  /// record never stops a page; a new engine tries it again.
  final _unappliable = <String>{};
  final _unreadable = <SyncLocalRecord>{};
  String? _faultRecord;
  SyncLocalRecord? _faultLocal;

  /// The local records each committed step wrote from the server, after
  /// its commit: repositories and preferences reload from this (E-A9).
  Stream<List<SyncAppliedRecord>> get applied => _applied.stream;

  Future<void> close() => _applied.close();

  static final _random = Random.secure();
  static String _uuid4() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-${h.substring(20)}';
  }

  static String _instant(DateTime time) {
    final utc = time.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}-${two(utc.month)}-'
        '${two(utc.day)}T${two(utc.hour)}:${two(utc.minute)}:'
        '${two(utc.second)}.${utc.millisecond.toString().padLeft(3, '0')}Z';
  }

  static bool _same(List<LocalRevision> a, List<LocalRevision>? b) {
    if (b == null || a.length != b.length) return false;
    final other = b.toSet();
    return a.every(other.contains);
  }

  static const _unanswered = {SyncChangeState.waiting, SyncChangeState.sent};

  /// Exercises go first, then splits, then workouts: a record is answered
  /// before anything that references it is sent (protocol 8.5).
  static int _tier(SyncCollection collection) => switch (collection) {
    SyncCollection.exercises => 0,
    SyncCollection.splits => 1,
    SyncCollection.workouts => 2,
    _ => 3,
  };

  // ------------------------------------------------------------ the cycle

  /// Runs one whole cycle: session, first connection or new collections,
  /// local changes, push, feed, the full check when due (or when
  /// [fullCheck] asks, as Sync now does) and the copies kept aside. Never
  /// throws: the result says what happened.
  Future<SyncCycleResult> runCycle({bool fullCheck = false}) async {
    if (_running) {
      return const SyncCycleResult._(outcome: SyncCycleOutcome.busy);
    }
    _running = true;
    _reauthorized = false;
    final run = _Run();
    try {
      await _cycle(run, fullCheck);
      _firstCycle = false;
      return await _result(run, SyncCycleOutcome.completed);
    } on _Paused catch (paused) {
      return await _result(run, SyncCycleOutcome.paused, pause: paused.reason);
    } on SyncApiFailure catch (failure) {
      try {
        return await _failed(run, failure);
      } catch (error, stack) {
        return _internal(run, error, stack);
      }
    } catch (error, stack) {
      return _internal(run, error, stack);
    } finally {
      _running = false;
    }
  }

  SyncCycleResult _internal(_Run run, Object error, StackTrace stack) => _build(
    run,
    SyncCycleOutcome.failed,
    failure: 'internal',
    error: error,
    stackTrace: stack,
  );

  Future<SyncCycleResult> _failed(_Run run, SyncApiFailure failure) async {
    switch (failure.kind) {
      case SyncApiFailureKind.epochMismatch:
        await storage.transaction((sync, _) async {
          final own = await sync.account(account);
          if (own != null) await _forgetEpoch(sync, own, failure.epoch);
        });
        return _result(run, SyncCycleOutcome.epochChanged);
      case SyncApiFailureKind.unreachable:
        return _result(run, SyncCycleOutcome.unreachable);
      case SyncApiFailureKind.retryLater:
        return _result(
          run,
          SyncCycleOutcome.retryLater,
          message: failure.message,
          retryAfter: failure.retryAfter,
        );
      case SyncApiFailureKind.unauthorized:
        return _result(
          run,
          SyncCycleOutcome.paused,
          pause: SyncPauseReason.signInAgain,
          message: failure.message,
        );
      case SyncApiFailureKind.forbidden:
        return _result(
          run,
          SyncCycleOutcome.paused,
          pause: SyncPauseReason.notAllowed,
          message: failure.message,
        );
      case SyncApiFailureKind.accountUnavailable:
        return _result(
          run,
          SyncCycleOutcome.paused,
          pause: SyncPauseReason.accountUnavailable,
          message: failure.message,
        );
      case SyncApiFailureKind.serverChanged:
        return _result(
          run,
          SyncCycleOutcome.paused,
          pause: SyncPauseReason.serverChanged,
        );
      case SyncApiFailureKind.notFound:
        return _result(run, SyncCycleOutcome.failed, failure: 'not_found');
      case SyncApiFailureKind.responseTooLarge:
        return _result(
          run,
          SyncCycleOutcome.failed,
          failure: 'response_too_large',
        );
      case SyncApiFailureKind.invalidRequest ||
          SyncApiFailureKind.tooLarge ||
          SyncApiFailureKind.cursorExpired:
        return _result(
          run,
          SyncCycleOutcome.failed,
          failure: 'invalid_request',
          message: failure.message,
        );
      case SyncApiFailureKind.invalidResponse:
        return _result(
          run,
          SyncCycleOutcome.failed,
          failure: 'invalid_response',
        );
    }
  }

  Future<SyncCycleResult> _result(
    _Run run,
    SyncCycleOutcome outcome, {
    SyncPauseReason? pause,
    String? failure,
    String? message,
    Duration? retryAfter,
  }) async {
    var waiting = 0;
    try {
      waiting = await storage.read(
        (sync) async =>
            (await sync.changes(account, states: _unanswered)).length,
      );
    } catch (error, stack) {
      return _internal(run, error, stack);
    }
    return _build(
      run,
      outcome,
      pause: pause,
      failure: failure,
      message: message,
      retryAfter: retryAfter,
      waiting: waiting,
    );
  }

  SyncCycleResult _build(
    _Run run,
    SyncCycleOutcome outcome, {
    SyncPauseReason? pause,
    String? failure,
    String? message,
    Duration? retryAfter,
    Object? error,
    StackTrace? stackTrace,
    int waiting = 0,
  }) => SyncCycleResult._(
    outcome: outcome,
    pause: pause,
    failure: failure,
    message: message,
    retryAfter: retryAfter,
    error: error,
    stackTrace: stackTrace,
    firstConnection: run.firstConnection,
    fullCheck: run.fullCheck,
    sent: run.sent,
    applied: run.applied,
    merged: run.merged,
    superseded: run.superseded,
    rejected: run.rejected,
    downloaded: run.downloaded,
    keptAside: run.keptAside,
    missing: run.missing,
    heldBack: run.heldBack,
    unsendable: run.unsendable,
    waiting: waiting,
    records: List.unmodifiable(run.records),
  );

  /// One request; after a 401 the sign-in is refreshed once per cycle and
  /// the request sent again (protocol 4.4).
  Future<T> _call<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on SyncApiFailure catch (failure) {
      if (failure.kind != SyncApiFailureKind.unauthorized || _reauthorized) {
        rethrow;
      }
      _reauthorized = true;
      if (!await api.reauthorize()) rethrow;
      return await request();
    }
  }

  /// Runs one transactional step. When a format failed on one record, the
  /// transaction has rolled back with nothing written; the step runs again
  /// with that record set aside, so one bad record never blocks the rest.
  Future<_Step> _step(_Run run, Future<void> Function(_Step step) body) async {
    while (true) {
      _faultRecord = null;
      _faultLocal = null;
      final step = _Step();
      try {
        await body(step);
        run.add(step);
        if (step.records.isNotEmpty && !_applied.isClosed) {
          _applied.add(List.unmodifiable(step.records));
        }
        return step;
      } catch (_) {
        final record = _faultRecord, local = _faultLocal;
        final fresh =
            (record != null && _unappliable.add(record)) ||
            (local != null && _unreadable.add(local));
        if (!fresh) rethrow;
      }
    }
  }

  Future<void> _cycle(_Run run, bool askedFullCheck) async {
    // The merge question comes before any request (E-A22).
    final before = await storage.read((sync) async {
      final own = await sync.account(account);
      if (own?.lastSuccessAt != null ||
          own?.mergeAnswer == SyncMergeAnswer.merge) {
        return null;
      }
      final elsewhere = (await sync.accounts()).any(
        (other) => other.key != account && other.lastSuccessAt != null,
      );
      if (!elsewhere) return null;
      return own?.mergeAnswer == SyncMergeAnswer.decline
          ? SyncPauseReason.mergeDeclined
          : SyncPauseReason.mergeQuestion;
    });
    if (before != null) throw _Paused(before);

    final session = await _call(api.session);
    if (session.accountId != account.accountId) {
      throw const _Paused(SyncPauseReason.otherAccount);
    }
    run.session = session;
    run.usable = {
      for (final entry in session.collections.entries)
        if (_byCollection.containsKey(entry.key)) entry.key: entry.value,
    };

    // The account row and the epoch (protocol 11).
    var own = await storage.read((sync) => sync.account(account));
    if (own == null || own.epoch != session.epoch) {
      own = await storage.transaction<SyncAccountState>((sync, _) async {
        final stored = await sync.account(account);
        if (stored == null || stored.epoch == null) {
          final created = (stored ?? SyncAccountState(key: account)).copyWith(
            epoch: session.epoch,
          );
          await sync.putAccount(created);
          return created;
        }
        if (stored.epoch == session.epoch) return stored;
        return _forgetEpoch(sync, stored, session.epoch);
      });
    }

    // First connection, and collections the session newly names (E14).
    final known = own.collections ?? const <SyncCollection, bool>{};
    final first = !own.firstConnectionDone;
    final fresh = {
      for (final entry in run.usable.entries)
        if (first ||
            !known.containsKey(entry.key) ||
            (entry.value && known[entry.key] == false))
          entry.key,
    };
    var checkedAll = false;
    if (fresh.isNotEmpty) {
      await _fullCheck(run, fresh);
      checkedAll = fresh.length == run.usable.length;
    }
    await _detect(run, fresh);
    final sameCollections =
        known.length == run.usable.length &&
        run.usable.entries.every((e) => known[e.key] == e.value);
    if (first || !sameCollections || checkedAll) {
      final at = _now();
      await storage.transaction((sync, _) async {
        final stored = (await sync.account(account))!;
        await sync.putAccount(
          stored.copyWith(
            firstConnectionDone: true,
            collections: Map.of(run.usable),
            lastFullCheckAt: checkedAll ? at : stored.lastFullCheckAt,
          ),
        );
      });
      run.firstConnection = first;
      run.fullCheck = checkedAll;
    }

    await _push(run);
    await _feed(run);

    if (!checkedAll) {
      final last = (await storage.read(
        (sync) => sync.account(account),
      ))!.lastFullCheckAt;
      final now = _now();
      if (askedFullCheck ||
          last == null ||
          !now.isBefore(last.add(fullCheckEvery))) {
        await _fullCheck(run, run.usable.keys.toSet());
        await storage.transaction((sync, _) async {
          final stored = (await sync.account(account))!;
          await sync.putAccount(stored.copyWith(lastFullCheckAt: now));
        });
        run.fullCheck = true;
      }
    }

    await _retryKeptAside(run);

    final at = _now();
    await storage.transaction((sync, _) async {
      final stored = (await sync.account(account))!;
      await sync.putAccount(stored.copyWith(lastSuccessAt: at));
    });
  }

  // ---------------------------------------------------------------- epoch

  /// The epoch changed (protocol 11): the cursor and every last-seen
  /// version are forgotten, unanswered changes are retired (they stay in
  /// the history) and the next cycle is a first connection, which sends
  /// their records again as new changes. No record, no kept-aside copy and
  /// no local revision is deleted.
  Future<SyncAccountState> _forgetEpoch(
    SyncStorageWriter sync,
    SyncAccountState own,
    String? epoch,
  ) async {
    final at = _now();
    for (final change in await sync.changes(account, states: _unanswered)) {
      await sync.retire(change.changeId, at);
    }
    for (final state in await sync.records(account)) {
      if (state.serverVersion == null &&
          state.settled == null &&
          state.rejection == null &&
          state.missingSince == null) {
        continue;
      }
      await sync.putRecord(
        account,
        state.copyWith(
          serverVersion: null,
          serverDeleted: null,
          settled: null,
          settledAt: null,
          rejection: null,
          missingSince: null,
        ),
      );
    }
    final next = own.copyWith(
      epoch: epoch,
      feedCursor: null,
      firstConnectionDone: false,
      lastFullCheckAt: null,
      collections: null,
    );
    await sync.putAccount(next);
    return next;
  }

  // ------------------------------------------------------ local changes

  /// Finds the local records with a revision the engine has not read (plan
  /// E4) and freezes a change for each one that differs from its settled
  /// state. [enumerate] names collections whose every local record is
  /// looked at: on a first connection, and when a collection newly appears.
  Future<void> _detect(_Run run, Set<SyncCollection> enumerate) async {
    final plan = await storage.read((sync) async {
      final own = (await sync.account(account))!;
      final latest = await sync.latestPosition();
      var from = own.position;
      // A stored position beyond the end of the history means the history
      // was replaced outside the app: read it all again instead of missing
      // edits. Records that are settled are skipped below, so this sends
      // nothing twice.
      if (from.records > latest.records || from.settings > latest.settings) {
        from = RevisionPosition.start;
      }
      final changed = await sync.changedSince(from);
      final records = <SyncLocalRecord>{...changed.records};
      if (enumerate.isNotEmpty) {
        final kinds = {for (final c in enumerate) _byCollection[c]!.localKind};
        final all = from == RevisionPosition.start
            ? changed
            : await sync.changedSince(RevisionPosition.start);
        records.addAll(all.records.where((r) => kinds.contains(r.kind)));
        for (final state in await sync.records(account)) {
          final local = state.local;
          if (local != null && enumerate.contains(state.collection)) {
            records.add(local);
          }
        }
      }
      return (
        records: records.toList(),
        to: changed.position,
        moved: changed.position != own.position,
      );
    });
    if (plan.records.isEmpty && !plan.moved) return;
    var start = 0;
    do {
      final end = min(start + batchSize, plan.records.length);
      final chunk = plan.records.sublist(start, end);
      final last = end == plan.records.length;
      await _step(
        run,
        (step) => storage.transaction((sync, records) async {
          for (final local in chunk) {
            await _maybeFreeze(run, step, sync, records, local);
          }
          if (last && plan.moved) {
            final stored = (await sync.account(account))!;
            await sync.putAccount(stored.copyWith(position: plan.to));
          }
        }),
      );
      start = end;
    } while (start < plan.records.length);
  }

  /// Freezes the change of [local] when it has something to send: the exact
  /// bytes are stored before anything is sent (E5). A record whose change
  /// has no answer yet is left alone: its edit becomes the next change when
  /// the answer arrives ([_settle]).
  Future<void> _maybeFreeze(
    _Run run,
    _Step step,
    SyncStorageWriter sync,
    D records,
    SyncLocalRecord local,
  ) async {
    final format = _byKind[local.kind];
    if (format == null) return;
    final collection = format.collection;
    // A collection the session does not name, or names read-only, stays
    // local with no error (E-A8).
    if (run.usable[collection] != true) return;
    if (_unreadable.contains(local)) {
      step.unsendable++;
      return;
    }
    final wireId = await _reading(local, () async {
      final id = await format.wireIdOf(records, local.id);
      if (id != null && !isSyncWireId(id)) throw StateError('Not a wire ID');
      return id;
    });
    if (wireId == null) return;
    if (await sync.openChange(account, collection, wireId) != null) return;
    final state = await sync.record(account, collection, wireId);
    final current = await sync.revisionsOf(local);
    if (current.isEmpty) return;
    if (state != null && state.local == local) {
      if (_same(current, state.settled)) return;
      final rejection = state.rejection;
      if (rejection != null) {
        // Rejected is final for those bytes: not sent again until the
        // record is edited (protocol 8.3).
        final rejected = await sync.change(rejection.changeId);
        if (rejected != null && _same(current, rejected.localRevisions)) {
          return;
        }
      }
    }
    final built = await _reading(local, () async {
      final read = await format.read(records, sync, _ids, local.id);
      if (read != null && read.wireId != wireId) {
        throw StateError('Two wire IDs for a record');
      }
      return read;
    });
    if (built == null) return;
    final changeId = _newChangeId();
    final bytes = await _reading(
      local,
      () async => canonicalJsonBytes({
        'change_id': changeId,
        'collection': collection.name,
        'id': wireId,
        'base_version': state?.serverVersion,
        'edited_at': _instant(built.editedAt),
        // A record the server holds deleted is revived with `restore`,
        // never `put` (protocol 8.1).
        'kind': built.deleted
            ? 'delete'
            : state?.serverDeleted == true
            ? 'restore'
            : 'put',
        'body': built.body,
      }),
    );
    final at = _now();
    await sync.freeze(
      account,
      FrozenChange(
        changeId: changeId,
        collection: collection,
        wireId: wireId,
        baseVersion: state?.serverVersion,
        bytes: bytes,
        localRevisions: current,
        frozenAt: at,
      ),
    );
    var next =
        (state ?? SyncRecordState(collection: collection, wireId: wireId))
            .copyWith(local: local, rejection: null, missingSince: null);
    if (bytes.length > run.limits.maxChangeBytes) {
      // Over the session's limit: rejected `too_large` without being sent
      // (protocol 8.5).
      next = await _rejectLocally(sync, next, changeId, 'too_large', at);
      step.rejected++;
    }
    await sync.putRecord(account, next);
  }

  /// Runs a format's read of [local]; an error there names the record, so
  /// the step runs again without it ([_step]).
  Future<T> _reading<T>(
    SyncLocalRecord local,
    Future<T> Function() read,
  ) async {
    try {
      return await read();
    } catch (_) {
      _faultLocal = local;
      rethrow;
    }
  }

  Future<SyncRecordState> _rejectLocally(
    SyncStorageWriter sync,
    SyncRecordState state,
    String changeId,
    String reason,
    DateTime at,
  ) async {
    await sync.answer(
      changeId,
      canonicalJsonBytes({
        'change_id': changeId,
        'result': 'rejected',
        'reason': reason,
        'record': null,
      }),
      at,
    );
    return state.copyWith(
      rejection: SyncRejection(changeId: changeId, reason: reason, at: at),
    );
  }

  // ----------------------------------------------------------------- push

  static Map<String, Object?> _bodyOf(FrozenChange change) {
    final decoded = jsonDecode(utf8.decode(change.bytes));
    final body = decoded is Map ? decoded['body'] : null;
    return body is Map<String, Object?> ? body : const {};
  }

  /// Sends every change without an answer, in the order the protocol asks
  /// for and within the session's limits. A change whose answer was lost
  /// goes again with the same bytes. An edit made while a change was out is
  /// frozen by its answer and goes in the next round.
  Future<void> _push(_Run run) async {
    for (var round = 0; round < 8; round++) {
      final pending = await storage.read(
        (sync) => sync.changes(account, states: _unanswered),
      );
      // A record whose server copy holds something this app does not know
      // is not sent while that copy is kept aside: sending its body would
      // drop what the app cannot carry through (protocol 7.8).
      final unknown = await storage.read(
        (sync) async => {
          for (final copy in await sync.keptAside(account))
            if (copy.reason == KeptAsideReason.unknownBody)
              SyncRecordRef(copy.collection, copy.wireId),
        },
      );
      var blocked = 0;
      // A read-only collection is downloaded but not sent (protocol 5).
      final sendable = <FrozenChange>[];
      for (final change in pending) {
        if (run.usable[change.collection] != true) continue;
        if (unknown.contains(SyncRecordRef(change.collection, change.wireId))) {
          blocked++;
        } else {
          sendable.add(change);
        }
      }
      run.heldBack = blocked;
      if (sendable.isEmpty) return;
      final held = <SyncRecordRef>{};
      var sent = 0;
      for (var tier = 0; tier <= 3; tier++) {
        final changes = [
          for (final change in sendable)
            if (_tier(change.collection) == tier) change,
        ];
        if (changes.isEmpty) continue;
        // A change waits while a record it references was rejected and is
        // not on the server, or itself waits (protocol 8.5).
        final go = await storage.read((sync) async {
          final go = <FrozenChange>[];
          for (final change in changes) {
            var hold = false;
            final references = _byCollection[change.collection]!.referencesOf(
              _bodyOf(change),
            );
            for (final ref in references) {
              final state = await sync.record(
                account,
                ref.collection,
                ref.wireId,
              );
              if (held.contains(ref) ||
                  (state?.rejection != null && state?.serverVersion == null)) {
                hold = true;
                break;
              }
            }
            if (hold) {
              held.add(SyncRecordRef(change.collection, change.wireId));
            } else {
              go.add(change);
            }
          }
          return go;
        });
        sent += await _send(run, go);
      }
      run.heldBack = held.length + blocked;
      if (sent == 0) return;
    }
  }

  /// Splits [changes] into requests within the limits and sends them.
  Future<int> _send(_Run run, List<FrozenChange> changes) async {
    // `{"changes":[` + `]}`, and one comma between two changes.
    const overhead = 14;
    final maxBytes = min(run.limits.maxRequestBytes, api.maxRequestBytes);
    var sent = 0;
    var batch = <FrozenChange>[];
    var size = overhead;
    for (final change in changes) {
      final add = change.bytes.length + (batch.isEmpty ? 0 : 1);
      if (batch.isNotEmpty &&
          (batch.length >= run.limits.maxChanges || size + add > maxBytes)) {
        sent += await _pushBatch(run, batch);
        batch = [];
        size = overhead;
      }
      size += change.bytes.length + (batch.isEmpty ? 0 : 1);
      batch.add(change);
    }
    if (batch.isNotEmpty) sent += await _pushBatch(run, batch);
    return sent;
  }

  Future<int> _pushBatch(_Run run, List<FrozenChange> batch) async {
    final at = _now();
    final live = await storage.transaction((sync, _) async {
      final live = <FrozenChange>[];
      for (final change in batch) {
        final stored = await sync.change(change.changeId);
        if (stored == null || !_unanswered.contains(stored.state)) continue;
        if (stored.state == SyncChangeState.waiting) {
          await sync.markSent(change.changeId, at);
        }
        live.add(change);
      }
      return live;
    });
    if (live.isEmpty) return 0;
    final List<SyncPushResult> results;
    try {
      results = await _call(
        () => api.push(run.epoch, [for (final change in live) change.bytes]),
      );
    } on SyncApiFailure catch (failure) {
      final alone = live.length == 1;
      if (failure.kind == SyncApiFailureKind.invalidRequest) {
        // 400 for several changes: one request each; a change that gets
        // 400 on its own is rejected `invalid_body` (protocol 8.5).
        if (alone) return _settleLocally(run, live.single, 'invalid_body');
        var sent = 0;
        for (final change in live) {
          sent += await _pushBatch(run, [change]);
        }
        return sent;
      }
      if (failure.kind == SyncApiFailureKind.tooLarge) {
        // 413: read the session again and send less (protocol 12).
        if (!run.limitsReread) {
          run.limitsReread = true;
          final session = await _call(api.session);
          if (session.epoch != run.epoch) {
            throw SyncApiFailure(
              SyncApiFailureKind.epochMismatch,
              epoch: session.epoch,
            );
          }
          run.session = session;
          return _send(run, live);
        }
        if (alone) return _settleLocally(run, live.single, 'too_large');
        var sent = 0;
        for (final change in live) {
          sent += await _pushBatch(run, [change]);
        }
        return sent;
      }
      rethrow;
    }
    if (results.length != live.length) {
      throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
    }
    for (var i = 0; i < live.length; i++) {
      final record = results[i].record;
      if (results[i].changeId != live[i].changeId ||
          (record != null &&
              (record.collection != live[i].collection.name ||
                  record.id != live[i].wireId))) {
        throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
      }
    }
    // The answers of one push commit together (E7).
    await _step(
      run,
      (step) => storage.transaction((sync, records) async {
        for (var i = 0; i < live.length; i++) {
          await _settle(run, step, sync, records, live[i], results[i]);
        }
      }),
    );
    return live.length;
  }

  /// A change that cannot be sent is answered here as rejected, so it is
  /// not tried again until the record is edited.
  Future<int> _settleLocally(
    _Run run,
    FrozenChange change,
    String reason,
  ) async {
    await _step(
      run,
      (step) => storage.transaction((sync, _) async {
        final stored = await sync.change(change.changeId);
        if (stored == null || !_unanswered.contains(stored.state)) return;
        final state =
            await sync.record(account, change.collection, change.wireId) ??
            SyncRecordState(
              collection: change.collection,
              wireId: change.wireId,
            );
        await sync.putRecord(
          account,
          await _rejectLocally(sync, state, change.changeId, reason, _now()),
        );
        step.rejected++;
      }),
    );
    return 0;
  }

  /// Handles the answer to one change (protocol 8.3). The server decides:
  /// `applied` records the new version, `merged` and `superseded` adopt the
  /// server's record, `rejected` keeps the local record and marks it.
  /// Whatever the answer, a record edited since the change was frozen is
  /// not overwritten: the edit is frozen now as the next change. Its base is
  /// the last version the phone's copy is built on (protocol 8.2): after
  /// `applied` the returned version; after `merged` or `superseded` with an
  /// edit made meanwhile, the base the answered change named, because the
  /// phone kept its own record and the server's waits aside. Naming the
  /// returned version there would tell a merging server that this phone had
  /// seen the other side's parts and removed them.
  Future<void> _settle(
    _Run run,
    _Step step,
    SyncStorageWriter sync,
    D records,
    FrozenChange change,
    SyncPushResult result,
  ) async {
    final stored = await sync.change(change.changeId);
    if (stored == null || !_unanswered.contains(stored.state)) return;
    final at = _now();
    final collection = change.collection;
    final wireId = change.wireId;
    final format = _byCollection[collection]!;
    final record = result.record;
    await sync.answer(
      change.changeId,
      canonicalJsonBytes(result.members, strict: false),
      at,
    );
    step.sent++;
    var state =
        await sync.record(account, collection, wireId) ??
        SyncRecordState(collection: collection, wireId: wireId);
    final local = state.local;
    final current = local == null
        ? const <LocalRevision>[]
        : await sync.revisionsOf(local);
    final edited = !_same(current, change.localRevisions);
    final kept = await sync.keptAsideCopy(account, collection, wireId);

    switch (result.result) {
      case 'applied':
        if (record == null) {
          throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
        }
        step.applied++;
        state = state.copyWith(
          serverVersion: record.version,
          serverDeleted: record.deleted,
          settled: change.localRevisions,
          settledAt: at,
          rejection: null,
          missingSince: null,
        );
        // The server now holds this phone's state: an older copy kept
        // aside is behind it.
        if (kept != null) await sync.dropKeptAside(account, collection, wireId);
      case 'merged' || 'superseded':
        if (record == null) {
          throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
        }
        result.result == 'merged' ? step.merged++ : step.superseded++;
        if (edited) {
          // The phone keeps its own record: its copy is still built on the
          // base of the answered change, not on the returned version.
          await _keepAside(
            step,
            sync,
            record,
            _asideReason(format, record),
            kept,
          );
          state = state.copyWith(
            serverVersion: change.baseVersion,
            rejection: null,
            missingSince: null,
          );
        } else {
          final outcome = await _apply(sync, records, format, record, local);
          if (outcome is SyncApplied) {
            final now = SyncLocalRecord(format.localKind, outcome.localId);
            state = state.copyWith(
              local: now,
              serverVersion: record.version,
              serverDeleted: record.deleted,
              settled: await sync.revisionsOf(now),
              settledAt: at,
              rejection: null,
              missingSince: null,
            );
            if (kept != null) {
              await sync.dropKeptAside(account, collection, wireId);
            }
            step.downloaded++;
            step.records.add(
              SyncAppliedRecord(
                collection: collection,
                wireId: wireId,
                local: now,
                deleted: record.deleted,
              ),
            );
          } else {
            // The answer settled the change; the server's record waits
            // aside until it can be applied. Until then the phone's copy
            // is not built on it, so the base stays.
            await _keepAside(
              step,
              sync,
              record,
              (outcome as SyncApplyRefused).reason,
              kept,
            );
            state = state.copyWith(
              serverVersion: change.baseVersion,
              settled: change.localRevisions,
              settledAt: at,
              rejection: null,
              missingSince: null,
            );
          }
        }
      case 'rejected':
        step.rejected++;
        final reason = result.members['reason'];
        final detail = {
          for (final entry in result.members.entries)
            if (!const {'change_id', 'result', 'record'}.contains(entry.key))
              entry.key: entry.value,
        };
        state = state.copyWith(
          rejection: SyncRejection(
            changeId: change.changeId,
            reason: reason is String && reason.isNotEmpty ? reason : 'rejected',
            detail: canonicalJsonBytes(detail, strict: false),
            at: at,
          ),
        );
        if (record != null && record.version != state.serverVersion) {
          // What "Use the server's version" would bring.
          await _keepAside(
            step,
            sync,
            record,
            _asideReason(format, record),
            kept,
          );
        }
        final other = result.members['duplicate_of'];
        final hideKey = 'hide/${collection.name}/$wireId';
        if (reason == 'duplicate' &&
            other is String &&
            isSyncWireId(other) &&
            other != wireId &&
            local != null &&
            !edited &&
            !_isBusy(local) &&
            !_unappliable.contains(hideKey)) {
          // The server holds the same data under another ID: this copy is
          // hidden in its favour and stays restorable (protocol 8.4).
          final known = await sync.record(account, collection, other);
          try {
            await sync.asServerRecord(
              account,
              collection,
              other,
              known?.serverVersion ?? '',
              at,
              () => format.hide(records, local.id),
            );
          } catch (_) {
            _faultRecord = hideKey;
            rethrow;
          }
          state = state.copyWith(
            settled: await sync.revisionsOf(local),
            settledAt: at,
          );
          step.records.add(
            SyncAppliedRecord(
              collection: collection,
              wireId: wireId,
              local: local,
              deleted: true,
            ),
          );
        }
      default:
        throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
    }
    await sync.putRecord(account, state);
    if (edited && local != null) {
      await _maybeFreeze(run, step, sync, records, local);
    }
  }

  // ------------------------------------------------------------ downloads

  static String _faultKey(SyncWireRecord record) =>
      '${record.collection}/${record.id}/${record.version}';

  /// Applies a server record through its format, inside the store's
  /// server-record scope, or says why not. Nothing is written on a refusal.
  Future<SyncApplyResult> _apply(
    SyncStorageWriter sync,
    D records,
    SyncBodyFormat<D> format,
    SyncWireRecord record,
    SyncLocalRecord? local,
  ) async {
    if (local != null && _isBusy(local)) {
      return const SyncApplyRefused.localWork();
    }
    if (_unappliable.contains(_faultKey(record))) {
      return const SyncApplyRefused.malformed();
    }
    try {
      return await sync.asServerRecord(
        account,
        format.collection,
        record.id,
        record.version,
        _now(),
        () => format.apply(
          records,
          sync,
          _ids,
          SyncIncomingRecord(
            wireId: record.id,
            version: record.version,
            deleted: record.deleted,
            editedAt: record.editedAt,
            body: record.body,
          ),
          localId: local?.id,
        ),
      );
    } catch (_) {
      _faultRecord = _faultKey(record);
      rethrow;
    }
  }

  /// Why a server record that is not applied because of local work is kept
  /// aside: a body this app cannot read in full says so first, since its
  /// record must not be sent while it is kept (protocol 7.8).
  KeptAsideReason _asideReason(
    SyncBodyFormat<D> format,
    SyncWireRecord record,
  ) {
    try {
      return format.check(record.body)?.reason ?? KeptAsideReason.localWork;
    } catch (_) {
      return KeptAsideReason.malformedBody;
    }
  }

  Future<void> _keepAside(
    _Step step,
    SyncStorageWriter sync,
    SyncWireRecord record,
    KeptAsideReason reason,
    KeptAsideCopy? kept,
  ) async {
    if (kept != null &&
        kept.serverVersion == record.version &&
        kept.reason == reason) {
      return;
    }
    final collection = SyncCollection.values.byName(record.collection);
    await sync.keepAside(
      account,
      KeptAsideCopy(
        collection: collection,
        wireId: record.id,
        serverVersion: record.version,
        bytes: canonicalJsonBytes(record.envelope, strict: false),
        reason: reason,
        keptAt: _now(),
      ),
    );
    step.keptAside++;
  }

  /// One record from a feed page, a fetch or a copy kept aside (protocol
  /// 15): a version already held is skipped; a record with local work is
  /// not overwritten, its copy is kept aside (E8); a body that cannot be
  /// applied is kept aside with the reason and the rest goes on.
  Future<void> _incoming(
    _Run run,
    _Step step,
    SyncStorageWriter sync,
    D records,
    SyncWireRecord record, {
    bool retry = false,
  }) async {
    final collection = SyncCollection.values
        .where((c) => c.name == record.collection)
        .firstOrNull;
    if (collection == null || !run.usable.containsKey(collection)) return;
    final format = _byCollection[collection]!;
    final wireId = record.id;
    final state = await sync.record(account, collection, wireId);
    final kept = await sync.keptAsideCopy(account, collection, wireId);
    final keptThis = kept != null && kept.serverVersion == record.version;
    if (keptThis && !retry) return;
    if (state?.serverVersion == record.version && !keptThis) return;

    final localId = await format.localIdFor(records, wireId);
    final local = localId == null
        ? null
        : SyncLocalRecord(format.localKind, localId);
    if (local != null) {
      final open = await sync.openChange(account, collection, wireId);
      final current = await sync.revisionsOf(local);
      // A local record without any revision holds no local work.
      final settled =
          current.isEmpty ||
          (state != null &&
              state.local == local &&
              _same(current, state.settled));
      if (open != null || !settled) {
        // Never met before: the same content under the same ID is the same
        // record, and nothing is sent or written (protocol 15).
        if (open == null &&
            (state == null || state.local != local || state.settled == null)) {
          if (await _matches(sync, records, format, local, record)) {
            await sync.putRecord(
              account,
              (state ?? SyncRecordState(collection: collection, wireId: wireId))
                  .copyWith(
                    local: local,
                    serverVersion: record.version,
                    serverDeleted: record.deleted,
                    settled: current,
                    settledAt: _now(),
                    rejection: null,
                    missingSince: null,
                  ),
            );
            if (kept != null) {
              await sync.dropKeptAside(account, collection, wireId);
            }
            return;
          }
        }
        await _keepAside(
          step,
          sync,
          record,
          _asideReason(format, record),
          kept,
        );
        return;
      }
    }
    final outcome = await _apply(sync, records, format, record, local);
    if (outcome is! SyncApplied) {
      await _keepAside(
        step,
        sync,
        record,
        (outcome as SyncApplyRefused).reason,
        kept,
      );
      return;
    }
    final now = SyncLocalRecord(format.localKind, outcome.localId);
    await sync.putRecord(
      account,
      (state ?? SyncRecordState(collection: collection, wireId: wireId))
          .copyWith(
            local: now,
            serverVersion: record.version,
            serverDeleted: record.deleted,
            settled: await sync.revisionsOf(now),
            settledAt: _now(),
            rejection: null,
            missingSince: null,
          ),
    );
    if (kept != null) await sync.dropKeptAside(account, collection, wireId);
    step.downloaded++;
    step.records.add(
      SyncAppliedRecord(
        collection: collection,
        wireId: wireId,
        local: now,
        deleted: record.deleted,
      ),
    );
  }

  Future<bool> _matches(
    SyncStorageWriter sync,
    D records,
    SyncBodyFormat<D> format,
    SyncLocalRecord local,
    SyncWireRecord record,
  ) async {
    if (_unreadable.contains(local)) return false;
    final built = await _reading(
      local,
      () => format.read(records, sync, _ids, local.id),
    );
    if (built == null ||
        built.wireId != record.id ||
        built.deleted != record.deleted) {
      return false;
    }
    try {
      return canonicalJson(built.body) ==
          canonicalJson(record.body, strict: false);
    } on FormatException {
      return false;
    }
  }

  static SyncWireRecord? _keptRecord(KeptAsideCopy copy) {
    try {
      final envelope = jsonDecode(utf8.decode(copy.bytes));
      if (envelope is! Map<String, Object?>) return null;
      final body = envelope['body'];
      final editedAt = envelope['edited_at'];
      final deleted = envelope['deleted'];
      if (body is! Map<String, Object?> ||
          editedAt is! String ||
          deleted is! bool) {
        return null;
      }
      return SyncWireRecord(
        collection: copy.collection.name,
        id: copy.wireId,
        version: copy.serverVersion,
        deleted: deleted,
        editedAt: editedAt,
        body: body,
        envelope: envelope,
      );
    } on FormatException {
      return null;
    }
  }

  /// Tries the copies kept aside for [reasons] again, in exercise-first
  /// order, until none of them applies any more.
  Future<void> _retryKept(
    _Run run,
    _Step step,
    SyncStorageWriter sync,
    D records,
    Set<KeptAsideReason> reasons,
  ) async {
    while (true) {
      final before = step.downloaded;
      final copies = [
        for (final copy in await sync.keptAside(account))
          if (reasons.contains(copy.reason)) copy,
      ]..sort((a, b) => _tier(a.collection).compareTo(_tier(b.collection)));
      for (final copy in copies) {
        final record = _keptRecord(copy);
        if (record == null) continue;
        await _incoming(run, step, sync, records, record, retry: true);
      }
      if (step.downloaded == before) return;
    }
  }

  /// Applies a page of records and, in the same transaction, whatever
  /// waited for them (a workout kept aside until its exercise arrived).
  Future<void> _applyRecords(
    _Run run,
    _Step step,
    SyncStorageWriter sync,
    D records,
    List<SyncWireRecord> page,
  ) async {
    for (final record in page) {
      await _incoming(run, step, sync, records, record);
    }
    if (step.downloaded > 0) {
      await _retryKept(run, step, sync, records, const {
        KeptAsideReason.missingDependency,
      });
    }
  }

  /// Reads the feed to its end (protocol 9). Each page commits in one
  /// transaction with its copies kept aside and the cursor (E7), so a page
  /// applied twice is harmless and a crash leaves them consistent.
  Future<void> _feed(_Run run) async {
    var cursor = (await storage.read(
      (sync) => sync.account(account),
    ))!.feedCursor;
    var limit = feedLimit;
    while (true) {
      final SyncFeedPage page;
      try {
        page = await _call(
          () => api.feed(run.epoch, cursor: cursor, limit: limit),
        );
      } on SyncApiFailure catch (failure) {
        if (failure.kind == SyncApiFailureKind.cursorExpired &&
            cursor != null) {
          // Read the feed again from nothing; nothing local is deleted.
          await storage.transaction((sync, _) async {
            final stored = (await sync.account(account))!;
            await sync.putAccount(stored.copyWith(feedCursor: null));
          });
          cursor = null;
          continue;
        }
        if (failure.kind == SyncApiFailureKind.responseTooLarge && limit > 1) {
          limit = max(1, limit ~/ 4);
          continue;
        }
        rethrow;
      }
      if (page.records.isNotEmpty || page.cursor != cursor) {
        await _step(
          run,
          (step) => storage.transaction((sync, records) async {
            await _applyRecords(run, step, sync, records, page.records);
            final stored = (await sync.account(account))!;
            await sync.putAccount(stored.copyWith(feedCursor: page.cursor));
          }),
        );
      } else if (page.more) {
        // "Read again" with nothing new and the same cursor never ends.
        throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
      }
      if (!page.more) return;
      cursor = page.cursor;
    }
  }

  // ------------------------------------------------------- the full check

  Future<Map<String, SyncListingEntry>> _list(
    _Run run,
    SyncCollection collection,
  ) async {
    var restarted = false;
    while (true) {
      final entries = <String, SyncListingEntry>{};
      final seen = <String>{};
      String? page;
      try {
        while (true) {
          final listing = await _call(
            () => api.listing(
              run.epoch,
              collection,
              page: page,
              limit: listingLimit,
            ),
          );
          for (final entry in listing.entries) {
            entries[entry.id] = entry;
          }
          page = listing.nextPage;
          if (page == null) return entries;
          if (!seen.add(page)) {
            throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
          }
        }
      } on SyncApiFailure catch (failure) {
        // A page token the server no longer knows: list again from the
        // start (protocol 10.1).
        if (failure.kind != SyncApiFailureKind.invalidRequest ||
            page == null ||
            restarted) {
          rethrow;
        }
        restarted = true;
      }
    }
  }

  /// Lists [collections] and fetches by ID every record whose listed
  /// version the phone does not hold (protocol 10): what the feed missed,
  /// and on a first connection everything the server has. A record the
  /// phone once synced and the listing no longer shows is kept and marked,
  /// never deleted (E10).
  Future<void> _fullCheck(_Run run, Set<SyncCollection> collections) async {
    final listed = <SyncCollection, Map<String, SyncListingEntry>>{};
    for (final collection in SyncCollection.values) {
      if (collections.contains(collection)) {
        listed[collection] = await _list(run, collection);
      }
    }
    final plan = await storage.read((sync) async {
      final states = {
        for (final state in await sync.records(account))
          SyncRecordRef(state.collection, state.wireId): state,
      };
      final kept = {
        for (final copy in await sync.keptAside(account))
          SyncRecordRef(copy.collection, copy.wireId): copy.serverVersion,
      };
      final fetch = <SyncRecordRef>[];
      final missing = <SyncRecordRef>[];
      final found = <SyncRecordRef>[];
      for (final MapEntry(key: collection, value: entries) in listed.entries) {
        for (final entry in entries.values) {
          final ref = SyncRecordRef(collection, entry.id);
          final state = states[ref];
          if (state?.missingSince != null) found.add(ref);
          if (state?.serverVersion == entry.version ||
              kept[ref] == entry.version) {
            continue;
          }
          fetch.add(ref);
        }
        for (final state in states.values) {
          if (state.collection == collection &&
              state.serverVersion != null &&
              state.missingSince == null &&
              !entries.containsKey(state.wireId)) {
            missing.add(SyncRecordRef(collection, state.wireId));
          }
        }
      }
      return (fetch: fetch, missing: missing, found: found);
    });

    var start = 0;
    var most = run.limits.maxFetch;
    while (start < plan.fetch.length) {
      final size = min(most, run.limits.maxFetch);
      final end = min(start + size, plan.fetch.length);
      final chunk = plan.fetch.sublist(start, end);
      final List<SyncWireRecord> fetched;
      try {
        fetched = await _call(() => api.fetch(run.epoch, chunk));
      } on SyncApiFailure catch (failure) {
        if (failure.kind == SyncApiFailureKind.responseTooLarge &&
            chunk.length > 1) {
          most = max(1, chunk.length ~/ 4);
          continue;
        }
        if (failure.kind == SyncApiFailureKind.tooLarge && !run.limitsReread) {
          run.limitsReread = true;
          final session = await _call(api.session);
          if (session.epoch != run.epoch) {
            throw SyncApiFailure(
              SyncApiFailureKind.epochMismatch,
              epoch: session.epoch,
            );
          }
          run.session = session;
          continue;
        }
        rethrow;
      }
      final wanted = chunk.toSet();
      final page = [
        for (final record in fetched)
          if (wanted.any(
            (ref) =>
                ref.collection.name == record.collection &&
                ref.wireId == record.id,
          ))
            record,
      ];
      if (page.isNotEmpty) {
        await _step(
          run,
          (step) => storage.transaction(
            (sync, records) => _applyRecords(run, step, sync, records, page),
          ),
        );
      }
      start = end;
    }

    if (plan.missing.isEmpty && plan.found.isEmpty) return;
    await _step(
      run,
      (step) => storage.transaction((sync, _) async {
        final at = _now();
        for (final ref in plan.missing) {
          final state = await sync.record(account, ref.collection, ref.wireId);
          if (state == null ||
              state.serverVersion == null ||
              state.missingSince != null) {
            continue;
          }
          await sync.putRecord(account, state.copyWith(missingSince: at));
          step.missing++;
        }
        for (final ref in plan.found) {
          final state = await sync.record(account, ref.collection, ref.wireId);
          if (state?.missingSince == null) continue;
          await sync.putRecord(account, state!.copyWith(missingSince: null));
        }
      }),
    );
  }

  /// Tries the copies kept aside again: local work may have been answered,
  /// an editor closed or a referenced record arrived. The first cycle of an
  /// engine also tries the bodies it could not read, since a newer app may
  /// know them.
  Future<void> _retryKeptAside(_Run run) async {
    final reasons = _firstCycle
        ? KeptAsideReason.values.toSet()
        : const {KeptAsideReason.localWork, KeptAsideReason.missingDependency};
    final any = await storage.read(
      (sync) async => (await sync.keptAside(account)).any(
        (copy) =>
            reasons.contains(copy.reason) &&
            run.usable.containsKey(copy.collection),
      ),
    );
    if (!any) return;
    await _step(
      run,
      (step) => storage.transaction(
        (sync, records) => _retryKept(run, step, sync, records, reasons),
      ),
    );
  }

  // ------------------------------------------------------ user operations

  /// The user's answer to the merge question (E-A22). After
  /// [SyncMergeAnswer.decline] no cycle sends anything.
  Future<void> answerMerge(SyncMergeAnswer answer) => storage.transaction((
    sync,
    _,
  ) async {
    final own = await sync.account(account) ?? SyncAccountState(key: account);
    await sync.putAccount(
      own.copyWith(mergeAnswer: answer, mergeAnsweredAt: _now()),
    );
  });

  /// Send everything again (E10): the next cycle is a first connection,
  /// which compares by ID and sends what the server lacks or holds
  /// differently; records marked missing go out as new.
  Future<void> sendEverythingAgain() => storage.transaction((sync, _) async {
    final own = await sync.account(account);
    if (own == null) return;
    for (final state in await sync.records(account)) {
      if (state.missingSince == null) continue;
      await sync.putRecord(
        account,
        state.copyWith(
          serverVersion: null,
          serverDeleted: null,
          settled: null,
          settledAt: null,
          missingSince: null,
        ),
      );
    }
    await sync.putAccount(own.copyWith(firstConnectionDone: false));
  });

  /// Use the server's version: replaces the local record with the server's
  /// current one (fetched now; the copy kept aside when the server cannot
  /// be asked), clears its rejection and keeps the replaced revision in the
  /// history, where [restoreMyVersion] finds it.
  Future<SyncRecordActionOutcome> useServerVersion(
    SyncCollection collection,
    String wireId,
  ) async {
    if (_running) return SyncRecordActionOutcome.pendingChange;
    final format = _byCollection[collection];
    final before = await storage.read((sync) async {
      final own = await sync.account(account);
      final state = await sync.record(account, collection, wireId);
      final open = await sync.openChange(account, collection, wireId);
      return (own: own, state: state, open: open);
    });
    if (format == null || before.own == null || before.state == null) {
      return SyncRecordActionOutcome.unknownRecord;
    }
    if (before.open != null) return SyncRecordActionOutcome.pendingChange;
    _running = true;
    try {
      SyncWireRecord? fetched;
      var asked = false;
      final epoch = before.own!.epoch;
      if (epoch != null) {
        try {
          final records = await api.fetch(epoch, [
            SyncRecordRef(collection, wireId),
          ]);
          asked = true;
          fetched = records
              .where((r) => r.collection == collection.name && r.id == wireId)
              .firstOrNull;
        } on SyncApiFailure {
          // The copy kept aside is used below.
        }
      }
      final run = _Run()..usable = {collection: true};
      final step = await _step(
        run,
        (step) => storage.transaction((sync, records) async {
          final kept = await sync.keptAsideCopy(account, collection, wireId);
          final record = fetched ?? (kept == null ? null : _keptRecord(kept));
          if (record == null) return;
          if (await sync.openChange(account, collection, wireId) != null) {
            return;
          }
          final state = (await sync.record(account, collection, wireId))!;
          final localId = await format.localIdFor(records, wireId);
          final local = localId == null
              ? null
              : SyncLocalRecord(format.localKind, localId);
          final outcome = await _apply(sync, records, format, record, local);
          if (outcome is! SyncApplied) {
            await _keepAside(
              step,
              sync,
              record,
              (outcome as SyncApplyRefused).reason,
              kept,
            );
            return;
          }
          final now = SyncLocalRecord(format.localKind, outcome.localId);
          await sync.putRecord(
            account,
            state.copyWith(
              local: now,
              serverVersion: record.version,
              serverDeleted: record.deleted,
              settled: await sync.revisionsOf(now),
              settledAt: _now(),
              rejection: null,
              missingSince: null,
            ),
          );
          if (kept != null) {
            await sync.dropKeptAside(account, collection, wireId);
          }
          step.downloaded++;
          step.records.add(
            SyncAppliedRecord(
              collection: collection,
              wireId: wireId,
              local: now,
              deleted: record.deleted,
            ),
          );
        }),
      );
      if (step.downloaded > 0) return SyncRecordActionOutcome.done;
      if (step.keptAside > 0) return SyncRecordActionOutcome.refused;
      final kept = await storage.read(
        (sync) => sync.keptAsideCopy(account, collection, wireId),
      );
      if (kept != null) return SyncRecordActionOutcome.refused;
      return asked
          ? SyncRecordActionOutcome.noServerRecord
          : SyncRecordActionOutcome.failed;
    } finally {
      _running = false;
    }
  }

  /// Restore my version: brings back the state the record had at this
  /// phone's own last revisions, as a new local edit. The next cycle sends
  /// it as a new change (as `restore` when the server holds the record
  /// deleted), and the server decides again.
  Future<SyncRecordActionOutcome> restoreMyVersion(
    SyncCollection collection,
    String wireId,
  ) async {
    final format = _byCollection[collection];
    if (format == null) return SyncRecordActionOutcome.unknownRecord;
    final plan = await storage.read((sync) async {
      final state = await sync.record(account, collection, wireId);
      final local = state?.local;
      if (local == null) return null;
      final rows = <SyncOwnRevision>[];
      for (final row in await sync.revisionsOf(local)) {
        // A setting's history names its own origins; its format reads it.
        final own = row.kind == 'setting'
            ? null
            : await sync.latestOwnRevision(row.kind, row.id);
        rows.add(SyncOwnRevision(row, own));
      }
      return (local: local, rows: rows);
    });
    if (plan == null) return SyncRecordActionOutcome.unknownRecord;
    final replaced = plan.rows.any(
      (row) => row.row.kind == 'setting' || row.own != row.row.revision,
    );
    if (!replaced) return SyncRecordActionOutcome.nothingToRestore;
    return await format.restoreOwn(plan.local.id, plan.rows)
        ? SyncRecordActionOutcome.done
        : SyncRecordActionOutcome.nothingToRestore;
  }

  /// What Profile shows and which records are marked (E-A31). Local only.
  Future<SyncStatus> status() => storage.read((sync) async {
    final own = await sync.account(account);
    final open = await sync.changes(account, states: _unanswered);
    final states = {
      for (final state in await sync.records(account))
        SyncRecordRef(state.collection, state.wireId): state,
    };
    final marks = <SyncMark>[];
    for (final state in states.values) {
      final rejection = state.rejection;
      if (rejection != null) {
        marks.add(
          SyncMark(
            kind: SyncMarkKind.rejected,
            collection: state.collection,
            wireId: state.wireId,
            local: state.local,
            reason: rejection.reason,
            since: rejection.at,
          ),
        );
      }
      if (state.missingSince != null) {
        marks.add(
          SyncMark(
            kind: SyncMarkKind.missing,
            collection: state.collection,
            wireId: state.wireId,
            local: state.local,
            since: state.missingSince,
          ),
        );
      }
    }
    for (final copy in await sync.keptAside(account)) {
      marks.add(
        SyncMark(
          kind: SyncMarkKind.keptAside,
          collection: copy.collection,
          wireId: copy.wireId,
          local: states[SyncRecordRef(copy.collection, copy.wireId)]?.local,
          reason: copy.reason.name,
          since: copy.keptAt,
        ),
      );
    }
    final now = _now();
    for (final change in open) {
      final ref = SyncRecordRef(change.collection, change.wireId);
      final references =
          _byCollection[change.collection]?.referencesOf(_bodyOf(change)) ??
          const <SyncRecordRef>[];
      final held = references.any(
        (r) => states[r]?.rejection != null && states[r]?.serverVersion == null,
      );
      if (held) {
        marks.add(
          SyncMark(
            kind: SyncMarkKind.heldBack,
            collection: change.collection,
            wireId: change.wireId,
            local: states[ref]?.local,
            since: change.frozenAt,
          ),
        );
      } else if (now.difference(change.frozenAt) > const Duration(days: 1)) {
        marks.add(
          SyncMark(
            kind: SyncMarkKind.waitingLong,
            collection: change.collection,
            wireId: change.wireId,
            local: states[ref]?.local,
            since: change.frozenAt,
          ),
        );
      }
    }
    final latest = await sync.latestPosition();
    var from = own?.position ?? RevisionPosition.start;
    if (from.records > latest.records || from.settings > latest.settings) {
      from = RevisionPosition.start;
    }
    final sending = {
      for (final change in open)
        SyncRecordRef(change.collection, change.wireId),
    };
    var unread = 0;
    for (final local in (await sync.changedSince(from)).records) {
      if (!_byKind.containsKey(local.kind)) continue;
      final state = await sync.recordFor(account, local);
      if (state != null &&
          sending.contains(SyncRecordRef(state.collection, state.wireId))) {
        continue;
      }
      unread++;
    }
    return SyncStatus(
      lastSuccessAt: own?.lastSuccessAt,
      lastFullCheckAt: own?.lastFullCheckAt,
      waiting: open.length,
      unread: unread,
      marks: marks,
    );
  });
}

final class _Ids<D> implements SyncIds<D> {
  _Ids(this.engine);
  final SyncEngine<D> engine;

  @override
  Future<String?> wireId(D records, SyncLocalRecord local) async =>
      engine._byKind[local.kind]?.wireIdOf(records, local.id);

  @override
  Future<SyncLocalRecord?> local(
    D records,
    SyncCollection collection,
    String wireId,
  ) async {
    final format = engine._byCollection[collection];
    final id = await format?.localIdFor(records, wireId);
    return id == null ? null : SyncLocalRecord(format!.localKind, id);
  }
}
