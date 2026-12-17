import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/catalog_personal_state.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/export/alkion_exports.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:crypto/crypto.dart';
import '../../catalog/catalog_fixture.dart';
import '../../catalog/muscle_fixture.dart';
import '../../catalog/public_catalog_bundle_fixture.dart';
import '../../catalog/public_catalog_fixture.dart';
import '../../support/catalog_rows.dart' show storedCatalogSet;
import 'prepared_intent_retry_test.dart' show FaultDatabase;

void main() {
  late Directory root;
  late AlkionProfile profile;
  late LocalStore store;
  Future<LocalStore> open() => LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    schema: catalogExecutionSchemaRegistry(),
  );
  setUp(() async {
    // The verified shared-part cache is process-wide; start every test cold.
    resetCatalogSharedPartCache();
    root = await Directory.systemTemp.createTemp('alkion-catalog-domain-');
    profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/source/dev.animusstudio.alkion.dev'),
    );
    store = await open();
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });
  CatalogBundle bundle() =>
      CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog()));
  Future<CatalogOwnedSelection> select({String setup = 'default'}) async {
    final repo = CatalogExecutionRepository.local(store), catalog = bundle();
    return repo.commitPrepared(
      await repo.prepareSelection(
        bundle: catalog,
        variantId: catalog.variants.values.first.id,
        displayLabel: 'Synthetic curl',
        setupId: setup,
        resistanceSource: 'external',
        loadConvention: 'reported_mass',
      ),
    );
  }

  CatalogSetEvidence metrics(
    CatalogSelectionEvidence selection, {
    String load = '40.000000000000000001',
    String unit = 'kg',
  }) => CatalogSetEvidence(
    selection: selection,
    metrics: {
      for (final metric in selection.profile.metrics)
        metric: CatalogMetricEvidence.fromInput(
          metric == 'reported_load'
              ? load
              : metric == 'repetitions'
              ? '007'
              : '12.340000000000001',
          metric: metric,
          unit: metric == 'reported_load'
              ? unit
              : CatalogMetricEvidence.defaultUnit(metric),
        ),
    },
  );
  Future<void> finish(
    String id,
    List<CatalogSetEvidence> evidence, {
    WorkoutRepository? repository,
    String? blockId,
  }) async {
    final draft = await store.getOptional(
      "SELECT revision FROM local_state WHERE state_kind='draft' AND state_key='active'",
    );
    final revision = await commitWorkflowState(
      store,
      PreparedWorkflowState(
        store,
        {'draftId': id},
        {'draftId': id, 'restStart': null, 'restTotal': 0},
        draft?['revision'] as int? ?? 0,
      ),
    );
    final repo = repository ?? WorkoutRepository.local(store);
    final action = repo.prepareFinish(
      write: SessionWrite(
        id: id,
        dateIso: '2026-10-30',
        sets: [
          for (var i = 0; i < evidence.length; i++)
            SetWrite(
              id: '$id-set-$i',
              exerciseId: evidence[i].selection.exerciseId,
              setNumber: i + 1,
              weightKg: null,
              reps: 0,
              rir: null,
              isWarmup: false,
              catalog: evidence[i],
              blockId: blockId ?? '$id-block-$i',
              originSlotId: 'original-slot-$i',
              originSlotRevision: 1,
            ),
        ],
      ),
      baseRevision: 0,
      setBases: {},
      recovery: {
        'draft': {
          'draftId': id,
          'sets': [for (final set in evidence) set.toJson()],
        },
      },
      draftRevision: revision,
      draftId: id,
    );
    await repo.commitPrepared(action);
    await repo.commitPrepared(action);
  }

  test(
    'muscle-only upgrade pins future selections and preserves old active/saved bytes through restore',
    () async {
      final repo = CatalogExecutionRepository.local(store);
      final fixture = SyntheticMuscleCatalog();
      final old = await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: fixture.loadV1(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Owned synthetic name',
        ),
      );
      expect(old.exercise.rawFields['muscle_group'], '');
      final oldJson = jsonEncode(old.selection.toJson());
      expect(old.selection.labelPolicy, 'eligible-familiar/1');
      await finish('synthetic-old-muscle-workout', [metrics(old.selection)]);
      final prepared = await repo.prepareSelection(
        bundle: fixture.load(),
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Changed catalog label',
        labelPolicy: CatalogIndex.labelPolicy,
      );
      final fresh = await repo.commitPrepared(prepared);
      await repo.commitPrepared(prepared);
      expect(fresh.exercise.id, old.exercise.id);
      expect(fresh.exercise.name, 'Owned synthetic name');
      expect(fresh.selection.labelPolicy, old.selection.labelPolicy);
      final newContext = await repo.prepareSelection(
        bundle: fixture.load(),
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Changed catalog label',
        labelPolicy: CatalogIndex.labelPolicy,
        setupId: 'synthetic-policy-context',
      );
      expect(newContext.selection.labelPolicy, old.selection.labelPolicy);
      expect(newContext.selection.displayLabel, old.selection.displayLabel);
      expect(fresh.selection.contextId, old.selection.contextId);
      expect(
        fresh.selection.contextRevision,
        old.selection.contextRevision + 1,
      );
      expect(
        fresh.selection.bindingRevision,
        old.selection.bindingRevision! + 1,
      );
      expect(fresh.selection.musclePinDigest, isNotNull);
      await store.readTransaction(
        (tx) => validateCatalogSelection(tx, old.selection),
      );
      expect(jsonEncode(old.selection.toJson()), oldJson);
      final resolved = await repo.resolveMuscles([
        old.selection,
        fresh.selection,
      ]);
      expect(
        resolved[old.selection.muscleResolutionKey]!.profile!.isLegacy,
        isTrue,
      );
      expect(
        resolved[fresh.selection.muscleResolutionKey]!
            .profile!
            .relationships
            .single
            .role,
        CatalogMuscleRole.primary,
      );
      final second = SyntheticMuscleCatalog(
        previous: fixture,
        role: 'secondary',
      );
      final updated = await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: second.load(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'New label',
        ),
      );
      expect(updated.selection.contextRevision, 3);
      expect(updated.selection.bindingRevision, 3);
      final current = await repo.resolveMuscles(
        [fresh.selection],
        currentBundle: second.load(),
        currentAssessment: true,
      );
      expect(
        current[fresh.selection.muscleResolutionKey]!.recordedProfile!.revision,
        2,
      );
      expect(
        current[fresh.selection.muscleResolutionKey]!.profile!.revision,
        3,
      );
      await finish('synthetic-v2-muscle-workout', [metrics(fresh.selection)]);
      final backup = await createBackup(
        store,
        await Directory('${root.path}/muscle-backups').create(),
      );
      final target = Directory(
        '${root.path}/muscle-restored/dev.animusstudio.alkion.dev',
      );
      await target.parent.create(recursive: true);
      await RestoreService(
        target,
        schema: catalogExecutionSchemaRegistry(),
      ).restore(File(backup.path));
      final restoredProfile = await AlkionProfile.open(supportRoot: target);
      final restored = await LocalStore.open(
        profile: restoredProfile,
        expectedProfileId: restoredProfile.profileId,
        schema: catalogExecutionSchemaRegistry(),
      );
      try {
        final pins = await CatalogExecutionRepository.local(
          restored,
        ).resolveMuscles([old.selection, fresh.selection, updated.selection]);
        expect(pins.values.every((p) => p.available), isTrue);
        expect(
          (await restored.getAll('SELECT * FROM catalog_pins')).length,
          (await store.getAll('SELECT * FROM catalog_pins')).length,
        );
        final rows = await restored.getAll(
          'SELECT catalog_set_bytes FROM sets WHERE profile_id=? AND session_id=?',
          [restored.profileId, 'synthetic-v2-muscle-workout'],
        );
        expect(
          (await storedCatalogSet(
            restored,
            rows.single['catalog_set_bytes']!,
          )).selection.musclePinDigest,
          fresh.selection.musclePinDigest,
        );
      } finally {
        await restored.close();
      }
    },
  );
  test(
    'recorded v1 and v2 selections require their immutable revisions',
    () async {
      final repo = CatalogExecutionRepository.local(store);
      final fixture = SyntheticMuscleCatalog();
      final legacy = await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: fixture.loadV1(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic',
        ),
      );
      final selected = await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: fixture.load(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic',
        ),
      );
      for (final original in [legacy.selection, selected.selection]) {
        for (final field in ['contextRevision', 'bindingRevision']) {
          final changed = CatalogSelectionEvidence.fromJson({
            ...original.toJson(),
            field: (original.toJson()[field] as int) + 999,
          });
          for (final current in [false, true]) {
            final result = (await repo.resolveMuscles(
              [changed, changed],
              currentAssessment: current,
              currentBundle: fixture.load(),
            )).values.single;
            expect(result.available, isFalse);
            expect(
              result.reason,
              field == 'contextRevision'
                  ? 'catalog_context_unavailable'
                  : 'catalog_binding_unavailable',
            );
          }
        }
      }
      final newer = await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: SyntheticMuscleCatalog(previous: fixture).load(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic',
        ),
      );
      for (final original in [legacy.selection, selected.selection]) {
        final substituted = CatalogSelectionEvidence.fromJson({
          ...original.toJson(),
          'version': 2,
          'bundleDigest': newer.selection.bundleDigest,
          'musclePinNamespace': newer.selection.musclePinNamespace,
          'musclePinDigest': newer.selection.musclePinDigest,
          'executionSha256': newer.selection.executionSha256,
        });
        expect(
          (await repo.resolveMuscles([substituted])).values.single.reason,
          'catalog_context_mismatch',
        );
      }
      await store.writeTransaction((tx) async {
        for (final table in [
          'exercises',
          'exercise_catalog_bindings',
          'exercise_tracking_contexts',
        ]) {
          await tx.execute('UPDATE $table SET deleted=1 WHERE profile_id=?', [
            store.profileId,
          ]);
        }
      });
      final retained = await repo.resolveMuscles([
        legacy.selection,
        selected.selection,
        newer.selection,
        selected.selection,
      ]);
      expect(retained.length, 3);
      expect(retained.values.every((r) => r.available), isTrue);
    },
  );

  test('corrupt deleted and mismatched immutable bindings stay unknown', () async {
    final repo = CatalogExecutionRepository.local(store);
    final fixture = SyntheticMuscleCatalog();
    final selected = (await repo.commitPrepared(
      await repo.prepareSelection(
        bundle: fixture.load(),
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Synthetic',
      ),
    )).selection;
    final binding = await store.getOptional(
      "SELECT * FROM record_revisions WHERE kind='catalogBinding' AND record_id=? AND revision=?",
      [selected.bindingId, selected.bindingRevision],
    );
    final context = await store.getOptional(
      "SELECT * FROM record_revisions WHERE kind='trackingContext' AND record_id=? AND revision=?",
      [selected.contextId, selected.contextRevision],
    );
    for (final (offset, bytes, deleted, reason) in [
      (100, Uint8List.fromList([255]), 0, 'catalog_binding_corrupt'),
      (200, binding!['payload_bytes'], 1, 'catalog_binding_unavailable'),
      (
        300,
        localBytes({
          ...decodeCatalogBytes(binding['payload_bytes']!),
          'bundle_digest': 'f' * 64,
        }),
        0,
        'catalog_binding_mismatch',
      ),
    ]) {
      final selection = CatalogSelectionEvidence.fromJson({
        ...selected.toJson(),
        'contextRevision': selected.contextRevision + offset,
        'bindingRevision': selected.bindingRevision! + offset,
      });
      await store.writeTransaction((tx) async {
        for (final (row, revision, payload, tombstone) in [
          (binding, selection.bindingRevision, bytes, deleted),
          (
            context!,
            selection.contextRevision,
            localBytes({
              ...decodeCatalogBytes(context['payload_bytes']!),
              'execution_bytes': localBytes(selection.toJson()).toList(),
            }),
            0,
          ),
        ]) {
          await tx.execute(
            'INSERT INTO record_revisions VALUES(?,?,?,?,?,?,?,?,?,?,?)',
            [
              store.profileId,
              row['kind'],
              row['record_id'],
              revision,
              tombstone,
              row['layer'],
              payload,
              row['family'],
              row['operation_id'],
              row['source_revision_id'],
              row['created_at'],
            ],
          );
        }
      });
      expect(
        (await repo.resolveMuscles([selection])).values.single.reason,
        reason,
      );
    }
    expect(
      (await repo.resolveMuscles([selected])).values.single.available,
      isTrue,
    );
  });

  test(
    'missing conflicting and corrupt pins are explicit, current tombstones retain history',
    () async {
      final repo = CatalogExecutionRepository.local(store);
      final old = await select();
      final original = (await store.getAll(
        'SELECT * FROM catalog_pins',
      )).single;
      final raw = decodeCatalogBytes(original['raw_bytes']!);
      final missing = CatalogSelectionEvidence.fromJson({
        ...old.selection.toJson(),
        'bundleDigest': 'f' * 64,
      });
      expect(
        (await repo.resolveMuscles([missing])).values.single.reason,
        'catalog_context_mismatch',
      );
      final fixture = SyntheticMuscleCatalog();
      final fresh = await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: fixture.load(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic',
          setupId: 'new-v2-context',
        ),
      );
      await store.writeTransaction((tx) async {
        await tx.execute('UPDATE exercises SET deleted=1 WHERE profile_id=?', [
          store.profileId,
        ]);
        await tx.execute(
          'UPDATE exercise_catalog_bindings SET deleted=1 WHERE profile_id=?',
          [store.profileId],
        );
      });
      expect(
        (await repo.resolveMuscles([fresh.selection])).values.single.available,
        isTrue,
      );
      final changed = syntheticCatalog();
      (changed['variants'] as List).first['facets'] = {'grip': 'supinated'};
      final current = await repo.resolveMuscles(
        [fresh.selection],
        currentBundle: CatalogBundle.fromJsonString(jsonEncode(changed)),
        currentAssessment: true,
      );
      expect(current.values.single.reason, 'incompatible_current_execution');
      expect(current.values.single.recordedProfile, isNotNull);
      final conflicting = {
        ...raw,
        'muscleRelationships': [
          {'anatomyNodeId': 'synthetic-other', 'role': 'primary'},
        ],
      };
      final bytes = localBytes(conflicting),
          hash = catalogHash(utf8.decode(localBytes(conflicting)));
      await store.writeTransaction(
        (tx) => tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
          store.profileId,
          original['namespace'],
          hash,
          hash,
          original['schema_version'],
          bytes,
          original['ancestry_bytes'],
          original['created_at'],
        ]),
      );
      expect(
        (await repo.resolveMuscles([old.selection])).values.single.reason,
        'conflicting_pins',
      );
      // Import-like corrupt bytes can be inserted but the immutable table refuses
      // mutation/deletion. The resolver independently verifies content hashes.
      await store.writeTransaction(
        (tx) => tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
          store.profileId,
          original['namespace'],
          'synthetic-corrupt-pin',
          '0' * 64,
          original['schema_version'],
          original['raw_bytes'],
          original['ancestry_bytes'],
          original['created_at'],
        ]),
      );
      expect(
        (await repo.resolveMuscles([old.selection])).values.single.reason,
        'corrupt_pin',
      );
      expect(
        (await repo.resolveMuscles([fresh.selection])).values.single.available,
        isTrue,
      );
    },
  );

  /// [prepared] with its intent input changed, as a tampered or foreign
  /// intent would arrive at execution.
  PreparedCatalogSelection withInput(
    PreparedCatalogSelection prepared,
    void Function(Map<String, dynamic> input) change,
  ) {
    final intent = prepared.intent!, action = intent.action;
    final input = intent.input;
    change(input);
    return PreparedCatalogSelection(
      prepared.selection,
      PreparedDomainAction(
        LocalAction(
          operationId: action.operationId,
          target: action.target,
          action: action.action,
          baseLocalRevision: action.baseLocalRevision,
          createdAt: OperationInstant(intent.createdAt),
          input: input,
          eligibility: action.eligibility,
          origin: action.origin,
          dependencies: action.dependencies,
        ),
        intent.token,
      ),
      prepared.token,
    );
  }

  Future<String> insertPin(
    String namespace,
    String schema,
    Object value, {
    String? digest,
    Object ancestry = const <String, dynamic>{},
  }) async {
    final bytes = localBytes(value);
    final id = digest ?? sha256.convert(bytes).toString();
    await store.writeTransaction(
      (tx) => tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
        store.profileId,
        namespace,
        id,
        id,
        schema,
        bytes,
        localBytes(ancestry),
        '2026-12-05T00:00:00Z',
      ]),
    );
    return id;
  }

  /// Records [selected] again at its revisions plus [offset], with [changes],
  /// as an imported history would; stored rows are copied, never edited.
  Future<CatalogSelectionEvidence> recordAgain(
    CatalogSelectionEvidence selected,
    int offset,
    Map<String, dynamic> changes,
  ) async {
    final selection = CatalogSelectionEvidence.fromJson({
      ...selected.toJson(),
      ...changes,
      'contextRevision': selected.contextRevision + offset,
      'bindingRevision': selected.bindingRevision! + offset,
    });
    final binding = (await store.getOptional(
      "SELECT * FROM record_revisions WHERE kind='catalogBinding' AND record_id=? AND revision=?",
      [selected.bindingId, selected.bindingRevision],
    ))!;
    final context = (await store.getOptional(
      "SELECT * FROM record_revisions WHERE kind='trackingContext' AND record_id=? AND revision=?",
      [selected.contextId, selected.contextRevision],
    ))!;
    await store.writeTransaction((tx) async {
      for (final (row, revision, payload) in [
        (binding, selection.bindingRevision, binding['payload_bytes']),
        (
          context,
          selection.contextRevision,
          localBytes({
            ...decodeCatalogBytes(context['payload_bytes']!),
            'execution_bytes': localBytes(selection.toJson()).toList(),
          }),
        ),
      ]) {
        await tx.execute(
          'INSERT INTO record_revisions VALUES(?,?,?,?,?,?,?,?,?,?,?)',
          [
            store.profileId,
            row['kind'],
            row['record_id'],
            revision,
            0,
            row['layer'],
            payload,
            row['family'],
            row['operation_id'],
            row['source_revision_id'],
            row['created_at'],
          ],
        );
      }
    });
    return selection;
  }

  Matcher refusedAs(String category) => throwsA(
    isA<StoreException>().having((e) => e.category, 'category', category),
  );

  test('shared muscle parts are stored once per profile', () async {
    final repo = CatalogExecutionRepository.local(store);
    final f = PublicCatalogFixture(), catalog = f.load();
    Future<PreparedCatalogSelection> prepare(String key) =>
        repo.prepareSelection(
          bundle: catalog,
          variantId: f.variantId(key),
          displayLabel: 'Synthetic $key',
        );
    Future<List<Map<String, dynamic>>> rows(String namespace) => store.getAll(
      'SELECT * FROM catalog_pins WHERE namespace=?',
      [namespace],
    );
    Map<String, String> digests(String key) =>
        catalog.muscleProfileFor(f.variantId(key))!.sharedPartDigests!;
    final curl = await prepare('neutral_curl');
    // Prepared before any part is held, so it carries the same parts inline.
    final cable = await prepare('preacher_cable_curl');
    expect(
      curl.selection.musclePinDigest,
      PublicCatalogFixture.neutralCurlPinDigest,
    );
    expect(
      (curl.intent!.input['muscle_pin'] as Map).keys.toSet(),
      catalogMusclePinKeys,
    );
    for (final prepared in [curl, cable]) {
      expect(
        (prepared.intent!.input['muscle_shared'] as Map).keys.toSet(),
        digests('neutral_curl').values.toSet(),
      );
    }
    await repo.commitPrepared(curl);
    await repo.commitPrepared(cable);
    final shared = await rows(catalogMuscleSharedNamespace);
    expect(shared, hasLength(4));
    for (final MapEntry(:key, :value) in digests('neutral_curl').entries) {
      final row = shared.singleWhere((r) => r['pin_id'] == value);
      expect(row['digest'], value);
      expect(row['schema_version'], catalogMuscleSharedSchema);
      expect(decodeCatalogBytes(row['ancestry_bytes']!), {'part': key});
      expect(sha256.convert(row['raw_bytes'] as List<int>).toString(), value);
    }
    // The second definition in the same scope names held parts only.
    final preacher = await prepare('preacher_neutral_curl');
    expect(preacher.intent!.input.containsKey('muscle_shared'), isFalse);
    final press = await prepare('standing_press');
    expect((press.intent!.input['muscle_shared'] as Map).keys, [
      digests('standing_press')['scopeDefinition'],
    ]);
    await repo.commitPrepared(preacher);
    await repo.commitPrepared(press);
    expect(await rows(catalogMuscleSharedNamespace), hasLength(5));
    final pins = await rows(catalogMusclePinNamespace);
    expect(pins, hasLength(4));
    for (final row in pins) {
      expect(row['schema_version'], catalogMusclePinSchema);
      expect(
        decodeCatalogBytes(row['raw_bytes']!).keys.toSet(),
        catalogMusclePinKeys,
      );
    }
    final selections = [
      for (final p in [curl, cable, preacher, press]) p.selection,
    ];
    final resolved = await repo.resolveMuscles(selections);
    expect(resolved.values.every((r) => r.available), isTrue);
    final recorded = resolved[curl.selection.muscleResolutionKey]!.profile!;
    expect(
      recorded.toJson(),
      catalog.muscleProfileFor(f.variantId('neutral_curl'))!.toJson(),
    );
    expect(recorded.measurementDefinition!['key'], 'load_reps');
    expect(
      resolved[press.selection.muscleResolutionKey]!.profile!.relationships,
      hasLength(2),
    );
    final current = await repo.resolveMuscles(
      selections,
      currentBundle: catalog,
      currentAssessment: true,
    );
    expect(current.values.every((r) => r.available), isTrue);
  });

  test(
    'a muscle pin is refused unless every shared part is held or carried intact',
    () async {
      final repo = CatalogExecutionRepository.local(store);
      final f = PublicCatalogFixture(), catalog = f.load();
      final curl = await repo.prepareSelection(
        bundle: catalog,
        variantId: f.variantId('neutral_curl'),
        displayLabel: 'Synthetic curl',
      );
      final digests = catalog
          .muscleProfileFor(f.variantId('neutral_curl'))!
          .sharedPartDigests!;
      final anatomy = digests['anatomy']!;
      for (final (change, reason)
          in <(void Function(Map<String, dynamic>), String)>[
            (
              (input) => (input['muscle_shared'] as Map).remove(anatomy),
              'catalog_pin_incomplete',
            ),
            (
              (input) => input.remove('muscle_shared'),
              'catalog_pin_incomplete',
            ),
            // Parts are stored in key order, so the three before semanticMap
            // are inserted before it is found missing; all of it rolls back.
            (
              (input) => (input['muscle_shared'] as Map).remove(
                digests['semanticMap'],
              ),
              'catalog_pin_incomplete',
            ),
            (
              (input) => (input['muscle_shared'] as Map)[anatomy]['revision'] =
                  'synthetic-anatomy.9',
              'catalog_pin_mismatch',
            ),
            (
              (input) => (input['muscle_shared'] as Map)['f' * 64] =
                  <String, dynamic>{},
              'catalog_pin_mismatch',
            ),
            // An intent from an earlier build carrying a version 2 pin, with
            // the selection digest recomputed so only the version refuses it.
            (
              (input) {
                final pin = input['muscle_pin'] as Map<String, dynamic>
                  ..['version'] = 2;
                (input['selection'] as Map)['musclePinDigest'] = sha256
                    .convert(localBytes(pin))
                    .toString();
              },
              'catalog_pin_mismatch',
            ),
          ]) {
        await expectLater(
          repo.commitPrepared(withInput(curl, change)),
          refusedAs(reason),
        );
        expect(await store.getAll('SELECT * FROM catalog_pins'), isEmpty);
        expect(await store.getAll('SELECT * FROM exercises'), isEmpty);
      }
      await repo.commitPrepared(curl);
      for (final (namespace, count) in [
        (catalogMuscleSharedNamespace, 4),
        (catalogMusclePinNamespace, 1),
      ]) {
        expect(
          await store.getAll('SELECT * FROM catalog_pins WHERE namespace=?', [
            namespace,
          ]),
          hasLength(count),
        );
      }
      // A stored part whose bytes drifted is not intact. Its row is immutable
      // and occupies the part's digest, so the inline bytes cannot replace
      // it: execution refuses a pin prepared before the row appeared, and
      // prepare refuses once it is there.
      final press = catalog.muscleProfileFor(f.variantId('standing_press'))!;
      final scope = press.sharedPartDigests!['scopeDefinition']!;
      Future<PreparedCatalogSelection> preparePress() => repo.prepareSelection(
        bundle: catalog,
        variantId: f.variantId('standing_press'),
        displayLabel: 'Synthetic press',
      );
      final pressed = await preparePress();
      expect((pressed.intent!.input['muscle_shared'] as Map).keys, [scope]);
      await insertPin(
        catalogMuscleSharedNamespace,
        catalogMuscleSharedSchema,
        {...press.sharedPart('scopeDefinition')!, 'revision': 9},
        digest: scope,
        ancestry: {'part': 'scopeDefinition'},
      );
      final before = await store.getAll('SELECT * FROM catalog_pins');
      await expectLater(
        repo.commitPrepared(pressed),
        refusedAs('catalog_pin_part_corrupt'),
      );
      await expectLater(preparePress(), refusedAs('catalog_pin_part_corrupt'));
      expect(await store.getAll('SELECT * FROM catalog_pins'), before);
      expect(await store.getAll('SELECT * FROM exercises'), hasLength(1));
    },
  );

  test(
    'recorded pins need intact shared parts; stored version 2 pins still resolve',
    () async {
      final repo = CatalogExecutionRepository.local(store);
      final f = PublicCatalogFixture(), catalog = f.load();
      final selected = (await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: catalog,
          variantId: f.variantId('neutral_curl'),
          displayLabel: 'Synthetic curl',
        ),
      )).selection;
      final profile = catalog.muscleProfileFor(f.variantId('neutral_curl'))!;
      Map<String, dynamic> anatomy(String name) {
        final part =
            jsonDecode(jsonEncode(profile.sharedPart('anatomy'))) as Map;
        (part['nodes'] as List).last['names']['en'] = name;
        return part.cast<String, dynamic>();
      }

      /// A recorded selection whose pin names [part] as its anatomy.
      Future<CatalogSelectionEvidence> recordWith(
        Map<String, dynamic> part,
        int offset,
      ) async {
        final digest = sha256.convert(localBytes(part)).toString();
        final pin = jsonDecode(jsonEncode(profile.toJson())) as Map;
        pin['sharedParts']['anatomy'] = digest;
        final pinDigest = await insertPin(
          catalogMusclePinNamespace,
          catalogMusclePinSchema,
          pin,
        );
        return recordAgain(selected, offset, {'musclePinDigest': pinDigest});
      }

      Future<CatalogMuscleResolution> resolve(
        CatalogSelectionEvidence selection,
      ) async => (await repo.resolveMuscles([selection])).values.single;

      // The named part is missing.
      final missing = anatomy('Synthetic missing part');
      final pinned = await recordWith(missing, 100);
      expect((await resolve(pinned)).reason, 'corrupt_pin');
      // The named part is stored under its digest with other bytes.
      await insertPin(
        catalogMuscleSharedNamespace,
        catalogMuscleSharedSchema,
        anatomy('Synthetic tampered part'),
        digest: sha256.convert(localBytes(missing)).toString(),
      );
      expect((await resolve(pinned)).reason, 'corrupt_pin');
      // The named part fails its public schema.
      final private = anatomy('Synthetic private part')..['history'] = [];
      await insertPin(
        catalogMuscleSharedNamespace,
        catalogMuscleSharedSchema,
        private,
      );
      expect(
        (await resolve(await recordWith(private, 200))).reason,
        'corrupt_pin',
      );
      // An intact part resolves: the digest alone decides.
      final altered = anatomy('Synthetic altered part');
      await insertPin(
        catalogMuscleSharedNamespace,
        catalogMuscleSharedSchema,
        altered,
      );
      final resolved = await resolve(await recordWith(altered, 300));
      expect(resolved.available, isTrue);
      expect(
        resolved.profile!.anatomy.values.map((n) => n.names['en']),
        contains('Synthetic altered part'),
      );
      // A version 2 pin written by an earlier build: shared parts inline,
      // no sharedParts, plus fields this build no longer writes.
      final v2 = inlineMuscleSnapshot(profile)
        ..['version'] = 2
        ..remove('sharedParts');
      (v2['profile'] as Map)['human_review'] = {'status': 'pending'};
      (v2['claims'] as List).first['locator'] = 'Synthetic section';
      final v2Digest = await insertPin(
        catalogMusclePinNamespace,
        'alkion-muscle-pin/2',
        v2,
      );
      final legacy = await recordAgain(selected, 500, {
        'musclePinDigest': v2Digest,
      });
      await store.readTransaction((tx) => validateCatalogSelection(tx, legacy));
      for (final current in [false, true]) {
        final result = (await repo.resolveMuscles(
          [legacy],
          currentBundle: catalog,
          currentAssessment: current,
        )).values.single;
        expect(result.available, isTrue, reason: '$current');
        expect(result.recordedProfile?.version ?? result.profile!.version, 2);
        expect(
          result.profile!.relationships.single.role,
          CatalogMuscleRole.primary,
        );
        expect(result.profile!.measurementDefinition!['key'], 'load_reps');
      }
      Future<String?> reasonFor(String schema, Object pin, int offset) async {
        final digest = await insertPin(catalogMusclePinNamespace, schema, pin);
        return (await resolve(
          await recordAgain(selected, offset, {'musclePinDigest': digest}),
        )).reason;
      }

      // The row version and the pin version must agree; each digest is
      // recomputed, so only the version check refuses these.
      final v3 = jsonDecode(jsonEncode(profile.toJson())) as Map;
      expect(
        await reasonFor(catalogMusclePinSchema, {...v3, 'version': 2}, 600),
        'corrupt_pin',
      );
      expect(
        await reasonFor('alkion-muscle-pin/2', {...v2, 'version': 3}, 700),
        'corrupt_pin',
      );
      // A stored version 2 profile the snapshot reader would accept but the
      // stored-pin check refuses: unknown coverage with relationships.
      final malformed = jsonDecode(jsonEncode(v2)) as Map<String, dynamic>;
      (malformed['profile'] as Map)['coverage'] = 'unknown';
      expect(
        () => CatalogMuscleProfile.fromSnapshot(malformed),
        returnsNormally,
      );
      expect(
        await reasonFor('alkion-muscle-pin/2', malformed, 800),
        'corrupt_pin',
      );
    },
  );

  test(
    'a public bundle read from its files records the golden pin and resolves it after reopening',
    () async {
      final files = publicBundleFiles(PublicCatalogFixture());
      final read = readPublicCatalogBundle(
        files,
        expectedApproval: publicBundleApproval(files),
      );
      final catalog = read.bundle;
      final variant = catalog.variants.values.singleWhere(
        (v) => v.key == 'neutral_curl',
      );
      final repo = CatalogExecutionRepository.local(store);
      final selected = (await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: catalog,
          variantId: variant.id,
          displayLabel: 'Synthetic curl',
        ),
      )).selection;
      expect(
        selected.musclePinDigest,
        PublicCatalogFixture.neutralCurlPinDigest,
      );
      await store.close();
      store = await open();
      // Resolve on the cold path: the stored rows alone must reproduce the pin.
      resetCatalogSharedPartCache();
      final resolved = (await CatalogExecutionRepository.local(
        store,
      ).resolveMuscles([selected])).values.single;
      expect(resolved.available, isTrue);
      expect(
        sha256.convert(localBytes(resolved.profile!.toJson())).toString(),
        PublicCatalogFixture.neutralCurlPinDigest,
      );
      expect(
        resolved.profile!.toJson(),
        catalog.muscleProfileFor(variant.id)!.toJson(),
      );
      await store.readTransaction(
        (tx) => validateCatalogSelection(tx, selected),
      );
    },
  );

  group('verified shared muscle parts', () {
    setUp(resetCatalogSharedPartCache);

    test('are checked once and reused across reads and finishes', () async {
      final repo = CatalogExecutionRepository.local(store);
      final f = PublicCatalogFixture(), catalog = f.load();
      Future<CatalogSelectionEvidence> commit(String key) async =>
          (await repo.commitPrepared(
            await repo.prepareSelection(
              bundle: catalog,
              variantId: f.variantId(key),
              displayLabel: 'Synthetic $key',
            ),
          )).selection;
      final curl = await commit('neutral_curl');
      // [catalogSharedPartChecks] counts this isolate's checks: commit,
      // validation and finish. Resolution runs on the store's connection
      // workers, counted by [debugResolvedSharedPartChecks].
      // Commit validates the new selection: four parts, each checked once.
      expect(catalogSharedPartChecks, 4);
      final worker = debugResolvedSharedPartChecks;
      final first = (await repo.resolveMuscles([curl])).values.single;
      // A fresh store's worker checks the four parts once.
      expect(debugResolvedSharedPartChecks - worker, 4);
      for (var i = 0; i < 5; i++) {
        await store.readTransaction((tx) => validateCatalogSelection(tx, curl));
        expect(
          (await repo.resolveMuscles([curl])).values.single.available,
          isTrue,
        );
      }
      // A second definition in the same scope names the same four parts.
      final preacher = await commit('preacher_neutral_curl');
      await finish('verified-parts', [
        for (final selection in [curl, curl, preacher, curl])
          metrics(selection),
      ]);
      expect(catalogSharedPartChecks, 4);
      // The press adds its own scope part only.
      await commit('standing_press');
      expect(catalogSharedPartChecks, 5);
      // Every resolution hands out the one frozen part.
      final again = (await repo.resolveMuscles([curl])).values.single;
      for (final key in catalogMuscleSharedParts) {
        final part = again.profile!.sharedPart(key)!;
        expect(identical(part, first.profile!.sharedPart(key)), isTrue);
        expect(() => part['synthetic'] = 1, throwsUnsupportedError);
      }
      expect(again.profile!.toJson(), first.profile!.toJson());
      // Every later resolution reused the worker's verified parts. Only the
      // store's other reader connection, had it served a call, checked
      // them, once.
      expect(debugResolvedSharedPartChecks - worker, lessThanOrEqualTo(8));
    });

    test(
      'still refuse a corrupt row once warm, in this and another profile',
      () async {
        final f = PublicCatalogFixture(), catalog = f.load();
        Future<PreparedCatalogSelection> prepare(LocalStore s, String key) =>
            CatalogExecutionRepository.local(s).prepareSelection(
              bundle: catalog,
              variantId: f.variantId(key),
              displayLabel: 'Synthetic $key',
            );
        Future<CatalogSelectionEvidence> commit(
          LocalStore s,
          String key,
        ) async => (await CatalogExecutionRepository.local(
          s,
        ).commitPrepared(await prepare(s, key))).selection;
        Future<String?> reason(
          LocalStore s,
          CatalogSelectionEvidence sel,
        ) async => (await CatalogExecutionRepository.local(
          s,
        ).resolveMuscles([sel])).values.single.reason;
        final digests = catalog
            .muscleProfileFor(f.variantId('neutral_curl'))!
            .sharedPartDigests!;
        final anatomy = digests['anatomy']!;
        final press = catalog
            .muscleProfileFor(f.variantId('standing_press'))!
            .sharedPartDigests!['scopeDefinition']!;
        Future<List<int>> stored(LocalStore s, String digest) async =>
            (await s.getOptional(
                  'SELECT raw_bytes FROM catalog_pins WHERE namespace=? AND pin_id=?',
                  [catalogMuscleSharedNamespace, digest],
                ))!['raw_bytes']
                as List<int>;

        /// Simulates storage corruption under an immutable row: the app can
        /// never change it, so the update trigger is dropped first.
        Future<void> corrupt(
          LocalStore s,
          String digest,
          List<int> bytes,
        ) => s.writeTransaction((tx) async {
          await tx.execute(
            'DROP TRIGGER IF EXISTS catalog_pins_update_immutable',
          );
          await tx.execute(
            'UPDATE catalog_pins SET raw_bytes=? WHERE namespace=? AND pin_id=?',
            [Uint8List.fromList(bytes), catalogMuscleSharedNamespace, digest],
          );
        });

        // [catalogSharedPartChecks] counts this isolate's checks on the
        // commit, prepare and validation paths; resolution runs on each
        // store's connection workers, whose reuse the off-isolate muscle
        // resolution tests cover.
        final curl = await commit(store, 'neutral_curl');
        await commit(store, 'standing_press');
        expect(await reason(store, curl), isNull);
        expect(catalogSharedPartChecks, 5);
        final original = await stored(store, anatomy);
        // Same length, one byte changed, still a valid anatomy part.
        final text = utf8.decode(original);
        final tampered = utf8.encode(
          text.replaceFirst(
            'Synthetic elbow flexors',
            'Synthetic elbow flexorz',
          ),
        );
        expect(tampered, hasLength(original.length));
        expect(tampered, isNot(original));

        // A second profile's commit reuses this isolate's warm parts while
        // its rows are intact.
        final otherProfile = await AlkionProfile.open(
          supportRoot: Directory(
            '${root.path}/second/dev.animusstudio.alkion.dev',
          ),
        );
        final second = await LocalStore.open(
          profile: otherProfile,
          expectedProfileId: otherProfile.profileId,
          schema: catalogExecutionSchemaRegistry(),
        );
        addTearDown(second.close);
        expect(second.profileId, isNot(store.profileId));
        final otherCurl = await commit(second, 'neutral_curl');
        expect(await reason(second, otherCurl), isNull);
        expect(catalogSharedPartChecks, 5);
        // Its own drifted copy of the warm press scope is refused on prepare.
        await second.writeTransaction(
          (tx) =>
              tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
                second.profileId,
                catalogMuscleSharedNamespace,
                press,
                press,
                catalogMuscleSharedSchema,
                localBytes({
                  ...catalog
                      .muscleProfileFor(f.variantId('standing_press'))!
                      .sharedPart('scopeDefinition')!,
                  'revision': 9,
                }),
                localBytes({'part': 'scopeDefinition'}),
                '2026-12-05T00:00:00Z',
              ]),
        );
        await expectLater(
          prepare(second, 'standing_press'),
          refusedAs('catalog_pin_part_corrupt'),
        );
        // Its warm anatomy row drifts: read, validation and prepare refuse.
        await corrupt(second, anatomy, tampered);
        expect(await reason(second, otherCurl), 'corrupt_pin');
        await expectLater(
          second.readTransaction(
            (tx) => validateCatalogSelection(tx, otherCurl),
          ),
          refusedAs('catalog_corrupt_pin'),
        );
        await expectLater(
          prepare(second, 'preacher_neutral_curl'),
          refusedAs('catalog_pin_part_corrupt'),
        );
        // The first profile's intact rows still resolve, and this isolate
        // checked nothing new.
        expect(await reason(store, curl), isNull);
        expect(catalogSharedPartChecks, 5);

        // The same profile's warm row drifts: every path refuses it.
        await corrupt(store, anatomy, tampered);
        expect(await reason(store, curl), 'corrupt_pin');
        await expectLater(
          store.readTransaction((tx) => validateCatalogSelection(tx, curl)),
          refusedAs('catalog_corrupt_pin'),
        );
        await expectLater(
          prepare(store, 'preacher_neutral_curl'),
          refusedAs('catalog_pin_part_corrupt'),
        );
        await expectLater(
          finish('corrupt-part', [metrics(curl)]),
          refusedAs('catalog_corrupt_pin'),
        );
        // Restoring the verified bytes resolves again, with no new check here.
        await corrupt(store, anatomy, original);
        expect(await reason(store, curl), isNull);
        expect(catalogSharedPartChecks, 5);
      },
    );
  });

  test(
    'pin resolution is profile/namespace scoped and missing legacy pins stay explicit',
    () async {
      final repo = CatalogExecutionRepository.local(store);
      final selected = await select();
      final changedNamespace = CatalogSelectionEvidence.fromJson({
        ...selected.selection.toJson(),
        'catalogNamespace': 'another-catalog',
      });
      final result = await repo.resolveMuscles([changedNamespace]);
      expect(
        result[changedNamespace.muscleResolutionKey]!.reason,
        'foreign_profile_or_namespace',
      );
      final otherProfile = await AlkionProfile.open(
        supportRoot: Directory(
          '${root.path}/other/dev.animusstudio.alkion.dev',
        ),
      );
      final otherStore = await LocalStore.open(
        profile: otherProfile,
        expectedProfileId: otherProfile.profileId,
        schema: catalogExecutionSchemaRegistry(),
      );
      try {
        final otherRepo = CatalogExecutionRepository.local(otherStore);
        await otherRepo.commitPrepared(
          await otherRepo.prepareSelection(
            bundle: bundle(),
            variantId: selected.selection.variantId,
            displayLabel: 'Other profile selection',
          ),
        );
        final result = await otherRepo.resolveMuscles([selected.selection]);
        expect(result.values.single.reason, 'foreign_profile_or_namespace');
      } finally {
        await otherStore.close();
      }
    },
  );

  test(
    'catalog lazy binding is concurrent/restart idempotent, setups share definition, mismatched revision refuses',
    () async {
      final repo = CatalogExecutionRepository.local(store), catalog = bundle();
      final requests = await Future.wait([
        for (var i = 0; i < 2; i++)
          repo.prepareSelection(
            bundle: catalog,
            variantId: catalog.variants.values.first.id,
            displayLabel: 'Synthetic curl',
            resistanceSource: 'external',
            loadConvention: 'reported_mass',
          ),
      ]);
      final first = await repo.commitPrepared(requests[0]);
      final second = await repo.commitPrepared(requests[1]);
      expect(first.exercise.id, second.exercise.id);
      final other = await repo.commitPrepared(
        repo.prepareNewContext(
          first.selection,
          contextId: 'new-machine',
          nickname: 'Same nickname',
        ),
      );
      expect(other.exercise.id, first.exercise.id);
      expect(other.selection.contextId, isNot(first.selection.contextId));
      expect(await store.getAll('SELECT * FROM exercises'), hasLength(1));
      expect(
        await store.getAll('SELECT * FROM exercise_catalog_bindings'),
        hasLength(1),
      );
      final raw = syntheticCatalog();
      raw['catalog_revision'] = 'synthetic-changed-bundle';
      (raw['variants'] as List).first['revision'] = 2;
      (raw['muscle_profiles'] as List).first['variant_revision'] = 2;
      await expectLater(
        repo.prepareSelection(
          bundle: CatalogBundle.fromJsonString(jsonEncode(raw)),
          variantId: catalog.variants.values.first.id,
          displayLabel: 'Changed',
        ),
        throwsA(isA<StoreException>()),
      );
      final before = await store.inventory();
      await store.close();
      store = await open();
      expect(await store.inventory(), before);
      expect(
        (await store.readTransaction(
          (tx) => CatalogExecutionRepository.local(
            store,
          ).selectionsForExerciseIn(tx, first.exercise.id),
        )).length,
        2,
      );
    },
  );
  for (final after in [false, true]) {
    for (final muscles in [false, true]) {
      test('materialization retains exact intent and pins after '
          '${after ? 'lost result' : 'true COMMIT failure'}'
          '${muscles ? ', with a muscle pin' : ''}', () async {
        final fault = FaultDatabase(
              store,
              beforeCommit: !after,
              afterCommit: after,
            ),
            repo = CatalogExecutionRepository.local(fault);
        final catalog = muscles ? SyntheticMuscleCatalog().load() : bundle();
        final prepared = await repo.prepareSelection(
          bundle: catalog,
          variantId: muscles
              ? SyntheticMuscleCatalog.variantId
              : catalog.variants.values.first.id,
          displayLabel: 'Synthetic',
        );
        // The pins this definition carries, exactly: its execution pin
        // and any muscle pin, each once, as the intent holds them (S5).
        final intent = prepared.intent!, input = intent.input;
        final selection = prepared.selection;
        expect(input.containsKey('muscle_pin'), muscles);
        final execution = localBytes(input['pin']);
        final expectedPins =
            [
              (
                '${selection.catalogNamespace}:execution',
                sha256.convert(execution).toString(),
                'alkion-execution-pin/1',
                base64Encode(execution),
                base64Encode(
                  localBytes({'bundle_digest': selection.bundleDigest}),
                ),
              ),
              if (muscles) ...[
                (
                  selection.musclePinNamespace!,
                  selection.musclePinDigest!,
                  catalogMusclePinSchema,
                  base64Encode(localBytes(input['muscle_pin'])),
                  base64Encode(
                    localBytes({
                      'source_bundle_sha256':
                          (input['muscle_pin'] as Map)['sourceBundleSha256'],
                    }),
                  ),
                ),
                // A fresh profile holds no shared part, so each goes inline.
                for (final MapEntry(:key, :value)
                    in ((input['muscle_pin'] as Map)['sharedParts'] as Map)
                        .entries)
                  (
                    catalogMuscleSharedNamespace,
                    value as String,
                    catalogMuscleSharedSchema,
                    base64Encode(
                      localBytes((input['muscle_shared'] as Map)[value]),
                    ),
                    base64Encode(localBytes({'part': key})),
                  ),
              ],
            ]..sort(
              (a, b) =>
                  a.$1 == b.$1 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1),
            );
        Future<List<Object>> pins() async => [
          for (final row in await store.getAll(
            'SELECT * FROM catalog_pins ORDER BY namespace,pin_id',
          )) ...[
            row['profile_id'] == store.profileId &&
                row['pin_id'] == row['digest'] &&
                row['created_at'] == intent.createdAt,
            (
              row['namespace'] as String,
              row['pin_id'] as String,
              row['schema_version'] as String,
              base64Encode((row['raw_bytes'] as List).cast<int>()),
              base64Encode((row['ancestry_bytes'] as List).cast<int>()),
            ),
          ],
        ];
        final exact = [
          for (final pin in expectedPins) ...[true, pin],
        ];
        expect(await pins(), isEmpty);
        await expectLater(repo.commitPrepared(prepared), throwsA(anything));
        expect(await pins(), after ? exact : isEmpty);
        await repo.commitPrepared(prepared);
        expect(fault.actions.map((a) => a.hash).toSet(), {
          prepared.intent!.action.hash,
        });
        expect(await store.getAll('SELECT * FROM exercises'), hasLength(1));
        expect(await store.getAll('SELECT * FROM operations'), hasLength(1));
        expect(await pins(), exact);
      });
    }
  }
  test(
    'all eight profiles finish/history/backup/export preserve exact quantities and NULL compatibility',
    () async {
      final execution = CatalogExecutionRepository.local(store);
      final evidence = <CatalogSetEvidence>[];
      for (final key in CatalogMeasurementProfileEvidence.definitions.keys) {
        final choice = await execution.commitPrepared(
          await execution.prepareSelection(
            displayLabel: 'Synthetic $key',
            customId: key,
            profile: CatalogMeasurementProfileEvidence.forKey(key),
          ),
        );
        evidence.add(metrics(choice.selection));
      }
      await finish('all-profiles', evidence);
      final history = SessionRepository.local(store),
          sets = await history.setsForSession('all-profiles');
      expect(sets.map((s) => s.setNumber), [1, 2, 3, 4, 5, 6, 7, 8]);
      for (var i = 0; i < 8; i++) {
        expect(sets[i].catalog!.toJson(), evidence[i].toJson());
        expect(sets[i].rawFields['weight_kg'], isNull);
        expect(sets[i].rawFields['reps'], isNull);
        expect(sets[i].originSlotId, 'original-slot-$i');
      }
      final shared = await store.readTransaction(
        (tx) => buildHistoryExport(
          tx,
          from: '2026-10-30',
          to: '2026-10-30',
          exportedAt: '2026-10-30T10:00:00Z',
        ),
      );
      expect(shared!['version'], 2);
      expect(jsonEncode(shared), contains('12.340000000000001'));
      final destination = await Directory('${root.path}/backups').create();
      final backup = await createBackup(store, destination);
      expect(backup.verified.manifest['version'], backupVersion);
      expect(
        backup.verified.facts.state.tables['exercise_tracking_contexts'],
        hasLength(8),
      );
      await store.close();
      final target = Directory(
        '${root.path}/restored/dev.animusstudio.alkion.dev',
      );
      await target.parent.create(recursive: true);
      await RestoreService(
        target,
        schema: catalogExecutionSchemaRegistry(),
      ).restore(File(backup.path));
      final targetProfile = await AlkionProfile.open(supportRoot: target);
      final restored = await LocalStore.open(
        profile: targetProfile,
        expectedProfileId: targetProfile.profileId,
        schema: catalogExecutionSchemaRegistry(),
      );
      try {
        final rows = await SessionRepository.local(
          restored,
        ).setsForSession('all-profiles');
        expect(
          rows.map((s) => s.catalog!.toJson()).toList(),
          evidence.map((s) => s.toJson()).toList(),
        );
      } finally {
        await restored.close();
      }
      store = await open();
    },
  );
  test(
    'exact-context kg/lb history and edits never pool another machine or legacy curve',
    () async {
      final first = await select(),
          repo = CatalogExecutionRepository.local(store);
      final second = await repo.commitPrepared(
        repo.prepareNewContext(first.selection, contextId: 'other-machine'),
      );
      await finish('first', [
        metrics(first.selection, load: '100.0000', unit: 'lb'),
      ]);
      await finish('other', [metrics(second.selection, load: '9000')]);
      final history = SessionRepository.local(store);
      final reference = await history.catalogLoadReference(first.selection);
      expect(reference.bestKg, closeTo(45.359237, 1e-10));
      expect(reference.lastMetrics!['reported_load']!.raw, '100.0000');
      expect(await history.bestTopSet(first.exercise.id), isNull);
      expect(
        (await ProgressRepository.local(
          store,
        ).watchCatalogSeriesFor(first.selection).first).single.topWeightKg,
        closeTo(45.359237, 1e-10),
      );
      var sets = await history.setsForSession('first');
      expect(sets.single.isPr, isFalse);
      final action = history.prepareCatalogSetEdit(
        sessionId: 'first',
        workoutRevision: 1,
        setId: sets.single.id,
        setRevision: 1,
        evidence: metrics(first.selection, load: '50.0000000000001'),
      );
      await history.commitPrepared(action);
      await history.commitPrepared(action);
      sets = await history.setsForSession('first');
      expect(
        sets.single.catalog!.metrics['reported_load']!.raw,
        '50.0000000000001',
      );
      expect(
        (await history.catalogLoadReference(second.selection)).bestKg,
        9000,
      );
    },
  );
  test(
    'repeated routine slots retain targets and stale context updates refuse',
    () async {
      final owned = await select(), days = DayTemplateRepository.local(store);
      final targets = metrics(owned.selection).metrics;
      final save = days.prepareDay(
        DayDraft(
          name: 'Repeated synthetic',
          slots: [
            SlotDraft(
              exerciseId: owned.exercise.id,
              catalog: owned.selection,
              catalogTargets: targets,
            ),
            SlotDraft(
              exerciseId: owned.exercise.id,
              catalog: owned.selection,
              catalogTargets: targets,
            ),
          ],
        ),
      );
      await days.commitPrepared(save);
      final day = (await days.allDays()).single;
      expect(day.slots.map((s) => s.id).toSet(), hasLength(2));
      expect(
        day.slots.first.catalogTargets['reported_load']!.raw,
        '40.000000000000000001',
      );
      final newContext = await CatalogExecutionRepository.local(store)
          .commitPrepared(
            CatalogExecutionRepository.local(
              store,
            ).prepareNewContext(owned.selection, contextId: 'routine-machine'),
          );
      final change = days.prepareSlotContext(
        slotId: day.slots.first.id!,
        slotRevision: day.slots.first.localRevision!,
        dayId: day.id,
        dayRevision: day.localRevision!,
        expectedExerciseId: owned.exercise.id,
        selection: newContext.selection,
        targets: targets,
      );
      await days.commitPrepared(change);
      await days.commitPrepared(change);
      final updated = (await days.byId(day.id))!;
      expect(updated.slots.first.catalog!.contextId, 'routine-machine');
      expect(updated.slots.last.catalog!.contextId, owned.selection.contextId);
      final stale = days.prepareSlotContext(
        slotId: day.slots.last.id!,
        slotRevision: day.slots.last.localRevision!,
        dayId: day.id,
        dayRevision: day.localRevision!,
        expectedExerciseId: owned.exercise.id,
        selection: newContext.selection,
      );
      await expectLater(
        days.commitPrepared(stale),
        throwsA(isA<StoreException>()),
      );
    },
  );
  for (final prior in [1, 2, 3, 4]) {
    test(
      'backup1 v$prior inventory remains readable on the host and is refused '
      'in-app before any staging',
      () async {
        await store.close();
        final oldProfile = await AlkionProfile.open(
          supportRoot: Directory(
            '${root.path}/old/dev.animusstudio.alkion.dev',
          ),
        );
        final old = await LocalStore.open(
          profile: oldProfile,
          expectedProfileId: oldProfile.profileId,
          schema: switch (prior) {
            1 => SchemaRegistry(),
            2 => domainSchemaRegistry(),
            3 => workflowSchemaRegistry(),
            _ => prescriptionSchemaRegistry(),
          },
        );
        late BackupReceipt backup;
        try {
          // Exact old evidence that is not a legacy-profile marker (spec D1):
          // below version 5 every definition is one.
          final bodyweight = BodyweightRepository.local(old);
          await bodyweight.commitPrepared(
            bodyweight.prepareMeasurement(
              dateIso: '2026-10-13',
              kg: const DecimalEvidence(
                ValueState.valid,
                '80.125000000000000001',
              ),
            ),
          );
          backup = await createBackup(
            old,
            await Directory('${root.path}/old-backups').create(),
          );
        } finally {
          await old.close();
        }
        final manifest = {...backup.verified.manifest, 'version': 1};
        final legacy = Uint8List.fromList([
          ...utf8.encode('alkion-backup/1\n'),
          ...localBytes(manifest),
          10,
          ...backup.verified.databaseBytes,
        ]);
        // Host receiving verification reads frame 1 with exact evidence.
        final verified = await verifyBackupBytes(legacy, restorableOnly: false);
        expect(verified.facts.schema['user_version'], prior);
        expect(verified.facts.state.tables.keys, foundationPreservedTables);
        expect(verified.restorableHere, isFalse);
        expect(
          verified.facts.state.tables['bodyweight_logs']!.single['weight_kg'],
          '80.125000000000000001',
        );
        // In-app (spec D7): refused before any staging.
        final refused = throwsA(
          isA<StoreException>().having(
            (e) => e.category,
            'category',
            backupTooOld,
          ),
        );
        await expectLater(verifyBackupBytes(legacy), refused);
        final file = await File(
          '${root.path}/legacy.alkionbackup',
        ).writeAsBytes(legacy);
        final target = Directory(
          '${root.path}/old-restored/dev.animusstudio.alkion.dev',
        );
        await target.parent.create(recursive: true);
        await expectLater(RestoreService(target).restore(file), refused);
        expect(target.parent.listSync(), isEmpty);
        expect(await File(file.path).readAsBytes(), legacy);
        store = await open();
      },
    );
  }
  test(
    'personal metadata uses exact prepared bytes and generation/profile fences',
    () async {
      final personal = CatalogPersonalStateStore.local(store);
      final prepared = personal.prepare(
        bundleDigest: 'synthetic',
        expectedRevision: 0,
        favorites: {'variant:synthetic@default'},
        recents: [
          {'variantId': 'synthetic', 'setupId': 'default'},
        ],
      );
      expect(await personal.commitPrepared(prepared), 1);
      expect(await personal.commitPrepared(prepared), 1);
      Future<CatalogPersonalState> load(String digest) => store.readTransaction(
        (tx) => personal.loadIn(tx, bundleDigest: digest),
      );
      expect((await load('synthetic')).favorites, {
        'variant:synthetic@default',
      });
      expect((await load('other')).favorites, isEmpty);
      final foreignProfile = await AlkionProfile.open(
        supportRoot: Directory(
          '${root.path}/foreign/dev.animusstudio.alkion.dev',
        ),
      );
      final foreign = await LocalStore.open(
        profile: foreignProfile,
        expectedProfileId: foreignProfile.profileId,
        schema: catalogExecutionSchemaRegistry(),
      );
      try {
        await expectLater(
          CatalogPersonalStateStore.local(foreign).commitPrepared(prepared),
          throwsA(isA<StoreException>()),
        );
        expect(await foreign.getAll('SELECT * FROM local_state'), isEmpty);
      } finally {
        await foreign.close();
      }
    },
  );
  test(
    'restoring v4 backup retains v5-only work as exact reviews and fences old intents',
    () async {
      final support = Directory(
        '${root.path}/union/dev.animusstudio.alkion.dev',
      );
      final unionProfile = await AlkionProfile.open(supportRoot: support);
      var union = await LocalStore.open(
        profile: unionProfile,
        expectedProfileId: unionProfile.profileId,
        schema: prescriptionSchemaRegistry(),
      );
      final backup = await createBackup(
        union,
        await Directory('${root.path}/union-backups').create(),
      );
      await union.close();
      union = await LocalStore.open(
        profile: unionProfile,
        expectedProfileId: unionProfile.profileId,
        schema: catalogExecutionSchemaRegistry(),
      );
      final repo = CatalogExecutionRepository.local(union);
      final owned = await repo.commitPrepared(
        await repo.prepareSelection(
          displayLabel: 'Synthetic newer work',
          customId: 'newer',
          profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
        ),
      );
      final before = await union.inventory();
      final pending = CatalogPersonalStateStore.local(union).prepare(
        bundleDigest: 'synthetic',
        expectedRevision: 0,
        favorites: {'newer'},
        recents: [],
      );
      await union.close();
      // This build refuses a version-4 backup before any staging (spec D7);
      // the version-5 build this file models restored it.
      final profileDirectory = await unionProfile.profileDirectory(
        expectedProfileId: unionProfile.profileId,
      );
      await expectLater(
        RestoreService(support).restore(File(backup.path)),
        throwsA(
          isA<StoreException>().having(
            (e) => e.category,
            'category',
            backupTooOld,
          ),
        ),
      );
      expect(Directory('$profileDirectory/generations').existsSync(), isFalse);
      await RestoreService(
        support,
        schema: catalogExecutionSchemaRegistry(),
      ).restore(File(backup.path));
      union = await LocalStore.open(
        profile: unionProfile,
        expectedProfileId: unionProfile.profileId,
        schema: catalogExecutionSchemaRegistry(),
      );
      try {
        expect(
          await union.getAll('SELECT * FROM exercise_tracking_contexts'),
          isEmpty,
        );
        final reviews = await union.getAll(
          "SELECT evidence_bytes FROM reviews WHERE category='restore_newer_work'",
        );
        final evidence = reviews
            .map((row) => decodeCatalogBytes(row['evidence_bytes']!))
            .toList();
        final context = evidence.singleWhere(
          (value) => value['table'] == 'exercise_tracking_contexts',
        );
        expect(
          (context['previous_row'] as Map)['id'],
          owned.selection.contextId,
        );
        expect((context['previous_row'] as Map)['execution_bytes'], isNotNull);
        expect(evidence.any((value) => value['table'] == 'operations'), isTrue);
        expect((before['exercise_tracking_contexts'] as List), hasLength(1));
        await expectLater(
          CatalogPersonalStateStore.local(union).commitPrepared(pending),
          throwsA(isA<StoreException>()),
        );
      } finally {
        await union.close();
      }
    },
  );
  test(
    'typed A-B-A runs retain global order and original context across rename',
    () async {
      final a = await select(), repo = CatalogExecutionRepository.local(store);
      final b = await repo.commitPrepared(
        repo.prepareNewContext(
          a.selection,
          contextId: 'middle-setup',
          dependencies: a.dependencies,
        ),
      );
      await finish('switch', [
        metrics(a.selection, load: '10.000'),
        metrics(b.selection, load: '20.000'),
        metrics(a.selection, load: '30.000'),
      ], blockId: 'one-block');
      final history = SessionRepository.local(store);
      var sets = await history.setsForSession('switch');
      expect(
        history.groupIntoBlocks(sets).map((block) => block.sets.first.id),
        ['switch-set-0', 'switch-set-1', 'switch-set-2'],
      );
      final shared = await store.readTransaction(
        (tx) => buildHistoryExport(
          tx,
          from: '2026-10-30',
          to: '2026-10-30',
          exportedAt: '2026-10-30T12:00:00Z',
        ),
      );
      final runs =
          (((shared!['sessions'] as List).single as Map)['exercises'] as List)
              .cast<Map>();
      expect(runs.map((run) => (run['execution'] as Map)['setup_ordinal']), [
        1,
        2,
        1,
      ]);
      expect(
        runs.map(
          (run) =>
              (((run['sets'] as List).single as Map)['measurements']
                  as Map)['reported_load']['raw'],
        ),
        ['10.000', '20.000', '30.000'],
      );
      await repo.commitContextPrepared(
        repo.prepareRenameContext(
          a.selection,
          'Renamed context',
          dependencies: a.dependencies,
        ),
      );
      sets = await history.setsForSession('switch');
      expect(sets.first.catalog!.selection.contextLabel, '');
      expect(
        (await store.readTransaction(
              (tx) => repo.selectionsForExerciseIn(tx, a.exercise.id),
            ))
            .singleWhere((choice) => choice.contextId == a.selection.contextId)
            .contextLabel,
        'Renamed context',
      );
      expect(
        await store.getAll(
          'SELECT * FROM operation_dependencies WHERE operation_id=?',
          [b.dependencies.first.operationId],
        ),
        isNotEmpty,
      );
    },
  );
  // Before the data layer refused sets without catalog bytes, the sibling was
  // such a set, edited through the native History edit. It is now a lighter
  // catalog set of the same block, edited through the catalog History edit.
  test(
    'a sibling set edit and workout restore retain typed top/PR and exact bytes',
    () async {
      final owned = await select();
      await finish('earlier-baseline', [
        metrics(owned.selection, load: '10.000'),
      ]);
      final draft = await store.get(
        "SELECT revision FROM local_state WHERE state_kind='draft' AND state_key='active'",
      );
      final revision = await commitWorkflowState(
        store,
        PreparedWorkflowState(
          store,
          {'draftId': 'mixed'},
          {'draftId': 'mixed', 'restStart': null, 'restTotal': 0},
          draft['revision'] as int,
        ),
      );
      final writer = WorkoutRepository.local(store),
          evidence = metrics(owned.selection, load: '20.0000000000001');
      final intent = writer.prepareFinish(
        write: SessionWrite(
          id: 'mixed',
          dateIso: '2026-10-30',
          sets: [
            SetWrite(
              id: 'typed-mixed',
              exerciseId: owned.exercise.id,
              setNumber: 1,
              weightKg: null,
              reps: 0,
              rir: null,
              isWarmup: false,
              catalog: evidence,
              blockId: 'typed-block',
            ),
            SetWrite(
              id: 'sibling-mixed',
              exerciseId: owned.exercise.id,
              setNumber: 2,
              weightKg: null,
              reps: 0,
              rir: null,
              isWarmup: false,
              catalog: metrics(owned.selection, load: '5.00'),
              blockId: 'typed-block',
            ),
          ],
        ),
        baseRevision: 0,
        setBases: {},
        recovery: {'sessionId': 'mixed'},
        draftRevision: revision,
        draftId: 'mixed',
        dependencies: owned.dependencies,
      );
      await writer.commitPrepared(intent);
      final history = SessionRepository.local(store);
      var sets = await history.setsForSession('mixed');
      expect(sets.first.isTopSet, isTrue);
      expect(sets.first.isPr, isTrue);
      final original = await store.get(
        "SELECT * FROM sets WHERE id='typed-mixed'",
      );
      final sibling = sets.singleWhere((set) => set.id == 'sibling-mixed');
      await history.preloadCatalogDependencies(owned.selection);
      await history.commitPrepared(
        history.prepareCatalogSetEdit(
          sessionId: 'mixed',
          workoutRevision: (await history.sessionById('mixed'))!.localRevision!,
          setId: sibling.id,
          setRevision: sibling.localRevision!,
          evidence: metrics(owned.selection, load: '7.00'),
        ),
      );
      sets = await history.setsForSession('mixed');
      expect(sets.first.isTopSet, isTrue);
      expect(sets.first.isPr, isTrue);
      expect(
        await store.get("SELECT * FROM sets WHERE id='typed-mixed'"),
        original,
      );
      expect(
        await store.getAll(
          "SELECT * FROM derived_results WHERE profile_version='reps-compat/1' AND result_id LIKE 'workout-set:typed-mixed:%'",
        ),
        isEmpty,
      );
      final parent = await history.sessionById('mixed');
      await history.commitPrepared(
        history.prepareDelete('mixed', parent!.localRevision!),
      );
      final deleted = await store.get(
        "SELECT revision FROM sessions WHERE id='mixed'",
      );
      await history.commitPrepared(
        history.prepareDelete(
          'mixed',
          deleted['revision'] as int,
          restore: true,
        ),
      );
      sets = await history.setsForSession('mixed');
      expect(sets.first.isTopSet, isTrue);
      expect(sets.first.isPr, isTrue);
      expect(
        await store.get("SELECT * FROM sets WHERE id='typed-mixed'"),
        original,
      );
      expect(sets.first.catalog!.toJson(), evidence.toJson());
    },
  );
  for (final after in [false, true]) {
    test(
      'typed finish reconciles identical action after ${after ? 'lost COMMIT result' : 'deferred COMMIT failure'}',
      () async {
        final owned = await select();
        final draftId = 'uncertain-$after';
        final revision = await commitWorkflowState(
          store,
          PreparedWorkflowState(
            store,
            {'draftId': draftId, 'catalog': metrics(owned.selection).toJson()},
            {'draftId': draftId, 'restStart': null, 'restTotal': 0},
            0,
          ),
        );
        final fault = FaultDatabase(
              store,
              beforeCommit: !after,
              afterCommit: after,
            ),
            writer = WorkoutRepository.local(fault);
        final intent = writer.prepareFinish(
          write: SessionWrite(
            id: draftId,
            dateIso: '2026-10-30',
            sets: [
              SetWrite(
                id: 'uncertain-set',
                exerciseId: owned.exercise.id,
                setNumber: 1,
                weightKg: null,
                reps: 0,
                rir: null,
                isWarmup: false,
                catalog: metrics(owned.selection),
                blockId: 'uncertain-block',
              ),
            ],
          ),
          baseRevision: 0,
          setBases: {},
          recovery: {
            'sessionId': draftId,
            'catalog': metrics(owned.selection).toJson(),
          },
          draftRevision: revision,
          draftId: draftId,
          dependencies: owned.dependencies,
        );
        await expectLater(writer.commitPrepared(intent), throwsA(anything));
        final result = await writer.commitPrepared(intent);
        expect(result.replayed, after);
        expect(fault.actions.map((action) => action.hash).toSet(), {
          intent.action.hash,
        });
        expect(await store.getAll('SELECT * FROM sessions'), hasLength(1));
        expect(await store.getAll('SELECT * FROM sets'), hasLength(1));
        expect(await store.getAll('SELECT * FROM operations'), hasLength(2));
        final row = await store.get('SELECT * FROM sets');
        expect(
          (await storedCatalogSet(store, row['catalog_set_bytes']!)).toJson(),
          metrics(owned.selection).toJson(),
        );
        final states = await store.getAll(
          "SELECT state_kind,status FROM local_state WHERE state_kind IN ('draft','timer')",
        );
        expect(states.map((row) => row['status']), everyElement('completed'));
        final before = await store.inventory();
        await store.close();
        store = await open();
        expect(await store.inventory(), before);
      },
    );
  }
}
