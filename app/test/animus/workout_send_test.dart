import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/animus/catalog_workout_translation.dart';
import 'package:alkion/animus/config.dart';
import 'package:alkion/animus/connection.dart';
import 'package:alkion/animus/contracts.dart';
import 'package:alkion/animus/ports.dart';
import 'package:alkion/animus/probe.dart';
import 'package:alkion/animus/workout_send.dart';
import 'package:alkion/animus/workout_translation.dart';
import 'package:alkion/animus/workout_upload_repository.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/animus_workout_send.dart'
    show AnimusSendMessage, animusSendMessage;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:uuid/uuid.dart';

import '../../tool/alkion_store_recovery.dart' show syntheticProfile;
import 'catalog_send_support.dart';
import 'historical_recovery_fixture.dart';
import 'remote_recovery_repository_test.dart' show FaultDatabase;
import 'support.dart';

const _uuid = Uuid();
const _attachmentKey = 'animus.native-workout.attachment/1';

Map<String, dynamic> _command(List<int> bytes) =>
    uploadMap(jsonDecode(utf8.decode(bytes)));

Map<String, dynamic> _finishOf(List<int> bytes) =>
    uploadMap(_command(bytes)['workout']);

/// One aspect of the captured workout record of case 05 (its reply, and its
/// read 06) changed: what a constructed record differs in from what was sent.
final _alterations = <(String, void Function(Map<String, dynamic> record))>[
  (
    'a changed measurement text',
    (r) => _sets(r)[2]['measurements']['reported_load']['raw'] = '62.50',
  ),
  ('a changed RIR', (r) => _sets(r)[2]['rir'] = 3),
  (
    'a swapped set order',
    (r) => _sets(r).setRange(2, 4, [_sets(r)[3], _sets(r)[2]]),
  ),
  (
    'a changed selection pin',
    (r) => r['workout_v2']['selections'][0]['selection']['variantRevision'] = 2,
  ),
  (
    'a changed base revision',
    (r) => r['workout_v2']['definition_bases'][0]['revision'] = 2,
  ),
  (
    'changed notes',
    (r) => r['workout_v2']['notes'] = {
      'state': 'valid',
      'raw': 'Synthetic note',
      'value': 'Synthetic note',
    },
  ),
  (
    'a changed split label',
    (r) => r['workout_v2']['split_label'] = {
      'state': 'valid',
      'raw': 'Synthetic pull',
      'value': 'Synthetic pull',
    },
  ),
  ('a changed duration', (r) => r['workout_v2']['duration_min'] = 61),
  (
    'a changed finish instant',
    (r) => r['workout_v2']['finished_at'] = '2026-12-05T17:31:00Z',
  ),
  ('a changed date', (r) => r['workout_v2']['date'] = '2026-12-06'),
  ('a wrong record kind', (r) => r['kind'] = 'exercise'),
  // A finish creates its workout: the record is at revision 1.
  ('another record revision', (r) => r['workout_v2']['revision'] = 2),
];

/// The sets of the record's first block: two warm-ups, then RIR 2 and 0.
List<dynamic> _sets(Map<String, dynamic> record) =>
    record['workout_v2']['blocks'][0]['sets'] as List;

final class _Auth implements AnimusAuthPort {
  _Auth(this.config);
  final AnimusConfig config;
  String subject = 'synthetic-one';
  int refreshes = 0;
  AnimusAuthSession session() => AnimusAuthSession(
    identity: AnimusIdentity(issuer: config.issuer, subject: subject),
    accessToken: 'synthetic-never-store',
    expiresAt: DateTime.utc(2099),
  );
  @override
  Future<AnimusAuthSession?> authorize({
    AnimusAuthIntent intent = AnimusAuthIntent.signIn,
  }) async => session();
  @override
  Future<AnimusAuthSession?> restore() async => session();
  @override
  Future<AnimusAuthSession?> refresh() async {
    refreshes++;
    return session();
  }

  @override
  Future<void> retain(AnimusAuthSession session) async {}
  @override
  Future<bool> signOut() async {
    await clearForConnect();
    return true;
  }

  @override
  Future<void> clearForConnect() async {}
  @override
  Future<void> cancel() async {}
  @override
  Future<void> close() async {}
}

final class _Probe implements AnimusProbePort {
  @override
  Future<AnimusProbeResult> verify(AnimusAuthSession session) async =>
      AnimusProbeResult.verified;
  @override
  Future<void> cancel() async {}
  @override
  Future<void> close() async {}
}

/// Finishes one exercise through the live workout controller, as the app
/// does, with one done set: catalog evidence when [typed] is given.
Future<String> _finishController(
  LocalStore store,
  Exercise exercise, {
  CatalogOwnedSelection? typed,
}) async {
  final at = DateTime.utc(2026, 10, 30, 14, 51, 50, 666, 62);
  final drafts = DraftStore.local(store);
  await drafts.load();
  final set = SetState(
    id: _uuid.v4(),
    weightKg: 20,
    reps: 8,
    rir: null,
    isWarmup: false,
    done: true,
    catalog: typed == null
        ? null
        : CatalogSetEvidence(
            selection: typed.selection,
            metrics: {
              for (final metric in typed.selection.profile.requiredMetrics)
                metric: CatalogMetricEvidence.fromInput(
                  metric == 'repetitions'
                      ? '8'
                      : metric == 'reported_load'
                      ? '20.000000000000001'
                      : '30.250000000000001',
                  metric: metric,
                  unit: CatalogMetricEvidence.defaultUnit(metric),
                ),
            },
          ),
  );
  final controller = ActiveSessionController(draftStore: drafts)
    ..seedForTest(
      SessionDraft(
        templateId: null,
        name: 'Custom',
        focus: '',
        startedAt: at.subtract(const Duration(seconds: 260)),
        blocks: [
          BlockState(
            exercise: exercise,
            resolved: ResolvedSlot(
              exercise: exercise,
              workSets: 1,
              warmupSets: 0,
              repLow: 8,
              repHigh: 8,
              rirLow: null,
              rirHigh: null,
              rirPolicy: 'off',
            ),
            warmupSets: [],
            workingSets: [set],
            expanded: true,
            catalogSelection: typed?.selection,
            catalogDependencies: typed?.dependencies ?? const [],
          ),
        ],
      ),
    );
  try {
    await controller.flushPersistence();
    final repository = WorkoutRepository.local(store);
    controller.prepareFinish(repository, at: at);
    return await controller.commitFinish(repository);
  } finally {
    controller.dispose();
  }
}

/// Inject a deferred FK violation after the production transaction callback,
/// making SQLite itself reject COMMIT and execute the mandatory pool recovery.
final class _CommitFailure implements LocalDatabase {
  _CommitFailure(this.store);
  final LocalStore store;
  String? failAt;
  @override
  String get profileId => store.profileId;
  @override
  StoreToken get token => store.token;
  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) => store.writeTransaction((tx) async {
    final beforeA =
        (await tx.get('SELECT COUNT(*) AS n FROM operation_attempts'))['n']
            as int;
    final beforeO =
        (await tx.get('SELECT COUNT(*) AS n FROM attempt_outcomes'))['n']
            as int;
    final result = await callback(tx);
    final afterA =
        (await tx.get('SELECT COUNT(*) AS n FROM operation_attempts'))['n']
            as int;
    final afterO =
        (await tx.get('SELECT COUNT(*) AS n FROM attempt_outcomes'))['n']
            as int;
    if (failAt == 'attempt' && afterA > beforeA ||
        failAt == 'outcome' && afterO > beforeO ||
        failAt == 'selection' && afterA == 0 && afterO == 0) {
      failAt = null;
      final op = await tx.get('SELECT operation_id FROM operations LIMIT 1');
      await tx.execute('INSERT INTO operation_dependencies VALUES(?,?,?,?)', [
        tx.profileId,
        'workouts',
        op['operation_id'],
        'missing-deferred-fk',
      ]);
    }
    return result;
  }, expected: expected);
  @override
  Future<T> readTransaction<T>(
    Future<T> Function(LocalRead) callback, {
    StoreToken? expected,
  }) => store.readTransaction(callback, expected: expected);
  @override
  Future<List<Map<String, dynamic>>> getAll(
    String sql, [
    List<Object?> parameters = const [],
  ]) => store.getAll(sql, parameters);
  @override
  Future<Map<String, dynamic>> get(
    String sql, [
    List<Object?> parameters = const [],
  ]) => store.get(sql, parameters);
  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) => store.getOptional(sql, parameters);
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) => store.watch(sql, parameters: parameters);
  @override
  Future<LocalActionResult> apply(
    LocalAction a,
    Future<Object?> Function(LocalTransaction) mutate, {
    StoreToken? expected,
  }) => store.apply(a, mutate, expected: expected);
}

void main() {
  late Directory root;
  late LocalStore store;
  late CatalogSeed seed;
  late CatalogSendApi api;
  late _Auth auth;
  late AnimusConnectionController connection;
  late AnimusWorkoutSender sender;
  // The captured push workout (case 05): a press, a hold and a custom row.
  late String session;
  Future<void> open() async {
    final profile = await syntheticProfile(root);
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    seed = CatalogSeed(store);
  }

  Future<void> connect({AnimusConfig? config}) async {
    config ??= syntheticAnimusConfig();
    auth = _Auth(config);
    connection = AnimusConnectionController(
      config: config,
      auth: auth,
      probe: _Probe(),
    );
    await connection.connect();
    await connection.confirm();
    sender = AnimusWorkoutSender(
      database: store,
      installationId: store.profile.installationId,
      connection: connection,
      http: api,
      recovery: const HistoricalRecoveryFixture(),
    );
  }

  Future<void> reopen() async {
    await sender.close();
    await connection.close();
    await store.close();
    await open();
    await connect();
  }

  Future<FrozenWorkoutSelection> frozen(String id) async =>
      (await WorkoutUploadRepository(
        store,
        store.profile.installationId,
      ).load(id))!;

  Future<AnimusWorkoutSelection> state(String id) async =>
      (await sender.selectionFor(id))!;

  // The definition commands a selection writes when nothing is written yet,
  // and its finish pinning each at revision 1, as the translation encodes
  // them.
  Future<List<List<int>>> created(String id) async {
    final selection = await frozen(id);
    final translation = selection.translate();
    final operations = [
      for (final d in selection.definitions) d['operation_id'] as String,
    ];
    return [
      for (final (i, definition) in translation.definitions.indexed)
        catalogCommandBytes(
          definition.command(operationId: operations[i]),
        ).wire,
      catalogCommandBytes(
        translation.finishCommand(
          definitionRevisions: {
            for (final d in translation.definitions) d.exerciseId: 1,
          },
          dependencies: operations,
        ),
      ).wire,
    ];
  }

  Future<List<Map<String, dynamic>>> outcomes(String operation) async => [
    for (final row in await store.getAll(
      'SELECT outcome_bytes FROM attempt_outcomes WHERE operation_id=? ORDER BY received_at,outcome_id',
      [operation],
    ))
      _command((row['outcome_bytes'] as List).cast<int>()),
  ];

  // Edits the first set of workout [id] in History, unchanged.
  Future<void> historyEdit(String id) async {
    final history = SessionRepository.local(store);
    final workout = (await history.sessionById(id))!;
    final set = (await history.setsForSession(id)).first;
    await history.commitPrepared(
      history.prepareCatalogSetEdit(
        sessionId: id,
        workoutRevision: workout.localRevision!,
        setId: set.id,
        setRevision: set.localRevision!,
        evidence: set.catalog!,
        dependencies: await CatalogExecutionRepository.local(
          store,
        ).dependenciesForSelection(set.catalog!.selection),
      ),
    );
  }

  // Changes the stored selection of workout [id]: a constructed selection.
  Future<void> rewrite(
    String id,
    void Function(Map<String, dynamic> data) change,
  ) async {
    final key = 'animus.native-workout.selection/1/$id';
    final row = await store.get(
      'SELECT revision,payload_bytes FROM local_state WHERE state_key=?',
      [key],
    );
    final data =
        jsonDecode(utf8.decode((row['payload_bytes'] as List).cast<int>()))
            as Map<String, dynamic>;
    change(data);
    await store.writeTransaction(
      (tx) => tx.putLocalState(
        LocalStateKind.semanticSetting,
        key,
        localBytes(data),
        expectedRevision: row['revision'] as int,
      ),
    );
  }

  // A new local revision of the custom row: its personal groups, or only
  // whether it is compound, which leaves its definition as it was.
  Future<String> editRow({Set<String>? groups}) async {
    final row = (await seed.setup('custom_row')).exercise;
    final exercises = ExerciseRepository.local(store);
    final current = (await exercises.byId(row.id))!;
    final definition = current.executionDefinition!;
    await exercises.updateExercise(
      row.id,
      ExerciseDraft(
        name: current.name,
        compound: groups == null ? !current.compound : current.compound,
        localRevision: current.localRevision,
        executionDefinition: groups == null
            ? definition
            : CatalogExecutionDefinition(
                profile: definition.profile,
                displayLabel: definition.displayLabel,
                personalGroups: groups,
              ),
      ),
    );
    return row.id;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-catalog-send-');
    await open();
    session = await seed.workout('05-workout-finish');
    api = CatalogSendApi();
    await connect();
  });
  tearDown(() async {
    await sender.close();
    sender.dispose();
    await connection.close();
    connection.dispose();
    await store.close();
    await root.delete(recursive: true);
    // The fake server found every request it was sent among the captures.
    expect(api.problems, isEmpty);
  });

  test(
    'a finished catalog workout sends its definitions, then its finish pinning their revisions, as the translation encodes them (C1)',
    () async {
      final before = await store.inventory();
      final selected = await sender.select(session);
      expect(selected.status, AnimusWorkoutSendStatus.ready);
      expect(selected.exerciseCount, 3);
      expect(selected.setCount, 7);
      expect(selected.exerciseNames, [
        'Synthetic bar press',
        'Synthetic floor hold',
        'Synthetic custom row',
      ]);
      expect(selected.workoutLabel, 'Synthetic push');
      expect(api.posts, isEmpty);
      expect(api.gets, isEmpty);
      // Selecting writes credential-free local state only.
      final after = await store.inventory();
      for (final table in before.keys.where((k) => k != 'local_state')) {
        expect(after[table], before[table], reason: table);
      }
      final expected = await created(session);
      await sender.send(selected);
      final result = await state(session);
      expect(result.status, AnimusWorkoutSendStatus.sent);
      expect(result.readBackVerified, isTrue);
      expect(result.issue, isNull);
      expect(api.posts, expected);
      expect(api.gets, [
        '/v1/system/info',
        '/v1/data-spaces/${connection.config!.dataSpaceId}/training/workouts/$session',
      ]);

      final selection = await frozen(session);
      final finish = _command(api.posts.last);
      final workout = uploadMap(finish['workout']);
      // Remote ids are the local ids: the session, its exercises, its sets.
      expect(uploadMap(finish['target'])['id'], session);
      expect(finish['operation_id'], selection.operationId);
      expect(
        finish['operation_id'],
        catalogRequest('05-workout-finish')['operation_id'],
      );
      final exercises = [
        for (final d in selection.definitions) d['local_id'] as String,
      ];
      expect([
        for (final post in api.posts.take(3))
          uploadMap(_command(post)['target'])['id'],
      ], exercises);
      expect(finish['dependencies'], [
        for (final post in api.posts.take(3)) _command(post)['operation_id'],
      ]);
      expect(workout['definition_bases'], [
        for (final id in exercises)
          {
            'revision': 1,
            'target': {'id': id, 'kind': 'exercise'},
          },
      ]);
      final attachment = _command(
        ((await store.get(
                  "SELECT payload_bytes FROM local_state WHERE state_key=?",
                  [_attachmentKey],
                ))['payload_bytes']
                as List)
            .cast<int>(),
      );
      expect(attachment['exercises'], {for (final id in exercises) id: id});
      final sets = [
        for (final block in uploadMap(workout['draft'])['blocks'] as List)
          ...(uploadMap(block)['sets'] as List).map(uploadMap),
      ];
      final stored = await store.getAll(
        'SELECT id FROM sets WHERE session_id=? ORDER BY set_number',
        [session],
      );
      expect(
        [for (final s in sets) s['id']],
        [for (final s in stored) s['id']],
      );
      // RIR null and 0 stay apart; warm-ups lead; decimal text and units
      // are sent as stored.
      expect(
        [for (final s in sets) s['rir']],
        [null, null, 2, 0, null, null, 1],
      );
      expect(
        [for (final s in sets) s['is_warmup']],
        [true, true, false, false, false, false, false],
      );
      expect(uploadMap(sets[2]['measurements'])['reported_load'], {
        'raw': '62.5',
        'state': 'valid',
        'unit': 'kg',
      });
      expect(uploadMap(sets[6]['measurements'])['reported_load'], {
        'raw': '135',
        'state': 'valid',
        'unit': 'lb',
      });
      // The stored finish and timer; no start is invented.
      expect(uploadMap(workout['draft'])['started_at'], isNull);
      expect(uploadMap(workout['draft'])['elapsed_seconds'], 3600);
      expect(workout['finished_at'], '2026-12-05T18:30:00+01:00');
      final attempts = await store.getAll(
        'SELECT * FROM operation_attempts ORDER BY attempted_at,attempt_id',
      );
      expect(attempts, hasLength(4));
      for (final attempt in attempts) {
        expect(attempt['translation_version'], animusCatalogWorkoutTranslation);
        expect(
          _command(
            (attempt['binding_bytes'] as List).cast<int>(),
          )['translation'],
          animusCatalogWorkoutTranslation,
        );
        expect(
          (attempt['request_bytes'] as List).cast<int>(),
          api.committed[attempt['operation_id']],
        );
      }
    },
  );

  test(
    'optional metrics absent, missing and empty and a zero load are sent as stored, pinning definitions already written (C1)',
    () async {
      final second = await seed.workout(
        '30-workout-optional-absent-missing-empty-zero-load',
      );
      await sender.send(await sender.select(session));
      expect(api.posts, hasLength(4));
      final selected = await sender.select(second);
      final selection = await frozen(second);
      final translation = selection.translate();
      await sender.send(selected);
      expect((await state(second)).status, AnimusWorkoutSendStatus.sent);
      expect((await state(second)).readBackVerified, isTrue);
      // Both exercises were written by the first send: one more request.
      expect(api.posts, hasLength(5));
      expect(
        api.posts.last,
        catalogCommandBytes(
          translation.finishCommand(
            definitionRevisions: {
              for (final d in translation.definitions) d.exerciseId: 1,
            },
          ),
        ).wire,
      );
      expect(_command(api.posts.last).containsKey('dependencies'), isFalse);
      final sets = [
        for (final block
            in uploadMap(_finishOf(api.posts.last)['draft'])['blocks'] as List)
          ...(uploadMap(block)['sets'] as List).map(uploadMap),
      ];
      expect(
        [for (final s in sets) uploadMap(s['measurements'])['repetitions']],
        [
          {'raw': '12', 'state': 'valid', 'unit': 'count'},
          null,
          {'raw': null, 'state': 'missing', 'unit': 'count'},
          {'raw': '', 'state': 'empty', 'unit': 'count'},
        ],
      );
      expect(uploadMap(sets[0]['measurements'])['reported_load'], {
        'raw': '0',
        'state': 'valid',
        'unit': 'kg',
      });
      expect([for (final s in sets) s['rir']], [4, null, null, null]);
    },
  );

  test(
    'a custom exercise edited after it was sent is edited at its acknowledged revision before a later finish pins it (C1)',
    () async {
      api.loseFinish = true;
      final selected = await sender.select(session);
      await sender.send(selected);
      expect((await state(session)).status, AnimusWorkoutSendStatus.uncertain);
      final exact = api.posts.last;
      final row = (await seed.setup('custom_row')).exercise;
      final exercises = ExerciseRepository.local(store);
      final current = (await exercises.byId(row.id))!;
      await exercises.updateExercise(
        row.id,
        ExerciseDraft(
          name: current.name,
          compound: current.compound,
          localRevision: current.localRevision,
          executionDefinition: CatalogExecutionDefinition(
            profile: current.executionDefinition!.profile,
            displayLabel: current.executionDefinition!.displayLabel,
            personalGroups: {'Synthetic group', 'Synthetic pulls'},
          ),
        ),
      );
      // The first finish keeps its frozen bytes after the local edit.
      api.replays['05-workout-finish'] =
          '41-workout-replay-after-definition-edit';
      await sender.send(selected);
      expect(api.posts, hasLength(5));
      expect(api.posts.last, exact);
      expect((await state(session)).readBackVerified, isTrue);

      // No capture holds a finish pinning the edit: its reply is lost.
      final later = await seed.workout('40-workout-stale-definition-revision');
      api.uncaptured.add(later);
      final next = await sender.select(later);
      final selection = await frozen(later);
      final translation = selection.translate();
      final edit = selection.definitions.single['operation_id'] as String;
      await sender.send(next);
      expect(api.posts, hasLength(7));
      expect(
        api.posts[5],
        catalogCommandBytes(
          translation.definitions.single.command(
            operationId: edit,
            baseRevision: 1,
          ),
        ).wire,
      );
      expect(uploadMap(_command(api.posts[5])['definition'])['action'], 'edit');
      expect(
        api.posts[6],
        catalogCommandBytes(
          translation.finishCommand(
            definitionRevisions: {row.id: 2},
            dependencies: [edit],
          ),
        ).wire,
      );
      expect(api.committed.keys, contains(selection.operationId));
      expect((await state(later)).status, AnimusWorkoutSendStatus.uncertain);
    },
  );

  test(
    'two setups of one exercise on two catalog digests send one definition, and the first finish replays unchanged after the binding upgrade (C10)',
    () async {
      final first = await seed.workout('11-workout-two-setups-first-digest');
      await sender.send(await sender.select(session));
      api.loseFinish = true;
      final eleven = await sender.select(first);
      expect(eleven.exerciseCount, 1);
      await sender.send(eleven);
      expect((await state(first)).status, AnimusWorkoutSendStatus.uncertain);
      expect(api.posts, hasLength(5));
      final exact = api.posts.last;

      // The binding upgrade moves only the close-grip setup to the second
      // bundle; the later workout uses both setups.
      final second = await seed.workout('12-workout-two-setups-two-digests');
      final selection = await frozen((await sender.select(second)).sessionId);
      final translation = selection.translate();
      await sender.send((await state(second)));
      expect((await state(second)).status, AnimusWorkoutSendStatus.sent);
      expect((await state(second)).readBackVerified, isTrue);
      expect(api.posts, hasLength(6));
      final bundles = uploadMap(catalogManifest['catalog_bundles']);
      final press = translation.definitions.single.exerciseId;
      expect(
        api.posts.last,
        catalogCommandBytes(
          translation.finishCommand(definitionRevisions: {press: 1}),
        ).wire,
      );
      final draft = uploadMap(_finishOf(api.posts.last)['draft']);
      expect(
        [
          for (final s in draft['selections'] as List)
            uploadMap(uploadMap(s)['selection'])['bundleDigest'],
        ],
        [bundles['revision_1'], bundles['revision_2']],
      );
      expect(
        {
          for (final s in draft['selections'] as List)
            uploadMap(uploadMap(s)['selection'])['exerciseId'],
        },
        {press},
      );

      await sender.send(eleven);
      expect(api.posts, hasLength(7));
      expect(api.posts.last, exact);
      expect((await state(first)).status, AnimusWorkoutSendStatus.sent);
      expect((await state(first)).readBackVerified, isTrue);
      final operation = (await frozen(first)).operationId;
      expect(
        (await outcomes(
          operation,
        )).where((o) => o['kind'] == 'acknowledged').single['replayed'],
        isTrue,
      );
    },
  );

  // 00a and 00b are constructed from the captured 00, as the manifest
  // records: the capability, or the v2 versions, left out.
  for (final (info, missing) in [
    ('00a-system-info-without-capability', 'its capability'),
    ('00b-system-info-without-v2-versions', 'the v2 versions'),
  ]) {
    test(
      'an Animus without $missing gets nothing, and the kept selection sends its same operations once Animus is updated (C2)',
      () async {
        api.info = info;
        final selected = await sender.select(session);
        final before = await frozen(session);
        await sender.send(selected);
        expect(api.posts, isEmpty);
        expect(api.gets, ['/v1/system/info']);
        expect(await store.getAll('SELECT * FROM operation_attempts'), isEmpty);
        final refused = await state(session);
        expect(refused.issue, AnimusWorkoutSendIssue.capabilityMissing);
        expect(refused.canRetry, isTrue);
        expect((await frozen(session)).data, before.data);

        api.info = '00-system-info';
        await sender.send(selected);
        expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
        expect(api.posts, await created(session));
        expect(
          [for (final p in api.posts) _command(p)['operation_id']],
          [...before.operations],
        );
      },
    );
  }

  // Each captured refusal of a finish, with the stored issue, the front
  // message its status and reason give (D5), and whether the sender takes
  // the same bytes again when asked.
  for (final (reply, issue, reason, message, retry) in [
    (
      '43-workout-revision-unknown-to-server',
      AnimusWorkoutSendIssue.capabilityMissing,
      'unknown_catalog_revision',
      AnimusSendMessage.needsUpdate,
      true,
    ),
    (
      '17-workout-variant-revision-mismatch',
      AnimusWorkoutSendIssue.capabilityMissing,
      'catalog_pin_mismatch',
      AnimusSendMessage.needsUpdate,
      true,
    ),
    (
      '34-workout-v1-definition',
      AnimusWorkoutSendIssue.invalidValues,
      'definition_not_v2',
      AnimusSendMessage.failedDetails,
      false,
    ),
    (
      '21-workout-metric-key-outside-profile',
      AnimusWorkoutSendIssue.invalidValues,
      'measurement_mismatch',
      AnimusSendMessage.failedDetails,
      false,
    ),
    // Captured refusals that name no reason, only an error. A 409 conflicts
    // with what the server holds; the same bytes meet it again, so the front
    // offers no Try again, though the sender still takes them if asked.
    (
      '35-workout-deleted-definition',
      AnimusWorkoutSendIssue.dependencyFailed,
      null,
      AnimusSendMessage.failedDetails,
      true,
    ),
    (
      '40-workout-stale-definition-revision',
      AnimusWorkoutSendIssue.dependencyFailed,
      null,
      AnimusSendMessage.failedDetails,
      true,
    ),
    // A definition the server does not have answers 403 with the same body
    // as a data space the account does not hold (50): the two read alike.
    (
      '36-workout-missing-definition',
      AnimusWorkoutSendIssue.accessDenied,
      null,
      AnimusSendMessage.wrongAccount,
      true,
    ),
    (
      '50-workout-wrong-space',
      AnimusWorkoutSendIssue.accessDenied,
      null,
      AnimusSendMessage.wrongAccount,
      true,
    ),
  ]) {
    test(
      'a finish refused ${reason == null ? 'as $reply' : 'for $reason'} keeps its intent and reason, reads ${message.name}${retry ? ', and later sends the same bytes' : ' and is not sent again'} (C2)',
      () async {
        api.replies['05-workout-finish'] = reply;
        final selected = await sender.select(session);
        await sender.send(selected);
        expect(api.posts, hasLength(4));
        final refused = await state(session);
        expect(refused.status, AnimusWorkoutSendStatus.needsReview);
        expect(refused.issue, issue);
        expect(refused.serverReason, reason);
        expect(refused.httpStatus, catalogStatus(reply));
        expect(animusSendMessage(refused), message);
        expect(refused.canRetry, retry);
        // The reason and status survive a restart: they are read from the
        // stored outcome.
        await reopen();
        final stored = await state(session);
        expect(stored.serverReason, reason);
        expect(stored.issue, issue);
        expect(stored.httpStatus, catalogStatus(reply));
        expect(animusSendMessage(stored), message);
        expect(
          (await outcomes((await frozen(session)).operationId)).single,
          {
            'format': 'alkion-native-workout-outcome/1',
            'kind': 'rejected',
            'issue': issue.name,
            'http_status': catalogStatus(reply),
            'reason': ?reason,
          },
          reason: 'the stored outcome holds what it held before',
        );

        api.replies.clear();
        await sender.send(selected);
        if (retry) {
          expect(api.posts, hasLength(5));
          expect(api.posts[4], api.posts[3]);
          expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
          expect((await state(session)).serverReason, isNull);
        } else {
          expect(api.posts, hasLength(4));
          expect(
            (await state(session)).status,
            AnimusWorkoutSendStatus.needsReview,
          );
        }
      },
    );
  }

  for (final (reply, reason) in [
    ('21-workout-metric-key-outside-profile', 'measurement_mismatch'),
    ('34-workout-v1-definition', 'definition_not_v2'),
  ]) {
    test(
      'a definition refused for $reason keeps its reason and is not sent again (C2)',
      () async {
        // Constructed: no capture holds a definition refused so; the
        // captured refusal of a finish answers the custom row's create.
        api.replies['03-definition-custom-row-create'] = reply;
        await sender.send(await sender.select(session));
        expect(api.posts, hasLength(3));
        final refused = await state(session);
        expect(refused.status, AnimusWorkoutSendStatus.needsReview);
        expect(refused.issue, AnimusWorkoutSendIssue.invalidValues);
        expect(refused.serverReason, reason);
        expect(refused.canRetry, isFalse);
        await reopen();
        expect(
          (await state(session)).issue,
          AnimusWorkoutSendIssue.invalidValues,
        );
        expect((await state(session)).serverReason, reason);
        api.replies.clear();
        await sender.send(await state(session));
        expect(api.posts, hasLength(3));
        expect(api.gets, ['/v1/system/info']);
      },
    );
  }

  test(
    'a request the server refuses as too large keeps its intent (C2)',
    () async {
      api.replies['05-workout-finish'] = '52-workout-wire-budget';
      await sender.send(await sender.select(session));
      expect(api.posts, hasLength(4));
      final refused = await state(session);
      expect(refused.issue, AnimusWorkoutSendIssue.requestTooLarge);
      expect(refused.status, AnimusWorkoutSendStatus.needsReview);
      expect(refused.serverReason, isNull);
    },
  );

  test(
    'a workout over the server budget stays local and nothing is sent (C2)',
    () async {
      // The canonical form escapes each '<' in six bytes: over 1 MiB.
      final large = await seed.workout(
        '43-workout-revision-unknown-to-server',
        splitLabel: '<' * 200000,
      );
      final selected = await sender.select(large);
      expect(selected.issue, AnimusWorkoutSendIssue.requestTooLarge);
      expect(selected.selectionId, isEmpty);
      await sender.send(selected);
      expect(api.posts, isEmpty);
      expect(api.gets, isEmpty);
    },
  );

  test(
    'a lost acknowledgement, a double tap, a restart and a replay keep the exact bytes and ids, and the replay creates nothing (C3)',
    () async {
      final pull = await seed.workout('46-workout-first-arrival');
      api.loseFinish = true;
      final selected = await sender.select(pull);
      final a = sender.send(selected), b = sender.send(selected);
      await Future.wait([a, b]);
      expect((await state(pull)).status, AnimusWorkoutSendStatus.uncertain);
      expect((await state(pull)).canRetry, isTrue);
      expect(api.posts, hasLength(2));
      expect(api.posts, await created(pull));
      final exact = List<int>.from(api.posts.last);
      final attempts = await store.getAll(
        'SELECT * FROM operation_attempts ORDER BY operation_id',
      );
      await reopen();
      final restored = await state(pull);
      expect(restored.selectionId, selected.selectionId);
      expect(restored.status, AnimusWorkoutSendStatus.uncertain);
      await sender.send(restored);
      expect(api.posts, hasLength(3));
      expect(api.posts.last, exact);
      expect(api.committed, hasLength(2));
      final result = await state(pull);
      expect(result.status, AnimusWorkoutSendStatus.sent);
      expect(result.readBackVerified, isTrue);
      expect(
        await store.getAll(
          'SELECT * FROM operation_attempts ORDER BY operation_id',
        ),
        attempts,
      );
      final finish = (await frozen(pull)).operationId;
      expect(
        (await outcomes(
          finish,
        )).where((o) => o['kind'] == 'acknowledged').single['replayed'],
        isTrue,
      );
    },
  );

  test(
    'a failed read-back keeps Sent, and its retry checks again without sending (C3)',
    () async {
      api.failRead = true;
      final selected = await sender.select(session);
      await sender.send(selected);
      final result = await state(session);
      expect(result.status, AnimusWorkoutSendStatus.sent);
      expect(result.readBackVerified, isFalse);
      expect(result.issue, AnimusWorkoutSendIssue.readBackFailed);
      expect(result.canRetry, isTrue);
      await reopen();
      expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
      expect(
        (await state(session)).issue,
        AnimusWorkoutSendIssue.readBackFailed,
      );
      api.failRead = false;
      await sender.send(await state(session));
      expect(api.posts, hasLength(4));
      expect((await state(session)).readBackVerified, isTrue);
    },
  );

  // The server records the minutes of a start-less finish as its elapsed
  // seconds rounded half up, (elapsed + 30) ~/ 60: the captured record holds
  // 60 for the captured span of 3600 seconds. Constructed: the frozen finish
  // holds the elapsed seconds below, and the server answers with the
  // captured record.
  for (final (elapsed, minutes) in [
    (3570, 60),
    (3629, 60),
    (3569, 59),
    (3630, 61),
  ]) {
    test(
      'a finish of $elapsed elapsed seconds reads back as $minutes minutes (C3)',
      () async {
        await sender.select(session);
        await rewrite(
          session,
          (data) =>
              data['finish']['input']['finish_time_evidence']['elapsed_seconds'] =
                  elapsed,
        );
        api.elapsed = elapsed;
        await sender.send(await state(session));
        expect(api.posts, hasLength(4));
        final draft = uploadMap(_finishOf(api.posts.last)['draft']);
        expect(draft['elapsed_seconds'], elapsed);
        expect(draft['started_at'], isNull);
        final result = await state(session);
        final kinds = [
          for (final o in await outcomes((await frozen(session)).operationId))
            o['kind'],
        ];
        if (minutes == 60) {
          expect(result.status, AnimusWorkoutSendStatus.sent);
          expect(result.readBackVerified, isTrue);
          expect(kinds, ['acknowledged', 'read_back']);
        } else {
          // A record of 60 minutes is not the one this finish makes.
          expect(result.status, AnimusWorkoutSendStatus.uncertain);
          expect(kinds, ['uncertain']);
        }
      },
    );
  }

  // Captured: the server's request and reply pair of a finish with no start
  // and 2730 elapsed seconds (57), and its reply to the same request again
  // (58). Constructed: the stored workout, seeded from the captured request
  // the way the app writes one (its elapsed seconds the stored timer); the
  // send of 05 before it, so the press it pins is already written, as on
  // the server; and, for 58, a lost first reply, so the retry meets the
  // replay.
  const nullStart = '57-workout-null-start-elapsed';
  for (final (reply, replay) in [
    (nullStart, false),
    ('58-workout-null-start-replay', true),
  ]) {
    test(
      'a finish with no start and its stored elapsed seconds sends the captured request, '
      '${replay ? 'is a replay when sent again' : 'is accepted'} (case $reply), '
      'and reads back as (elapsed + 30) ~/ 60 minutes (C3)',
      () async {
        await sender.send(await sender.select(session));
        expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
        final start = await seed.workout(nullStart);
        final stored = uploadMap(
          uploadMap(
            (await frozen(
              (await sender.select(start)).sessionId,
            )).data['finish'],
          )['input'],
        );
        final elapsed =
            uploadMap(stored['finish_time_evidence'])['elapsed_seconds'] as int;
        final captured = catalogRequest(nullStart);
        final capturedDraft = uploadMap(
          uploadMap(captured['workout'])['draft'],
        );
        expect(capturedDraft['started_at'], isNull);
        expect(elapsed, capturedDraft['elapsed_seconds']);
        expect(elapsed, 2730);

        api.loseFinish = replay;
        await sender.send(await state(start));
        // The client's own finish: no definition to write, the captured
        // fields the contract fixes, and the captured bytes once the
        // captured ids are mapped to the store's.
        expect(api.posts, hasLength(5));
        final draft = uploadMap(_finishOf(api.posts.last)['draft']);
        expect(draft['started_at'], isNull);
        expect(draft['elapsed_seconds'], capturedDraft['elapsed_seconds']);
        expect(
          api.posts.last,
          api.mapped(
            catalogFixtureBytes(
              uploadMap(catalogCase(nullStart)['request'])['file'] as String,
            ),
          ),
        );
        if (replay) {
          expect(
            (await state(start)).status,
            AnimusWorkoutSendStatus.uncertain,
          );
          await sender.send(await state(start));
          expect(api.posts, hasLength(6));
          expect(api.posts[5], api.posts[4]);
        }
        final result = await state(start);
        expect(result.status, AnimusWorkoutSendStatus.sent);
        expect(result.readBackVerified, isTrue);
        expect(result.issue, isNull);
        final kept = [
          for (final o in await outcomes((await frozen(start)).operationId))
            if (o['kind'] != 'uncertain') o,
        ];
        expect(
          [for (final o in kept) o['kind']],
          ['acknowledged', 'read_back'],
        );
        final ack = kept.first;
        expect(ack['replayed'], replay);
        // The captured record's minutes, acknowledged and read back.
        for (final record in [
          uploadMap(ack['record']),
          uploadMap(kept.last['record']),
        ]) {
          expect(
            uploadMap(record['workout_v2'])['duration_min'],
            (elapsed + 30) ~/ 60,
          );
        }
        expect((elapsed + 30) ~/ 60, 46);
        expect(
          uploadMap(
            uploadMap(
              catalogFixture(
                uploadMap(catalogCase(reply)['response'])['file'] as String,
              )['record'],
            )['workout_v2'],
          )['duration_min'],
          46,
        );
      },
    );
  }

  for (final (aspect, alter) in _alterations) {
    test(
      'a read-back with $aspect keeps Sent with the check failed, and its retry checks again without sending (C3)',
      () async {
        // Constructed from the captured read (06): it differs from what was
        // sent in this one aspect.
        api.alterRead = alter;
        await sender.send(await sender.select(session));
        expect(api.posts, hasLength(4));
        final finish = (await frozen(session)).operationId;
        expect(
          [for (final o in await outcomes(finish)) o['kind']],
          ['acknowledged'],
        );
        var result = await state(session);
        expect(result.status, AnimusWorkoutSendStatus.sent);
        expect(result.readBackVerified, isFalse);
        expect(result.issue, AnimusWorkoutSendIssue.readBackFailed);
        expect(result.canRetry, isTrue);
        await sender.send(result);
        expect(api.posts, hasLength(4));
        result = await state(session);
        expect(result.status, AnimusWorkoutSendStatus.sent);
        expect(result.readBackVerified, isFalse);
        api.alterRead = null;
        await sender.send(result);
        expect(api.posts, hasLength(4));
        expect((await state(session)).readBackVerified, isTrue);
      },
    );

    test(
      'an acknowledgement with $aspect is not taken as one, and the same bytes are sent again (C3)',
      () async {
        // Constructed from the captured reply (05): its record differs from
        // what was sent in this one aspect.
        api.alterAck = alter;
        await sender.send(await sender.select(session));
        expect(api.posts, hasLength(4));
        final finish = (await frozen(session)).operationId;
        expect(
          [for (final o in await outcomes(finish)) o['kind']],
          ['uncertain'],
        );
        final result = await state(session);
        expect(result.status, AnimusWorkoutSendStatus.uncertain);
        expect(result.issue, AnimusWorkoutSendIssue.invalidResponse);
        api.alterAck = null;
        await sender.send(result);
        expect(api.posts, hasLength(5));
        expect(api.posts[4], api.posts[3]);
        expect((await state(session)).readBackVerified, isTrue);
      },
    );
  }

  test(
    'a frozen finish is retried and read back as frozen once its stored action no longer translates (C3)',
    () async {
      api.loseFinish = true;
      await sender.send(await sender.select(session));
      expect((await state(session)).status, AnimusWorkoutSendStatus.uncertain);
      final exact = api.posts.last;
      // Constructed: the stored finish loses its time evidence after the
      // finish was frozen, so translating it again would be refused.
      await rewrite(
        session,
        (data) =>
            (data['finish']['input'] as Map).remove('finish_time_evidence'),
      );
      expect(
        (await frozen(session)).translate,
        throwsA(
          isA<WorkoutUploadBlocked>().having(
            (e) => e.issue,
            'issue',
            AnimusWorkoutSendIssue.missingTimeEvidence,
          ),
        ),
      );
      await sender.send(await state(session));
      expect(api.posts, hasLength(5));
      expect(api.posts.last, exact);
      final result = await state(session);
      expect(result.status, AnimusWorkoutSendStatus.sent);
      expect(result.readBackVerified, isTrue);
    },
  );

  test(
    'a dependency denial stops before the finish, then the same attempt retries after the grant returns (C3)',
    () async {
      api.denyAt = 2;
      final selected = await sender.select(session);
      await sender.send(selected);
      expect(api.posts, hasLength(2));
      expect(
        await store.getAll(
          'SELECT * FROM operation_attempts WHERE operation_id=?',
          [(await frozen(session)).operationId],
        ),
        isEmpty,
      );
      final exact = api.posts.last;
      api.denyAt = null;
      await sender.send(selected);
      expect(api.posts[2], exact);
      expect(api.posts, hasLength(5));
      expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
    },
  );

  test(
    'a finish sent to a data space the account does not hold is refused, and nothing more is sent (C4)',
    () async {
      api.denyAt = 4;
      await sender.send(await sender.select(session));
      expect(api.posts, hasLength(4));
      expect(api.gets, ['/v1/system/info']);
      final refused = await state(session);
      expect(refused.issue, AnimusWorkoutSendIssue.accessDenied);
      expect(refused.status, AnimusWorkoutSendStatus.needsReview);
      expect(api.committed, hasLength(3));
    },
  );

  test(
    'another account or data space cannot retarget an uncertain attempt (C4)',
    () async {
      api.loseFinish = true;
      final selected = await sender.select(session);
      await sender.send(selected);
      final count = api.posts.length;
      await connection.disconnect();
      auth.subject = 'another-subject';
      await connection.connect();
      await connection.confirm();
      await sender.send(selected);
      expect(api.posts, hasLength(count));
      expect(
        (await state(session)).issue,
        AnimusWorkoutSendIssue.differentScope,
      );
      await sender.close();
      await connection.close();
      final values = syntheticAnimusValues()
        ..['ALKION_ANIMUS_DATA_SPACE_ID'] = _uuid.v4();
      await connect(
        config: AnimusConfig.fromEnvironment(
          values,
          platform: AnimusPlatform.linux,
        ),
      );
      await sender.send(selected);
      expect(api.posts, hasLength(count));
      expect(
        (await state(session)).issue,
        AnimusWorkoutSendIssue.differentScope,
      );
    },
  );

  group('read with no connection', () {
    test('a sent workout stays Sent, from local evidence only', () async {
      await sender.send(await sender.select(session));
      expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
      final posts = api.posts.length, gets = api.gets.length;
      await connection.disconnect();
      final read = await state(session);
      expect(read.status, AnimusWorkoutSendStatus.sent);
      expect(read.readBackVerified, isTrue);
      expect(read.issue, isNull);
      expect(api.posts, hasLength(posts));
      expect(api.gets, hasLength(gets));
    });

    test('a sent workout keeps its own issue: the copy check failed', () async {
      api.failRead = true;
      await sender.send(await sender.select(session));
      await connection.disconnect();
      final requests = api.posts.length + api.gets.length;
      final read = await state(session);
      expect(read.status, AnimusWorkoutSendStatus.sent);
      expect(read.readBackVerified, isFalse);
      expect(read.issue, AnimusWorkoutSendIssue.readBackFailed);
      expect(api.posts.length + api.gets.length, requests);
    });

    test('a workout not sent still asks for a connection', () async {
      await sender.select(session);
      await connection.disconnect();
      final read = await state(session);
      expect(read.status, AnimusWorkoutSendStatus.needsReview);
      expect(read.issue, AnimusWorkoutSendIssue.notConnected);
    });

    test('an uncertain workout still asks for a connection', () async {
      api.loseFinish = true;
      await sender.send(await sender.select(session));
      expect((await state(session)).status, AnimusWorkoutSendStatus.uncertain);
      await connection.disconnect();
      final read = await state(session);
      expect(read.status, AnimusWorkoutSendStatus.needsReview);
      expect(read.issue, AnimusWorkoutSendIssue.notConnected);
    });

    test(
      'a sent workout under another account is still another scope',
      () async {
        await sender.send(await sender.select(session));
        await connection.disconnect();
        auth.subject = 'another-subject';
        await connection.connect();
        await connection.confirm();
        final posts = api.posts.length;
        final read = await state(session);
        expect(read.status, AnimusWorkoutSendStatus.needsReview);
        expect(read.issue, AnimusWorkoutSendIssue.differentScope);
        expect(api.posts, hasLength(posts));
      },
    );
  });

  group('a profile holding the retired native send attachment', () {
    // Constructed: the attachment the retired native send wrote, as its
    // build made it: the current binding but for its translation, with
    // [change] applied, and one identity allocation.
    Future<void> attach(void Function(Map<String, dynamic>) change) async {
      final native = {
        ...workoutBinding(
          store.profile.installationId,
          store.token,
          connection.config!,
          connection.identity!,
        ),
        'translation': animusWorkoutTranslation,
      };
      change(native);
      final id = _uuid.v4();
      await store.writeTransaction(
        (tx) => tx.putLocalState(
          LocalStateKind.semanticSetting,
          _attachmentKey,
          localBytes({
            'format': 'alkion-native-workout-attachment/1',
            'binding': native,
            'exercises': {id: id},
          }),
          expectedRevision: 0,
        ),
      );
    }

    test(
      'under the same account and space: stays local, nothing sent or changed',
      () async {
        await attach((_) {});
        final before = await store.inventory();
        final selected = await sender.select(session);
        expect(selected.selectionId, isEmpty);
        expect(selected.status, AnimusWorkoutSendStatus.unsupported);
        expect(selected.issue, AnimusWorkoutSendIssue.retiredSendRecords);
        expect(api.posts, isEmpty);
        expect(api.gets, isEmpty);
        expect(await store.inventory(), before);
      },
    );

    test('under another account: another scope, as before', () async {
      await attach((binding) => binding['subject'] = 'another-subject');
      final before = await store.inventory();
      final selected = await sender.select(session);
      expect(selected.selectionId, isEmpty);
      expect(selected.issue, AnimusWorkoutSendIssue.differentScope);
      expect(api.posts, isEmpty);
      expect(api.gets, isEmpty);
      expect(await store.inventory(), before);
    });

    test('in another data space: another scope, as before', () async {
      await attach((binding) => binding['data_space_id'] = _uuid.v4());
      expect(
        (await sender.select(session)).issue,
        AnimusWorkoutSendIssue.differentScope,
      );
      expect(api.posts, isEmpty);
    });
  });

  test(
    'a backup restore keeps uncertain request bytes and cannot rebind them to the new generation',
    () async {
      api.loseFinish = true;
      final selected = await sender.select(session);
      await sender.send(selected);
      const columns =
          'operation_id,attempt_id,request_hash,request_bytes,binding_bytes,translation_version';
      final before = await store.getAll(
        'SELECT $columns FROM operation_attempts ORDER BY operation_id',
      );
      final destination = await Directory('${root.path}/backup').create();
      final receipt = await createBackup(store, destination);
      final support = store.profile.root;
      await sender.close();
      await connection.close();
      await store.close();
      final restored = await RestoreService(
        support,
        workDirectory: root,
      ).restore(File(receipt.path));
      await open();
      await connect();
      expect(store.token.generation, restored.selectedGeneration);
      expect(store.token.generation, greaterThan(1));
      expect(
        await store.getAll(
          'SELECT $columns FROM operation_attempts ORDER BY operation_id',
        ),
        before,
      );
      final count = api.posts.length;
      await sender.send(selected);
      expect(api.posts, hasLength(count));
      expect(
        (await state(session)).issue,
        AnimusWorkoutSendIssue.differentScope,
      );
    },
  );

  test('restore review and quarantined queue fence each request', () async {
    final selected = await sender.select(session);
    for (final category in [
      'restore_newer_work',
      'queue_read_failed',
      'queue_malformed',
      'queue_uncertain_entries',
      'uncertain_queue_entry',
    ]) {
      final id = _uuid.v4();
      await store.writeTransaction(
        (tx) => tx.addReview(
          id: id,
          category: category,
          evidence: localBytes({'synthetic': true}),
        ),
      );
      await sender.send(selected);
      expect(api.posts, isEmpty);
      expect(api.gets, isEmpty);
      expect(
        (await state(session)).issue,
        AnimusWorkoutSendIssue.recoveryBlocked,
      );
      await store.writeTransaction(
        (tx) => tx.execute('INSERT INTO review_decisions VALUES(?,?,?,?,?)', [
          tx.profileId,
          id,
          'keep',
          localBytes({'decision': 'kept_as_evidence'}),
          OperationInstant.now().text,
        ]),
      );
    }
    await sender.send(selected);
    expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
  });

  test(
    'a disconnect after the remote commit prevents a late acknowledgement, and the retry is replayed',
    () async {
      final selected = await sender.select(session);
      final finish = (await frozen(session)).operationId;
      api.beforeReply = (command) async {
        if (command['workout'] != null) await connection.disconnect();
      };
      await sender.send(selected);
      expect(
        await store.getAll(
          'SELECT * FROM operation_attempts WHERE operation_id=?',
          [finish],
        ),
        hasLength(1),
      );
      expect(await outcomes(finish), isEmpty);
      api.beforeReply = null;
      await connection.connect();
      await connection.confirm();
      await sender.send(selected);
      expect(api.committed, hasLength(4));
      expect(api.posts.last, api.posts[3]);
      expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
    },
  );

  test(
    'a generation replacement during a response keeps uncertain evidence without acknowledgement',
    () async {
      final selected = await sender.select(session);
      api.beforeReply = (command) async {
        await store.fenceForReplacement();
      };
      await sender.send(selected);
      expect(api.posts, hasLength(1));
      // The metadata fence blocks every further read through the old handle.
      final disk = sqlite.sqlite3.open(
        store.path,
        mode: sqlite.OpenMode.readOnly,
      );
      try {
        expect(
          disk
              .select('SELECT COUNT(*) AS n FROM operation_attempts')
              .single['n'],
          1,
        );
        expect(
          disk.select('SELECT COUNT(*) AS n FROM attempt_outcomes').single['n'],
          0,
        );
      } finally {
        disk.close();
      }
      expect(store.token.generation, 1);
      expect(store.admission, StoreAdmission.open);
    },
  );

  test('a record of another exercise is rejected, not acknowledged', () async {
    api.invalid = true;
    final selected = await sender.select(session);
    await sender.send(selected);
    expect(api.posts, hasLength(1));
    expect(
      await store.getAll(
        "SELECT * FROM attempt_outcomes WHERE CAST(outcome_bytes AS TEXT) LIKE '%acknowledged%'",
      ),
      isEmpty,
    );
    expect(
      (await state(session)).issue,
      AnimusWorkoutSendIssue.invalidResponse,
    );
    expect((await state(session)).status, AnimusWorkoutSendStatus.uncertain);
  });

  test('a repeated 401 permits one refresh and no write, and reads as '
      'sign in again', () async {
    // No capture holds a 401: the empty-body reply is constructed.
    api.always401 = true;
    final selected = await sender.select(session);
    await sender.send(selected);
    expect(api.gets, hasLength(2));
    expect(api.posts, isEmpty);
    expect(auth.refreshes, 1);
    final refused = await state(session);
    expect(refused.issue, AnimusWorkoutSendIssue.accessDenied);
    expect(refused.httpStatus, 401);
    expect(animusSendMessage(refused), AnimusSendMessage.signInAgain);
  });

  test('a finish answered 401 after its one refresh is stored as before and '
      'reads as sign in again, also after a restart', () async {
    // Constructed: no capture holds a 401. Every finish is answered 401
    // with an empty body; the definitions are the captured ones.
    api.unauthorizedFinish = true;
    await sender.send(await sender.select(session));
    expect(auth.refreshes, 1);
    expect(api.posts, hasLength(5));
    expect(api.posts[4], api.posts[3]);
    final refused = await state(session);
    expect(refused.issue, AnimusWorkoutSendIssue.accessDenied);
    expect(refused.httpStatus, 401);
    expect(animusSendMessage(refused), AnimusSendMessage.signInAgain);
    await reopen();
    final stored = await state(session);
    expect(stored.status, AnimusWorkoutSendStatus.needsReview);
    expect(stored.httpStatus, 401);
    expect(animusSendMessage(stored), AnimusSendMessage.signInAgain);
    expect((await outcomes((await frozen(session)).operationId)).single, {
      'format': 'alkion-native-workout-outcome/1',
      'kind': 'rejected',
      'issue': 'accessDenied',
      'http_status': 401,
    });
    // Signed in again, Try again sends the same bytes.
    api.unauthorizedFinish = false;
    await sender.send(stored);
    expect(api.posts, hasLength(6));
    expect(api.posts[5], api.posts[3]);
    expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
  });

  for (final boundary in ['selection', 'attempt', 'outcome']) {
    test(
      'an SQLite COMMIT failure at $boundary keeps the intent and never sends dependent data',
      () async {
        await sender.close();
        final fault = _CommitFailure(store);
        sender = AnimusWorkoutSender(
          database: fault,
          installationId: store.profile.installationId,
          connection: connection,
          http: api,
          recovery: const HistoricalRecoveryFixture(),
        );
        if (boundary == 'selection') fault.failAt = boundary;
        var selected = await sender.select(session);
        if (boundary == 'selection') {
          expect(selected.issue, AnimusWorkoutSendIssue.localCommitUncertain);
          expect(api.posts, isEmpty);
          selected = await sender.select(session);
        } else {
          if (boundary == 'attempt') fault.failAt = boundary;
          // The finish's acknowledgement is the outcome that fails to commit.
          api.beforeReply = (command) async {
            if (boundary == 'outcome' && command['workout'] != null) {
              fault.failAt = boundary;
              api.beforeReply = null;
            }
          };
          await sender.send(selected);
          expect(api.posts, hasLength(boundary == 'outcome' ? 4 : 0));
        }
        expect(store.poolEpoch, 1);
        expect(store.admission, StoreAdmission.open);
        final exact = api.posts.isEmpty ? null : api.posts.last;
        await sender.send(selected);
        expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
        if (exact != null) expect(api.posts[4], exact);
        expect(api.committed, hasLength(4));
      },
    );
  }

  test(
    'a definition whose acknowledgement was lost is sent again with its bytes by another workout that shares it, which depends on it (C3)',
    () async {
      final row = (await seed.setup('custom_row')).exercise.id;
      api.loseAt = 3;
      await sender.send(await sender.select(session));
      expect(api.posts, hasLength(3));
      expect((await state(session)).status, AnimusWorkoutSendStatus.uncertain);
      final lost = api.posts[2];
      final later = await seed.workout('40-workout-stale-definition-revision');
      // No capture holds a finish of this workout pinning the first
      // revision: its reply is lost.
      api.uncaptured.add(later);
      final next = await sender.select(later);
      final selection = await frozen(later);
      final shared = selection.definitions.single['operation_id'] as String;
      expect(shared, (await frozen(session)).definitions.last['operation_id']);
      await sender.send(next);
      expect(api.posts, hasLength(5));
      // The server answers the repeat as a replay (constructed from the
      // captured create 03: no capture holds a definition replay).
      expect(api.posts[3], lost);
      expect(
        (await outcomes(
          shared,
        )).where((o) => o['kind'] == 'acknowledged').single['replayed'],
        isTrue,
      );
      expect(
        api.posts[4],
        catalogCommandBytes(
          selection.translate().finishCommand(
            definitionRevisions: {row: 1},
            dependencies: [shared],
          ),
        ).wire,
      );
      // The first workout pins the acknowledged revision, written already.
      await sender.send(await state(session));
      expect(api.posts, hasLength(6));
      final finish = _command(api.posts.last);
      expect(finish.containsKey('dependencies'), isFalse);
      expect(
        [
          for (final base in uploadMap(finish['workout'])['definition_bases'])
            uploadMap(base)['revision'],
        ],
        [1, 1, 1],
      );
      expect((await state(session)).readBackVerified, isTrue);
    },
  );

  test(
    'a custom exercise edited without changing its definition is pinned at its acknowledged revision, not written again (C1)',
    () async {
      await sender.send(await sender.select(session));
      expect(api.posts, hasLength(4));
      final row = await editRow();
      final later = await seed.workout('40-workout-stale-definition-revision');
      // No capture holds a finish of this workout pinning the first
      // revision: its reply is lost.
      api.uncaptured.add(later);
      final next = await sender.select(later);
      final selection = await frozen(later);
      // The edit is another local operation with the same definition.
      expect(
        selection.definitions.single['operation_id'],
        isNot((await frozen(session)).definitions.last['operation_id']),
      );
      await sender.send(next);
      expect(api.posts, hasLength(5));
      expect(
        api.posts.last,
        catalogCommandBytes(
          selection.translate().finishCommand(definitionRevisions: {row: 1}),
        ).wire,
      );
    },
  );

  test(
    'an operation an active recovery stage holds blocks the send before any request',
    () async {
      final selected = await sender.select(session);
      final selection = await frozen(session);
      // Constructed: an active stage that names one definition operation of
      // the selection and no local record.
      await store.writeTransaction(
        (tx) => tx.putLocalState(
          LocalStateKind.semanticSetting,
          'animus.recovery.active-stage/1/${sha256.convert(localBytes(selection.binding))}',
          localBytes({
            'format': 'alkion-animus-active-stage/1',
            'blocked_operations': [selection.operations[1]],
            'blocked_local_records': <String>[],
          }),
          expectedRevision: 0,
        ),
      );
      await sender.send(selected);
      expect(api.posts, isEmpty);
      expect(api.gets, isEmpty);
      expect(
        (await state(session)).issue,
        AnimusWorkoutSendIssue.recoveryBlocked,
      );
    },
  );

  test(
    'a workout edited in History after it was selected is not sent',
    () async {
      final selected = await sender.select(session);
      expect(selected.status, AnimusWorkoutSendStatus.ready);
      await historyEdit(session);
      await sender.send(selected);
      expect(api.posts, isEmpty);
      expect(api.gets, isEmpty);
      // The frozen selection stays as evidence; its workout no longer
      // passes the gate, so it needs review.
      final refused = await state(session);
      expect(refused.issue, AnimusWorkoutSendIssue.unsupportedWorkout);
      expect(refused.status, AnimusWorkoutSendStatus.needsReview);
    },
  );

  test(
    'a native selection an older build froze under this binding is never sent, nor its attempts retried (C5)',
    () async {
      api.loseFinish = true;
      await sender.send(await sender.select(session));
      expect(api.posts, hasLength(4));
      // Constructed: the retired native send froze its selections in this
      // format; its finish attempt is still unresolved.
      await rewrite(session, (data) {
        data['format'] = 'alkion-native-workout-selection/1';
        data['translation'] = animusWorkoutTranslation;
      });
      final retained = await frozen(session);
      expect(retained.catalog, isFalse);
      expect(
        await (WorkoutUploadRepository(
          store,
          store.profile.installationId,
        )).attempt(retained.operationId),
        isNotNull,
      );
      final gets = api.gets.length;
      final before = await store.inventory();
      final selected = await sender.select(session);
      expect(selected.selectionId, isEmpty);
      expect(selected.issue, AnimusWorkoutSendIssue.unsupportedWorkout);
      await sender.send((await state(session)));
      expect(api.posts, hasLength(4));
      expect(api.gets, hasLength(gets));
      expect(
        (await state(session)).issue,
        AnimusWorkoutSendIssue.unsupportedWorkout,
      );
      expect(await store.inventory(), before);
    },
  );

  // A native-translation attempt on an operation of a catalog selection,
  // under the current binding, with [bytes].
  Future<void> nativeAttempt(
    FrozenWorkoutSelection selection,
    String operation,
    List<int> bytes,
  ) => store.writeTransaction(
    (tx) => tx
        .execute('INSERT INTO operation_attempts VALUES(?,?,?,?,?,?,?,?,?,?)', [
          tx.profileId,
          'workouts',
          operation,
          _uuid.v4(),
          animusWorkoutTranslation,
          bytes,
          sha256.convert(bytes).toString(),
          localBytes(selection.binding),
          '0',
          '2030-01-01T00:02:00Z',
        ]),
  );

  test(
    'a native attempt a catalog selection\'s finish operation holds is never posted nor read back (C5)',
    () async {
      final selected = await sender.select(session);
      final selection = await frozen(session);
      expect(selection.catalog, isTrue);
      // Constructed: unreachable today. The sender freezes only catalog
      // attempts, and a profile the retired native send used holds its
      // attempts under the native binding, another attachment. Here the
      // finish operation holds an unacknowledged native attempt under the
      // current binding, so only the translation guard keeps it local.
      final bytes = utf8.encode(
        jsonEncode({
          'operation_id': selection.operationId,
          'semantic_version': 'training-workout-v1',
          'base_revision': 0,
          'target': {'kind': 'workout', 'id': session},
          'workout': {'action': 'finish', 'definition_bases': <Object?>[]},
        }),
      );
      await nativeAttempt(selection, selection.operationId, bytes);
      final posts = api.posts.length, gets = api.gets.length;
      final before = await store.inventory();
      await sender.send(selected);
      expect(api.posts, hasLength(posts));
      expect(api.gets, hasLength(gets));
      expect(await store.inventory(), before);
      final refused = await state(session);
      expect(refused.status, AnimusWorkoutSendStatus.needsReview);
      expect(refused.issue, AnimusWorkoutSendIssue.unsupportedWorkout);
      // Tried again, it refuses again before any request.
      await sender.send(refused);
      expect(api.posts, hasLength(posts));
      expect(api.gets, hasLength(gets));
      expect(await store.inventory(), before);
    },
  );

  test(
    'a native attempt of a definition operation is refused before any request, even holding the catalog bytes (C5)',
    () async {
      final selected = await sender.select(session);
      final selection = await frozen(session);
      final definition = selection.translate().definitions.first;
      final operation =
          selection.definitions.firstWhere(
                (d) => d['local_id'] == definition.exerciseId,
              )['operation_id']
              as String;
      // Constructed: unreachable today, as above. The definition operation
      // holds a native attempt whose bytes are the catalog command's, so
      // only the translation check refuses it.
      await nativeAttempt(
        selection,
        operation,
        catalogCommandBytes(
          definition.command(operationId: operation, baseRevision: 0),
        ).wire,
      );
      final posts = api.posts.length, gets = api.gets.length;
      final before = await store.inventory();
      await sender.send(selected);
      expect(api.posts, hasLength(posts));
      expect(api.gets, hasLength(gets));
      expect(await store.inventory(), before);
      final refused = await state(session);
      expect(refused.status, AnimusWorkoutSendStatus.needsReview);
      expect(refused.issue, AnimusWorkoutSendIssue.unsupportedDefinition);
      // Tried again, it refuses again before any request.
      await sender.send(refused);
      expect(api.posts, hasLength(posts));
      expect(api.gets, hasLength(gets));
      expect(await store.inventory(), before);
    },
  );

  test(
    'a selection refuses two definitions whose revisions one local operation wrote',
    () async {
      final exercises = <String>{
        for (final row in await store.getAll(
          'SELECT exercise_id FROM sets WHERE session_id=? ORDER BY set_number',
          [session],
        ))
          row['exercise_id'] as String,
      }.take(2).toList();
      // Constructed: no app action writes two catalog exercises at once.
      // One local action writes a new revision of two, unchanged, so both
      // current revisions are its operation's.
      final base = await store.readTransaction(
        (tx) => tx.latestRevision(
          LocalRef(store.profileId, RecordKind.exercise, exercises.first),
        ),
      );
      await store.apply(
        prepareDomain(
          store,
          RecordKind.exercise,
          LocalActionKind.definitionEdit,
          exercises.first,
          base,
          const {'fields': <String, Object?>{}},
        ).action,
        (tx) async {
          for (final id in exercises) {
            final ref = LocalRef(tx.profileId, RecordKind.exercise, id);
            final row = (await tx.record(ref))!;
            await putDomain(
              tx,
              ref,
              projectionFields(row),
              sourceRevisionId: row['source_revision_id'] as String?,
            );
          }
          return {'ids': exercises};
        },
        expected: store.token,
      );
      final selected = await sender.select(session);
      expect(selected.issue, AnimusWorkoutSendIssue.unsupportedDefinition);
      expect(selected.selectionId, isEmpty);
      expect(api.posts, isEmpty);
    },
  );

  test(
    'a definition its shared operation already wrote differently stops the send before any request',
    () async {
      final row = (await seed.setup('custom_row')).exercise.id;
      final pulls = await seed.workout('40-workout-stale-definition-revision');
      // No capture holds a finish of this workout pinning the first
      // revision: its reply is lost.
      api.uncaptured.add(pulls);
      await sender.send(await sender.select(pulls));
      expect(api.posts, hasLength(2));
      final gets = api.gets.length;
      final selected = await sender.select(session);
      expect(
        (await frozen(session)).definitions.last['operation_id'],
        (await frozen(pulls)).definitions.single['operation_id'],
      );
      // Constructed: every selection of one exercise revision freezes the
      // same definition; this one is changed after it was frozen, so it
      // differs from what their shared operation wrote.
      await rewrite(
        session,
        (data) => data['execution_definitions'][row]['personalGroups'] = [
          'Synthetic group',
          'Synthetic pulls',
        ],
      );
      await sender.send(selected);
      // The press and the hold come first, and are not written either.
      expect(api.posts, hasLength(2));
      expect(api.gets, hasLength(gets));
      final refused = await state(session);
      expect(refused.status, AnimusWorkoutSendStatus.unsupported);
      expect(refused.issue, AnimusWorkoutSendIssue.unsupportedDefinition);
      expect(refused.canRetry, isFalse);
    },
  );

  test(
    'a workout whose definition a later workout edited and sent stays local instead of pinning the stale revision (C3)',
    () async {
      api.loseAt = 3;
      await sender.send(await sender.select(session));
      expect(api.posts, hasLength(3));
      final create = api.posts[2];
      final row = await editRow(groups: {'Synthetic group', 'Synthetic pulls'});
      final later = await seed.workout('40-workout-stale-definition-revision');
      // No capture holds a finish pinning the edit: its reply is lost.
      api.uncaptured.add(later);
      final next = await sender.select(later);
      final selection = await frozen(later);
      final translation = selection.translate();
      final edit = selection.definitions.single['operation_id'] as String;
      await sender.send(next);
      // The lost create is resolved first with its own bytes (a constructed
      // replay), then the edit is written at the revision it made.
      expect(api.posts, hasLength(6));
      expect(api.posts[3], create);
      expect(
        api.posts[4],
        catalogCommandBytes(
          translation.definitions.single.command(
            operationId: edit,
            baseRevision: 1,
          ),
        ).wire,
      );
      expect(
        api.posts[5],
        catalogCommandBytes(
          translation.finishCommand(
            definitionRevisions: {row: 2},
            dependencies: [edit],
          ),
        ).wire,
      );

      // The first workout's definition is no longer the exercise's: it is
      // neither pinned at its revision nor written over the edit.
      await sender.send(await state(session));
      expect(api.posts, hasLength(6));
      expect(
        await store.getAll(
          'SELECT * FROM operation_attempts WHERE operation_id=?',
          [(await frozen(session)).operationId],
        ),
        isEmpty,
      );
      final refused = await state(session);
      expect(refused.status, AnimusWorkoutSendStatus.unsupported);
      expect(refused.issue, AnimusWorkoutSendIssue.unsupportedDefinition);
      expect(refused.canRetry, isFalse);
      // The refusal is not stored: after a restart a tap refuses again
      // before any request.
      await reopen();
      final gets = api.gets.length;
      await sender.send(await state(session));
      expect(api.posts, hasLength(6));
      expect(api.gets, hasLength(gets));
      expect(
        (await state(session)).status,
        AnimusWorkoutSendStatus.unsupported,
      );
    },
  );

  for (final (status, message) in [
    (401, AnimusSendMessage.signInAgain),
    (409, AnimusSendMessage.failedDetails),
  ]) {
    test(
      'a $status met on another workout\'s unresolved definition write reads '
      'as that status on the workout being sent',
      () async {
        api.loseAt = 3;
        await sender.send(await sender.select(session));
        expect(api.posts, hasLength(3));
        final create = api.posts[2];
        final earlier =
            (await frozen(session)).definitions.last['operation_id'] as String;
        await editRow(groups: {'Synthetic group', 'Synthetic pulls'});
        final later = await seed.workout(
          '40-workout-stale-definition-revision',
        );
        api.uncaptured.add(later);
        final next = await sender.select(later);
        expect(
          (await frozen(later)).definitions.single['operation_id'],
          isNot(earlier),
        );
        if (status == 401) {
          // Constructed: no capture holds a 401; empty body, also after the
          // one refresh.
          api.unauthorizedFrom = 4;
        } else {
          // Constructed: the captured 409 of case 40 (`revision_conflict`)
          // answers the repeat of the lost create.
          api.replies['03-definition-custom-row-create'] =
              '40-workout-stale-definition-revision';
        }
        await sender.send(next);
        // The other workout's lost create is posted first, with its bytes,
        // and refused; nothing of this workout is posted.
        expect(api.posts.skip(3), everyElement(create));
        expect(api.posts, hasLength(status == 401 ? 5 : 4));
        final rejected = (await outcomes(
          earlier,
        )).where((o) => o['kind'] == 'rejected').single;
        expect(rejected['http_status'], status);
        final refused = await state(later);
        expect(refused.status, AnimusWorkoutSendStatus.needsReview);
        expect(
          refused.issue,
          status == 401
              ? AnimusWorkoutSendIssue.accessDenied
              : AnimusWorkoutSendIssue.dependencyFailed,
        );
        expect(refused.httpStatus, status);
        expect(animusSendMessage(refused), message);
      },
    );
  }

  test(
    'workouts sent out of order pin a later write of their own definition, and never write an older one over it (C3)',
    () async {
      // The first workout is selected at the custom row's first revision,
      // the second at an edit, the third after the edit is undone.
      final first = await sender.select(session);
      final row = await editRow(groups: {'Synthetic group', 'Synthetic pulls'});
      final pulls = await seed.workout('40-workout-stale-definition-revision');
      final second = await sender.select(pulls);
      await editRow(groups: {'Synthetic group'});
      final third = await _finishController(
        store,
        (await ExerciseRepository.local(store).byId(row))!,
        typed: await seed.setup('custom_row'),
      );
      // No capture holds a finish of these two workouts: their replies are
      // lost.
      api.uncaptured.addAll([pulls, third]);
      await sender.send(await sender.select(third));
      expect(api.posts, hasLength(2));
      expect(
        _command(api.posts.first)['operation_id'],
        (await frozen(third)).definitions.single['operation_id'],
      );

      // The first workout's definition is the one written: pinned.
      await sender.send(first);
      expect(api.posts, hasLength(5));
      expect(
        [
          for (final base in _finishOf(api.posts.last)['definition_bases'])
            uploadMap(base)['revision'],
        ],
        [1, 1, 1],
      );
      expect((await state(session)).readBackVerified, isTrue);

      // The second workout's is older than the one written: never written
      // over it, nor pinned.
      await sender.send(second);
      expect(api.posts, hasLength(5));
      final refused = await state(pulls);
      expect(refused.status, AnimusWorkoutSendStatus.unsupported);
      expect(refused.issue, AnimusWorkoutSendIssue.unsupportedDefinition);
    },
  );

  test(
    'a workout whose definition a later workout wrote, unacknowledged, resolves that write and then never writes its older one over it (C3)',
    () async {
      // The first workout is selected at an edit of the custom row; the
      // second after the edit is undone, so its definition is the newer one.
      final row = await editRow(groups: {'Synthetic group', 'Synthetic pulls'});
      final pulls = await seed.workout('40-workout-stale-definition-revision');
      final first = await sender.select(pulls);
      await editRow(groups: {'Synthetic group'});
      final later = await _finishController(
        store,
        (await ExerciseRepository.local(store).byId(row))!,
        typed: await seed.setup('custom_row'),
      );
      // No capture holds a finish of these two workouts: their replies are
      // lost. The server commits the later workout's create; its reply is
      // lost too.
      api.uncaptured.addAll([pulls, later]);
      api.loseAt = 1;
      await sender.send(await sender.select(later));
      expect(api.posts, hasLength(1));
      final create = api.posts.single;
      final operation =
          (await frozen(later)).definitions.single['operation_id'] as String;
      expect(_command(create)['operation_id'], operation);
      expect(
        [for (final o in await outcomes(operation)) o['kind']],
        ['uncertain'],
      );

      // The first workout resolves the lost create with its own bytes (a
      // constructed replay), and then finds its own definition older than
      // the one written: no edit, no finish.
      await sender.send(first);
      expect(api.posts, hasLength(2));
      expect(api.posts.last, create);
      expect(
        [for (final o in await outcomes(operation)) o['kind']],
        ['uncertain', 'acknowledged'],
      );
      expect(
        await store.getAll(
          'SELECT * FROM operation_attempts WHERE operation_id IN (?,?)',
          [
            (await frozen(pulls)).definitions.single['operation_id'],
            (await frozen(pulls)).operationId,
          ],
        ),
        isEmpty,
      );
      final refused = await state(pulls);
      expect(refused.status, AnimusWorkoutSendStatus.unsupported);
      expect(refused.issue, AnimusWorkoutSendIssue.unsupportedDefinition);
    },
  );

  test(
    'a custom exercise edited without changing its definition after an edit was sent is pinned at that acknowledged revision 2 (C1)',
    () async {
      await sender.send(await sender.select(session));
      expect(api.posts, hasLength(4));
      final row = await editRow(groups: {'Synthetic group', 'Synthetic pulls'});
      final pulls = await seed.workout('40-workout-stale-definition-revision');
      // No capture holds a finish of these two workouts: their replies are
      // lost.
      api.uncaptured.add(pulls);
      await sender.send(await sender.select(pulls));
      expect(api.posts, hasLength(6));
      final edit =
          (await frozen(pulls)).definitions.single['operation_id'] as String;
      expect(_command(api.posts[4])['operation_id'], edit);
      expect(uploadMap(_command(api.posts[4])['definition'])['action'], 'edit');
      expect(
        [for (final o in await outcomes(edit)) o['kind']],
        ['acknowledged'],
      );

      // Another local revision with the same definition: a later workout
      // pins the edit's revision, by its body, and writes nothing.
      await editRow();
      final later = await _finishController(
        store,
        (await ExerciseRepository.local(store).byId(row))!,
        typed: await seed.setup('custom_row'),
      );
      api.uncaptured.add(later);
      final next = await sender.select(later);
      final selection = await frozen(later);
      expect(selection.definitions.single['operation_id'], isNot(edit));
      await sender.send(next);
      expect(api.posts, hasLength(7));
      expect(
        api.posts.last,
        catalogCommandBytes(
          selection.translate().finishCommand(definitionRevisions: {row: 2}),
        ).wire,
      );
    },
  );

  group('a workout that stays local', () {
    Future<void> local(
      String id,
      AnimusWorkoutSendIssue issue, {
      bool keepsSelection = false,
    }) async {
      final before = await store.inventory();
      final selected = await sender.select(id);
      expect(selected.issue, issue);
      expect(selected.selectionId.isNotEmpty, keepsSelection);
      await sender.send(selected);
      expect(api.posts, isEmpty);
      expect(api.gets, isEmpty);
      if (!keepsSelection) expect(await store.inventory(), before);
    }

    test('after a History edit', () async {
      final id = await seed.workout('43-workout-revision-unknown-to-server');
      await historyEdit(id);
      await local(id, AnimusWorkoutSendIssue.unsupportedWorkout);
    });

    test('after it was resumed and finished again', () async {
      final id = await seed.workout(
        '43-workout-revision-unknown-to-server',
        resumed: true,
      );
      await local(id, AnimusWorkoutSendIssue.unsupportedWorkout);
    });

    // A set without catalog evidence is refused by the data layer, so the
    // non-catalog finish normal use still writes is a workout finished with
    // nothing logged (`workoutFinish`).
    test('when it is a native (non-catalog) finish', () async {
      final drafts = DraftStore.local(store);
      await drafts.load();
      final at = DateTime.utc(2026, 10, 30, 14, 51, 50);
      final controller = ActiveSessionController(draftStore: drafts)
        ..seedForTest(
          SessionDraft(
            templateId: null,
            name: 'Custom',
            focus: '',
            startedAt: at.subtract(const Duration(seconds: 260)),
            blocks: [],
          ),
        );
      final String workout;
      try {
        await controller.flushPersistence();
        final repository = WorkoutRepository.local(store);
        controller.prepareFinish(repository, at: at);
        workout = await controller.commitFinish(repository);
      } finally {
        controller.dispose();
      }
      expect(
        (await store.get('SELECT action FROM operations WHERE target_id=?', [
          workout,
        ]))['action'],
        LocalActionKind.workoutFinish.name,
      );
      await local(workout, AnimusWorkoutSendIssue.unsupportedWorkout);
    });

    test('when its finish holds no time evidence', () async {
      final id = await seed.workout(
        '43-workout-revision-unknown-to-server',
        time: false,
      );
      await local(id, AnimusWorkoutSendIssue.missingTimeEvidence);
    });

    for (final (name, metadata) in [
      ('43-workout-revision-unknown-to-server', {'notes': 3}),
      ('46-workout-first-arrival', {'split_label': false}),
    ]) {
      test('when its stored text is $metadata', () async {
        final id = await seed.workout(name, session: metadata);
        await local(id, AnimusWorkoutSendIssue.invalidValues);
      });
    }

    test('unless its stored text is explicitly null', () async {
      final id = await seed.workout(
        '43-workout-revision-unknown-to-server',
        session: {'notes': null},
      );
      expect((await sender.select(id)).status, AnimusWorkoutSendStatus.ready);
    });
  });

  for (final profile in CatalogMeasurementProfileEvidence.definitions.keys) {
    test(
      'a live workout of the $profile profile finished by the controller is ready to send',
      () async {
        final repository = CatalogExecutionRepository.local(store);
        final owned = await repository.commitPrepared(
          await repository.prepareSelection(
            displayLabel: 'Typed $profile',
            customId: _uuid.v4(),
            profile: CatalogMeasurementProfileEvidence.forKey(profile),
            resistanceSource: 'external',
            loadConvention: 'reported_mass',
          ),
        );
        final id = await _finishController(store, owned.exercise, typed: owned);
        final selected = await sender.select(id);
        expect(selected.status, AnimusWorkoutSendStatus.ready);
        expect(selected.issue, isNull);
        final translation = (await frozen(id)).translate();
        expect(translation.workoutId, id);
        expect(translation.elapsedSeconds, 260);
        expect(api.posts, isEmpty);
        expect(api.gets, isEmpty);
      },
    );
  }

  test(
    'a selection is durable and credential-free and freezes its custom definition',
    () async {
      final selected = await sender.select(session);
      expect(selected.status, AnimusWorkoutSendStatus.ready);
      final rows = await store.getAll('SELECT payload_bytes FROM local_state');
      expect(
        rows.any(
          (r) => utf8
              .decode((r['payload_bytes'] as List).cast<int>())
              .contains('synthetic-never-store'),
        ),
        isFalse,
      );
      final row = (await seed.setup('custom_row')).exercise;
      final exercises = ExerciseRepository.local(store);
      final current = (await exercises.byId(row.id))!;
      await exercises.updateExercise(
        row.id,
        ExerciseDraft(
          name: current.name,
          compound: current.compound,
          localRevision: current.localRevision,
          executionDefinition: CatalogExecutionDefinition(
            profile: current.executionDefinition!.profile,
            displayLabel: current.executionDefinition!.displayLabel,
            personalGroups: {'Later local group'},
          ),
        ),
      );
      final preserved = await store.inventory();
      await reopen();
      final restored = await state(session);
      expect(restored.selectionId, selected.selectionId);
      await sender.send(restored);
      expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
      expect(api.posts, hasLength(4));
      expect(
        api.posts.map(utf8.decode).join(),
        isNot(contains('Later local group')),
      );
      final after = await store.inventory();
      for (final table in preserved.keys.where(
        (k) => k != 'operation_attempts' && k != 'attempt_outcomes',
      )) {
        expect(after[table], preserved[table], reason: table);
      }
    },
  );

  group('durable recovery foreground', () {
    late CatalogRecoveryPeer peer;
    setUp(() async {
      await sender.close();
      peer = CatalogRecoveryPeer();
      api = peer;
      sender = AnimusWorkoutSender(
        database: store,
        installationId: store.profile.installationId,
        connection: connection,
        http: peer,
      );
    });

    test(
      'selection discovers first, and each action carries its generation and frozen bytes',
      () async {
        final selected = await sender.select(session);
        expect(selected.selectionId, isNotEmpty);
        expect(peer.posts, isEmpty);
        expect(peer.gets, ['/v1/system/info']);
        final origins = await store.getAll(
          'SELECT * FROM animus_operation_origins',
        );
        expect({
          for (final o in origins) o['operation_id'],
        }, (await frozen(session)).operations.toSet());
        expect(
          origins.every((o) => o['operation_generation'] == peer.generation),
          isTrue,
        );
        await sender.send(selected);
        expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
        expect((await state(session)).readBackVerified, isTrue);
        final actions = peer.requestHeaders
            .where((h) => h.containsKey('X-Hub-Operation-Generation'))
            .toList();
        expect(actions, hasLength(4));
        expect(
          actions.every(
            (h) =>
                h['X-Hub-Recovery-Generation'] == peer.generation &&
                h['X-Hub-Operation-Generation'] == peer.generation,
          ),
          isTrue,
        );
        final attempts = await store.getAll('SELECT * FROM operation_attempts');
        expect(attempts, hasLength(4));
        for (final attempt in attempts) {
          expect(
            (attempt['request_bytes'] as List).cast<int>(),
            peer.committed[attempt['operation_id']],
          );
        }
        expect(
          (await store.get(
            "SELECT count(*) AS n FROM animus_exchange_intents WHERE state='pending'",
          ))['n'],
          0,
        );
      },
    );

    for (final invalid in [
      'profile',
      'duplicate',
      'capability',
      'versions',
      'closed',
    ]) {
      test(
        'an invalid discovery ($invalid) fails before any selection allocation or POST',
        () async {
          switch (invalid) {
            case 'profile':
              peer.profile = 'unknown';
            case 'duplicate':
              peer.duplicateProfile = true;
            case 'capability':
              peer.withheld.add(animusCatalogWorkoutCapability);
            case 'versions':
              peer.withheld.addAll([animusDefinitionV2, animusWorkoutV2]);
            case 'closed':
              peer.info = '00c-system-info-enforced-closed';
          }
          final before = await store.getAll('SELECT * FROM operations');
          final selected = await sender.select(session);
          expect(selected.selectionId, isEmpty);
          if (invalid == 'capability' || invalid == 'versions') {
            expect(selected.issue, AnimusWorkoutSendIssue.capabilityMissing);
          }
          expect(peer.posts, isEmpty);
          expect(
            await store.getAll(
              "SELECT * FROM local_state WHERE state_key LIKE 'animus.native-workout.selection/1/%'",
            ),
            isEmpty,
          );
          expect(
            await store.getAll('SELECT * FROM animus_operation_origins'),
            isEmpty,
          );
          expect(await store.getAll('SELECT * FROM operations'), before);
        },
      );
    }

    test(
      'a changed generation in the first response stops every later action and keeps its raw reply',
      () async {
        final selected = await sender.select(session);
        peer.beforeReply = (_) async {
          peer.generation = '10000000-0000-4000-8000-000000000002';
        };
        await sender.send(selected);
        expect(peer.posts, hasLength(1));
        expect(
          (await state(session)).status,
          AnimusWorkoutSendStatus.needsReview,
        );
        expect(
          await store.getAll('SELECT * FROM animus_recovery_archives'),
          isNotEmpty,
        );
        expect(
          (await store.getAll('SELECT * FROM animus_response_evidence')).any(
            (r) => utf8
                .decode((r['body_bytes'] as List).cast<int>())
                .contains('"record"'),
          ),
          isTrue,
        );
        final requests = peer.gets.length;
        await sender.send(selected);
        expect(peer.posts, hasLength(1));
        expect(peer.gets, hasLength(requests));
      },
    );

    test(
      'a read-back recovery cannot hide behind an earlier acknowledgement',
      () async {
        final selected = await sender.select(session);
        peer.readGeneration = '10000000-0000-4000-8000-000000000002';
        await sender.send(selected);
        expect(peer.posts, hasLength(4));
        expect(
          (await state(session)).issue,
          AnimusWorkoutSendIssue.recoveryBlocked,
        );
        expect(
          (await state(session)).status,
          AnimusWorkoutSendStatus.needsReview,
        );
        expect(
          await store.getAll(
            "SELECT * FROM attempt_outcomes WHERE CAST(outcome_bytes AS TEXT) LIKE '%acknowledged%'",
          ),
          isNotEmpty,
        );
      },
    );

    test(
      'a sign-out during a reply keeps the late acknowledgement only as evidence, with no further POST',
      () async {
        final selected = await sender.select(session);
        peer.beforeReply = (_) async {
          await connection.disconnect();
        };
        await sender.send(selected);
        expect(peer.posts, hasLength(1));
        expect(
          (await state(session)).status,
          isNot(AnimusWorkoutSendStatus.sent),
        );
        expect(
          (await store.getAll('SELECT * FROM animus_response_evidence')).any(
            (r) => utf8
                .decode((r['body_bytes'] as List).cast<int>())
                .contains('"record"'),
          ),
          isTrue,
        );
      },
    );

    test(
      'a same-generation recovery error plus a real capture failure stays fenced after a fresh sender and handle',
      () async {
        await sender.close();
        sender = AnimusWorkoutSender(
          database: FaultDatabase(store, 'full'),
          installationId: store.profile.installationId,
          connection: connection,
          http: peer,
        );
        final selected = await sender.select(session);
        peer.recoveryErrorAt = 1;
        await sender.send(selected);
        expect(peer.posts, hasLength(1));
        await sender.close();
        await store.close();
        await open();
        sender = AnimusWorkoutSender(
          database: store,
          installationId: store.profile.installationId,
          connection: connection,
          http: peer,
        );
        final gets = peer.gets.length;
        await sender.send(selected);
        expect(peer.posts, hasLength(1));
        expect(peer.gets, hasLength(gets));
        expect(
          (await state(session)).issue,
          AnimusWorkoutSendIssue.recoveryBlocked,
        );
      },
    );

    for (final type in ['text/plain; charset=utf-8', 'text/html']) {
      test(
        'a malformed $type 403 on an action settles uncertain without a fence, then the same attempt retries',
        () async {
          final selected = await sender.select(session);
          // No capture holds a refusal that is not JSON: constructed.
          peer
            ..malformedDenyAt = 1
            ..malformedType = type;
          await sender.send(selected);
          expect(peer.posts, hasLength(1));
          expect(peer.committed, isEmpty);
          final summary = await state(session);
          expect(summary.status, AnimusWorkoutSendStatus.uncertain);
          expect(summary.issue, AnimusWorkoutSendIssue.invalidResponse);
          final kinds = [
            for (final o in await store.getAll(
              'SELECT outcome_bytes FROM attempt_outcomes',
            ))
              _command((o['outcome_bytes'] as List).cast<int>())['kind'],
          ];
          expect(kinds, ['uncertain']);
          expect(
            await store.getAll('SELECT * FROM animus_recovery_archives'),
            isEmpty,
          );
          expect(
            (await store.get(
              'SELECT state FROM animus_remote_attachments',
            ))['state'],
            'ready',
          );
          expect(
            (await store.get(
              "SELECT count(*) AS n FROM animus_exchange_intents WHERE state<>'settled'",
            ))['n'],
            0,
          );
          final denied = await store.get(
            'SELECT * FROM animus_response_evidence WHERE http_status=403',
          );
          expect(denied['response_generation'], isNull);
          final exact = List<int>.from(peer.posts.single);
          peer.malformedDenyAt = null;
          await sender.send(selected);
          expect(peer.posts[1], exact);
          expect((await state(session)).status, AnimusWorkoutSendStatus.sent);
        },
      );
    }

    test(
      'a revoked write grant stops after one denied action without disclosing a response generation (C4)',
      () async {
        final selected = await sender.select(session);
        // No capture holds a revoked grant: this 403 is constructed.
        peer.deny = true;
        await sender.send(selected);
        expect(peer.posts, hasLength(1));
        expect(peer.committed, isEmpty);
        expect(
          (await state(session)).issue,
          AnimusWorkoutSendIssue.accessDenied,
        );
        final denied = await store.getAll(
          'SELECT * FROM animus_response_evidence WHERE http_status=403',
        );
        expect(denied.single['response_generation'], isNull);
      },
    );
  });
}
