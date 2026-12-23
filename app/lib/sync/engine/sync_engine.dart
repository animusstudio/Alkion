// Flutter-free: dart: libraries only (sync engine plan E1).

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'body_format.dart';
import 'canonical_json.dart';
import 'clashes.dart';
import 'sync_api.dart';
import 'sync_storage.dart';

enum SyncCycleOutcome {
  /// The cycle ran to its end: session, push, feed and the checks that
  /// were due, or as far as one cycle reads ([SyncCycleResult.more]).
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
    this.more = false,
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

  /// The cycle left pages of the feed or of a listing unread, because one
  /// cycle reads only so many: the next cycle reads on from there, and a
  /// host may run it at once. While a first connection's listing is not
  /// read to its end, nothing is sent.
  final bool more;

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
  /// change yet: what an offline phone still has to send. Before a first
  /// connection it counts every record not settled with this server,
  /// whoever wrote it. Counted before the session says which collections
  /// travel.
  final int unread;
  final List<SyncMark> marks;
}

enum SyncRecordActionOutcome {
  done,

  /// The engine holds no such record.
  unknownRecord,

  /// Not now: the record has a change without an answer (run a cycle
  /// first), a cycle is running, or the record is in use (open in an
  /// editor, or part of a workout in progress). Nothing changed.
  pendingChange,

  /// Use the server's version: the server holds no such record.
  noServerRecord,

  /// Use the server's version: the server's copy cannot be applied now; it
  /// is kept aside.
  refused,

  /// Use mine or Keep: the record's current version replaced no value of
  /// the user's.
  nothingToUse,

  /// Use mine or Keep: the record, or what it lost, is no longer what was
  /// shown. Nothing changed.
  changedSinceShown,

  /// Use mine: another live record holds the day of the weigh-in or the
  /// muscle of the goal. Nothing changed.
  placeTaken,

  /// The server could not be reached or refused; nothing changed.
  failed,
}

/// A listing did not end within the pages one cycle reads.
final class _Unfinished implements Exception {
  const _Unfinished();
}

/// The listings a full check has read so far, kept between cycles while
/// one cycle's pages do not reach their end.
final class _Listing {
  _Listing(this.epoch, this.startedAt);
  final String epoch;
  final DateTime startedAt;

  /// The collections listed to their end.
  final done = <SyncCollection, Map<String, SyncListingEntry>>{};

  /// The collection being listed, what was read of it, and its next page.
  SyncCollection? collection;
  var entries = <String, SyncListingEntry>{};
  var seen = <String>{};
  String? page;

  void start(SyncCollection? next) {
    collection = next;
    entries = {};
    seen = {};
    page = null;
  }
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

  /// Pages were left for the next cycle.
  bool more = false;
  int listingPages = 0;

  /// A `duplicate` answer came in this cycle.
  bool duplicates = false;

  /// Records whose change the server keeps refusing without rejecting it:
  /// held for the rest of the cycle, with what references them, and tried
  /// again in the next ([SyncEngine._pushBatch]).
  final stalled = <SyncRecordRef>{};

  /// Records to fetch again once the changes are out ([SyncEngine._settle]).
  final recheck = <SyncRecordRef>{};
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
    this.retryMalformed = false,
    this.feedPagesPerCycle = 200,
    this.listingPagesPerCycle = 200,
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

  /// The most pages one cycle reads from the feed, and from the listings of
  /// a full check: a server with more leaves the rest to the next cycle
  /// ([SyncCycleResult.more]), so no cycle runs without an end.
  final int feedPagesPerCycle;
  final int listingPagesPerCycle;

  /// Whether this engine's first cycle tries the server copies kept aside
  /// as malformed again. A host sets it for the first engine after an app
  /// update, whose formats may read what the earlier ones refused;
  /// otherwise such a copy waits for another version of its record.
  final bool retryMalformed;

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
  _Listing? _listing;

  /// Send everything again was asked while a cycle ran.
  bool _sendAgain = false;

  /// What a format could not apply or read without an error. Such a record
  /// is kept aside (or not sent) for the life of this engine, so one bad
  /// record never stops a page. A new engine reads a local record again;
  /// a server copy kept aside as malformed waits for another version of
  /// its record or for a full check ([_retryKeptAside]). A failed
  /// rehearsal ([_heldIn]) condemns nothing: it is only not asked again.
  final _unappliable = <String>{};
  final _unreadable = <SyncLocalRecord>{};
  final _unrehearsable = <String>{};
  String? _faultRecord;
  String? _faultRehearsal;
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
      if (_sendAgain) await _resetForSendingAgain();
      await _cycle(run, fullCheck);
      _firstCycle = false;
      return await _result(run, SyncCycleOutcome.completed);
    } on _Unfinished {
      // A first connection's listing goes on in the next cycle.
      run.more = true;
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
          SyncApiFailureKind.refused ||
          SyncApiFailureKind.notSent ||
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
    more: run.more,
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
  /// A failure of the store itself ([SyncStorage.isStoreFailure]) is no
  /// record's fault, wherever it surfaced: it ends the cycle and nothing is
  /// set aside or marked.
  Future<_Step> _step(_Run run, Future<void> Function(_Step step) body) async {
    while (true) {
      _faultRecord = null;
      _faultRehearsal = null;
      _faultLocal = null;
      final step = _Step();
      try {
        await body(step);
        run.add(step);
        if (step.records.isNotEmpty && !_applied.isClosed) {
          _applied.add(List.unmodifiable(step.records));
        }
        return step;
      } catch (error) {
        if (storage.isStoreFailure(error)) rethrow;
        final record = _faultRecord, local = _faultLocal;
        final rehearsal = _faultRehearsal;
        final fresh =
            (rehearsal != null && _unrehearsable.add(rehearsal)) ||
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
    _useSession(run, session);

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
    if (run.recheck.isNotEmpty) await _fetch(run, run.recheck.toList());
    await _feed(run);

    if (!checkedAll) {
      final last = (await storage.read(
        (sync) => sync.account(account),
      ))!.lastFullCheckAt;
      final now = _now();
      // A check whose listing an earlier cycle left unread goes on.
      if (askedFullCheck ||
          _listing != null ||
          last == null ||
          !now.isBefore(last.add(fullCheckEvery))) {
        try {
          await _fullCheck(run, run.usable.keys.toSet());
          await storage.transaction((sync, _) async {
            final stored = (await sync.account(account))!;
            await sync.putAccount(stored.copyWith(lastFullCheckAt: now));
          });
          run.fullCheck = true;
        } on _Unfinished {
          // The next cycle reads the listing on.
          run.more = true;
        }
      }
    }

    await _retryKeptAside(run);
    await _hideDuplicates(run);

    // A cycle that left pages unread is not a success yet: the next one
    // reads on.
    if (run.more) return;
    final at = _now();
    await storage.transaction((sync, _) async {
      final stored = (await sync.account(account))!;
      await sync.putAccount(stored.copyWith(lastSuccessAt: at));
    });
  }

  /// Takes what a session document says for the rest of the cycle: the
  /// limits and which collections travel.
  void _useSession(_Run run, SyncSessionInfo session) {
    if (session.accountId != account.accountId) {
      throw const _Paused(SyncPauseReason.otherAccount);
    }
    run.session = session;
    run.usable = {
      for (final entry in session.collections.entries)
        if (_byCollection.containsKey(entry.key)) entry.key: entry.value,
    };
  }

  /// After a 413: reads the session again, once per cycle, for the limits
  /// that hold now (protocol 12). The session may also name fewer
  /// collections, or one as read-only: the rest of the cycle leaves those
  /// alone, and the narrower set is recorded, so that a collection coming
  /// back is listed and compared like a new one (the feed moved on past its
  /// records meanwhile). A collection the session newly names waits for the
  /// next cycle, which starts with its listing.
  Future<void> _rereadSession(_Run run) async {
    run.limitsReread = true;
    final session = await _call(api.session);
    if (session.epoch != run.epoch) {
      throw SyncApiFailure(
        SyncApiFailureKind.epochMismatch,
        epoch: session.epoch,
      );
    }
    final before = run.usable;
    _useSession(run, session);
    final now = run.usable;
    Map<SyncCollection, bool> narrowed(Map<SyncCollection, bool> known) => {
      for (final entry in known.entries)
        if (now.containsKey(entry.key))
          entry.key: entry.value && now[entry.key]!,
    };
    run.usable = narrowed(before);
    await storage.transaction((sync, _) async {
      final stored = await sync.account(account);
      final known = stored?.collections;
      if (stored == null || known == null) return;
      final next = narrowed(known);
      if (next.length == known.length &&
          next.entries.every((entry) => known[entry.key] == entry.value)) {
        return;
      }
      await sync.putAccount(stored.copyWith(collections: next));
    });
  }

  // ---------------------------------------------------------------- epoch

  /// The epoch changed (protocol 11): the cursor and every last-seen
  /// version are forgotten, unanswered changes are retired (they stay in
  /// the history) and the next cycle is a first connection, which sends
  /// their records again as new changes. The server copies kept aside go
  /// too: their versions name the old epoch's records, and a server may use
  /// the same version text again for other content; the first connection
  /// fetches what the server holds now. For the same reason the records a
  /// format failed on are tried again. No record and no local revision is
  /// deleted.
  Future<SyncAccountState> _forgetEpoch(
    SyncStorageWriter sync,
    SyncAccountState own,
    String? epoch,
  ) async {
    final at = _now();
    _unappliable.clear();
    for (final change in await sync.changes(account, states: _unanswered)) {
      await sync.retire(change.changeId, at);
    }
    for (final copy in await sync.keptAside(account)) {
      await sync.dropKeptAside(account, copy.collection, copy.wireId);
    }
    for (final state in await sync.records(account)) {
      if (state.serverVersion == null &&
          state.settled == null &&
          state.matched == null &&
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
          matched: null,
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
  /// state. What another server or account wrote since is the phone's own
  /// data for this one, and counts like an edit. [enumerate] names
  /// collections whose every local record is looked at, whoever wrote it:
  /// on a first connection, and when a collection newly appears.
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
      final changed = await sync.changedSince(account, from);
      final records = <SyncLocalRecord>{...changed.records};
      if (enumerate.isNotEmpty) {
        final kinds = {for (final c in enumerate) _byCollection[c]!.localKind};
        records.addAll(
          (await sync.everyRecord()).where((r) => kinds.contains(r.kind)),
        );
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
    final base = state?.serverVersion;
    final baseDeleted = base == null ? null : state?.serverDeleted ?? false;
    // Without a base, the server's copy that waits aside is all the phone
    // knows of the server's record.
    SyncWireRecord? waiting;
    if (base == null) {
      final kept = await sync.keptAsideCopy(account, collection, wireId);
      waiting = kept == null ? null : _keptRecord(kept);
    }
    // The phone holds only an earlier copy of that record and nothing of
    // its own: there is nothing to send, and the copy applies when it can
    // ([_incoming]).
    if (waiting != null &&
        await _earlierCopy(
          sync,
          local,
          collection,
          waiting,
          built,
          run.epoch,
        )) {
      return;
    }
    // A record deleted here that the server holds live, never met under
    // this server and account, sends nothing: no delete comes out of a
    // first connection (protocol 15). The server's live copy applies when
    // it can ([_incoming]); until then it waits aside.
    if (base == null && built.deleted && waiting != null && !waiting.deleted) {
      return;
    }
    // A record the server holds deleted is revived with `restore`, never
    // `put` (protocol 8.1). Without a base that is a first connection, or
    // the one after an epoch change, which met the record deleted on the
    // server while it is live here: no delete comes out of a first
    // connection (protocol 15).
    final revive =
        baseDeleted == true ||
        (base == null && !built.deleted && waiting?.deleted == true);
    // What the user has not edited since a server record wrote it is that
    // record, whichever server it came from, and keeps its edit time: the
    // time it was written here would make an old copy look like the latest
    // edit to another server.
    final editedAt =
        (await sync.serverCopyOf(local))?.editedAt ?? built.editedAt;
    final changeId = _newChangeId();
    final bytes = await _reading(
      local,
      () async => canonicalJsonBytes({
        'change_id': changeId,
        'collection': collection.name,
        'id': wireId,
        'base_version': base,
        'edited_at': _instant(editedAt),
        'kind': built.deleted
            ? 'delete'
            : revive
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
        baseVersion: base,
        baseDeleted: baseDeleted,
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

  /// The records [change] references; a format that fails here names none.
  List<SyncRecordRef> _referencesOf(FrozenChange change) {
    try {
      return _byCollection[change.collection]?.referencesOf(_bodyOf(change)) ??
          const [];
    } catch (_) {
      return const [];
    }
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
        final ref = SyncRecordRef(change.collection, change.wireId);
        if (run.stalled.contains(ref)) continue;
        if (unknown.contains(ref)) {
          blocked++;
        } else {
          sendable.add(change);
        }
      }
      run.heldBack = blocked + run.stalled.length;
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
            for (final ref in _referencesOf(change)) {
              final state = await sync.record(
                account,
                ref.collection,
                ref.wireId,
              );
              if (held.contains(ref) ||
                  run.stalled.contains(ref) ||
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
      run.heldBack = held.length + blocked + run.stalled.length;
      if (sent == 0) return;
    }
  }

  /// Splits [changes] into requests within the limits and sends them. The
  /// limits are those of the session now: a change frozen under a larger
  /// limit, or one that fits no request on its own, is not sent and is
  /// marked rejected `too_large` (protocol 8.5), until the record is edited.
  /// Only a change that never went out is refused here. One that was sent
  /// before may already be stored on the server: it goes again with the
  /// same bytes, and the server's answer settles it.
  Future<int> _send(_Run run, List<FrozenChange> changes) async {
    // `{"changes":[` + `]}`, and one comma between two changes.
    const overhead = 14;
    final maxBytes = min(run.limits.maxRequestBytes, api.maxRequestBytes);
    var sent = 0;
    var batch = <FrozenChange>[];
    var size = overhead;
    for (final change in changes) {
      // The session read again may name fewer collections.
      if (run.usable[change.collection] != true) continue;
      if (change.state == SyncChangeState.waiting &&
          (change.bytes.length > run.limits.maxChangeBytes ||
              overhead + change.bytes.length > maxBytes)) {
        await _settleLocally(run, change, 'too_large');
        continue;
      }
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
        // 400 on its own is rejected `invalid_body` (protocol 8.5). Only a
        // 400 says that of a change.
        if (alone) return _settleLocally(run, live.single, 'invalid_body');
        var sent = 0;
        for (final change in live) {
          sent += await _pushBatch(run, [change]);
        }
        return sent;
      }
      if (failure.kind == SyncApiFailureKind.refused) {
        // Another 4xx rejects nothing: one request each finds the change
        // it is about, and that one waits for the next cycle while the
        // others and the feed go on.
        if (alone) return _stall(run, live.single);
        return _singly(run, live, failure);
      }
      if (failure.kind == SyncApiFailureKind.tooLarge) {
        // 413: read the session again and send less (protocol 12).
        if (!run.limitsReread) {
          await _rereadSession(run);
          return _send(run, live);
        }
        if (alone) {
          // Only a change that never went out before this cycle is refused
          // here ([_send]): one sent earlier may be stored on the server,
          // so it stays sent and waits for the next cycle.
          if (live.single.state != SyncChangeState.waiting) {
            return _stall(run, live.single);
          }
          return _settleLocally(run, live.single, 'too_large');
        }
        return _singly(run, live, failure);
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

  /// How many changes of a refused request, sent alone and refused again
  /// with none answered before them, show that the server takes no change.
  static const _refusedInARow = 3;

  /// Sends the changes of a request the server refused without rejecting
  /// any ([refusal]) one request each, so that the one it is about is held
  /// ([_stall]) and the others go out. When the first of them
  /// ([_refusedInARow], or all of fewer) are each refused alone as well and
  /// none was answered, the refusal is about no change: the server takes
  /// none (an account that may not write). The cycle then ends with that
  /// refusal and its message, and no further request is sent.
  Future<int> _singly(
    _Run run,
    List<FrozenChange> live,
    SyncApiFailure refusal,
  ) async {
    final limit = min(_refusedInARow, live.length);
    var sent = 0, held = 0;
    var answered = false;
    for (final change in live) {
      final before = run.stalled.length;
      sent += await _pushBatch(run, [change]);
      if (run.stalled.length == before) {
        answered = true;
      } else if (!answered && ++held >= limit) {
        throw refusal;
      }
    }
    return sent;
  }

  /// Holds [change] for the rest of the cycle: the server refused it
  /// without rejecting it, so it stays as it is, counts as held back, and
  /// goes again in the next cycle.
  int _stall(_Run run, FrozenChange change) {
    run.stalled.add(SyncRecordRef(change.collection, change.wireId));
    return 0;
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
          matched: heldWith(
            state.matched,
            await _ownAmong(sync, local, change.localRevisions),
          ),
          rejection: null,
          missingSince: null,
        );
        // The server now holds this phone's state: an older copy kept
        // aside is behind it. A copy of another version may also be ahead
        // of it (the answer of a change sent again is the first one, with
        // the record as it was then), and the feed is past it: the record
        // is fetched again after the push.
        if (kept != null) {
          await sync.dropKeptAside(account, collection, wireId);
          if (kept.serverVersion != record.version) {
            run.recheck.add(SyncRecordRef(collection, wireId));
          }
        }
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
            serverDeleted: _baseDeleted(change, state),
            matched: heldWith(
              state.matched,
              await _heldIn(sync, records, format, record, local, run.epoch),
            ),
            rejection: null,
            missingSince: null,
          );
        } else {
          final outcome = await _apply(
            sync,
            records,
            format,
            record,
            local,
            run.epoch,
          );
          if (outcome is SyncApplied) {
            final now = SyncLocalRecord(format.localKind, outcome.localId);
            final standing = await sync.revisionsOf(now);
            state = state.copyWith(
              local: now,
              serverVersion: record.version,
              serverDeleted: record.deleted,
              settled: standing,
              settledAt: at,
              matched: heldWith(
                state.matched,
                await _ownAmong(sync, now, standing),
              ),
              rejection: null,
              missingSince: null,
            );
            if (kept != null) {
              await sync.dropKeptAside(account, collection, wireId);
              if (kept.serverVersion != record.version) {
                run.recheck.add(SyncRecordRef(collection, wireId));
              }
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
              serverDeleted: _baseDeleted(change, state),
              settled: change.localRevisions,
              settledAt: at,
              matched: heldWith(
                state.matched,
                await _heldIn(sync, records, format, record, local, run.epoch),
              ),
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
        // The copy is hidden once the record the server named is on the
        // phone ([_hideDuplicates]).
        if (reason == 'duplicate') run.duplicates = true;
      default:
        throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
    }
    await sync.putRecord(account, state);
    if (edited && local != null) {
      await _maybeFreeze(run, step, sync, records, local);
    }
  }

  /// Those of [revisions], revisions of [local], that are the user's own:
  /// what the server is known to hold, or to have left standing, when the
  /// record settles ([SyncRecordState.matched]).
  static Future<List<LocalRevision>> _ownAmong(
    SyncStorageReader sync,
    SyncLocalRecord? local,
    List<LocalRevision> revisions,
  ) async {
    if (local == null) return const [];
    final newest = {
      for (final own in await sync.ownRevisionsOf(local))
        (own.kind, own.id): own.revision,
    };
    final own = <LocalRevision>[];
    for (final revision in revisions) {
      final latest = newest[(revision.kind, revision.id)];
      // Past the user's newest it is a server's; before it (edited since
      // the change was frozen) the history says whose it is.
      if (latest == null || latest < revision.revision) continue;
      if (latest == revision.revision || await _isOwn(sync, revision)) {
        own.add(revision);
      }
    }
    return own;
  }

  /// The user's own revisions that [record], a version the server held but
  /// this phone does not adopt now, holds: those its format would not write
  /// over, or only with what they say already (a value saved again since the
  /// change was sent). A row the server had replaced is not among them,
  /// so its loss still shows once a version is adopted. Everything written
  /// to find out is taken back. Empty when the format cannot apply the
  /// record at all (a body it does not know, a record it names that is not
  /// here yet).
  Future<List<LocalRevision>> _heldIn(
    SyncStorageWriter sync,
    D records,
    SyncBodyFormat<D> format,
    SyncWireRecord record,
    SyncLocalRecord? local,
    String? epoch,
  ) async {
    final key = _faultKey(record);
    if (local == null ||
        _unappliable.contains(key) ||
        _unrehearsable.contains(key)) {
      return const [];
    }
    try {
      return await sync.rehearse(() async {
        final before = await sync.revisionsOf(local);
        final outcome = await _write(
          sync,
          records,
          format,
          record,
          local,
          epoch,
          rehearsal: true,
        );
        if (outcome is! SyncApplied || outcome.localId != local.id) {
          return const <LocalRevision>[];
        }
        final after = {
          for (final row in await sync.revisionsOf(local))
            (row.kind, row.id): row,
        };
        final held = <LocalRevision>[];
        for (final row in before) {
          final now = after[(row.kind, row.id)];
          if (now == null) continue;
          if (now != row) {
            final mine = await sync.contentOf(row);
            final theirs = await sync.contentOf(now);
            if (mine == null || theirs == null || !sameContent(theirs, mine)) {
              continue;
            }
          }
          held.add(row);
        }
        return _ownAmong(sync, local, held);
      });
    } catch (_) {
      // The step runs again without asking; the record itself is not at
      // fault until it is applied.
      _faultRehearsal = key;
      rethrow;
    }
  }

  static Future<bool> _isOwn(
    SyncStorageReader sync,
    LocalRevision revision,
  ) async => revision.kind == 'setting'
      ? (await sync.settingHistory(
          revision.id,
        )).any((h) => h.position == revision.revision && h.origin != 'server')
      : await sync.originOf(revision) == null;

  /// Whether the server held the base of [change] deleted: the two are one
  /// fact and are written back together. A change frozen without the flag
  /// keeps what the record's state says.
  static bool? _baseDeleted(FrozenChange change, SyncRecordState state) =>
      change.baseVersion == null
      ? null
      : change.baseDeleted ?? state.serverDeleted ?? false;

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
    String? epoch,
  ) async {
    if (local != null && _isBusy(local)) {
      return const SyncApplyRefused.localWork();
    }
    if (_unappliable.contains(_faultKey(record))) {
      return const SyncApplyRefused.malformed();
    }
    try {
      return await _write(sync, records, format, record, local, epoch);
    } catch (_) {
      _faultRecord = _faultKey(record);
      rethrow;
    }
  }

  Future<SyncApplyResult> _write(
    SyncStorageWriter sync,
    D records,
    SyncBodyFormat<D> format,
    SyncWireRecord record,
    SyncLocalRecord? local,
    String? epoch, {
    bool rehearsal = false,
  }) => sync.asServerRecord(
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
        rehearsal: rehearsal,
      ),
      localId: local?.id,
    ),
    editedAt: DateTime.tryParse(record.editedAt),
    epoch: epoch,
  );

  /// The local record that speaks for [record]'s wire ID. An error of the
  /// format there names the record, like one in [_apply], so the step runs
  /// again without it and the page goes on.
  Future<SyncLocalRecord?> _localFor(
    D records,
    SyncBodyFormat<D> format,
    SyncWireRecord record,
  ) async {
    try {
      final id = await format.localIdFor(records, record.id);
      return id == null ? null : SyncLocalRecord(format.localKind, id);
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
    var state = await sync.record(account, collection, wireId);
    final kept = await sync.keptAsideCopy(account, collection, wireId);
    final keptThis = kept != null && kept.serverVersion == record.version;
    if (keptThis && !retry) return;
    if (state?.serverVersion == record.version && !keptThis) return;

    // A record whose change has no answer yet keeps its local state until
    // the answer settles it, whichever local record speaks for it now.
    if (await sync.openChange(account, collection, wireId) != null) {
      await _keepAside(step, sync, record, _asideReason(format, record), kept);
      return;
    }
    // A record a format failed on is kept aside before any format is asked
    // about it again.
    if (_unappliable.contains(_faultKey(record))) {
      await _keepAside(step, sync, record, KeptAsideReason.malformedBody, kept);
      return;
    }
    final local = await _localFor(records, format, record);
    if (kept != null && !keptThis && state != null) {
      // The copy that waited goes: what it held of the user's, which could
      // not be told while a record it names was missing, is noted first.
      final waited = _keptRecord(kept);
      final held = waited == null
          ? const <LocalRevision>[]
          : await _heldIn(sync, records, format, waited, local, run.epoch);
      if (held.isNotEmpty) {
        state = state.copyWith(matched: heldWith(state.matched, held));
        await sync.putRecord(account, state);
      }
    }
    if (local != null) {
      final current = await sync.revisionsOf(local);
      // A local record without any revision holds no local work.
      var settled =
          current.isEmpty ||
          (state != null &&
              state.local == local &&
              _same(current, state.settled));
      if (!settled &&
          (state == null || state.local != local || state.settled == null)) {
        // Never met before under this server and account.
        final built = _unreadable.contains(local)
            ? null
            : await _reading(
                local,
                () => format.read(records, sync, _ids, local.id),
              );
        if (built != null && _sameContent(format, built, record)) {
          // The same content under the same ID is the same record, and
          // nothing is sent or written (protocol 15).
          await sync.putRecord(
            account,
            (state ?? SyncRecordState(collection: collection, wireId: wireId))
                .copyWith(
                  local: local,
                  serverVersion: record.version,
                  serverDeleted: record.deleted,
                  settled: current,
                  settledAt: _now(),
                  // Both sides agree on this, whoever wrote it: nothing it
                  // replaced is lost here, and it is what a later value of
                  // the user's is compared with.
                  matched: heldWith(state?.matched, current),
                  rejection: null,
                  missingSince: null,
                ),
          );
          if (kept != null) {
            await sync.dropKeptAside(account, collection, wireId);
          }
          return;
        }
        // The result of a first meeting is the union (protocol 15): a
        // record deleted here takes the server's live one, and the deleted
        // state stays in the phone's history. Otherwise only an earlier
        // copy of the server's own record is replaced.
        settled =
            (built != null && built.deleted && !record.deleted) ||
            await _earlierCopy(
              sync,
              local,
              collection,
              record,
              built,
              run.epoch,
            );
      }
      if (!settled) {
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
    final outcome = await _apply(
      sync,
      records,
      format,
      record,
      local,
      run.epoch,
    );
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
    final standing = await sync.revisionsOf(now);
    await sync.putRecord(
      account,
      (state ?? SyncRecordState(collection: collection, wireId: wireId))
          .copyWith(
            local: now,
            serverVersion: record.version,
            serverDeleted: record.deleted,
            settled: standing,
            settledAt: _now(),
            matched: heldWith(
              state?.matched,
              await _ownAmong(sync, now, standing),
            ),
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

  /// Whether what the phone holds of [local], never met under this server
  /// and account, is only a copy of a server record with no edit of the
  /// user since, which [record] replaces like any download: what a restored
  /// backup holds of a record the server changed meanwhile.
  ///
  /// A record the server holds deleted never replaces a live copy here, in
  /// any epoch: no delete comes out of a first connection (protocol 15).
  /// The live copy stays the phone's data and is sent as `restore` for the
  /// server to decide.
  ///
  /// Otherwise a copy this same server and account wrote under the same ID
  /// in the epoch of this cycle is always replaced: within one epoch a
  /// server never goes back (protocol 11), so what it holds now is later
  /// than what it gave before, whatever the edit times say (a server may
  /// store the edit time of a change that arrived late). The phone holds no
  /// work of the user in that record.
  ///
  /// In another epoch, or for a copy applied before the epoch was recorded,
  /// the server may have gone back, so its record replaces the copy only
  /// when its edit time is not earlier; a copy from another server or
  /// account is never replaced so. In those cases the phone's copy stays
  /// the phone's data and is sent for the server to decide. A setting's
  /// history names no server and no epoch: its last server-written value
  /// counts as this server's and follows the edit times.
  Future<bool> _earlierCopy(
    SyncStorageReader sync,
    SyncLocalRecord local,
    SyncCollection collection,
    SyncWireRecord record,
    SyncLocalBody? built,
    String epoch,
  ) async {
    if (built == null) return false;
    if (record.deleted && !built.deleted) return false;
    final copy = await sync.serverCopyOf(local);
    if (copy == null) return false;
    final sameRecord =
        copy.account == account &&
        copy.collection == collection &&
        copy.wireId == record.id;
    if (sameRecord && copy.epoch == epoch) return true;
    if (!sameRecord && local.kind != SyncLocalKind.setting) return false;
    final mine = copy.editedAt;
    final theirs = DateTime.tryParse(record.editedAt);
    return mine != null && theirs != null && !theirs.isBefore(mine);
  }

  /// Whether the phone's record and the server's hold the same content, in
  /// the format's own terms ([SyncBodyComparison]): the sequence of
  /// a list that has no order does not count. Bodies that cannot be
  /// compared are not the same.
  static bool _sameContent<D>(
    SyncBodyFormat<D> format,
    SyncLocalBody built,
    SyncWireRecord record,
  ) {
    if (built.wireId != record.id || built.deleted != record.deleted) {
      return false;
    }
    try {
      return canonicalJson(comparableBody(format, built.body)) ==
          canonicalJson(comparableBody(format, record.body), strict: false);
    } catch (_) {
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
    var pages = 0;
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
      // The cursor is stored with each page: the next cycle reads on.
      if (++pages >= feedPagesPerCycle) {
        run.more = true;
        return;
      }
      cursor = page.cursor;
    }
  }

  // ------------------------------------------------------- the full check

  /// Lists [collection] to its end, from where an earlier cycle stopped
  /// ([progress]). One cycle reads [listingPagesPerCycle] pages of all its
  /// listings together; past that the listing waits for the next cycle.
  Future<Map<String, SyncListingEntry>> _list(
    _Run run,
    _Listing progress,
    SyncCollection collection,
  ) async {
    if (progress.collection != collection) progress.start(collection);
    var restarted = false;
    while (true) {
      try {
        while (true) {
          if (run.listingPages >= listingPagesPerCycle) {
            throw const _Unfinished();
          }
          run.listingPages++;
          final page = progress.page;
          final listing = await _call(
            () => api.listing(
              run.epoch,
              collection,
              page: page,
              limit: listingLimit,
            ),
          );
          for (final entry in listing.entries) {
            progress.entries[entry.id] = entry;
          }
          final next = listing.nextPage;
          if (next == null) {
            final entries = progress.entries;
            progress.start(null);
            return entries;
          }
          if (!progress.seen.add(next)) {
            throw const SyncApiFailure(SyncApiFailureKind.invalidResponse);
          }
          progress.page = next;
        }
      } on SyncApiFailure catch (failure) {
        // A page token the server no longer knows: list again from the
        // start (protocol 10.1).
        if (failure.kind != SyncApiFailureKind.invalidRequest ||
            progress.page == null ||
            restarted) {
          rethrow;
        }
        restarted = true;
        progress.start(collection);
      }
    }
  }

  /// Lists [collections] and fetches by ID every record whose listed
  /// version the phone does not hold (protocol 10): what the feed missed,
  /// and on a first connection everything the server has. A record the
  /// phone once synced and the listing no longer shows is kept and marked,
  /// never deleted (E10).
  Future<void> _fullCheck(_Run run, Set<SyncCollection> collections) async {
    // What an earlier cycle listed is used while it is of this epoch and
    // not older than the time between two checks.
    var progress = _listing;
    if (progress == null ||
        progress.epoch != run.epoch ||
        _now().difference(progress.startedAt).abs() > fullCheckEvery) {
      progress = _listing = _Listing(run.epoch, _now());
    }
    final listed = <SyncCollection, Map<String, SyncListingEntry>>{};
    try {
      for (final collection in SyncCollection.values) {
        if (collections.contains(collection)) {
          listed[collection] = progress.done[collection] ??= await _list(
            run,
            progress,
            collection,
          );
        }
      }
    } on _Unfinished {
      rethrow;
    } catch (_) {
      // A failed listing starts again.
      _listing = null;
      rethrow;
    }
    _listing = null;
    // What this phone settled since the listing began may not be in it.
    final since = progress.startedAt;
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
          final settledAt = state.settledAt;
          if (state.collection == collection &&
              state.serverVersion != null &&
              state.missingSince == null &&
              (settledAt == null || settledAt.isBefore(since)) &&
              !entries.containsKey(state.wireId)) {
            missing.add(SyncRecordRef(collection, state.wireId));
          }
        }
      }
      return (fetch: fetch, missing: missing, found: found);
    });

    await _fetch(run, plan.fetch);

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

  /// Fetches [refs] by ID within the limits and applies what comes back,
  /// each answer in one transaction.
  Future<void> _fetch(_Run run, List<SyncRecordRef> refs) async {
    var start = 0;
    var most = run.limits.maxFetch;
    while (start < refs.length) {
      final size = max(1, min(most, run.limits.maxFetch));
      // A server may allow any number of records per fetch; the request
      // body still has to fit the request limits. `{"records":[` + `]}`,
      // and per record `{"collection":"…","id":"…"}` with a comma.
      final maxBytes = min(run.limits.maxRequestBytes, api.maxRequestBytes);
      var end = start;
      var bytes = 14;
      while (end < refs.length && end - start < size) {
        final ref = refs[end];
        bytes += 26 + ref.collection.name.length + ref.wireId.length;
        if (bytes > maxBytes && end > start) break;
        end++;
      }
      final chunk = refs.sublist(start, end);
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
          await _rereadSession(run);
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
  }

  /// Tries the copies kept aside again: local work may have been answered,
  /// an editor closed or a referenced record arrived. The first cycle of an
  /// engine also tries the bodies it could not read in full, since a newer
  /// app may know them. A body kept aside as malformed is tried again only
  /// by a cycle that ran the full check (the daily one, Sync now, a first
  /// connection), or when the host asks ([retryMalformed]): the same values
  /// would mostly be refused again, and a refusal by the store costs a
  /// recovery of its connections each time. It also applies when the server
  /// sends another version of the record.
  Future<void> _retryKeptAside(_Run run) async {
    final malformed = run.fullCheck || (_firstCycle && retryMalformed);
    final reasons = {
      KeptAsideReason.localWork,
      KeptAsideReason.missingDependency,
      if (_firstCycle) KeptAsideReason.unknownBody,
      if (malformed) KeptAsideReason.malformedBody,
    };
    // What a format failed on earlier is asked of it again.
    if (malformed) _unappliable.clear();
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

  static String? _duplicateOf(SyncRejection rejection) {
    final detail = rejection.detail;
    if (rejection.reason != 'duplicate' || detail == null) return null;
    try {
      final members = jsonDecode(utf8.decode(detail));
      final other = members is Map ? members['duplicate_of'] : null;
      return other is String && isSyncWireId(other) ? other : null;
    } on FormatException {
      return null;
    }
  }

  /// After a `duplicate` answer the phone's copy is hidden in favour of the
  /// record the server named and keeps its history (protocol 8.4), but only
  /// once that record is on the phone and live: hidden earlier, the user
  /// would see neither while the other record waits aside. A copy edited
  /// since the answer, or in use, is left alone.
  Future<void> _hideDuplicates(_Run run) async {
    if (!run.duplicates && run.downloaded == 0 && !_firstCycle) return;
    final waiting = await storage.read(
      (sync) async => [
        for (final state in await sync.records(account))
          if (state.local != null &&
              state.rejection != null &&
              _duplicateOf(state.rejection!) != null)
            SyncRecordRef(state.collection, state.wireId),
      ],
    );
    if (waiting.isEmpty) return;
    await _step(
      run,
      (step) => storage.transaction((sync, records) async {
        for (final ref in waiting) {
          final format = _byCollection[ref.collection];
          final state = await sync.record(account, ref.collection, ref.wireId);
          final local = state?.local;
          final rejection = state?.rejection;
          if (format == null || local == null || rejection == null) continue;
          final other = _duplicateOf(rejection);
          final hideKey = 'hide/${ref.collection.name}/${ref.wireId}';
          if (other == null ||
              other == ref.wireId ||
              _isBusy(local) ||
              _unappliable.contains(hideKey) ||
              await sync.openChange(account, ref.collection, ref.wireId) !=
                  null) {
            continue;
          }
          // Not hidden yet and not edited since the answer.
          final rejected = await sync.change(rejection.changeId);
          final current = await sync.revisionsOf(local);
          if (rejected == null || !_same(current, rejected.localRevisions)) {
            continue;
          }
          final known = await sync.record(account, ref.collection, other);
          final version = known?.serverVersion;
          if (known?.local == null ||
              version == null ||
              known?.serverDeleted != false) {
            continue;
          }
          final at = _now();
          try {
            await sync.asServerRecord(
              account,
              ref.collection,
              other,
              version,
              at,
              () => format.hide(records, local.id),
            );
          } catch (_) {
            _faultRecord = hideKey;
            rethrow;
          }
          await sync.putRecord(
            account,
            state!.copyWith(
              settled: await sync.revisionsOf(local),
              settledAt: at,
            ),
          );
          step.records.add(
            SyncAppliedRecord(
              collection: ref.collection,
              wireId: ref.wireId,
              local: local,
              deleted: true,
            ),
          );
        }
      }),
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
  /// differently; records marked missing go out as new. It runs like a
  /// cycle ([useServerVersion]). While one runs nothing is written, since
  /// that cycle would end by recording its own first connection as done
  /// over it: the request is kept by this engine and done when its next
  /// cycle starts. Returns whether it was done at once.
  Future<bool> sendEverythingAgain() async {
    if (_running) {
      _sendAgain = true;
      return false;
    }
    // Taken before the first await, so no cycle can start in between.
    _running = true;
    try {
      await _resetForSendingAgain();
      return true;
    } finally {
      _running = false;
    }
  }

  Future<void> _resetForSendingAgain() async {
    await storage.transaction((sync, _) async {
      final own = await sync.account(account);
      if (own == null) return;
      for (final state in await sync.records(account)) {
        if (state.missingSince == null) continue;
        // A change that is out names its base and carries the record; its
        // answer settles it.
        if (await sync.openChange(account, state.collection, state.wireId) !=
            null) {
          continue;
        }
        await sync.putRecord(
          account,
          state.copyWith(
            serverVersion: null,
            serverDeleted: null,
            settled: null,
            settledAt: null,
            matched: null,
            missingSince: null,
          ),
        );
      }
      await sync.putAccount(own.copyWith(firstConnectionDone: false));
    });
    _sendAgain = false;
  }

  /// Use the server's version: replaces the local record with the server's
  /// current one (fetched now; the copy kept aside when the server cannot
  /// be reached), clears its rejection and keeps the replaced revision in
  /// the history, where [clashes] finds it. When the server no
  /// longer holds the record, or refuses to say, nothing is applied: an
  /// earlier copy is not the server's version now. It runs like a cycle:
  /// none starts while it runs, and it does nothing while one runs.
  Future<SyncRecordActionOutcome> useServerVersion(
    SyncCollection collection,
    String wireId,
  ) async {
    if (_running) return SyncRecordActionOutcome.pendingChange;
    // Taken before the first await, so no cycle can start in between.
    _running = true;
    _reauthorized = false;
    try {
      return await _useServerVersion(collection, wireId);
    } catch (_) {
      // The store or a format failed; the step wrote nothing.
      return SyncRecordActionOutcome.failed;
    } finally {
      _running = false;
    }
  }

  Future<SyncRecordActionOutcome> _useServerVersion(
    SyncCollection collection,
    String wireId,
  ) async {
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
    SyncWireRecord? fetched;
    final epoch = before.own!.epoch;
    if (epoch != null) {
      try {
        // Like a cycle's requests: after a 401 the sign-in is refreshed
        // once and the request sent again.
        final records = await _call(
          () => api.fetch(epoch, [SyncRecordRef(collection, wireId)]),
        );
        fetched = records
            .where((r) => r.collection == collection.name && r.id == wireId)
            .firstOrNull;
        // The server holds no such record now: the copy kept aside is of
        // an earlier time and is not applied in its place.
        if (fetched == null) return SyncRecordActionOutcome.noServerRecord;
      } on SyncApiFailure catch (failure) {
        // Only a server that cannot be reached leaves the copy kept aside
        // to use; any other answer is the server's refusal.
        if (failure.kind != SyncApiFailureKind.unreachable &&
            failure.kind != SyncApiFailureKind.retryLater) {
          return SyncRecordActionOutcome.failed;
        }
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
        final SyncApplyResult outcome;
        if (_unappliable.contains(_faultKey(record))) {
          outcome = const SyncApplyRefused.malformed();
        } else {
          final local = await _localFor(records, format, record);
          // Fetched under the stored epoch, or kept aside within it.
          outcome = await _apply(sync, records, format, record, local, epoch);
        }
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
        final standing = await sync.revisionsOf(now);
        await sync.putRecord(
          account,
          state.copyWith(
            local: now,
            serverVersion: record.version,
            serverDeleted: record.deleted,
            settled: standing,
            settledAt: _now(),
            matched: heldWith(
              state.matched,
              await _ownAmong(sync, now, standing),
            ),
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
    return SyncRecordActionOutcome.failed;
  }

  /// What the server's current versions replaced of the user's values
  /// ([recordClashes]), for every record that lost some. Local only.
  Future<List<SyncRecordClashes>> clashes() => storage.read((sync) async {
    final epoch = (await sync.account(account))?.epoch;
    if (epoch == null) return const [];
    return [
      for (final state in await sync.recordsWithReplacedRows(account, epoch))
        if (_byCollection.containsKey(state.collection))
          ?await recordClashes(sync, account, epoch, state),
    ];
  });

  /// Use mine: writes the user's values in [shown], what the user was shown
  /// of this record ([clashes]), back as one new local edit. The next cycle
  /// sends it as a new change (as `restore` when the server holds the
  /// record deleted), and the server decides again. Every other row stays
  /// as it is. Null for [shown] means the user was shown nothing.
  Future<SyncRecordActionOutcome> useMine(
    SyncCollection collection,
    String wireId,
    SyncRecordClashes? shown,
  ) => _answerClashes(collection, wireId, shown, (format, clashes) async {
    final outcome = await format.returnRows(clashes.local.id, [
      for (final row in clashes.current)
        SyncRowReturn(
          row,
          clashes.returns[row],
          superset: clashes.supersetIds.containsKey(row)
              ? (id: clashes.supersetIds[row])
              : null,
        ),
    ]);
    return switch (outcome) {
      SyncReturnOutcome.done => SyncRecordActionOutcome.done,
      SyncReturnOutcome.changed => SyncRecordActionOutcome.changedSinceShown,
      SyncReturnOutcome.placeTaken => SyncRecordActionOutcome.placeTaken,
    };
  });

  /// Keep what's there now: the replaced values in [shown] need no mark any
  /// more ([SyncRecordState.matched]). Nothing of the record is written and
  /// nothing is sent.
  Future<SyncRecordActionOutcome> keepCurrent(
    SyncCollection collection,
    String wireId,
    SyncRecordClashes? shown,
  ) => _answerClashes(
    collection,
    wireId,
    shown,
    (format, clashes) => storage.transaction((sync, _) async {
      final state = await sync.record(account, collection, wireId);
      final now = state == null
          ? null
          : await recordClashes(
              sync,
              account,
              (await sync.account(account))?.epoch,
              state,
            );
      if (now == null || !now.sameAs(clashes)) {
        return SyncRecordActionOutcome.changedSinceShown;
      }
      await sync.putRecord(
        account,
        state!.copyWith(
          matched: heldWith(state.matched, [
            for (final MapEntry(key: row, value: to) in now.returns.entries)
              LocalRevision(row.kind, row.id, to),
          ]),
        ),
      );
      return SyncRecordActionOutcome.done;
    }),
  );

  /// Runs one answer to a record's clashes. It holds the cycle fence like
  /// [useServerVersion], so the version, the revisions held and the open
  /// changes stand still; it works the clashes out again and refuses when
  /// they are not the ones [shown]. A record in use (open in an editor,
  /// part of a workout in progress) is left alone: writing under it would
  /// make its own save fail.
  Future<SyncRecordActionOutcome> _answerClashes(
    SyncCollection collection,
    String wireId,
    SyncRecordClashes? shown,
    Future<SyncRecordActionOutcome> Function(
      SyncBodyFormat<D> format,
      SyncRecordClashes clashes,
    )
    answer,
  ) async {
    if (_running) return SyncRecordActionOutcome.pendingChange;
    // Taken before the first await, so no cycle can start in between.
    _running = true;
    try {
      final format = _byCollection[collection];
      final (state, now) = await storage.read((sync) async {
        final state = await sync.record(account, collection, wireId);
        final epoch = (await sync.account(account))?.epoch;
        return (
          state,
          state == null
              ? null
              : await recordClashes(sync, account, epoch, state),
        );
      });
      final local = state?.local;
      if (format == null || local == null) {
        return SyncRecordActionOutcome.unknownRecord;
      }
      if (_isBusy(local)) return SyncRecordActionOutcome.pendingChange;
      if (now == null && shown == null) {
        return SyncRecordActionOutcome.nothingToUse;
      }
      if (now == null || shown == null || !now.sameAs(shown)) {
        return SyncRecordActionOutcome.changedSinceShown;
      }
      return await answer(format, now);
    } catch (_) {
      // Nothing is half written: a return is one local action, Keep one
      // transaction.
      return SyncRecordActionOutcome.failed;
    } finally {
      _running = false;
    }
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
      final held = _referencesOf(change).any(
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
    // Before a first connection (a new server or account, a restored
    // profile, a new epoch, "Send everything again") every record is still
    // to be compared or sent, whoever wrote it; only what is settled with
    // this server is not.
    final first = own?.firstConnectionDone != true;
    var unread = 0;
    for (final local
        in first
            ? await sync.everyRecord()
            : (await sync.changedSince(account, from)).records) {
      if (!_byKind.containsKey(local.kind)) continue;
      final state = await sync.recordFor(account, local);
      if (state != null &&
          sending.contains(SyncRecordRef(state.collection, state.wireId))) {
        continue;
      }
      if (first &&
          state?.settled != null &&
          _same(await sync.revisionsOf(local), state!.settled)) {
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
