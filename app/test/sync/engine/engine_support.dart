import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart' show SchemaRegistry;
import 'package:alkion/store/sync_tables.dart';
import 'package:alkion/sync/adapters/http_sync_api.dart';
import 'package:alkion/sync/adapters/store_sync_storage.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/server_identity.dart';
import 'package:alkion/sync/core/transport.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:alkion/sync/engine/clashes.dart';
import 'package:alkion/sync/engine/sync_api.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:uuid/uuid.dart';

import '../../../tool/sync_reference/reference_server.dart';

// Sync engine plan C2: a small stand-in body format over real tables of a
// real store, and synthetic phones that sync with the in-process reference
// server. The stand-in says nothing about the real bodies (tasks C4, C5):
// it only gives the engine records with a wire ID, parts, references and
// refusals to work with.

const _uuid = Uuid();

const ex = SyncCollection.exercises;
const wo = SyncCollection.workouts;

String newId() => _uuid.v4();

/// The stand-in's derived wire ID of a muscle's record.
String wire(String muscle) => derivedSyncWireId('standin:$muscle');

/// Real time moves on, so the next edit is later to the millisecond.
Future<void> later() => Future<void>.delayed(const Duration(milliseconds: 5));

/// The stand-in bodies as another client would send them.
Map<String, Object?> targetBody(
  String muscle,
  int sets, {
  String? note,
  int version = 1,
}) => {
  'format': 'stand-in',
  'version': version,
  'muscle': muscle,
  'target_sets': sets,
  'binding': {'id': 'binding', 'note': note},
};

Map<String, Object?> logBody(
  String date, {
  String? exercise,
  String? a,
  String? b,
}) => {
  'format': 'stand-in',
  'version': 1,
  'date': date,
  'exercise_id': exercise,
  'sets': [
    if (a != null) {'id': 'a', 'value': a},
    if (b != null) {'id': 'b', 'value': b},
  ],
};

/// The time a stored row revision was written: the stand-in's edit time.
Future<DateTime> _revisionTime(
  LocalRead tx,
  String kind,
  String id,
  int revision,
) async => DateTime.parse(
  (await tx.get(
        'SELECT created_at FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
        [tx.profileId, kind, id, revision],
      ))['created_at']
      as String,
);

/// One local edit as a user makes it: a local action through the store's
/// normal path, with its journal row. Returns the new revision.
Future<int> localWrite(
  LocalStore store,
  RecordKind kind,
  String id,
  Map<String, Object?> fields, {
  bool deleted = false,
}) async {
  final ref = LocalRef(store.profileId, kind, id);
  final row = await store.readTransaction((tx) => tx.record(ref));
  final base = row?['revision'] as int? ?? 0;
  final wasDeleted = row?['deleted'] == 1;
  final target = kind == RecordKind.muscleTarget;
  final action = deleted
      ? (target
            ? LocalActionKind.targetDelete
            : LocalActionKind.bodyweightDelete)
      : wasDeleted
      ? (target
            ? LocalActionKind.targetRestore
            : LocalActionKind.bodyweightRestore)
      : target
      ? LocalActionKind.targetSet
      : base == 0
      ? LocalActionKind.bodyweightRecord
      : LocalActionKind.bodyweightEdit;
  var revision = 0;
  await store.apply(
    LocalAction(
      operationId: _uuid.v4(),
      target: ref,
      action: action,
      baseLocalRevision: base,
      createdAt: OperationInstant.now(),
      input: {'fields': fields, 'deleted': deleted},
    ),
    (tx) async {
      final old = row == null ? <String, Object?>{} : projectionFields(row);
      revision = await putDomain(tx, ref, {
        ...old,
        ...fields,
      }, deleted: deleted);
      return {'revision': revision};
    },
  );
  return revision;
}

/// Shared by the two record stand-ins: one stored row is one record.
abstract base class _RowFormat
    implements SyncBodyFormat<LocalTransaction>, SyncBodyComparison {
  _RowFormat(this.store, {required this.collection, required this.derived});
  final LocalStore store;
  @override
  final SyncCollection collection;

  /// Whether the wire ID is derived from [_keyOf] (protocol 6.7) or is the
  /// local ID.
  final bool derived;

  /// Wire IDs whose apply throws: a format that fails on one record.
  final failApply = <String>{};

  /// Local IDs whose read throws.
  final failRead = <String>{};

  /// Wire IDs whose apply makes the database abort a statement: a failure
  /// of the store, not of the record.
  final failStore = <String>{};

  /// Wire IDs whose apply writes a value a table's constraint refuses: a
  /// body that passed the format's check and does not fit the tables.
  final failConstraint = <String>{};

  /// Wire IDs the format fails to find a local record for.
  final failLocate = <String>{};

  /// Called with the wire ID of every record the engine asks to apply.
  void Function(String wireId)? onApply;

  /// Wire IDs no local record speaks for now, whatever the store holds.
  final unspoken = <String>{};

  /// A member of the body that is a list without an order: its entries are
  /// compared by ID.
  String? unordered;

  @override
  Map<String, Object?> comparable(Map<String, Object?> body) {
    final list = body[unordered];
    if (unordered == null || list is! List) return body;
    return {
      ...body,
      unordered!: [
        ...list,
      ]..sort((x, y) => '${(x as Map)['id']}'.compareTo('${(y as Map)['id']}')),
    };
  }

  RecordKind get _kind;
  String get _table;
  String get _keyColumn;
  String get _kindName => _kind.name;

  LocalRef _ref(LocalRead tx, String id) => LocalRef(tx.profileId, _kind, id);
  String _wireIdOf(Map<String, dynamic> row) => derived
      ? derivedSyncWireId('standin:${row[_keyColumn]}')
      : row['id'] as String;

  /// The local record that speaks for a derived ID: the live one,
  /// otherwise the one written last.
  Future<String?> _speaker(LocalRead tx, Object? key) async =>
      (await tx.getOptional(
            'SELECT id FROM $_table WHERE profile_id=? AND $_keyColumn=? ORDER BY deleted,rowid DESC LIMIT 1',
            [tx.profileId, key],
          ))?['id']
          as String?;

  @override
  Future<String?> wireIdOf(LocalTransaction tx, String localId) async {
    final row = await tx.record(_ref(tx, localId));
    // A key that starts with "local-" stands for what is never synced.
    if (row == null || '${row[_keyColumn]}'.startsWith('local-')) return null;
    return _wireIdOf(row);
  }

  @override
  Future<String?> localIdFor(LocalTransaction tx, String wireId) async {
    if (failLocate.contains(wireId)) throw StateError('stand-in fault');
    if (unspoken.contains(wireId)) return null;
    if (!derived) {
      return (await tx.record(_ref(tx, wireId))) == null ? null : wireId;
    }
    for (final row in await tx.getAll(
      'SELECT id,$_keyColumn FROM $_table WHERE profile_id=? ORDER BY deleted,rowid DESC',
      [tx.profileId],
    )) {
      if (_wireIdOf(row) == wireId) return row['id'] as String;
    }
    return null;
  }

  Future<Map<String, Object?>> _body(
    LocalTransaction tx,
    SyncIds<LocalTransaction> ids,
    Map<String, dynamic> row,
  );

  @override
  Future<SyncLocalBody?> read(
    LocalTransaction tx,
    SyncStorageReader sync,
    SyncIds<LocalTransaction> ids,
    String localId,
  ) async {
    if (failRead.contains(localId)) throw StateError('unreadable stand-in');
    final row = await tx.record(_ref(tx, localId));
    if (row == null || await wireIdOf(tx, localId) == null) return null;
    if (derived && await _speaker(tx, row[_keyColumn]) != localId) return null;
    return SyncLocalBody(
      wireId: _wireIdOf(row),
      body: await _body(tx, ids, row),
      deleted: row['deleted'] == 1,
      editedAt: await _revisionTime(
        tx,
        _kindName,
        localId,
        row['revision'] as int,
      ),
    );
  }

  /// The row's fields for [body], or a refusal.
  Future<Object> _fields(
    LocalTransaction tx,
    SyncIds<LocalTransaction> ids,
    Map<String, Object?> body,
    Map<String, dynamic>? old,
    SyncIncomingRecord record,
  );

  /// The members a body of this format may have, and whether those it has
  /// are well-formed.
  Set<String> get _members;
  SyncApplyRefused? _checkMembers(Map<String, Object?> body);

  /// Strict, as the contract asks: a member the stand-in does not know
  /// refuses the whole body (protocol 7.8).
  @override
  SyncApplyRefused? check(Map<String, Object?> body) {
    if (body['format'] != 'stand-in' || body['version'] is! int) {
      return const SyncApplyRefused.malformed();
    }
    if (body['version'] != 1) return const SyncApplyRefused.unknownVersion();
    final refusal = _checkMembers(body);
    if (refusal != null) return refusal;
    return body.keys.every({'format', 'version', ..._members}.contains)
        ? null
        : const SyncApplyRefused.unknownMembers();
  }

  @override
  Future<SyncApplyResult> apply(
    LocalTransaction tx,
    SyncStorageWriter sync,
    SyncIds<LocalTransaction> ids,
    SyncIncomingRecord record, {
    String? localId,
  }) async {
    onApply?.call(record.wireId);
    if (failApply.contains(record.wireId)) throw StateError('stand-in fault');
    if (failStore.contains(record.wireId)) {
      await tx.execute('INSERT INTO no_such_table VALUES(1)');
    }
    if (failConstraint.contains(record.wireId)) {
      // A setting revision's position starts at one.
      await tx.execute(
        'INSERT INTO sync_setting_revisions(profile_id,position,setting_key,'
        "value_json,edited_at,origin) VALUES(?,0,'mode','1',"
        "'2026-12-21T10:00:00.000Z','local')",
        [tx.profileId],
      );
    }
    final body = record.body;
    final refusal = check(body);
    if (refusal != null) return refusal;
    final old = localId == null ? null : await tx.record(_ref(tx, localId));
    final fields = await _fields(tx, ids, body, old, record);
    if (fields is SyncApplyRefused) return fields;
    final id = localId ?? (derived ? _uuid.v4() : record.wireId);
    await putDomain(
      tx,
      _ref(tx, id),
      fields as Map<String, Object?>,
      deleted: record.deleted,
    );
    return SyncApplied(id);
  }

  @override
  Future<void> hide(LocalTransaction tx, String localId) async {
    final row = (await tx.record(_ref(tx, localId)))!;
    await putDomain(
      tx,
      _ref(tx, localId),
      projectionFields(row),
      deleted: true,
    );
  }

  @override
  Future<SyncReturnOutcome> returnRows(
    String localId,
    List<SyncRowReturn> rows,
  ) async {
    final SyncRowReturn(:row, :to) = rows.single;
    final history = await store.get(
      'SELECT payload_bytes,deleted FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
      [store.profileId, _kindName, localId, to],
    );
    final stored = await store.readTransaction(
      (tx) => tx.record(_ref(tx, localId)),
    );
    if (stored == null || stored['revision'] != row.revision) {
      return SyncReturnOutcome.changed;
    }
    await localWrite(
      store,
      _kind,
      localId,
      Map<String, Object?>.from(
        jsonDecode(utf8.decode((history['payload_bytes'] as List).cast<int>()))
            as Map,
      ),
      deleted: history['deleted'] == 1,
    );
    return SyncReturnOutcome.done;
  }
}

/// A one-row record over `muscle_targets`. Its body has two parts where
/// the reference server knows parts (`exercises`): the top-level members
/// and `binding`.
final class TargetFormat extends _RowFormat {
  TargetFormat(
    super.store, {
    super.collection = SyncCollection.goals,
    super.derived = true,
  });

  @override
  SyncLocalKind get localKind => SyncLocalKind.muscleTarget;
  @override
  RecordKind get _kind => RecordKind.muscleTarget;
  @override
  String get _table => 'muscle_targets';
  @override
  String get _keyColumn => 'muscle';

  @override
  List<SyncRecordRef> referencesOf(Map<String, Object?> body) => const [];

  @override
  Set<String> get _members => const {'muscle', 'target_sets', 'binding'};

  @override
  SyncApplyRefused? _checkMembers(Map<String, Object?> body) {
    final binding = body['binding'];
    if (body['muscle'] is! String ||
        body['target_sets'] is! int ||
        binding is! Map ||
        (binding['note'] != null && binding['note'] is! String)) {
      return const SyncApplyRefused.malformed();
    }
    return binding.keys.every(const {'id', 'note'}.contains)
        ? null
        : const SyncApplyRefused.unknownMembers();
  }

  @override
  Future<Map<String, Object?>> _body(
    LocalTransaction tx,
    SyncIds<LocalTransaction> ids,
    Map<String, dynamic> row,
  ) async => {
    'format': 'stand-in',
    'version': 1,
    'muscle': row['muscle'],
    'target_sets': row['target_sets'],
    'binding': {'id': 'binding', 'note': row['user_id']},
  };

  @override
  Future<Object> _fields(
    LocalTransaction tx,
    SyncIds<LocalTransaction> ids,
    Map<String, Object?> body,
    Map<String, dynamic>? old,
    SyncIncomingRecord record,
  ) async {
    final binding = body['binding']! as Map;
    return <String, Object?>{
      'user_id': binding['note'],
      'muscle': body['muscle'],
      'target_sets': body['target_sets'],
      'created_at': old?['created_at'] ?? record.editedAt,
    };
  }
}

/// A one-row record over `bodyweight_logs` that references a
/// [TargetFormat] record kept as `exercises` and has two "sets" with fixed
/// IDs, `a` and `b`: enough for the engine's dependencies and for a server
/// that merges parts.
final class LogFormat extends _RowFormat {
  LogFormat(
    super.store, {
    super.collection = SyncCollection.workouts,
    super.derived = false,
  });

  @override
  SyncLocalKind get localKind => SyncLocalKind.bodyweight;
  @override
  RecordKind get _kind => RecordKind.bodyweight;
  @override
  String get _table => 'bodyweight_logs';
  @override
  String get _keyColumn => 'date';

  @override
  List<SyncRecordRef> referencesOf(Map<String, Object?> body) => [
    if (body['exercise_id'] case final String id)
      SyncRecordRef(SyncCollection.exercises, id),
  ];

  @override
  Set<String> get _members => const {'date', 'exercise_id', 'sets'};

  @override
  SyncApplyRefused? _checkMembers(Map<String, Object?> body) {
    final sets = body['sets'];
    final exercise = body['exercise_id'];
    if (body['date'] is! String ||
        sets is! List ||
        (exercise != null && exercise is! String) ||
        sets.any(
          (s) =>
              s is! Map ||
              !const {'a', 'b'}.contains(s['id']) ||
              s['value'] is! String,
        )) {
      return const SyncApplyRefused.malformed();
    }
    return sets.every(
          (s) => (s as Map).keys.every(const {'id', 'value'}.contains),
        )
        ? null
        : const SyncApplyRefused.unknownMembers();
  }

  @override
  Future<Map<String, Object?>> _body(
    LocalTransaction tx,
    SyncIds<LocalTransaction> ids,
    Map<String, dynamic> row,
  ) async {
    final exercise = row['user_id'] as String?;
    return {
      'format': 'stand-in',
      'version': 1,
      'date': row['date'],
      'exercise_id': exercise == null
          ? null
          : await ids.wireId(
              tx,
              SyncLocalRecord(SyncLocalKind.muscleTarget, exercise),
            ),
      'sets': [
        if (row['weight_kg'] != null) {'id': 'a', 'value': row['weight_kg']},
        if (row['created_at'] != null) {'id': 'b', 'value': row['created_at']},
      ],
    };
  }

  @override
  Future<Object> _fields(
    LocalTransaction tx,
    SyncIds<LocalTransaction> ids,
    Map<String, Object?> body,
    Map<String, dynamic>? old,
    SyncIncomingRecord record,
  ) async {
    final sets = body['sets']! as List;
    final exercise = body['exercise_id'];
    String? local;
    if (exercise is String) {
      local = (await ids.local(tx, SyncCollection.exercises, exercise))?.id;
      if (local == null) {
        return SyncApplyRefused.missingDependency([
          SyncRecordRef(SyncCollection.exercises, exercise),
        ]);
      }
    }
    String? set(String id) =>
        sets.cast<Map>().where((s) => s['id'] == id).firstOrNull?['value']
            as String?;
    return <String, Object?>{
      'user_id': local,
      'date': body['date'],
      'weight_kg': set('a'),
      'created_at': set('b'),
    };
  }
}

/// A synced setting of the `settings` preference row, with its history.
final class SettingFormat implements SyncBodyFormat<LocalTransaction> {
  SettingFormat(this.store);
  final LocalStore store;

  @override
  SyncCollection get collection => SyncCollection.settings;
  @override
  SyncLocalKind get localKind => SyncLocalKind.setting;

  bool _known(String key) => syncedSettingKeys[key] == 'settings';

  Future<Map<String, Object?>> _stored(LocalRead tx) async {
    final row = await tx.localState(LocalStateKind.semanticSetting, 'settings');
    return row == null
        ? {}
        : Map<String, Object?>.from(
            jsonDecode(utf8.decode((row['payload_bytes'] as List).cast<int>()))
                as Map,
          );
  }

  @override
  Future<String?> wireIdOf(LocalTransaction tx, String localId) async =>
      _known(localId) ? localId : null;

  @override
  Future<String?> localIdFor(LocalTransaction tx, String wireId) async =>
      _known(wireId) ? wireId : null;

  @override
  List<SyncRecordRef> referencesOf(Map<String, Object?> body) => const [];

  @override
  Future<SyncLocalBody?> read(
    LocalTransaction tx,
    SyncStorageReader sync,
    SyncIds<LocalTransaction> ids,
    String localId,
  ) async {
    final history = await sync.settingHistory(localId);
    if (!_known(localId) || history.isEmpty) return null;
    return SyncLocalBody(
      wireId: localId,
      body: {
        'format': 'stand-in',
        'version': 1,
        'key': localId,
        'value': jsonDecode(history.last.valueJson),
      },
      deleted: false,
      editedAt: history.last.editedAt,
    );
  }

  @override
  Future<SyncApplyResult> apply(
    LocalTransaction tx,
    SyncStorageWriter sync,
    SyncIds<LocalTransaction> ids,
    SyncIncomingRecord record, {
    String? localId,
  }) async {
    final body = record.body;
    final refusal = check(body);
    if (refusal != null) return refusal;
    if (body['key'] != record.wireId) {
      return const SyncApplyRefused.malformed();
    }
    // A key this app does not know is kept, not applied (protocol 7.6).
    if (localId == null) return const SyncApplyRefused.unknownVersion();
    final row = await tx.localState(LocalStateKind.semanticSetting, 'settings');
    final bytes = localBytes({...await _stored(tx), localId: body['value']});
    await tx.putLocalState(
      LocalStateKind.semanticSetting,
      'settings',
      bytes,
      expectedRevision: row?['revision'] as int? ?? 0,
    );
    await recordSettingRevisions(
      tx,
      'settings',
      bytes,
      origin: SettingOrigin.server,
      serverVersion: record.version,
      editedAt: DateTime.parse(record.editedAt),
    );
    return SyncApplied(localId);
  }

  @override
  SyncApplyRefused? check(Map<String, Object?> body) {
    if (body['format'] != 'stand-in' ||
        body['version'] is! int ||
        body['key'] is! String) {
      return const SyncApplyRefused.malformed();
    }
    if (body['version'] != 1) return const SyncApplyRefused.unknownVersion();
    return body.keys.every(const {'format', 'version', 'key', 'value'}.contains)
        ? null
        : const SyncApplyRefused.unknownMembers();
  }

  @override
  Future<void> hide(LocalTransaction tx, String localId) async {}

  @override
  Future<SyncReturnOutcome> returnRows(
    String localId,
    List<SyncRowReturn> rows,
  ) async => SyncReturnOutcome.changed;
}

/// A [SyncApi] over the real adapter that records what was asked and lets
/// a test play a server the reference server is not: one that rejects,
/// loses an answer, names fewer collections or leaves a record out.
final class ScriptedApi implements SyncApi {
  ScriptedApi(this.inner);
  final SyncApi inner;

  /// Every call in order: `session`, `push`, `feed`, `listing`, `fetch`.
  final calls = <String>[];

  /// The decoded changes of every push request, and each request's size.
  final pushes = <List<Map<String, Object?>>>[];
  final pushBytes = <int>[];
  final fetches = <List<SyncRecordRef>>[];
  final listings = <SyncCollection>[];

  /// Called before a call reaches the server and after its answer came
  /// back; throwing there is a request that never left, or a lost answer.
  Future<void> Function(String call)? before;
  Future<void> Function(String call)? after;
  SyncSessionInfo Function(SyncSessionInfo session)? onSession;
  SyncFeedPage Function(SyncFeedPage page)? onFeed;

  /// Called with the decoded changes of a push before it is forwarded, and
  /// with the limit of a feed request: throwing a [SyncApiFailure] there is
  /// the server's answer to that request.
  void Function(List<Map<String, Object?>> changes)? onPush;
  void Function(int limit)? onFeedRequest;

  /// The limit of every feed request.
  final feedLimits = <int>[];

  /// Wire IDs whose changes are not forwarded and answered `rejected`
  /// with these members.
  final reject = <String, Map<String, Object?>>{};
  bool refreshes = false;
  int reauthorizations = 0;

  /// When set, the most bytes a request body may have on this transport.
  int? requestLimit;

  @override
  int get maxRequestBytes => requestLimit ?? inner.maxRequestBytes;

  Future<T> _run<T>(String call, Future<T> Function() request) async {
    calls.add(call);
    await before?.call(call);
    final answer = await request();
    await after?.call(call);
    return answer;
  }

  @override
  Future<SyncSessionInfo> session() => _run('session', () async {
    final session = await inner.session();
    return onSession?.call(session) ?? session;
  });

  @override
  Future<List<SyncPushResult>> push(String epoch, List<Uint8List> changes) =>
      _run('push', () async {
        final decoded = [
          for (final bytes in changes)
            jsonDecode(utf8.decode(bytes)) as Map<String, Object?>,
        ];
        pushes.add(decoded);
        onPush?.call(decoded);
        pushBytes.add(
          14 +
              changes.fold<int>(0, (n, c) => n + c.length) +
              changes.length -
              1,
        );
        final forward = [
          for (var i = 0; i < changes.length; i++)
            if (!reject.containsKey(decoded[i]['id'])) changes[i],
        ];
        final answers = forward.isEmpty
            ? <SyncPushResult>[]
            : await inner.push(epoch, forward);
        var next = 0;
        return [
          for (final change in decoded)
            if (reject[change['id']] case final members?)
              SyncPushResult(
                changeId: change['change_id']! as String,
                result: 'rejected',
                record: null,
                members: {
                  'change_id': change['change_id'],
                  'result': 'rejected',
                  'record': null,
                  ...members,
                },
              )
            else
              answers[next++],
        ];
      });

  @override
  Future<SyncFeedPage> feed(
    String epoch, {
    String? cursor,
    required int limit,
  }) => _run('feed', () async {
    feedLimits.add(limit);
    onFeedRequest?.call(limit);
    final page = await inner.feed(epoch, cursor: cursor, limit: limit);
    return onFeed?.call(page) ?? page;
  });

  @override
  Future<SyncListingPage> listing(
    String epoch,
    SyncCollection collection, {
    String? page,
    required int limit,
  }) {
    listings.add(collection);
    return _run(
      'listing',
      () => inner.listing(epoch, collection, page: page, limit: limit),
    );
  }

  @override
  Future<List<SyncWireRecord>> fetch(
    String epoch,
    List<SyncRecordRef> records,
  ) {
    fetches.add(records);
    return _run('fetch', () => inner.fetch(epoch, records));
  }

  @override
  Future<bool> reauthorize() async {
    reauthorizations++;
    return refreshes;
  }
}

/// [session] with other collections or limits: a server that changed its
/// mind between two session reads.
SyncSessionInfo sessionWith(
  SyncSessionInfo session, {
  Map<SyncCollection, bool>? collections,
  int? maxRequestBytes,
  int? maxChanges,
  int? maxChangeBytes,
}) => SyncSessionInfo(
  accountId: session.accountId,
  collections: collections ?? session.collections,
  limits: SyncSessionLimits(
    maxRequestBytes: maxRequestBytes ?? session.limits.maxRequestBytes,
    maxChanges: maxChanges ?? session.limits.maxChanges,
    maxChangeBytes: maxChangeBytes ?? session.limits.maxChangeBytes,
    maxFetch: session.limits.maxFetch,
  ),
  epoch: session.epoch,
);

final class InjectedFault implements Exception {
  const InjectedFault();
  @override
  String toString() => 'injected fault';
}

/// Counts every point where a cycle can stop: before and after each
/// request, and before each write of the engine's state. [failAt] makes
/// that point throw, once; [failOn] the first point of that name.
final class FaultPlan {
  int points = 0;
  int? failAt;
  String? failOn;
  bool fired = false;

  /// Runs once, after the next read of the engine's state ended.
  Future<void> Function()? afterRead;

  void point([String? name]) {
    if ((points++ == failAt || (name != null && name == failOn)) && !fired) {
      fired = true;
      throw const InjectedFault();
    }
  }
}

final class FaultyStorage implements SyncStorage<LocalTransaction> {
  FaultyStorage(this.inner, this.plan, {this.withoutEpoch = false});
  final SyncStorage<LocalTransaction> inner;
  final FaultPlan plan;

  /// Applies server records as a build before the epoch was recorded did.
  final bool withoutEpoch;

  @override
  Future<T> read<T>(Future<T> Function(SyncStorageReader sync) body) async {
    final result = await inner.read(body);
    final after = plan.afterRead;
    plan.afterRead = null;
    await after?.call();
    return result;
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(SyncStorageWriter sync, LocalTransaction records) body,
  ) => inner.transaction(
    (sync, tx) => body(_FaultyWriter(sync, plan, withoutEpoch), tx),
  );

  /// An injected fault is the app being killed: never a record's fault.
  @override
  bool isStoreFailure(Object error) =>
      error is InjectedFault || inner.isStoreFailure(error);
}

final class _FaultyWriter implements SyncStorageWriter {
  _FaultyWriter(this.w, this.plan, this.withoutEpoch);
  final SyncStorageWriter w;
  final FaultPlan plan;
  final bool withoutEpoch;

  @override
  Future<void> putAccount(SyncAccountState state) {
    plan.point();
    return w.putAccount(state);
  }

  @override
  Future<void> putRecord(SyncAccountKey key, SyncRecordState state) {
    plan.point();
    return w.putRecord(key, state);
  }

  @override
  Future<void> freeze(SyncAccountKey key, FrozenChange change) {
    plan.point();
    return w.freeze(key, change);
  }

  @override
  Future<void> markSent(String changeId, DateTime at) {
    plan.point('markSent');
    return w.markSent(changeId, at);
  }

  @override
  Future<void> answer(String changeId, Uint8List answer, DateTime at) {
    plan.point();
    return w.answer(changeId, answer, at);
  }

  @override
  Future<void> retire(String changeId, DateTime at) {
    plan.point();
    return w.retire(changeId, at);
  }

  @override
  Future<void> keepAside(SyncAccountKey key, KeptAsideCopy copy) {
    plan.point();
    return w.keepAside(key, copy);
  }

  @override
  Future<void> dropKeptAside(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  ) {
    plan.point();
    return w.dropKeptAside(key, collection, wireId);
  }

  @override
  Future<T> asServerRecord<T>(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
    String serverVersion,
    DateTime at,
    Future<T> Function() write, {
    DateTime? editedAt,
    String? epoch,
  }) async {
    // After the record's rows were written: the page must roll back whole.
    final result = await w.asServerRecord(
      key,
      collection,
      wireId,
      serverVersion,
      at,
      write,
      editedAt: editedAt,
      epoch: withoutEpoch ? null : epoch,
    );
    plan.point();
    return result;
  }

  @override
  Future<void> recordFinishTime(FinishTimeEvidence evidence) =>
      w.recordFinishTime(evidence);
  @override
  Future<SyncAccountState?> account(SyncAccountKey key) => w.account(key);
  @override
  Future<List<SyncAccountState>> accounts() => w.accounts();
  @override
  Future<FrozenChange?> change(String changeId) => w.change(changeId);
  @override
  Future<List<FrozenChange>> changes(
    SyncAccountKey key, {
    Set<SyncChangeState>? states,
  }) => w.changes(key, states: states);
  @override
  Future<ChangedRecords> changedSince(
    SyncAccountKey key,
    RevisionPosition from,
  ) => w.changedSince(key, from);
  @override
  Future<List<SyncLocalRecord>> everyRecord() => w.everyRecord();
  @override
  Future<ServerWrittenCopy?> serverCopyOf(SyncLocalRecord record) =>
      w.serverCopyOf(record);
  @override
  Future<Map<String, FinishTimeEvidence>> finishTimes(
    Iterable<String> workoutIds,
  ) => w.finishTimes(workoutIds);
  @override
  Future<List<KeptAsideCopy>> keptAside(SyncAccountKey key) => w.keptAside(key);
  @override
  Future<KeptAsideCopy?> keptAsideCopy(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  ) => w.keptAsideCopy(key, collection, wireId);
  @override
  Future<List<LocalRevision>> ownRevisionsOf(SyncLocalRecord record) =>
      w.ownRevisionsOf(record);
  @override
  Future<List<ServerWrittenRow>> rowsWrittenBy(
    SyncAccountKey key,
    SyncLocalRecord record, {
    required SyncCollection collection,
    required String wireId,
    required String serverVersion,
    required String epoch,
  }) => w.rowsWrittenBy(
    key,
    record,
    collection: collection,
    wireId: wireId,
    serverVersion: serverVersion,
    epoch: epoch,
  );
  @override
  Future<SyncRowContent?> contentOf(LocalRevision revision) =>
      w.contentOf(revision);
  @override
  SyncSupersetReturn supersetsAfter({
    required Iterable<(String, SyncRowContent)> was,
    required Iterable<(String, SyncRowContent)> now,
    required Iterable<(String, SyncRowContent)> after,
    required Set<String> returning,
    required Set<String> moved,
  }) => w.supersetsAfter(
    was: was,
    now: now,
    after: after,
    returning: returning,
    moved: moved,
  );
  @override
  Future<SyncRowPlace> placeOf(
    LocalRevision revision,
    List<SyncRowContent> contents,
  ) => w.placeOf(revision, contents);
  @override
  Future<RevisionPosition> latestPosition() => w.latestPosition();
  @override
  Future<FrozenChange?> openChange(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  ) => w.openChange(key, collection, wireId);
  @override
  Future<RevisionOrigin?> originOf(LocalRevision revision) =>
      w.originOf(revision);
  @override
  Future<SyncRecordState?> record(
    SyncAccountKey key,
    SyncCollection collection,
    String wireId,
  ) => w.record(key, collection, wireId);
  @override
  Future<SyncRecordState?> recordFor(
    SyncAccountKey key,
    SyncLocalRecord local,
  ) => w.recordFor(key, local);
  @override
  Future<List<SyncRecordState>> records(SyncAccountKey key) => w.records(key);
  @override
  Future<List<SyncRecordState>> recordsWithReplacedRows(
    SyncAccountKey key,
    String epoch,
  ) => w.recordsWithReplacedRows(key, epoch);
  @override
  Future<T> rehearse<T>(Future<T> Function() body) => w.rehearse(body);
  @override
  Future<List<LocalRevision>> revisionsOf(SyncLocalRecord record) =>
      w.revisionsOf(record);
  @override
  Future<List<SettingRevision>> settingHistory(String key) =>
      w.settingHistory(key);
}

/// The formats every scenario uses unless it names its own: `exercises`
/// (two parts, derived IDs by muscle) and `workouts` (referencing an
/// exercise, with two sets).
List<SyncBodyFormat<LocalTransaction>> standInFormats(LocalStore store) => [
  TargetFormat(store, collection: SyncCollection.exercises),
  LogFormat(store),
];

/// One synthetic profile: a real store in a temporary directory, the
/// engine over it and the reference server it talks to.
final class Phone {
  Phone._(this.root, this.store, this.server, this._formats);

  static Future<Phone> open(
    ReferenceServer server, {
    List<SyncBodyFormat<LocalTransaction>> Function(LocalStore store) formats =
        standInFormats,
    SchemaRegistry? schema,
  }) async {
    final root = await Directory.systemTemp.createTemp('alkion-sync-engine-');
    final store = await _openStore(root, schema);
    final phone = Phone._(root, store, server, formats);
    phone.restart();
    return phone;
  }

  static Future<LocalStore> _openStore(
    Directory root,
    SchemaRegistry? schema,
  ) async {
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    return LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
      schema: schema,
    );
  }

  /// Closes the store and opens it at the current schema, as an app update
  /// does.
  Future<void> updateApp() async {
    await transport.close();
    await store.close();
    store = await _openStore(root, null);
    storage = StoreSyncStorage(store);
    restart();
  }

  final Directory root;
  LocalStore store;
  ReferenceServer server;
  final List<SyncBodyFormat<LocalTransaction>> Function(LocalStore) _formats;

  /// The engine's clock and page sizes; the sizes apply from [restart].
  DateTime Function() clock = DateTime.now;
  int feedLimit = 50;
  int batchSize = 50;
  int listingLimit = 500;
  int feedPages = 200;
  int listingPages = 200;

  late StoreSyncStorage storage = StoreSyncStorage(store);
  late List<SyncBodyFormat<LocalTransaction>> formats;
  late SyncTransport transport;
  late ScriptedApi api;
  late SyncEngine<LocalTransaction> engine;
  final applied = <SyncAppliedRecord>[];

  /// When set, the engine's requests and state writes stop where it says.
  FaultPlan? faults;

  /// From [restart]: server records are applied without their epoch, as by
  /// a build that did not record it.
  bool withoutEpoch = false;

  /// From [restart]: the engine tries malformed copies again in its first
  /// cycle, as a host asks after an app update.
  bool retryMalformed = false;

  /// Runs after each answer came back and before the engine acts on it,
  /// also after [restart]: where a test edits "meanwhile".
  Future<void> Function(String call)? afterCall;
  bool Function(SyncLocalRecord local)? busy;

  SyncAccountKey get account => SyncAccountKey(
    serverAddress: ServerAddress.parse(server.address).toString(),
    serverId: 'alkion-sync-reference',
    accountId: 'default',
  );

  T format<T extends SyncBodyFormat<LocalTransaction>>() =>
      formats.whereType<T>().single;

  /// A new engine over the same store, as after the app was closed: what
  /// the old engine kept in memory is gone. [to] connects another server.
  void restart({ReferenceServer? to}) {
    if (to != null) server = to;
    final address = ServerAddress.parse(server.address);
    transport = SyncTransport(address);
    api = ScriptedApi(
      HttpSyncApi(
        transport: transport,
        identity: ServerIdentity(address, 'alkion-sync-reference'),
      ),
    );
    final plan = faults;
    if (plan != null) api.before = (_) async => plan.point();
    api.after = (call) async {
      plan?.point();
      await afterCall?.call(call);
    };
    formats = _formats(store);
    engine = SyncEngine(
      account: account,
      storage: plan == null && !withoutEpoch
          ? storage
          : FaultyStorage(
              storage,
              plan ?? FaultPlan(),
              withoutEpoch: withoutEpoch,
            ),
      api: api,
      formats: formats,
      now: () => clock(),
      feedLimit: feedLimit,
      batchSize: batchSize,
      listingLimit: listingLimit,
      feedPagesPerCycle: feedPages,
      listingPagesPerCycle: listingPages,
      retryMalformed: retryMalformed,
      isBusy: (local) => busy?.call(local) ?? false,
    )..applied.listen(applied.addAll);
  }

  Future<SyncCycleResult> sync({bool fullCheck = false}) =>
      engine.runCycle(fullCheck: fullCheck);

  /// A cycle that must complete.
  Future<SyncCycleResult> synced({bool fullCheck = false}) async {
    final result = await sync(fullCheck: fullCheck);
    if (!result.ok) {
      throw StateError(
        'cycle ${result.outcome.name} ${result.pause?.name ?? ''} '
        '${result.failure ?? ''} ${result.error ?? ''}\n${result.stackTrace ?? ''}',
      );
    }
    return result;
  }

  Future<void> close() async {
    await transport.close();
    await store.close();
    await root.delete(recursive: true);
  }

  /// What a restored backup holds: every record with its history and where
  /// each revision came from, and no sync state (in the order
  /// `purgeSyncState` removes it). The next engine meets the server anew.
  Future<void> forgetSyncState() async {
    await store.writeTransaction((tx) async {
      for (final table in const [
        'sync_accounts',
        'sync_change_states',
        'sync_change_answers',
        'sync_changes',
        'sync_records',
        'sync_kept_aside',
      ]) {
        await tx.execute('DELETE FROM $table');
      }
    });
    restart();
  }

  // ------------------------------------------------------- local records

  /// A new `muscle_targets` record; returns its local ID.
  Future<String> target(String muscle, int sets, {String? note}) async {
    final id = _uuid.v4();
    await localWrite(store, RecordKind.muscleTarget, id, {
      'muscle': muscle,
      'target_sets': sets,
      'user_id': note,
      'created_at': '2026-12-21T10:00:00Z',
    });
    return id;
  }

  Future<void> editTarget(String id, Map<String, Object?> fields) =>
      localWrite(store, RecordKind.muscleTarget, id, fields);
  Future<void> deleteTarget(String id) =>
      localWrite(store, RecordKind.muscleTarget, id, {}, deleted: true);

  /// A new `bodyweight_logs` record: [a] and [b] are its two sets,
  /// [exercise] the local ID of the target it references.
  Future<String> log(
    String date, {
    String? exercise,
    String? a = '60',
    String? b,
  }) async {
    final id = _uuid.v4();
    await localWrite(store, RecordKind.bodyweight, id, {
      'date': date,
      'user_id': exercise,
      'weight_kg': a,
      'created_at': b,
    });
    return id;
  }

  Future<void> editLog(String id, Map<String, Object?> fields) =>
      localWrite(store, RecordKind.bodyweight, id, fields);
  Future<void> deleteLog(String id) =>
      localWrite(store, RecordKind.bodyweight, id, {}, deleted: true);

  /// A local edit of one key of the `settings` preference row, with its
  /// history, as the preferences write it.
  Future<void> setting(String key, Object? value) => store.writeTransaction((
    tx,
  ) async {
    final row = await tx.localState(LocalStateKind.semanticSetting, 'settings');
    final old = row == null
        ? const <String, Object?>{}
        : jsonDecode(utf8.decode((row['payload_bytes'] as List).cast<int>()))
              as Map<String, Object?>;
    final bytes = localBytes({...old, key: value});
    await tx.putLocalState(
      LocalStateKind.semanticSetting,
      'settings',
      bytes,
      expectedRevision: row?['revision'] as int? ?? 0,
    );
    await recordSettingRevisions(tx, 'settings', bytes);
  });

  Future<Object?> settingValue(String key) async {
    final row = await store.readTransaction(
      (tx) => tx.localState(LocalStateKind.semanticSetting, 'settings'),
    );
    return row == null
        ? null
        : (jsonDecode(utf8.decode((row['payload_bytes'] as List).cast<int>()))
              as Map)[key];
  }

  Future<Map<String, dynamic>?> row(String table, String id) =>
      store.getOptional('SELECT * FROM $table WHERE id=?', [id]);
  Future<List<Map<String, dynamic>>> rows(String table) =>
      store.getAll('SELECT * FROM $table ORDER BY rowid');

  /// The target that holds [muscle], live ones first.
  Future<Map<String, dynamic>?> targetOf(String muscle) => store.getOptional(
    'SELECT * FROM muscle_targets WHERE muscle=? ORDER BY deleted,rowid DESC LIMIT 1',
    [muscle],
  );

  // --------------------------------------------------------- sync state

  Future<SyncAccountState?> accountState() =>
      storage.read((sync) => sync.account(account));
  Future<SyncRecordState?> state(SyncCollection collection, String wireId) =>
      storage.read((sync) => sync.record(account, collection, wireId));
  Future<SyncRecordState?> stateOf(SyncLocalKind kind, String id) => storage
      .read((sync) => sync.recordFor(account, SyncLocalRecord(kind, id)));
  Future<List<FrozenChange>> changes([Set<SyncChangeState>? states]) =>
      storage.read((sync) => sync.changes(account, states: states));
  Future<List<KeptAsideCopy>> keptAside() =>
      storage.read((sync) => sync.keptAside(account));

  /// What the server replaced of the user's values in one record; null when
  /// nothing.
  Future<SyncRecordClashes?> clashesOf(
    SyncCollection collection,
    String wireId,
  ) async => (await engine.clashes())
      .where((r) => r.collection == collection && r.wireId == wireId)
      .firstOrNull;

  /// Use mine and Keep for what the record lists now.
  Future<SyncRecordActionOutcome> useMine(
    SyncCollection collection,
    String wireId,
  ) async =>
      engine.useMine(collection, wireId, await clashesOf(collection, wireId));
  Future<SyncRecordActionOutcome> keepCurrent(
    SyncCollection collection,
    String wireId,
  ) async => engine.keepCurrent(
    collection,
    wireId,
    await clashesOf(collection, wireId),
  );

  /// What the local record would send now.
  Future<SyncLocalBody?> built(SyncLocalKind kind, String id) =>
      storage.transaction(
        (sync, tx) => formats
            .firstWhere((f) => f.localKind == kind)
            .read(tx, sync, engine.ids, id),
      );

  // --------------------------------------------------------- the server

  /// Every record the server holds, by `collection/id`.
  Future<Map<String, SyncWireRecord>> serverRecords() async {
    final all = <String, SyncWireRecord>{};
    for (final collection in SyncCollection.values) {
      final refs = <SyncRecordRef>[];
      String? page;
      do {
        final listing = await api.inner.listing(
          server.epoch,
          collection,
          page: page,
          limit: 500,
        );
        refs.addAll(
          listing.entries.map((e) => SyncRecordRef(collection, e.id)),
        );
        page = listing.nextPage;
      } while (page != null);
      for (var i = 0; i < refs.length; i += 100) {
        final chunk = refs.sublist(
          i,
          i + 100 > refs.length ? refs.length : i + 100,
        );
        for (final record in await api.inner.fetch(server.epoch, chunk)) {
          all['${record.collection}/${record.id}'] = record;
        }
      }
    }
    return all;
  }

  /// Sends one change as another client would; returns its result. The
  /// server must take it.
  Future<SyncPushResult> serverPut(
    SyncCollection collection,
    String id,
    Map<String, Object?> body, {
    String kind = 'put',
    String? baseVersion,
    DateTime? editedAt,
  }) async {
    final at = (editedAt ?? DateTime.now()).toUtc();
    final result = (await api.inner.push(server.epoch, [
      canonicalJsonBytes({
        'change_id': _uuid.v4(),
        'collection': collection.name,
        'id': id,
        'base_version': baseVersion,
        'edited_at': DateTime.fromMillisecondsSinceEpoch(
          at.millisecondsSinceEpoch,
          isUtc: true,
        ).toIso8601String(),
        'kind': kind,
        'body': body,
      }),
    ])).single;
    if (result.result == 'rejected') {
      throw StateError('The server rejected the change: ${result.members}');
    }
    return result;
  }

  /// What this phone holds per wire record: its body and deleted flag.
  /// Two phones that converged have the same snapshot.
  Future<Map<String, String>> snapshot() async {
    final states = await storage.read((sync) => sync.records(account));
    final all = <String, String>{};
    for (final state in states) {
      final local = state.local;
      if (local == null) continue;
      final body = await built(local.kind, local.id);
      if (body == null) continue;
      final format = formats.firstWhere((f) => f.localKind == local.kind);
      all['${state.collection.name}/${state.wireId}'] =
          '${body.deleted} ${canonicalJson(comparableBody(format, body.body))}';
    }
    return all;
  }

  /// The engine's marks as text: `kind collection/id reason`.
  Future<List<String>> marks() async => [
    for (final mark in (await engine.status()).marks)
      '${mark.kind.name} ${mark.collection.name}/${mark.wireId} ${mark.reason}',
  ];

  /// The edit time the server must hold for a record it holds at [version]
  /// when this phone knows it: the time of the server record the phone's
  /// newest revision was written from, or the time this phone sent in the
  /// change without a base that made that version (with a base a merging
  /// server may keep the other side's later time). Null for a record met
  /// with the same content on both sides, where each side keeps its own
  /// time.
  Future<String?> _knownEditTime(
    SyncRecordState state,
    SyncLocalRecord local,
    String version,
  ) => storage.read((sync) async {
    final copy = await sync.serverCopyOf(local);
    if (copy != null &&
        copy.serverVersion == version &&
        copy.editedAt != null) {
      return utcMillis(copy.editedAt!);
    }
    for (final change in (await sync.changes(account)).reversed) {
      if (change.collection != state.collection ||
          change.wireId != state.wireId ||
          change.answer == null) {
        continue;
      }
      final answer = jsonDecode(utf8.decode(change.answer!)) as Map;
      final record = answer['record'];
      if (answer['result'] != 'applied' ||
          record is! Map ||
          record['version'] != version ||
          change.baseVersion != null) {
        return null;
      }
      return (jsonDecode(utf8.decode(change.bytes)) as Map)['edited_at']
          as String;
    }
    return null;
  });

  /// Every difference between this phone and the server for the usable
  /// collections (E-A32): IDs, versions, deleted flags, bodies and, where
  /// this phone knows it, the edit time. Empty means no drift. A scenario
  /// that ends with marked records names each mark in [marks], as
  /// [Phone.marks] writes them: a mark it did not name is a difference, and
  /// so is a named mark that is not there. Only a record with a named mark
  /// may differ from the server.
  Future<List<String>> drift({List<String> marks = const []}) async {
    final differences = <String>[];
    final server = await serverRecords();
    final status = await engine.status();
    final actual = await this.marks();
    for (final mark in actual) {
      if (!marks.contains(mark)) differences.add('unexpected mark: $mark');
    }
    for (final mark in marks) {
      if (!actual.contains(mark)) differences.add('missing mark: $mark');
    }
    final marked = {
      for (final mark in status.marks) '${mark.collection.name}/${mark.wireId}',
    };
    final seen = <String>{};
    for (final format in formats) {
      final collection = format.collection;
      for (final entry in server.entries) {
        if (!entry.key.startsWith('${collection.name}/')) continue;
        final record = entry.value;
        seen.add(entry.key);
        if (marked.contains(entry.key)) continue;
        final state = await this.state(collection, record.id);
        if (state?.serverVersion != record.version) {
          differences.add(
            '${entry.key}: phone has version ${state?.serverVersion}, '
            'server ${record.version}',
          );
          continue;
        }
        final local = state!.local;
        final body = local == null ? null : await built(local.kind, local.id);
        // The same content in the format's own terms: a list without an
        // order is compared by its entries' IDs (protocol 6.2).
        if (body == null ||
            body.deleted != record.deleted ||
            canonicalJson(comparableBody(format, body.body)) !=
                canonicalJson(
                  comparableBody(format, record.body),
                  strict: false,
                )) {
          differences.add(
            '${entry.key}: phone ${body == null ? null : canonicalJson(body.body)} '
            'deleted ${body?.deleted}, server '
            '${canonicalJson(record.body, strict: false)} deleted ${record.deleted}',
          );
          continue;
        }
        final known = await _knownEditTime(state, local!, record.version);
        if (known != null && known != record.editedAt) {
          differences.add(
            '${entry.key}: phone knows the edit time $known, '
            'server ${record.editedAt}',
          );
        }
      }
    }
    // Every local record that travels is on the server, or marked.
    final travelling = <(SyncBodyFormat<LocalTransaction>, String)>[
      for (final format in formats.whereType<_RowFormat>())
        for (final row in await rows(format._table))
          (format, row['id'] as String),
      for (final format in formats)
        if (format.localKind == SyncLocalKind.setting)
          for (final key in syncedSettingKeys.keys) (format, key),
    ];
    for (final (format, id) in travelling) {
      final body = await built(format.localKind, id);
      if (body == null) continue;
      final key = '${format.collection.name}/${body.wireId}';
      if (!seen.contains(key) && !marked.contains(key)) {
        differences.add('$key: only on the phone');
      }
    }
    if (status.waiting != 0) differences.add('${status.waiting} waiting');
    return differences;
  }
}
