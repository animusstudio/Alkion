import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/animus/catalog_workout_translation.dart'
    show animusCatalogWorkoutCapability;
import 'package:alkion/animus/config.dart';
import 'package:alkion/animus/connection.dart';
import 'package:alkion/animus/contracts.dart';
import 'package:alkion/animus/ports.dart';
import 'package:alkion/animus/probe.dart';
import 'package:alkion/animus/recovery_protocol.dart';
import 'package:alkion/animus/recovery_review.dart';
import 'package:alkion/animus/remote_recovery_repository.dart';
import 'package:alkion/animus/workout_send.dart';
import 'package:alkion/animus/workout_upload_repository.dart';
import 'package:alkion/animus/workout_translation.dart';
import 'package:alkion/catalog/catalog_bundle.dart' show catalogCanonicalJson;
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/local_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:uuid/uuid.dart';

import '../../tool/alkion_store_recovery.dart' show syntheticProfile;
import 'catalog_send_support.dart';
import 'remote_recovery_repository_test.dart' show localExercise;
import 'support.dart';

const g = '10000000-0000-4000-8000-000000000001',
    nextG = '10000000-0000-4000-8000-000000000002';
const uuid = Uuid();
AnimusHttpResponse reply(
  Object value, {
  String? generation = nextG,
  int status = 200,
}) => AnimusHttpResponse(
  statusCode: status,
  headers: {
    'content-type': 'application/json',
    if (generation != null) 'x-hub-recovery-generation': generation,
  },
  body: utf8.encode(jsonEncode(value)),
);

/// The captured enforced-open system information (case 00d) under
/// [generation]: the catalog capability and the v2 versions.
Map<String, Object?> info(String generation) {
  final value = catalogFixture('00d-system-info-enforced-open.response.json');
  (value['recovery'] as Map)['generation'] = generation;
  return value;
}

/// A captured record (the `record` of an action result, or a read) with its
/// typed body's `ref` naming [id] and its definition closure [bases].
Map<String, dynamic> recordOf(
  String file,
  String id, {
  List<String> bases = const [],
}) {
  var value = catalogFixture(file);
  if (value['record'] != null) value = uploadMap(value['record']);
  final kind = value['kind'] as String;
  final member = value.keys.singleWhere((k) => k != 'kind');
  final body = value[member] as Map;
  body['ref'] = {'kind': kind, 'id': id};
  if (kind == 'workout') {
    body[member == 'workout' ? 'reference_bases' : 'definition_bases'] = [
      for (final base in bases)
        {
          'target': {'kind': 'exercise', 'id': base},
          'revision': 1,
        },
    ];
  }
  return value;
}

final class Peer implements AnimusUploadHttpPort {
  Peer(this.store, this.config);
  final LocalDatabase store;
  final AnimusConfig config;
  String generation = nextG;
  final records = <String, Map<String, dynamic>>{};
  final gets = <String>[],
      posts = <List<int>>[],
      postHeaders = <Map<String, String>>[];
  final overrides = <String, AnimusHttpResponse>{};
  Future<void> Function(String)? before;
  AnimusHttpResponse? postReply;
  bool loseReply = false;
  Completer<void>? pending, entered;
  Future<void> journal() async {
    expect(
      (await store.getAll(
        "SELECT * FROM animus_exchange_intents WHERE state='pending'",
      )).length,
      1,
    );
  }

  @override
  Future<AnimusHttpResponse> get({
    required Uri uri,
    required Map<String, String> headers,
    required int maxResponseBytes,
    required Duration timeout,
  }) async {
    await journal();
    gets.add(uri.path);
    await before?.call(uri.path);
    if (uri.path == '/v1/system/info') {
      return reply(info(generation), generation: generation);
    }
    expect(headers[recoveryGenerationHeader], isNotNull);
    final key = '${uri.pathSegments[4]}/${uri.pathSegments.last}';
    if (overrides.containsKey(key)) return overrides[key]!;
    final record = records[key];
    return record == null
        ? reply({'error': 'not_found'}, generation: generation, status: 404)
        : reply(record, generation: generation);
  }

  @override
  Future<AnimusHttpResponse> post({
    required Uri uri,
    required Map<String, String> headers,
    required List<int> body,
    required int maxResponseBytes,
    required Duration timeout,
  }) async {
    await journal();
    posts.add(List.of(body));
    postHeaders.add(Map.of(headers));
    entered?.complete();
    await pending?.future;
    if (loseReply) throw const AnimusHttpFailure(AnimusHttpFailureKind.offline);
    return postReply ??
        reply(
          {'error': 'operation_recovery_required'},
          generation: generation,
          status: 409,
        );
  }

  @override
  Future<void> cancel() async {}
  @override
  Future<void> close() async {}
}

final class Auth implements AnimusAuthPort {
  Auth(this.config);
  final AnimusConfig config;
  AnimusAuthSession get session => AnimusAuthSession(
    identity: AnimusIdentity(
      issuer: config.issuer,
      subject: 'synthetic-review',
    ),
    accessToken: 'synthetic-token',
    expiresAt: DateTime.utc(2100),
  );
  @override
  Future<AnimusAuthSession?> authorize({
    AnimusAuthIntent intent = AnimusAuthIntent.signIn,
  }) async => session;
  @override
  Future<AnimusAuthSession?> restore() async => session;
  @override
  Future<AnimusAuthSession?> refresh() async => session;
  @override
  Future<void> retain(AnimusAuthSession session) async {}
  @override
  Future<void> cancel() async {}
  @override
  Future<bool> signOut() async {
    await clearForConnect();
    return true;
  }

  @override
  Future<void> clearForConnect() async {}
  @override
  Future<void> close() async {}
}

final class Probe implements AnimusProbePort {
  @override
  Future<AnimusProbeResult> verify(AnimusAuthSession session) async =>
      AnimusProbeResult.verified;
  @override
  Future<void> cancel() async {}
  @override
  Future<void> close() async {}
}

final class AdoptionFault implements LocalDatabase {
  AdoptionFault(this.store);
  final LocalStore store;
  bool armed = true;
  @override
  String get profileId => store.profileId;
  @override
  StoreToken get token => store.token;
  @override
  Future<T> readTransaction<T>(
    Future<T> Function(LocalRead) callback, {
    StoreToken? expected,
  }) => store.readTransaction(callback, expected: expected);
  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) => store.writeTransaction((tx) async {
    final before = await tx.getOptional(
      'SELECT state FROM animus_remote_attachments LIMIT 1',
    );
    final result = await callback(tx);
    final after = await tx.getOptional(
      'SELECT state FROM animus_remote_attachments LIMIT 1',
    );
    if (armed &&
        before?['state'] == 'recovery_required' &&
        after?['state'] == 'ready') {
      armed = false;
      await tx.execute('INSERT INTO operation_dependencies VALUES(?,?,?,?)', [
        tx.profileId,
        'workouts',
        'missing-owner',
        'missing-dependency',
      ]);
    }
    return result;
  }, expected: expected);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A locally finished catalog workout of one set, stored the way the app
/// stores it: a custom catalog exercise, or the one of [exercise], and a set
/// with its catalog bytes. Returns the session and its exercise selection.
Future<(String, CatalogOwnedSelection)> localWorkout(
  LocalStore store, {
  CatalogOwnedSelection? exercise,
}) async {
  final repository = CatalogExecutionRepository.local(store);
  final owned =
      exercise ??
      await repository.commitPrepared(
        await repository.prepareSelection(
          displayLabel: 'Synthetic local exercise',
          customId: uuid.v4(),
          profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
        ),
      );
  final selection = owned.selection, exerciseId = owned.exercise.id;
  final id = uuid.v4(), draftId = uuid.v4();
  var draftRevision = 0;
  await store.writeTransaction((tx) async {
    final prior = await tx.localState(LocalStateKind.draft, 'active');
    draftRevision = (prior?['revision'] as int? ?? 0) + 1;
    await tx.putLocalState(
      LocalStateKind.draft,
      'active',
      localBytes({'draftId': draftId}),
      expectedRevision: draftRevision - 1,
    );
  });
  final repo = WorkoutRepository.local(store);
  final prepared = repo.prepareFinish(
    write: SessionWrite(
      id: id,
      dateIso: '2030-01-01',
      splitLabel: 'Synthetic local workout',
      durationMin: 1,
      sets: [
        SetWrite(
          id: uuid.v4(),
          exerciseId: exerciseId,
          setNumber: 1,
          weightKg: '60.00',
          reps: 8,
          rir: 2,
          isWarmup: false,
          catalog: CatalogSetEvidence(
            selection: selection,
            metrics: {
              'reported_load': CatalogMetricEvidence.fromInput(
                '60.00',
                metric: 'reported_load',
                unit: 'kg',
              ),
              'repetitions': CatalogMetricEvidence.fromInput(
                '8',
                metric: 'repetitions',
                unit: 'count',
              ),
            },
          ),
          blockId: uuid.v4(),
        ),
      ],
    ),
    baseRevision: 0,
    setBases: {},
    recovery: {'synthetic': true},
    draftRevision: draftRevision,
    draftId: draftId,
    finishTimeEvidence: {
      'format': 'alkion-native-finish-time/1',
      'finished_at': '2030-01-01T12:00:00Z',
      'offset_minutes': 0,
      'timezone': 'synthetic-utc',
      'elapsed_seconds': 60,
    },
    dependencies: owned.dependencies,
  );
  await repo.commitPrepared(prepared);
  return (id, owned);
}

void main() {
  late Directory root;
  late LocalStore store;
  late AnimusConfig config;
  late AnimusConnectionController connection;
  late Peer peer;
  late AnimusRecoveryReview review;
  late RemoteRecoveryBinding binding;
  Map<String, dynamic> valueBinding() => workoutBinding(
    store.profile.installationId,
    store.token,
    config,
    connection.identity!,
  );
  Future<void> setupReview({LocalDatabase? database}) async {
    peer = Peer(store, config);
    review = AnimusRecoveryReview(
      database: database ?? store,
      installationId: store.profile.installationId,
      connection: connection,
      http: peer,
    );
    binding = RemoteRecoveryBinding.fromWorkoutBinding(valueBinding());
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-recovery-review-');
    final profile = await syntheticProfile(root);
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    config = syntheticAnimusConfig();
    connection = AnimusConnectionController(
      config: config,
      auth: Auth(config),
      probe: Probe(),
    );
    await connection.connect();
    await connection.confirm();
    await setupReview();
  });
  tearDown(() async {
    await review.close();
    review.dispose();
    await connection.close();
    connection.dispose();
    await store.close();
    await root.delete(recursive: true);
  });
  Future<void> fence({bool initial = false}) async {
    final protocol = DurableAnimusRecovery(store, binding);
    if (!initial) {
      await protocol.discover(
        (_) async => reply(info(g), generation: g),
        () => true,
      );
    }
    if (initial) {
      await expectLater(
        protocol.discover(
          (_) async => reply(info(g), generation: g),
          () => true,
        ),
        throwsA(isA<AnimusRecoveryFailure>()),
      );
    } else {
      await expectLater(
        protocol.exchange(
          const RemoteApiRequest.read('definitions', g),
          (_) async => reply(
            {'error': 'operation_recovery_required'},
            generation: g,
            status: 409,
          ),
          () => true,
          (_) {},
        ),
        throwsA(isA<AnimusRecoveryFailure>()),
      );
    }
  }

  // The cable pull workout of case 46, stored the way the app stores it and
  // selected under the current binding, with its definition (case 44)
  // attempted as the sender freezes it and, when [acknowledged],
  // acknowledged with the captured reply's record, as [alterRecord] leaves
  // it. Returns the definition's operation, its target, request bytes and
  // reply, and the session.
  Future<(String, String, List<int>, Map<String, dynamic>, String)> retained({
    bool acknowledged = true,
    bool capture = true,
    void Function(Map<String, dynamic> record)? alterRecord,
  }) async {
    final session = await CatalogSeed(
      store,
    ).workout('46-workout-first-arrival');
    final protocol = DurableAnimusRecovery(store, binding);
    await protocol.discover(
      (_) async => reply(info(g), generation: g),
      () => true,
    );
    final uploads = WorkoutUploadRepository(
      store,
      store.profile.installationId,
    );
    final selection = await uploads.select(
      session,
      valueBinding(),
      () {},
      prepareOrigins: (tx, s) => protocol.prepareSelectionTx(tx, s.operations),
    );
    final definition = selection.definitions.single;
    final op = definition['operation_id'] as String;
    final command = selection.translate().definitions.single.command(
      operationId: op,
    );
    final attempt = await uploads.freezeAttempt(
      selection,
      valueBinding(),
      command,
      () {},
    );
    final api = CatalogSendApi()..align('44-definition-pull-create', command);
    expect(api.problems, isEmpty);
    final response = uploadMap(
      jsonDecode(
        utf8.decode(
          api.mapped(catalogResponseBytes('44-definition-pull-create')),
        ),
      ),
    );
    if (acknowledged) {
      final record = uploadMap(jsonDecode(jsonEncode(response['record'])));
      alterRecord?.call(record);
      await uploads.outcome(selection, valueBinding(), attempt, {
        'kind': 'acknowledged',
        'record': record,
      }, () {});
    }
    if (capture) {
      await expectLater(
        protocol.exchange(
          const RemoteApiRequest.read('definitions', g),
          (_) async => reply(
            {'error': 'operation_recovery_required'},
            generation: g,
            status: 409,
          ),
          () => true,
          (_) {},
        ),
        throwsA(isA<AnimusRecoveryFailure>()),
      );
    }
    return (
      op,
      definition['target_id'] as String,
      attempt.bytes,
      response,
      session,
    );
  }

  // Evidence the retired native send left under [value]: an offline
  // exercise's definition attempt with synthetic native bytes, its
  // acknowledgement when [acknowledged], an unacknowledged native finish
  // attempt of [session]'s stored finish, both operations' origins, and a
  // native frozen selection of [session]. Returns the definition and finish
  // operations.
  Future<(String, String)> nativeEvidence(
    String session,
    Map<String, dynamic> value, {
    bool acknowledged = true,
  }) async {
    final scope = RemoteRecoveryBinding.fromWorkoutBinding(value);
    final op = await localExercise(store, 'Native evidence');
    final protocol = DurableAnimusRecovery(store, scope);
    await protocol.discover(
      (_) async => reply(info(g), generation: g),
      () => true,
    );
    final target = uuid.v4(), workout = uuid.v4();
    final bytes = utf8.encode(
      jsonEncode({
        'operation_id': op,
        'semantic_version': 'training-definition-v1',
        'base_revision': 0,
        'target': {'kind': 'exercise', 'id': target},
        'definition': {
          'action': 'create',
          'definition': {
            'name': {'state': 'valid', 'value': 'Native evidence'},
          },
        },
      }),
    );
    // Constructed: the native v1 record the definition was acknowledged with.
    final record = {
      'kind': 'exercise',
      'definition': {
        'ref': {'kind': 'exercise', 'id': target},
        'revision': 1,
        'deleted_at': null,
        'field_attribution': {
          'name': {'layer': 'source', 'operation_id': op, 'revision': 1},
        },
      },
    };
    // A frozen selection holds the session's stored finish action.
    final finish = jsonDecode(
      utf8.decode(
        ((await store.get(
                  "SELECT o.input_bytes FROM operations o JOIN record_revisions r ON r.profile_id=o.profile_id AND r.operation_id=o.operation_id WHERE r.kind='workout' AND r.record_id=?",
                  [session],
                ))['input_bytes']
                as List)
            .cast<int>(),
      ),
    );
    final finishOp = finish['operation_id'] as String;
    final finishBytes = utf8.encode(
      jsonEncode({
        'operation_id': finishOp,
        'semantic_version': 'training-workout-v1',
        'base_revision': 0,
        'target': {'kind': 'workout', 'id': workout},
        'workout': {
          'action': 'finish',
          'definition_bases': [
            {
              'target': {'kind': 'exercise', 'id': target},
              'revision': 1,
            },
          ],
        },
      }),
    );
    final attempt = uuid.v4();
    await store.writeTransaction((tx) async {
      await protocol.prepareSelectionTx(tx, [op, finishOp]);
      for (final (operation, id, request, at) in [
        (op, attempt, bytes, '2030-01-01T00:00:00Z'),
        (finishOp, uuid.v4(), finishBytes, '2030-01-01T00:02:00Z'),
      ]) {
        await tx.execute(
          'INSERT INTO operation_attempts VALUES(?,?,?,?,?,?,?,?,?,?)',
          [
            tx.profileId,
            'workouts',
            operation,
            id,
            animusWorkoutTranslation,
            Uint8List.fromList(request),
            sha256.convert(request).toString(),
            scope.bytes,
            '0',
            at,
          ],
        );
      }
      if (acknowledged) {
        await tx.execute(
          'INSERT INTO attempt_outcomes VALUES(?,?,?,?,?,?,?,?)',
          [
            tx.profileId,
            'workouts',
            op,
            attempt,
            uuid.v4(),
            localBytes({'kind': 'acknowledged', 'record': record}),
            null,
            '2030-01-01T00:01:00Z',
          ],
        );
      }
      await tx.putLocalState(
        LocalStateKind.semanticSetting,
        'animus.native-workout.selection/1/$session',
        localBytes({
          'format': 'alkion-native-workout-selection/1',
          'translation': animusWorkoutTranslation,
          'selection_id': uuid.v4(),
          'session_id': session,
          'target_id': workout,
          'binding': value,
          'finish': finish,
          'definitions': [
            {
              'local_id': uuid.v4(),
              'target_id': target,
              'chain': [
                {
                  'action': {'operation_id': op},
                },
              ],
            },
          ],
        }),
        expectedRevision: 0,
      );
    });
    return (op, finishOp);
  }

  test(
    'construction/load is local-only; empty current server comparison is finite and explicitly incomplete',
    () async {
      expect(peer.gets, isEmpty);
      await review.load();
      expect(peer.gets, isEmpty);
      expect(review.snapshot, isNull);
      await fence();
      await review.load();
      expect(review.snapshot!.required, true);
      expect(peer.gets, isEmpty);
      await review.compare();
      expect(review.issue, isNull);
      final stage = review.snapshot!.stage!;
      expect(stage.verified, true);
      expect(stage.targets.length, 1);
      expect(stage.inventory['coverage'], 'incomplete-known-targets');
      expect(stage.count(RecoveryComparison.uncertainMissing), 1);
      expect(review.snapshot!.canAdopt, true);
      await review.adopt(stage.id);
      expect(review.snapshot!.adopted, true);
      expect(peer.posts, isEmpty);
    },
  );
  test(
    'missing acknowledged copies remain unresolved; adoption preserves every old byte and blocks ordinary actions',
    () async {
      final (op, _, bytes, _, _) = await retained();
      final before = await store.inventory();
      await review.compare();
      final stage = review.snapshot!.stage!;
      expect(stage.count(RecoveryComparison.acknowledgedMissing), 1);
      await review.adopt(stage.id);
      expect(review.snapshot!.adopted, true);
      expect(review.snapshot!.required, false);
      final after = await store.inventory();
      for (final table in [
        'operations',
        'operation_attempts',
        'attempt_outcomes',
        'record_revisions',
        'exercises',
        'catalog_pins',
        'replica_rows',
        'replica_checkpoints',
      ]) {
        expect(after[table], before[table], reason: table);
      }
      expect(await RemoteRecoveryRepository(store).operationOrigin(op), g);
      final repo = RemoteRecoveryRepository(store);
      final attempt = (await store.getAll(
        'SELECT * FROM operation_attempts',
      )).single;
      await expectLater(
        repo.beginExchange(
          binding.id,
          RemoteApiRequest.action(
            op,
            attempt['attempt_id'] as String,
            sha256.convert(bytes).toString(),
          ),
        ),
        throwsA(isA<StoreException>()),
      );
      expect(peer.posts, isEmpty);
    },
  );
  test(
    'a retained exercise acknowledgement holding a malformed closure member still compares and adopts',
    () async {
      // Constructed: the acknowledged v2 exercise record with a closure
      // member an exercise record does not carry; only a workout's is read.
      final (_, target, _, _, _) = await retained(
        alterRecord: (record) =>
            (record['definition_v2'] as Map)['definition_bases'] = 'not a list',
      );
      await review.compare();
      expect(review.issue, isNull);
      final stage = review.snapshot!.stage!;
      expect(
        stage.comparisons['definitions/$target'],
        RecoveryComparison.acknowledgedMissing,
      );
      await review.adopt(stage.id);
      expect(review.issue, isNull);
      expect(review.snapshot!.adopted, isTrue);
      expect(peer.posts, isEmpty);
    },
  );
  for (final current in ['v2', 'v1']) {
    test(
      'changed and older current $current records cannot be presented as the retained acknowledgement',
      () async {
        final (_, target, _, response, _) = await retained();
        // Constructed: the acknowledged record at a later revision.
        final record = Map<String, dynamic>.from(response['record'] as Map);
        (record['definition_v2'] as Map)['revision'] = 2;
        // A v1 record of the same target is still read, and is not the
        // acknowledged v2 one.
        peer.records['definitions/$target'] = current == 'v2'
            ? record
            : recordOf('53-definition-v1-read.response.json', target);
        await review.compare();
        expect(review.issue, isNull);
        expect(review.snapshot!.stage!.count(RecoveryComparison.changed), 1);
      },
    );
  }
  for (final (shape, other) in [
    ('workout', 'definition'),
    ('workout_v2', 'definition_v2'),
    ('workout_v2', 'workout'),
  ]) {
    test(
      'workout200 holding $shape with another typed record member ($other) cannot stage or enable adoption',
      () async {
        final (_, _, _, _, session) = await retained();
        final acknowledgements = await store.getAll(
          'SELECT * FROM attempt_outcomes',
        );
        final record = shape == 'workout'
            ? recordOf('54-workout-v1-finish.response.json', session)
            : recordOf('46-workout-first-arrival.response.json', session);
        // Constructed: a second typed member beside the captured one.
        record[other] = {
          'ref': {
            'kind': other.startsWith('workout') ? 'workout' : 'exercise',
            'id': other.startsWith('workout') ? session : config.probeRecordId,
          },
          'revision': 1,
        };
        peer.records['workouts/$session'] = record;
        await review.compare();
        expect(review.issue, isNotNull);
        expect(review.snapshot!.required, true);
        expect(review.snapshot!.canAdopt, false);
        expect(
          await store.getAll(
            "SELECT * FROM animus_recovery_stage_rows WHERE dataset='workouts' AND target_id=?",
            [session],
          ),
          isEmpty,
        );
        expect(
          await store.getAll('SELECT * FROM attempt_outcomes'),
          acknowledgements,
        );
        expect(peer.posts, isEmpty);
      },
    );
  }

  // Constructed: captured current v2 records, each breaking one acceptance
  // rule of the review's read.
  for (final (name, dataset, alter)
      in <(String, String, void Function(Map<String, dynamic>))>[
        (
          'v2 workout under another semantic version',
          'workouts',
          (v) => (v['workout_v2'] as Map)['semantic_version'] =
              'training-workout-v1',
        ),
        (
          'v2 workout without definition_bases',
          'workouts',
          (v) => (v['workout_v2'] as Map).remove('definition_bases'),
        ),
        (
          'v2 definition under another semantic version',
          'definitions',
          (v) => (v['definition_v2'] as Map)['semantic_version'] =
              'training-definition-v1',
        ),
        (
          'v2 definition without its definition map',
          'definitions',
          (v) => (v['definition_v2'] as Map).remove('definition'),
        ),
        (
          'v2 definition whose definition is not a map',
          'definitions',
          (v) => (v['definition_v2'] as Map)['definition'] = 'not a map',
        ),
      ]) {
    test('a current $name cannot stage or enable adoption', () async {
      final (_, target, _, response, session) = await retained();
      final acknowledgements = await store.getAll(
        'SELECT * FROM attempt_outcomes',
      );
      final id = dataset == 'workouts' ? session : target;
      final value = dataset == 'workouts'
          ? recordOf('49-workout-retry-read.response.json', session)
          : uploadMap(jsonDecode(jsonEncode(response['record'])));
      alter(value);
      peer.records['$dataset/$id'] = value;
      await review.compare();
      expect(review.issue, RecoveryReviewIssue.unavailable);
      expect(review.snapshot!.required, isTrue);
      expect(review.snapshot!.canAdopt, isFalse);
      expect(
        await store.getAll(
          'SELECT * FROM animus_recovery_stage_rows WHERE dataset=? AND target_id=?',
          [dataset, id],
        ),
        isEmpty,
      );
      expect(
        await store.getAll('SELECT * FROM attempt_outcomes'),
        acknowledgements,
      );
      expect(peer.posts, isEmpty);
    });
  }

  test(
    'the probe reads a v2 definition only under its semantic version and with its definition map',
    () {
      final id = uuid.v4();
      bool valid(void Function(Map<String, dynamic>) alter) {
        final value = recordOf('44-definition-pull-create.response.json', id);
        alter(value);
        return validRecoveryDefinition(reply(value), id);
      }

      expect(valid((_) {}), isTrue);
      // Constructed: the captured record with one rule broken.
      expect(
        valid(
          (v) => (v['definition_v2'] as Map)['semantic_version'] =
              'training-definition-v1',
        ),
        isFalse,
      );
      expect(
        valid((v) => (v['definition_v2'] as Map).remove('semantic_version')),
        isFalse,
      );
      expect(
        valid((v) => (v['definition_v2'] as Map).remove('definition')),
        isFalse,
      );
      expect(
        valid((v) => (v['definition_v2'] as Map)['definition'] = ['not a map']),
        isFalse,
      );
    },
  );

  for (final failure in ['denied', 'changed-G', 'missing-G', 'malformed']) {
    test(
      '$failure during finite staging preserves partial evidence and prohibits adoption',
      () async {
        final (_, target, _, _, _) = await retained();
        peer.overrides['definitions/$target'] = failure == 'denied'
            ? reply({'error': 'forbidden'}, generation: null, status: 403)
            : failure == 'changed-G'
            ? reply({'kind': 'exercise'}, generation: g)
            : failure == 'missing-G'
            ? reply({'kind': 'exercise'}, generation: null)
            : reply({'kind': 'exercise'});
        await review.compare();
        expect(review.issue, isNotNull);
        expect(review.snapshot!.canAdopt, false);
        expect(review.snapshot!.required, true);
        if (failure == 'denied') {
          expect(review.issue, RecoveryReviewIssue.accessDenied);
        }
        expect(
          await store.getAll(
            "SELECT * FROM animus_recovery_stage_rows WHERE availability='missing' AND target_id=?",
            [target],
          ),
          isEmpty,
        );
        final gets = peer.gets.length;
        await review.adopt(review.snapshot!.stage!.id);
        expect(peer.gets.length, gets);
        expect(peer.posts, isEmpty);
      },
    );
  }
  test(
    'partial stage and a competing repository cannot activate or overwrite a newer stage',
    () async {
      await fence();
      final repo = RemoteRecoveryRepository(store),
          other = RemoteRecoveryRepository(store);
      final first = await repo.beginReviewDiscovery(binding, () {});
      final stage = await repo.startStage(
        binding,
        first,
        generation: nextG,
        probeId: config.probeRecordId,
        body: utf8.encode(jsonEncode(info(nextG))),
        current: () {},
      );
      await expectLater(
        repo.adoptStage(stage.id, nextG, () {}),
        throwsA(isA<StoreException>()),
      );
      final next = await other.beginReviewDiscovery(binding, () {});
      final newer = await other.startStage(
        binding,
        next,
        generation: nextG,
        probeId: config.probeRecordId,
        body: utf8.encode(jsonEncode(info(nextG))),
        current: () {},
      );
      await expectLater(
        repo.beginStageRead(stage.id, stage.targets.single, () {}),
        throwsA(isA<StoreException>()),
      );
      expect((await other.reviewSnapshot(binding))!.stage!.id, newer.id);
      expect(
        await store.getAll('SELECT * FROM animus_recovery_stages'),
        hasLength(2),
      );
    },
  );
  test(
    'true adoption COMMIT failure rolls back G/pointer together and survives fresh handle',
    () async {
      await fence();
      await review.close();
      review = AnimusRecoveryReview(
        database: AdoptionFault(store),
        installationId: store.profile.installationId,
        connection: connection,
        http: peer,
      );
      await review.compare();
      final stage = review.snapshot!.stage!;
      await review.adopt(stage.id);
      expect(review.issue, RecoveryReviewIssue.localRecovery);
      expect(
        (await RemoteRecoveryRepository(store).state(binding.id)).generation,
        g,
      );
      expect(
        (await RemoteRecoveryRepository(store).state(binding.id)).ready,
        false,
      );
      expect(
        await store.getAll(
          "SELECT * FROM local_state WHERE state_key LIKE 'animus.recovery.active-stage/1/%'",
        ),
        isEmpty,
      );
      await review.close();
      final profile = store.profile;
      await store.close();
      store = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
      );
      expect(
        (await RemoteRecoveryRepository(store).state(binding.id)).ready,
        false,
      );
      await localExercise(store, 'Offline editing after failed adoption');
    },
  );
  test(
    'adoption rechecks candidate G and current admission; permission revocation is never absence',
    () async {
      await fence();
      await review.compare();
      final stage = review.snapshot!.stage!;
      peer.generation = g;
      await review.adopt(stage.id);
      expect(review.snapshot!.adopted, false);
      expect(review.snapshot!.canAdopt, false);
      expect(
        (await RemoteRecoveryRepository(store).state(binding.id)).generation,
        g,
      );
    },
  );
  test(
    'old work needs explicit exact reviewed retry; one tap preserves bytes/O and cannot revive prior status',
    () async {
      final (op, _, bytes, response, session) = await retained(
        acknowledged: false,
      );
      await review.compare();
      await review.adopt(review.snapshot!.stage!.id);
      expect(await review.canRetry(session), true);
      expect(peer.posts, isEmpty);
      final before = await store.getAll('SELECT * FROM attempt_outcomes');
      peer.postReply = reply(response);
      final scope = (await review.prepareRetry(session))!;
      await review.retryReviewed(scope);
      expect(review.reviewedReply, true);
      expect(peer.posts.single, bytes);
      expect(peer.postHeaders.single[operationGenerationHeader], g);
      expect(peer.postHeaders.single[recoveryGenerationHeader], nextG);
      expect(await store.getAll('SELECT * FROM attempt_outcomes'), before);
      expect(await RemoteRecoveryRepository(store).operationOrigin(op), g);
      expect(
        await RemoteRecoveryRepository(store).operationBlocked(binding.id, op),
        true,
      );
      await review.retryReviewed(scope);
      expect(peer.posts, hasLength(1));
      expect(
        await store.getAll(
          'SELECT * FROM animus_exchange_intents WHERE exchange_id=?',
          [scope.journalId],
        ),
        hasLength(1),
      );
    },
  );
  for (final failure in ['denied-review', 'lost-reply', 'sign-out']) {
    test(
      'reviewed retry $failure keeps old evidence and never sends a second request automatically',
      () async {
        final (_, _, bytes, response, session) = await retained(
          acknowledged: false,
        );
        await review.compare();
        await review.adopt(review.snapshot!.stage!.id);
        final scope = (await review.prepareRetry(session))!;
        peer.loseReply = failure == 'lost-reply';
        Future<void>? sending;
        if (failure == 'sign-out') {
          peer.pending = Completer<void>();
          peer.entered = Completer<void>();
          peer.postReply = reply(response);
          sending = review.retryReviewed(scope);
          await peer.entered!.future;
          await connection.disconnect();
          peer.pending!.complete();
        }
        await (sending ?? review.retryReviewed(scope));
        expect(peer.posts, hasLength(1));
        expect(peer.posts.single, bytes);
        expect(review.reviewedReply, false);
        expect(
          (await RemoteRecoveryRepository(store).state(binding.id)).ready,
          false,
        );
        final count = peer.gets.length;
        await review.retryReviewed(scope);
        expect(peer.posts, hasLength(1));
        expect(peer.gets.length, count);
      },
    );
  }
  // Constructed replies to a reviewed retry of the v2 definition attempt,
  // each from its captured reply (case 44, position 3) with one rule broken.
  for (final (name, alter) in <(String, void Function(Map<String, dynamic>))>[
    ('position -1', (v) => v['position'] = -1),
    ('no position', (v) => v.remove('position')),
    (
      'a record at another revision',
      (v) => ((v['record'] as Map)['definition_v2'] as Map)['revision'] = 2,
    ),
    (
      'a record holding both shapes',
      (v) => (v['record'] as Map)['definition'] =
          (v['record'] as Map)['definition_v2'],
    ),
    (
      'a v1 record for the v2 command',
      (v) {
        final record = v['record'] as Map;
        record['definition'] = {
          ...(record.remove('definition_v2') as Map)
            ..remove('semantic_version'),
          'field_attribution': <String, Object?>{},
        };
      },
    ),
  ]) {
    test(
      'a reviewed retry answered with $name is refused and fences, as any bad reply',
      () async {
        final (_, _, bytes, response, session) = await retained(
          acknowledged: false,
        );
        await review.compare();
        await review.adopt(review.snapshot!.stage!.id);
        final outcomes = await store.getAll('SELECT * FROM attempt_outcomes');
        final value = uploadMap(jsonDecode(jsonEncode(response)));
        alter(value);
        peer.postReply = reply(value);
        await review.retryReviewed((await review.prepareRetry(session))!);
        expect(peer.posts.single, bytes);
        expect(review.issue, RecoveryReviewIssue.unavailable);
        expect(review.reviewedReply, isFalse);
        expect(
          (await RemoteRecoveryRepository(store).state(binding.id)).ready,
          isFalse,
        );
        expect(review.snapshot!.required, isTrue);
        expect(await store.getAll('SELECT * FROM attempt_outcomes'), outcomes);
        expect(await review.prepareRetry(session), isNull);
        expect(peer.posts, hasLength(1));
      },
    );
  }

  test(
    'a reviewed retry of a v2 command accepts its record at position 0',
    () async {
      final (_, _, bytes, response, session) = await retained(
        acknowledged: false,
      );
      await review.compare();
      await review.adopt(review.snapshot!.stage!.id);
      peer.postReply = reply({...response, 'position': 0});
      await review.retryReviewed((await review.prepareRetry(session))!);
      expect(peer.posts.single, bytes);
      expect(review.issue, isNull);
      expect(review.reviewedReply, isTrue);
      expect(
        (await RemoteRecoveryRepository(store).state(binding.id)).ready,
        isTrue,
      );
    },
  );

  test(
    'a reviewed retry whose scope names another request hash is refused before any request',
    () async {
      final (_, _, bytes, response, session) = await retained(
        acknowledged: false,
      );
      await review.compare();
      await review.adopt(review.snapshot!.stage!.id);
      final scope = (await review.prepareRetry(session))!;
      expect(scope.requestHash, sha256.convert(bytes).toString());
      // Constructed: the prepared scope with another request's hash.
      final other = ReviewedRetryScope(
        journalId: uuid.v4(),
        bindingId: scope.bindingId,
        sessionId: scope.sessionId,
        selectionId: scope.selectionId,
        stageId: scope.stageId,
        operationId: scope.operationId,
        attemptId: scope.attemptId,
        requestHash: sha256.convert(utf8.encode('another request')).toString(),
        origin: scope.origin,
        generation: scope.generation,
        epoch: scope.epoch,
      );
      peer.postReply = reply(response);
      await review.retryReviewed(other);
      expect(peer.posts, isEmpty);
      expect(review.issue, RecoveryReviewIssue.unavailable);
      expect(review.reviewedReply, isFalse);
      expect(
        await store.getAll(
          'SELECT * FROM animus_exchange_intents WHERE exchange_id=?',
          [other.journalId],
        ),
        isEmpty,
      );
      // Refused before any intent: the prepared scope still retries once.
      await review.retryReviewed(scope);
      expect(peer.posts.single, bytes);
      expect(review.reviewedReply, isTrue);
    },
  );

  test(
    'a reviewed retry whose stored request bytes no longer match their digest is refused with nothing sent',
    () async {
      final (op, _, bytes, response, session) = await retained(
        acknowledged: false,
      );
      await review.compare();
      await review.adopt(review.snapshot!.stage!.id);
      // Constructed corruption: other bytes (one trailing space, still the
      // same JSON) under the recorded digest, written past the evidence
      // trigger, which is then restored as it was.
      await review.close();
      final profile = store.profile, path = store.path;
      await store.close();
      final native = sqlite.sqlite3.open(path);
      try {
        final trigger =
            native
                    .select(
                      "SELECT sql FROM sqlite_master WHERE name='operation_attempts_update_immutable'",
                    )
                    .single['sql']
                as String;
        native.execute('DROP TRIGGER operation_attempts_update_immutable');
        native.execute(
          'UPDATE operation_attempts SET request_bytes=? WHERE operation_id=?',
          [
            Uint8List.fromList([...bytes, 0x20]),
            op,
          ],
        );
        native.execute(trigger);
      } finally {
        native.close();
      }
      store = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
      );
      await setupReview();
      peer.postReply = reply(response);
      final scope = (await review.prepareRetry(session))!;
      expect(scope.requestHash, sha256.convert(bytes).toString());
      await review.retryReviewed(scope);
      expect(peer.posts, isEmpty);
      expect(review.issue, RecoveryReviewIssue.localRecovery);
      expect(review.reviewedReply, isFalse);
    },
  );
  test(
    'restored backup with lost remote history keeps old local records blocked after same-G adoption',
    () async {
      // Catalog-only, so the restored profile opens past the legacy gate.
      final (oldWorkout, owned) = await localWorkout(store);
      final oldExercise = owned.exercise.id;
      final backup = await createBackup(
        store,
        await Directory('${root.path}/backup').create(),
      );
      // A later successful send is absent from these older local backup bytes.
      // Its unknown remote identifiers must never be guessed or regenerated.
      final target = Directory(
        '${root.path}/received/dev.animusstudio.alkion.dev',
      );
      await target.parent.create();
      await RestoreService(
        target,
        workDirectory: root,
      ).restore(File(backup.path));
      await review.close();
      await store.close();
      final profile = await AlkionProfile.open(supportRoot: target);
      store = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
      );
      await setupReview();
      peer.generation = g;
      expect(await store.getAll('SELECT * FROM operation_attempts'), isEmpty);
      expect(
        await store.getAll(
          "SELECT * FROM local_state WHERE state_key LIKE 'animus.native-workout.selection/1/%'",
        ),
        isEmpty,
      );
      await fence(initial: true);
      await review.compare();
      expect(review.issue, isNull);
      expect(review.snapshot!.manualDisposition, true);
      final stage = review.snapshot!.stage!;
      expect(
        stage.inventory['blocked_local_records'],
        containsAll(['workout/$oldWorkout', 'exercise/$oldExercise']),
      );
      await review.adopt(stage.id);
      expect(review.snapshot!.adopted, true);
      final sender = AnimusWorkoutSender(
        database: store,
        installationId: profile.installationId,
        connection: connection,
        http: peer,
      );
      try {
        final old = await sender.select(oldWorkout);
        expect(old.issue, AnimusWorkoutSendIssue.recoveryBlocked);
        expect(old.selectionId, isEmpty);
        final (withOldExercise, _) = await localWorkout(store, exercise: owned);
        expect(
          (await sender.select(withOldExercise)).issue,
          AnimusWorkoutSendIssue.recoveryBlocked,
        );
        final (unrelated, _) = await localWorkout(store);
        final fresh = await sender.select(unrelated);
        expect(fresh.selectionId, isNotEmpty);
        expect(fresh.issue, isNull);
        expect(
          (await store.getAll(
            'SELECT * FROM animus_operation_origins',
          )).every((r) => r['operation_generation'] == g),
          true,
        );
        expect(peer.posts, isEmpty);
        expect(
          await store.getAll("SELECT * FROM local_state WHERE state_key=?", [
            'animus.native-workout.selection/1/$oldWorkout',
          ]),
          isEmpty,
        );
      } finally {
        await sender.close();
      }
    },
  );
  test(
    'concurrent adoption of one verified stage has exactly one winner',
    () async {
      await fence();
      await review.compare();
      final stage = review.snapshot!.stage!;
      final first = RemoteRecoveryRepository(store),
          second = RemoteRecoveryRepository(store);
      Future<bool> adopt(RemoteRecoveryRepository repo) async {
        try {
          await repo.adoptStage(stage.id, nextG, () {});
          return true;
        } on Object {
          return false;
        }
      }

      final results = await Future.wait([adopt(first), adopt(second)]);
      expect(results.where((v) => v), hasLength(1));
      expect((await first.state(binding.id)).generation, nextG);
      expect((await first.state(binding.id)).ready, true);
      expect(
        (await store.getAll(
          "SELECT * FROM local_state WHERE state_key LIKE 'animus.recovery.active-stage/1/%'",
        )).length,
        1,
      );
    },
  );
  for (final shape in ['v1', 'v2']) {
    test(
      'current $shape workout definition closure joins the exact finite inventory before verification',
      () async {
        final (_, _, _, _, session) = await retained();
        final extra = uuid.v4();
        // v1 names the closure `reference_bases`, v2 `definition_bases`.
        // The v1 record is constructed (hand-built, not captured): only its
        // closure and the members a v1 read requires.
        peer.records['workouts/$session'] = shape == 'v1'
            ? {
                'kind': 'workout',
                'workout': {
                  'ref': {'kind': 'workout', 'id': session},
                  'revision': 1,
                  'field_attribution': <String, Object?>{},
                  'reference_bases': [
                    {
                      'target': {'kind': 'exercise', 'id': extra},
                      'revision': 1,
                    },
                  ],
                },
              }
            : recordOf(
                '49-workout-retry-read.response.json',
                session,
                bases: [extra],
              );
        await review.compare();
        expect(review.issue, isNull);
        final stage = review.snapshot!.stage!;
        expect(
          stage.targets.any((v) => v.dataset == 'definitions' && v.id == extra),
          true,
        );
        expect(peer.gets.where((v) => v.endsWith(extra)), hasLength(1));
        expect(stage.inventory['coverage'], 'incomplete-known-targets');
        expect(
          stage.comparisons['workouts/$session'],
          RecoveryComparison.available,
        );
      },
    );
  }
  test(
    'fresh adoption admission denial invalidates eligibility without treating it as absence',
    () async {
      await fence();
      await review.compare();
      final stage = review.snapshot!.stage!;
      peer.overrides['definitions/${config.probeRecordId}'] = reply(
        {'error': 'forbidden'},
        generation: null,
        status: 403,
      );
      await review.adopt(stage.id);
      expect(review.issue, RecoveryReviewIssue.accessDenied);
      expect(review.snapshot!.adopted, false);
      expect(review.snapshot!.canAdopt, false);
      expect(
        (await RemoteRecoveryRepository(store).state(binding.id)).ready,
        false,
      );
    },
  );
  test(
    'close drains a delayed reviewed response as evidence before the SQLite owner closes',
    () async {
      final (_, _, _, response, session) = await retained(acknowledged: false);
      await review.compare();
      await review.adopt(review.snapshot!.stage!.id);
      final scope = (await review.prepareRetry(session))!;
      peer.pending = Completer<void>();
      peer.entered = Completer<void>();
      peer.postReply = reply(response);
      final sending = review.retryReviewed(scope);
      await peer.entered!.future;
      var closed = false;
      final closing = review.close().then((_) => closed = true);
      await Future<void>.delayed(Duration.zero);
      expect(closed, false);
      peer.pending!.complete();
      await sending;
      await closing;
      expect(review.reviewedReply, false);
      expect(
        (await RemoteRecoveryRepository(store).state(binding.id)).ready,
        false,
      );
      expect(
        await store.getAll(
          'SELECT * FROM animus_response_evidence WHERE exchange_id=?',
          [scope.journalId],
        ),
        isNotEmpty,
      );
      expect(
        await store.getAll(
          "SELECT * FROM animus_exchange_intents WHERE state='pending'",
        ),
        isEmpty,
      );
      expect(peer.posts, hasLength(1));
    },
  );
  test(
    'known-target resource bound refuses personal reads without losing retained allocation evidence',
    () async {
      await fence();
      await store.writeTransaction(
        (tx) => tx.putLocalState(
          LocalStateKind.semanticSetting,
          'animus.native-workout.attachment/1',
          localBytes({
            'binding': valueBinding(),
            // Remote ids are the local ones: an identity allocation.
            'exercises': {
              for (final id in List.generate(512, (_) => uuid.v4())) id: id,
            },
          }),
          expectedRevision: 0,
        ),
      );
      final before = await store.getAll(
        "SELECT * FROM local_state WHERE state_key='animus.native-workout.attachment/1'",
      );
      await review.compare();
      expect(review.issue, isNotNull);
      expect(peer.gets, ['/v1/system/info']);
      expect(peer.posts, isEmpty);
      expect(
        await store.getAll(
          "SELECT * FROM local_state WHERE state_key='animus.native-workout.attachment/1'",
        ),
        before,
      );
      expect(
        (await RemoteRecoveryRepository(store).state(binding.id)).ready,
        false,
      );
    },
  );
  test(
    'a late old acknowledgement after adoption appends evidence without changing the active view',
    () async {
      final (op, _, bytes, response, _) = await retained(
        acknowledged: false,
        capture: false,
      );
      final repository = RemoteRecoveryRepository(store),
          attempt = (await store.getAll(
            'SELECT * FROM operation_attempts',
          )).single;
      final oldExchange = await repository.beginExchange(
        binding.id,
        RemoteApiRequest.action(
          op,
          attempt['attempt_id'] as String,
          attempt['request_hash'] as String,
        ),
      );
      await repository.fence(binding.id);
      await repository.capture(binding.id);
      await review.compare();
      await review.adopt(review.snapshot!.stage!.id);
      final before = await store.getAll(
        "SELECT * FROM local_state WHERE state_key LIKE 'animus.recovery.active-stage/1/%'",
      );
      final outcomes = await store.getAll('SELECT * FROM attempt_outcomes');
      final captured = (await repository.reviewSnapshot(binding))!;
      await repository.appendResponse(
        oldExchange,
        status: 200,
        generation: g,
        body: utf8.encode(jsonEncode(response)),
      );
      expect((await repository.state(binding.id)).generation, nextG);
      expect((await repository.state(binding.id)).ready, true);
      expect(
        (await repository.reviewSnapshot(binding))!.stage!.id,
        captured.stage!.id,
      );
      expect(
        await store.getAll(
          "SELECT * FROM local_state WHERE state_key LIKE 'animus.recovery.active-stage/1/%'",
        ),
        before,
      );
      expect(await store.getAll('SELECT * FROM attempt_outcomes'), outcomes);
      expect(await repository.operationBlocked(binding.id, op), true);
      expect(
        (await store.getAll(
          'SELECT request_bytes FROM operation_attempts',
        )).single['request_bytes'],
        bytes,
      );
    },
  );
  test(
    'a current reviewed acknowledgement badge cannot survive a later recovery fence',
    () async {
      final (_, _, _, response, session) = await retained(acknowledged: false);
      await review.compare();
      await review.adopt(review.snapshot!.stage!.id);
      peer.postReply = reply(response);
      await review.retryReviewed((await review.prepareRetry(session))!);
      expect(review.reviewedReply, true);
      final repository = RemoteRecoveryRepository(store);
      await repository.beginExchange(
        binding.id,
        const RemoteApiRequest.discovery(),
      );
      await repository.fence(binding.id);
      await repository.capture(binding.id);
      await review.load();
      expect(review.snapshot!.required, true);
      expect(review.reviewedReply, false);
    },
  );

  // The sender and the review over the catalog captures: the sender stores
  // and sends what the app stores and sends, then recovery reviews it.
  group('a catalog workout after a send', () {
    late CatalogRecoveryPeer api;
    late AnimusWorkoutSender sender;
    late CatalogSeed seed;
    late WorkoutUploadRepository uploads;
    setUp(() async {
      api = CatalogRecoveryPeer();
      seed = CatalogSeed(store);
      uploads = WorkoutUploadRepository(store, store.profile.installationId);
      await review.close();
      review.dispose();
      review = AnimusRecoveryReview(
        database: store,
        installationId: store.profile.installationId,
        connection: connection,
        http: api,
      );
      sender = AnimusWorkoutSender(
        database: store,
        installationId: store.profile.installationId,
        connection: connection,
        http: api,
      );
    });
    tearDown(() => sender.close());

    // The rows a reviewed retry must leave as they are: nothing new.
    Future<Map<String, Object?>> written() async => {
      for (final table in const [
        'operations',
        'operation_attempts',
        'attempt_outcomes',
        'animus_operation_origins',
      ])
        table: await store.getAll('SELECT * FROM $table'),
    };

    Future<AnimusWorkoutSendIssue?> issue(String session) async =>
        (await sender.selectionFor(session))?.issue;

    Future<Map<String, dynamic>> staged(
      String stage,
      String target,
    ) async => uploadMap(
      jsonDecode(
        utf8.decode(
          ((await store.get(
                    'SELECT record_bytes FROM animus_recovery_stage_rows WHERE stage_id=? AND target_id=?',
                    [stage, target],
                  ))['record_bytes']
                  as List)
              .cast<int>(),
        ),
      ),
    );

    // One reviewed retry of [session]'s next attempt: its original operation
    // and bytes under the original O and the current G, and nothing new.
    Future<WorkoutUploadAttempt> retryOnce(String session) async {
      final before = await written(), posts = api.posts.length;
      expect(await review.canRetry(session), isTrue);
      final scope = (await review.prepareRetry(session))!;
      final attempt = (await uploads.attempt(scope.operationId))!;
      expect(scope.attemptId, attempt.id);
      expect(scope.origin, g);
      await review.retryReviewed(scope);
      expect(api.posts, hasLength(posts + 1));
      expect(api.posts.last, attempt.bytes);
      expect(api.requestHeaders.last[operationGenerationHeader], g);
      expect(api.requestHeaders.last[recoveryGenerationHeader], nextG);
      expect(await written(), before);
      return attempt;
    }

    test(
      'an uncertain finish (lost reply) compares, adopts and retries its exact bytes, as a native one did',
      () async {
        final session = await seed.workout('46-workout-first-arrival');
        api.loseFinish = true;
        await sender.send(await sender.select(session));
        expect(api.posts, hasLength(2));
        expect(await issue(session), AnimusWorkoutSendIssue.recoveryBlocked);
        await review.load();
        expect(review.snapshot!.required, isTrue);
        api.generation = nextG;
        await review.compare();
        expect(review.issue, isNull);
        final stage = review.snapshot!.stage!;
        final selection = (await uploads.load(session))!;
        final exercise = selection.definitions.single['target_id'] as String;
        expect(stage.comparisons, {
          'definitions/${config.probeRecordId}':
              RecoveryComparison.uncertainMissing,
          'definitions/$exercise': RecoveryComparison.unchanged,
          'workouts/$session': RecoveryComparison.available,
        });
        // The staged v2 workout is the stored selection's finish, by the
        // sender's own read-back check and its canonical comparison.
        final finish = (await uploads.attempt(selection.operationId))!;
        final record = await staged(stage.id, session);
        validateReviewedWorkoutRecord(record, finish.command);
        final draft = uploadMap(uploadMap(finish.command['workout'])['draft']);
        final body = uploadMap(record['workout_v2']);
        expect(
          catalogCanonicalJson({
            'selections': body['selections'],
            'blocks': body['blocks'],
          }),
          catalogCanonicalJson({
            'selections': draft['selections'],
            'blocks': draft['blocks'],
          }),
        );
        await review.adopt(stage.id);
        expect(review.snapshot!.adopted, isTrue);
        expect(
          (await sender.select(session)).issue,
          AnimusWorkoutSendIssue.recoveryBlocked,
        );
        final retried = await retryOnce(session);
        expect(retried.operationId, selection.operationId);
        expect(review.issue, isNull);
        expect(review.reviewedReply, isTrue);
        expect(api.problems, isEmpty);
      },
    );

    test(
      'a rejected finish reviewed after a changed generation retries its exact bytes once, as a native one did',
      () async {
        final session = await seed.workout('46-workout-first-arrival');
        final selected = await sender.select(session);
        api.replies['46-workout-first-arrival'] =
            '21-workout-metric-key-outside-profile';
        await sender.send(selected);
        expect(api.posts, hasLength(2));
        final summary = (await sender.selectionFor(session))!;
        expect(summary.status, AnimusWorkoutSendStatus.needsReview);
        expect(summary.issue, AnimusWorkoutSendIssue.invalidValues);
        // A rejection settles without a fence.
        expect(
          (await RemoteRecoveryRepository(store).state(binding.id)).ready,
          isTrue,
        );
        api.generation = nextG;
        expect(
          (await sender.select(session)).issue,
          AnimusWorkoutSendIssue.recoveryBlocked,
        );
        expect(api.posts, hasLength(2));
        await review.compare();
        expect(review.issue, isNull);
        final stage = review.snapshot!.stage!;
        final selection = (await uploads.load(session))!;
        expect(stage.comparisons, {
          'definitions/${config.probeRecordId}':
              RecoveryComparison.uncertainMissing,
          'definitions/${selection.definitions.single['target_id']}':
              RecoveryComparison.unchanged,
          'workouts/$session': RecoveryComparison.uncertainMissing,
        });
        await review.adopt(stage.id);
        final retried = await retryOnce(session);
        expect(retried.operationId, selection.operationId);
        // Refused again: the review stops at recovery and asks nothing more.
        expect(review.reviewedReply, isFalse);
        expect(
          (await RemoteRecoveryRepository(store).state(binding.id)).ready,
          isFalse,
        );
        final scope = await review.prepareRetry(session);
        if (scope != null) await review.retryReviewed(scope);
        expect(api.posts, hasLength(3));
      },
    );

    test(
      'a send interrupted between the definitions and the finish reviews and retries the finish, as a native one did',
      () async {
        final session = await seed.workout('46-workout-first-arrival');
        api.dropFinish = true;
        await sender.send(await sender.select(session));
        expect(api.posts, hasLength(2));
        expect(api.committed, hasLength(1));
        expect(await issue(session), AnimusWorkoutSendIssue.recoveryBlocked);
        api.generation = nextG;
        await review.compare();
        expect(review.issue, isNull);
        final stage = review.snapshot!.stage!;
        final selection = (await uploads.load(session))!;
        expect(stage.comparisons, {
          'definitions/${config.probeRecordId}':
              RecoveryComparison.uncertainMissing,
          'definitions/${selection.definitions.single['target_id']}':
              RecoveryComparison.unchanged,
          'workouts/$session': RecoveryComparison.uncertainMissing,
        });
        await review.adopt(stage.id);
        final retried = await retryOnce(session);
        expect(retried.operationId, selection.operationId);
        expect(review.reviewedReply, isTrue);
        expect(api.committed[selection.operationId], retried.bytes);
        expect(api.problems, isEmpty);
      },
    );

    test(
      'a changed generation after a complete send compares unchanged and keeps the sent workout blocked, as a native one did',
      () async {
        final session = await seed.workout('46-workout-first-arrival');
        await sender.send(await sender.select(session));
        expect(
          (await sender.selectionFor(session))!.status,
          AnimusWorkoutSendStatus.sent,
        );
        api.generation = nextG;
        final other = await seed.workout('05-workout-finish');
        expect(
          (await sender.select(other)).issue,
          AnimusWorkoutSendIssue.recoveryBlocked,
        );
        await review.compare();
        expect(review.issue, isNull);
        final stage = review.snapshot!.stage!;
        final selection = (await uploads.load(session))!;
        expect(stage.comparisons, {
          'definitions/${config.probeRecordId}':
              RecoveryComparison.uncertainMissing,
          'definitions/${selection.definitions.single['target_id']}':
              RecoveryComparison.unchanged,
          'workouts/$session': RecoveryComparison.unchanged,
        });
        await review.adopt(stage.id);
        expect(review.snapshot!.adopted, isTrue);
        final posts = api.posts.length;
        expect(
          (await sender.select(session)).issue,
          AnimusWorkoutSendIssue.recoveryBlocked,
        );
        final fresh = await sender.select(other);
        expect(fresh.issue, isNull);
        expect(fresh.selectionId, isNotEmpty);
        final next = (await uploads.load(other))!;
        for (final op in next.operations) {
          expect(
            await RemoteRecoveryRepository(store).operationOrigin(op),
            nextG,
          );
        }
        expect(api.posts, hasLength(posts));
      },
    );

    test(
      'two selected workouts sharing a definition review and retry its one attempt after its reply was lost',
      () async {
        final push = await seed.workout('05-workout-finish');
        final legs = await seed.workout(
          '30-workout-optional-absent-missing-empty-zero-load',
        );
        final first = await sender.select(push);
        await sender.select(legs);
        final a = (await uploads.load(push))!, b = (await uploads.load(legs))!;
        final shared = a.definitions
            .map((d) => d['operation_id'])
            .toSet()
            .intersection(b.definitions.map((d) => d['operation_id']).toSet());
        // The press and the hold, at the revisions both workouts use.
        expect(shared, hasLength(2));
        final pressOp = a.definitions.first['operation_id'] as String;
        expect(shared, contains(pressOp));
        // The server writes the press; its reply is lost.
        api.beforeReply = (command) async {
          api.beforeReply = null;
          throw const AnimusHttpFailure(AnimusHttpFailureKind.timeout);
        };
        await sender.send(first);
        expect(api.posts, hasLength(1));
        expect(api.committed.keys, [pressOp]);
        expect(await issue(push), AnimusWorkoutSendIssue.recoveryBlocked);
        api.generation = nextG;
        await review.compare();
        expect(review.issue, isNull);
        final stage = review.snapshot!.stage!;
        final press = a.definitions.first['target_id'] as String;
        expect(stage.comparisons, {
          'definitions/${config.probeRecordId}':
              RecoveryComparison.uncertainMissing,
          'definitions/$press': RecoveryComparison.available,
          for (final d in a.definitions.skip(1))
            'definitions/${d['target_id']}':
                RecoveryComparison.uncertainMissing,
          'workouts/$push': RecoveryComparison.uncertainMissing,
          'workouts/$legs': RecoveryComparison.uncertainMissing,
        });
        await review.adopt(stage.id);
        // Both workouts offer the one attempt of the shared operation.
        final pushScope = (await review.prepareRetry(push))!,
            legsScope = (await review.prepareRetry(legs))!;
        for (final scope in [pushScope, legsScope]) {
          expect(scope.operationId, pressOp);
          expect(scope.origin, g);
        }
        expect(legsScope.attemptId, pushScope.attemptId);
        expect(legsScope.requestHash, pushScope.requestHash);
        expect(legsScope.selectionId, isNot(pushScope.selectionId));
        // No capture holds a repeat of a definition write: the repeat is
        // answered with the captured create reply (position 0).
        api.replays['01-definition-press-create'] =
            '01-definition-press-create';
        final retried = await retryOnce(push);
        expect(retried.operationId, pressOp);
        expect(review.issue, isNull);
        expect(review.reviewedReply, isTrue);
        expect(api.committed.keys, [pressOp]);
        expect(api.problems, isEmpty);
      },
    );

    // Constructed: case 00d with values left out, as the constructed cases
    // 00a and 00b leave them out of case 00 (which is not enforced, so a
    // review would stop before its capability check).
    for (final (missing, values) in [
      ('the catalog capability', [animusCatalogWorkoutCapability]),
      ('the v2 versions', [animusDefinitionV2, animusWorkoutV2]),
    ]) {
      test(
        'a review discovery without $missing stops the review before any read, as a missing capability stopped the native one, and sends nothing',
        () async {
          final session = await seed.workout('46-workout-first-arrival');
          api.loseFinish = true;
          await sender.send(await sender.select(session));
          expect(api.posts, hasLength(2));
          api.generation = nextG;
          api.withheld.addAll(values);
          var gets = api.gets.length;
          await review.compare();
          expect(review.issue, RecoveryReviewIssue.unavailable);
          expect(review.snapshot!.required, isTrue);
          expect(review.snapshot!.stage, isNull);
          expect(api.gets.sublist(gets), ['/v1/system/info']);
          expect(
            await store.getAll('SELECT * FROM animus_recovery_stages'),
            isEmpty,
          );
          // A stage verified under the full discovery cannot be adopted
          // under one without it.
          api.withheld.clear();
          await review.compare();
          expect(review.issue, isNull);
          final stage = review.snapshot!.stage!;
          expect(stage.verified, isTrue);
          api.withheld.addAll(values);
          gets = api.gets.length;
          await review.adopt(stage.id);
          expect(review.issue, RecoveryReviewIssue.unavailable);
          expect(review.snapshot!.adopted, isFalse);
          expect(api.gets.sublist(gets), ['/v1/system/info']);
          expect(
            (await RemoteRecoveryRepository(store).state(binding.id)).ready,
            isFalse,
          );
          expect(await review.canRetry(session), isFalse);
          expect(api.posts, hasLength(2));
        },
      );
    }

    test(
      'retained native evidence keeps loading, is never sent and loses no byte',
      () async {
        // A profile that sent with the retired native contract: its
        // attachment, allocations, selection, attempt and acknowledgement,
        // all under the native binding, which names another attachment.
        final native = {
          ...valueBinding(),
          'translation': animusWorkoutTranslation,
        };
        expect(
          RemoteRecoveryBinding.fromWorkoutBinding(native).id,
          isNot(binding.id),
        );
        final (session, _) = await localWorkout(store);
        await nativeEvidence(session, native);
        await store.writeTransaction(
          (tx) => tx.putLocalState(
            LocalStateKind.semanticSetting,
            'animus.native-workout.attachment/1',
            localBytes({
              'format': 'alkion-native-workout-attachment/1',
              'binding': native,
              'exercises': {uuid.v4(): uuid.v4()},
            }),
            expectedRevision: 0,
          ),
        );
        final (other, _) = await localWorkout(store);
        final before = await store.inventory();
        final summary = await sender.selectionFor(session);
        expect(summary, isNotNull);
        expect(summary!.status, isNot(AnimusWorkoutSendStatus.sent));
        // A profile holds one attachment: the native one is another
        // attachment, as another account's would be. Sends and the review
        // refuse before any request; nothing is sent and nothing is lost.
        final selected = await sender.select(session);
        expect(selected.selectionId, isEmpty);
        expect(selected.issue, AnimusWorkoutSendIssue.recoveryBlocked);
        expect(
          (await sender.select(other)).issue,
          AnimusWorkoutSendIssue.recoveryBlocked,
        );
        final requests = api.gets.length;
        await review.load();
        expect(review.snapshot, isNull);
        await review.compare();
        expect(review.issue, isNotNull);
        expect(await review.canRetry(session), isFalse);
        expect(api.gets, hasLength(requests));
        expect(api.posts, isEmpty);
        // Every table, so attachments, released archives and exchange
        // intents too.
        expect(await store.inventory(), before);
        expect(
          await uploads.load(session),
          isA<FrozenWorkoutSelection>().having(
            (s) => s.catalog,
            'catalog',
            isFalse,
          ),
        );
      },
    );

    test(
      'a native selection under the current binding is evidence only: review never offers it for a retry',
      () async {
        final (session, _) = await localWorkout(store);
        final (op, finishOp) = await nativeEvidence(
          session,
          valueBinding(),
          acknowledged: false,
        );
        // The finish is an attempt of the native selection's own operation,
        // unacknowledged: only the native guard keeps it from a retry.
        final selected = (await uploads.load(session))!;
        expect(selected.catalog, isFalse);
        expect(selected.operations, [finishOp]);
        await fence(initial: false);
        await review.compare();
        expect(review.issue, isNull);
        await review.adopt(review.snapshot!.stage!.id);
        expect(review.snapshot!.adopted, isTrue);
        for (final operation in [op, finishOp]) {
          expect(
            await RemoteRecoveryRepository(
              store,
            ).operationBlocked(binding.id, operation),
            isTrue,
          );
          expect(
            await RemoteRecoveryRepository(store).operationOrigin(operation),
            g,
          );
        }
        expect(await uploads.attempt(finishOp), isNotNull);
        expect(await review.canRetry(session), isFalse);
        expect(await review.prepareRetry(session), isNull);
        expect(api.posts, isEmpty);
      },
    );

    test(
      'a native attempt of a catalog selection\'s operation is evidence only: review never offers it for a retry',
      () async {
        final session = await seed.workout('46-workout-first-arrival');
        await sender.select(session);
        final selected = (await uploads.load(session))!;
        expect(selected.catalog, isTrue);
        // Constructed: unreachable through the sender, which freezes only
        // catalog attempts, and through a native profile, whose attempts sit
        // under another attachment. The catalog selection's finish operation
        // holds an unacknowledged attempt of the native translation, under
        // the current binding, so only the translation guard keeps it from
        // a retry.
        final finishOp = selected.operationId;
        final bytes = utf8.encode(
          jsonEncode({
            'operation_id': finishOp,
            'semantic_version': 'training-workout-v1',
            'base_revision': 0,
            'target': {'kind': 'workout', 'id': session},
            'workout': {
              'action': 'finish',
              'definition_bases': [
                for (final d in selected.definitions)
                  {
                    'target': {'kind': 'exercise', 'id': d['target_id']},
                    'revision': 1,
                  },
              ],
            },
          }),
        );
        await store.writeTransaction(
          (tx) => tx.execute(
            'INSERT INTO operation_attempts VALUES(?,?,?,?,?,?,?,?,?,?)',
            [
              tx.profileId,
              'workouts',
              finishOp,
              uuid.v4(),
              animusWorkoutTranslation,
              Uint8List.fromList(bytes),
              sha256.convert(bytes).toString(),
              binding.bytes,
              '0',
              '2030-01-01T00:02:00Z',
            ],
          ),
        );
        await fence(initial: false);
        await review.compare();
        expect(review.issue, isNull);
        await review.adopt(review.snapshot!.stage!.id);
        expect(review.snapshot!.adopted, isTrue);
        final repository = RemoteRecoveryRepository(store);
        expect(await repository.operationBlocked(binding.id, finishOp), isTrue);
        expect(await repository.operationOrigin(finishOp), isNotNull);
        final attempt = (await uploads.attempt(finishOp))!;
        expect(attempt.row['translation_version'], animusWorkoutTranslation);
        expect(await uploads.acknowledged(attempt), isNull);
        expect(await review.canRetry(session), isFalse);
        expect(await review.prepareRetry(session), isNull);
        expect(api.posts, isEmpty);
      },
    );
  });
}
