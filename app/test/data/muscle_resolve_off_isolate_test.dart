import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dart:typed_data';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/body_workload_projection.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/planned_workload.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/local_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../catalog/muscle_fixture.dart';
import '../support/bulk_store.dart';

// Startup muscle resolve T1: recorded muscle resolution reads, hashes and
// decodes the selected muscle pins on the store's connection worker, so the
// UI isolate keeps dispatching input while Today, Plan, History and Progress
// resolve a year of training (the device froze as Today appeared). A periodic
// timer on the test's own isolate stands in for input dispatch: it must keep
// firing at least every 100 ms. Synthetic catalogs and stores only.

/// The longest the UI isolate may go without running a queued timer.
const _responsive = Duration(milliseconds: 100);

/// Executions in the synthetic year: the restored year pins 24.
const _yearVariants = 24;

/// Bytes of anatomy each year pin carries, so 24 pins hold about 6.9 MiB,
/// as the restored year's do.
const _yearAnatomyBytes = 288 * 1024;

/// Variant id of year execution [i].
String yearVariantId(int i) =>
    '10000000-0000-4000-8000-${(300 + i).toString().padLeft(12, '0')}';

/// A synthetic v2 catalog with [variants] more executions, each born in v2
/// with its own scope. The muscle bundle's anatomy is padded to about
/// [anatomyBytes] with synthetic nodes, and every muscle pin carries the
/// whole anatomy, as shipped pins carry their shared data.
SyntheticMuscleCatalog yearCatalog({
  int variants = _yearVariants,
  int anatomyBytes = _yearAnatomyBytes,
}) {
  final fixture = SyntheticMuscleCatalog();
  Map<String, dynamic> clone(Object? value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
  final variant = clone((fixture.catalog['variants'] as List).single);
  final scope = clone((fixture.scopes['scopes'] as List).single);
  final profile = clone((fixture.bundle['profiles'] as List).single);
  final assessment = clone((fixture.bundle['assessments'] as List).single);
  // A distinct facet per execution keeps each execution signature unique.
  (fixture.catalog['facet_vocabulary'] as Map)['year_slot'] = [
    for (var i = 0; i < variants; i++) 'slot_$i',
  ];
  for (var i = 0; i < variants; i++) {
    final id = yearVariantId(i);
    final execution = clone(variant)
      ..addAll({
        'id': id,
        'key': 'synthetic_year_$i',
        'names': {'en': 'Synthetic year lift $i'},
        'facets': {'grip': 'neutral', 'year_slot': 'slot_$i'},
      });
    final hash = catalogHash(
      catalogCanonicalJson(catalogExecutionSnapshot(execution)),
    );
    final ownScope = clone(scope)
      ..addAll({
        'id': 'synthetic_year_scope_$i',
        'execution_bindings': [
          {'variant_id': id, 'variant_revision': 1, 'execution_sha256': hash},
        ],
      });
    final scopeRef = {
      'id': ownScope['id'],
      'revision': 1,
      'sha256': catalogHash(catalogCanonicalJson(ownScope)),
    };
    final ownProfile = clone(profile)
      ..addAll({
        'id': 'synthetic_year_profile_$i',
        'revision': 1,
        'variant_id': id,
        'execution_sha256': hash,
        'scope_ref': scopeRef,
        'assessment_id': 'synthetic_year_assessment_$i',
        'coverage': 'unknown',
        'relationships': <dynamic>[],
        'previous_profile': null,
        'coverage_note': 'Synthetic year execution awaits evidence.',
      });
    final ownAssessment = clone(assessment)
      ..addAll({
        'id': ownProfile['assessment_id'],
        'variant_id': id,
        'execution_sha256': hash,
        'scope_ref': scopeRef,
        'profile_id': ownProfile['id'],
        'profile_revision': 1,
        'profile_sha256': catalogHash(catalogCanonicalJson(ownProfile)),
        'assessment_status': 'pending',
        'reconciler_id': null,
        'reconciliation': {
          'status': 'pending',
          'reviewed_on': null,
          'rationale': 'Synthetic year execution awaits reconciliation.',
        },
        'dispositions': <dynamic>[],
        'closure_rationale': null,
        'unresolved': [
          {
            'reason': 'Synthetic year execution.',
            'next_evidence_needed': 'Execution-specific evidence.',
          },
        ],
      });
    (fixture.catalog['variants'] as List).add(execution);
    (fixture.scopes['scopes'] as List).add(ownScope);
    (fixture.bundle['profiles'] as List).add(ownProfile);
    (fixture.bundle['assessments'] as List).add(ownAssessment);
  }
  Map<String, dynamic> node(int n) => {
    'id': 'synthetic_year_node_$n',
    'parent_id': null,
    'kind': 'muscle',
    'names': {
      'en': 'Synthetic year anatomy node $n, padded like shared pin data',
      'it': 'Nodo anatomico sintetico $n, riempito come i dati condivisi',
    },
    'review_status': 'candidate',
    'evidence_ids': <dynamic>[],
  };
  final nodes = (fixture.bundle['anatomy'] as Map)['nodes'] as List;
  final count = anatomyBytes ~/ (jsonEncode(node(0)).length + 1);
  for (var n = 0; n < count; n++) {
    nodes.add(node(n));
  }
  fixture.catalog['catalog_revision'] = 'synthetic-year.1';
  final executionCatalogHash = catalogExecutionCatalogHash(fixture.catalog);
  for (final row in fixture.bundle['assessments'] as List) {
    row['catalog_revision'] = fixture.catalog['catalog_revision'];
    row['execution_catalog_sha256'] = executionCatalogHash;
  }
  final binding = fixture.bundle['catalog_binding'] as Map;
  binding['catalog_revision'] = fixture.catalog['catalog_revision'];
  binding['execution_catalog_sha256'] = executionCatalogHash;
  (fixture.bundle['scope_registry_ref'] as Map)['sha256'] = catalogHash(
    catalogCanonicalJson(fixture.scopes),
  );
  fixture.refreshPointer();
  return fixture;
}

/// A 5 ms periodic timer on this isolate that records the longest gap
/// between its ticks while it runs.
final class _Probe {
  final _clock = Stopwatch();
  Timer? _timer;
  var _last = Duration.zero;
  var longest = Duration.zero;

  void start() {
    _clock.start();
    _last = _clock.elapsed;
    _timer = Timer.periodic(const Duration(milliseconds: 5), (_) => _tick());
  }

  void _tick() {
    final now = _clock.elapsed;
    if (now - _last > longest) longest = now - _last;
    _last = now;
  }

  void stop() {
    _timer?.cancel();
    _tick();
  }
}

/// The longest UI-isolate stall while [work] runs, and its result.
Future<(Duration, T)> _longestStall<T>(Future<T> Function() work) async {
  final probe = _Probe()..start();
  final T result;
  try {
    result = await work();
  } finally {
    probe.stop();
  }
  return (probe.longest, result);
}

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('alkion-muscle-resolve-');
  });
  tearDown(() async {
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  Future<LocalStore> openStore(String name) async {
    final profile = await AlkionProfile.open(
      supportRoot: Directory(
        p.join(temp.path, name, 'dev.animusstudio.alkion.dev'),
      ),
    );
    return LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
  }

  /// Selects every year execution of [bundle] in [store].
  Future<List<CatalogSelectionEvidence>> selectYear(
    LocalStore store,
    CatalogBundle bundle, {
    int variants = _yearVariants,
  }) async {
    final repo = CatalogExecutionRepository.local(store);
    return [
      for (var i = 0; i < variants; i++)
        (await repo.commitPrepared(
          await repo.prepareSelection(
            bundle: bundle,
            variantId: yearVariantId(i),
            displayLabel: 'Synthetic year lift $i',
          ),
        )).selection,
    ];
  }

  group('the UI isolate stays responsive', () {
    test('the probe sees a blocked UI isolate (negative control)', () async {
      final (stall, _) = await _longestStall(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final busy = Stopwatch()..start();
        while (busy.elapsed < const Duration(milliseconds: 300)) {}
      });
      expect(stall, greaterThanOrEqualTo(const Duration(milliseconds: 250)));
    });

    test('while a year of muscle pins resolves: first, mixed and cached '
        'calls', () async {
      final store = await openStore('year');
      try {
        final fixture = yearCatalog();
        final bundle = fixture.load();
        await addSyntheticBulk(store, 4 * 1024 * 1024);
        final selections = await selectYear(store, bundle);
        final pins = await store.getAll(
          "SELECT raw_bytes FROM catalog_pins WHERE namespace='alkion.exercise-catalog:muscle'",
        );
        expect(pins, hasLength(_yearVariants));
        expect(
          pins.fold<int>(0, (n, row) => n + (row['raw_bytes'] as List).length),
          greaterThan(6 * 1024 * 1024),
          reason: 'a year-sized pin set',
        );
        // Cold over most of the year, then the rest beside cached ones, then
        // all cached, each through a new repository as each screen makes.
        final calls = [selections.take(20).toList(), selections, selections];
        final stalls = <Duration>[];
        for (final call in calls) {
          final (stall, results) = await _longestStall(
            () => CatalogExecutionRepository.local(store).resolveMuscles(
              call,
              currentBundle: bundle,
              currentAssessment: true,
            ),
          );
          stalls.add(stall);
          expect(results, hasLength(call.length));
          expect(results.values.every((r) => r.available), isTrue);
        }
        for (final (call, stall) in stalls.indexed) {
          expect(
            stall,
            lessThan(_responsive),
            reason: 'call ${call + 1} of $stalls',
          );
        }
      } finally {
        await store.close();
      }
    });
  });

  group('a cached resolution does no pin work', () {
    test('the same v2 selections decode no pin a second time', () async {
      final store = await openStore('cached-v2');
      try {
        final fixture = yearCatalog(variants: 3, anatomyBytes: 0);
        final bundle = fixture.load();
        final selections = await selectYear(store, bundle, variants: 3);
        Future<Map<String, Map<String, Object?>>> resolve(
          List<CatalogSelectionEvidence> group,
        ) async => describeAll(
          await CatalogExecutionRepository.local(store).resolveMuscles(
            group,
            currentBundle: bundle,
            currentAssessment: true,
          ),
        );
        var before = debugResolvedMusclePinDecodes;
        final first = await resolve(selections.take(2).toList());
        expect(debugResolvedMusclePinDecodes - before, 2);
        before = debugResolvedMusclePinDecodes;
        final mixed = await resolve(selections);
        expect(
          debugResolvedMusclePinDecodes - before,
          1,
          reason: 'only the uncached selection is read',
        );
        before = debugResolvedMusclePinDecodes;
        final cached = await resolve(selections);
        expect(debugResolvedMusclePinDecodes - before, 0);
        expect(cached, mixed);
        expect({for (final key in first.keys) key: mixed[key]}, first);
        expect(cached.values.every((r) => r['available'] == true), isTrue);
      } finally {
        await store.close();
      }
    });

    test('a v1 selection decodes no pin a second time while its namespace '
        'is unchanged', () async {
      final store = await openStore('cached-v1');
      try {
        final fixture = SyntheticMuscleCatalog();
        final repo = CatalogExecutionRepository.local(store);
        final legacy = (await repo.commitPrepared(
          await repo.prepareSelection(
            bundle: fixture.loadV1(),
            variantId: SyntheticMuscleCatalog.variantId,
            displayLabel: 'Synthetic legacy',
          ),
        )).selection;
        var before = debugResolvedMusclePinDecodes;
        final first = describeAll(await repo.resolveMuscles([legacy]));
        expect(debugResolvedMusclePinDecodes - before, greaterThan(0));
        before = debugResolvedMusclePinDecodes;
        expect(describeAll(await repo.resolveMuscles([legacy])), first);
        expect(debugResolvedMusclePinDecodes - before, 0);
        expect(first.values.single['available'], isTrue);
      } finally {
        await store.close();
      }
    });
  });

  group('no stale success or failure is served', () {
    test('a restored generation reads its own pins and history', () async {
      final store = await openStore('restore-source');
      final fixture = SyntheticMuscleCatalog();
      final second = SyntheticMuscleCatalog(
        previous: fixture,
        role: 'secondary',
      );
      final repo = CatalogExecutionRepository.local(store);
      final kept = (await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: fixture.load(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic kept',
        ),
      )).selection;
      final backup = await createBackup(
        store,
        await Directory(p.join(temp.path, 'backups')).create(),
      );
      // Selected after the backup: the restored generation never had it.
      final later = (await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: second.load(),
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic later',
          setupId: 'synthetic-later',
        ),
      )).selection;
      final cached = await repo.resolveMuscles([kept, later]);
      expect(cached.values.every((r) => r.available), isTrue);
      await store.close();
      final target = Directory(
        p.join(temp.path, 'restored', 'dev.animusstudio.alkion.dev'),
      );
      await target.parent.create(recursive: true);
      await RestoreService(target).restore(File(backup.path));
      final profile = await AlkionProfile.open(supportRoot: target);
      final restored = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
      );
      try {
        expect(restored.profileId, store.profileId);
        expect(restored.token.generation, isNot(store.token.generation));
        final before = debugResolvedMusclePinDecodes;
        final results = await CatalogExecutionRepository.local(
          restored,
        ).resolveMuscles([kept, later]);
        expect(debugResolvedMusclePinDecodes - before, 1, reason: 're-read');
        expect(results[kept.muscleResolutionKey]!.available, isTrue);
        expect(
          results[later.muscleResolutionKey]!.reason,
          'catalog_context_unavailable',
        );
      } finally {
        await restored.close();
      }
    });

    test('another profile reads its own store', () async {
      final store = await openStore('profile-a');
      final other = await openStore('profile-b');
      try {
        final bundle = SyntheticMuscleCatalog().load();
        Future<CatalogSelectionEvidence> select(LocalStore db) async {
          final repo = CatalogExecutionRepository.local(db);
          return (await repo.commitPrepared(
            await repo.prepareSelection(
              bundle: bundle,
              variantId: SyntheticMuscleCatalog.variantId,
              displayLabel: 'Synthetic',
            ),
          )).selection;
        }

        final mine = await select(store);
        final theirs = await select(other);
        expect(
          (await CatalogExecutionRepository.local(
            store,
          ).resolveMuscles([mine])).values.single.available,
          isTrue,
        );
        final before = debugResolvedMusclePinDecodes;
        final results = await CatalogExecutionRepository.local(
          other,
        ).resolveMuscles([mine, theirs]);
        expect(debugResolvedMusclePinDecodes - before, 1);
        expect(
          results[mine.muscleResolutionKey]!.reason,
          'foreign_profile_or_namespace',
        );
        expect(results[theirs.muscleResolutionKey]!.available, isTrue);
      } finally {
        await other.close();
        await store.close();
      }
    });

    test('a pin written after a failed resolution is read', () async {
      final store = await openStore('late-pin');
      try {
        final fixture = SyntheticMuscleCatalog();
        final next = SyntheticMuscleCatalog(
          previous: fixture,
          role: 'secondary',
        ).load();
        final repo = CatalogExecutionRepository.local(store);
        final v2 = (await repo.commitPrepared(
          await repo.prepareSelection(
            bundle: fixture.load(),
            variantId: SyntheticMuscleCatalog.variantId,
            displayLabel: 'Synthetic',
          ),
        )).selection;
        final legacy = (await repo.commitPrepared(
          await repo.prepareSelection(
            bundle: fixture.loadV1(),
            variantId: SyntheticMuscleCatalog.variantId,
            displayLabel: 'Synthetic legacy',
            setupId: 'synthetic-legacy',
          ),
        )).selection;
        // Recorded selections whose pins the store does not hold yet.
        final profile = next.muscleProfileFor(
          SyntheticMuscleCatalog.variantId,
        )!;
        final musclePin = localBytes(profile.toJson());
        final pending = await substitute(store, v2, 50, {
          'musclePinDigest': sha256.convert(musclePin).toString(),
          'bundleDigest': next.digest,
        });
        final legacyPin =
            (await store.getAll(
              "SELECT raw_bytes FROM catalog_pins WHERE namespace='alkion-exercises:execution'",
            )).singleWhere(
              (row) =>
                  decodeCatalogBytes(row['raw_bytes']!)['bundleDigest'] ==
                  legacy.bundleDigest,
            );
        final executionPin = localBytes({
          ...decodeCatalogBytes(legacyPin['raw_bytes']!),
          'bundleDigest': 'e' * 64,
        });
        final pendingLegacy = await substitute(store, legacy, 50, {
          'bundleDigest': 'e' * 64,
        });
        final missing = await repo.resolveMuscles([pending, pendingLegacy]);
        expect(missing.values.map((r) => r.reason), [
          'missing_pin',
          'missing_pin',
        ]);
        await insertPin(
          store,
          'alkion.exercise-catalog:muscle',
          'alkion-muscle-pin/2',
          musclePin,
        );
        await insertPin(
          store,
          'alkion-exercises:execution',
          'alkion-execution-pin/1',
          executionPin,
        );
        var before = debugResolvedMusclePinDecodes;
        final found = await repo.resolveMuscles([pending, pendingLegacy]);
        expect(debugResolvedMusclePinDecodes - before, greaterThan(0));
        expect(found.values.every((r) => r.available), isTrue);
        expect(found[pending.muscleResolutionKey]!.profile!.revision, 3);
        expect(
          found[pendingLegacy.muscleResolutionKey]!.profile!.isLegacy,
          isTrue,
        );
        before = debugResolvedMusclePinDecodes;
        await repo.resolveMuscles([pending, pendingLegacy]);
        expect(debugResolvedMusclePinDecodes - before, 0, reason: 'now kept');
        // A pin added beside a kept v1 success is read again: it conflicts.
        final conflicting = localBytes({
          ...decodeCatalogBytes(executionPin),
          'muscleRelationships': [
            {'anatomyNodeId': 'synthetic-other', 'role': 'primary'},
          ],
        });
        await insertPin(
          store,
          'alkion-exercises:execution',
          'alkion-execution-pin/1',
          conflicting,
        );
        before = debugResolvedMusclePinDecodes;
        final conflict = await repo.resolveMuscles([pending, pendingLegacy]);
        expect(debugResolvedMusclePinDecodes - before, greaterThan(0));
        expect(conflict[pending.muscleResolutionKey]!.available, isTrue);
        expect(
          conflict[pendingLegacy.muscleResolutionKey]!.reason,
          'conflicting_pins',
        );
      } finally {
        await store.close();
      }
    });
  });

  test('a write transaction refuses connection worker work', () async {
    final store = await openStore('write-compute');
    try {
      await expectLater(
        store.writeTransaction((tx) => tx.computeWithDatabase((db) async => 0)),
        throwsA(
          isA<StoreException>().having(
            (e) => e.category,
            'category',
            'write_compute_refused',
          ),
        ),
      );
      expect(await store.getAll('SELECT * FROM catalog_pins'), isEmpty);
    } finally {
      await store.close();
    }
  });

  group('a worker failure is unavailable, never empty', () {
    tearDown(() => debugFailMuscleResolutionWorker = false);

    test('it throws, and the store keeps working', () async {
      final store = await openStore('fault');
      try {
        final bundle = yearCatalog(variants: 2, anatomyBytes: 0).load();
        final selections = await selectYear(store, bundle, variants: 2);
        final repo = CatalogExecutionRepository.local(store);
        // One selection is kept, the other still needs the worker.
        await repo.resolveMuscles(selections.take(1).toList());
        debugFailMuscleResolutionWorker = true;
        for (final current in [false, true]) {
          await expectLater(
            repo.resolveMuscles(
              selections,
              currentBundle: bundle,
              currentAssessment: current,
            ),
            throwsA(
              isA<StoreException>().having(
                (e) => e.category,
                'category',
                muscleResolutionWorkerFailed,
              ),
            ),
          );
        }
        debugFailMuscleResolutionWorker = false;
        final results = await repo.resolveMuscles(selections);
        expect(results.values.every((r) => r.available), isTrue);
        expect(await store.getAll('SELECT * FROM catalog_pins'), isNotEmpty);
      } finally {
        await store.close();
      }
    });

    test('Today, Plan, History and Progress read it as unavailable', () async {
      final store = await openStore('fault-callers');
      try {
        final bundle = yearCatalog(variants: 1, anatomyBytes: 0).load();
        final repo = CatalogExecutionRepository.local(store);
        final owned = await repo.commitPrepared(
          await repo.prepareSelection(
            bundle: bundle,
            variantId: yearVariantId(0),
            displayLabel: 'Synthetic year lift 0',
          ),
        );
        await finishWorkout(
          store,
          'fault-workout',
          '2026-11-23',
          owned.selection,
        );
        final sets = await SessionRepository.local(
          store,
        ).setsForSession('fault-workout');
        expect(sets.single.catalog, isNotNull);
        final day = DayTemplate(
          id: 'fault-day',
          name: 'Synthetic day',
          position: 0,
          slots: [
            Slot(
              exerciseId: owned.exercise.id,
              position: 0,
              workSets: 3,
              catalog: owned.selection,
            ),
          ],
        );
        final window = ProgressWindow.ending(DateTime(2026, 11, 23), weeks: 4);
        debugFailMuscleResolutionWorker = true;
        final failed = throwsA(isA<StoreException>());
        // Today resolves its slots directly and shows a throw as unavailable.
        await expectLater(
          repo.resolveMuscles(
            [owned.selection],
            currentBundle: bundle,
            currentAssessment: true,
          ),
          failed,
        );
        await expectLater(
          PlanWorkloadInputs.load(store, [day], bundle),
          failed,
        );
        await expectLater(
          resolveSavedWorkloads(
            database: store,
            sets: sets,
            exercisesById: {owned.exercise.id: owned.exercise},
            currentBundle: bundle,
          ),
          failed,
        );
        final progress = await ProgressSetsRepository.local(store)
            .watch(window, currentBundle: bundle)
            .toList()
            .timeout(const Duration(seconds: 10));
        expect(progress.single.availability, WorkloadAvailability.unavailable);
        expect(progress.single.rows, isEmpty);
        debugFailMuscleResolutionWorker = false;
        final ready = await PlanWorkloadInputs.load(store, [day], bundle);
        expect(ready.dayWorkload(day).availability, WorkloadAvailability.ready);
      } finally {
        await store.close();
      }
    });
  });
}

/// Every observable field of each resolution, profiles by canonical snapshot.
Map<String, Map<String, Object?>> describeAll(
  Map<String, CatalogMuscleResolution> results,
) => {
  for (final MapEntry(:key, value: r) in results.entries)
    key: {
      'available': r.available,
      'reason': r.reason,
      'currentAssessment': r.currentAssessment,
      'profile': r.profile == null
          ? null
          : catalogCanonicalJson(r.profile!.snapshot),
      'recordedProfile': r.recordedProfile == null
          ? null
          : catalogCanonicalJson(r.recordedProfile!.snapshot),
    },
};

/// Inserts [bytes] as a raw `catalog_pins` row keyed by its SHA-256, as an
/// import could.
Future<void> insertPin(
  LocalStore store,
  String namespace,
  String schemaVersion,
  List<int> bytes,
) {
  final digest = sha256.convert(bytes).toString();
  return store.writeTransaction(
    (tx) => tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
      store.profileId,
      namespace,
      digest,
      digest,
      schemaVersion,
      Uint8List.fromList(bytes),
      utf8.encode('{}'),
      '2026-12-05T00:00:00Z',
    ]),
  );
}

/// Records [base] with [changes] as new immutable context and binding
/// revisions [offset] past its own, as history holds a selection whose pin
/// may not be stored yet.
Future<CatalogSelectionEvidence> substitute(
  LocalStore store,
  CatalogSelectionEvidence base,
  int offset,
  Map<String, Object?> changes,
) async {
  final selection = CatalogSelectionEvidence.fromJson({
    ...base.toJson(),
    ...changes,
    'contextRevision': base.contextRevision + offset,
    'bindingRevision': base.bindingRevision! + offset,
  });
  Future<Map<String, dynamic>> revision(
    String kind,
    String id,
    int rev,
  ) async => (await store.getOptional(
    'SELECT * FROM record_revisions WHERE kind=? AND record_id=? AND revision=?',
    [kind, id, rev],
  ))!;
  final context = await revision(
    'trackingContext',
    base.contextId,
    base.contextRevision,
  );
  final binding = await revision(
    'catalogBinding',
    base.bindingId!,
    base.bindingRevision!,
  );
  await store.writeTransaction((tx) async {
    for (final (row, rev, payload) in [
      (
        context,
        selection.contextRevision,
        localBytes({
          ...decodeCatalogBytes(context['payload_bytes']!),
          'execution_bytes': localBytes(selection.toJson()).toList(),
        }),
      ),
      (
        binding,
        selection.bindingRevision!,
        localBytes({
          ...decodeCatalogBytes(binding['payload_bytes']!),
          'bundle_digest': selection.bundleDigest,
        }),
      ),
    ]) {
      await tx.execute(
        'INSERT INTO record_revisions VALUES(?,?,?,?,?,?,?,?,?,?,?)',
        [
          store.profileId,
          row['kind'],
          row['record_id'],
          rev,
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

/// Finishes one synthetic workout of one working set of [selection].
Future<void> finishWorkout(
  LocalStore db,
  String id,
  String date,
  CatalogSelectionEvidence selection,
) async {
  final draft = await db.readTransaction(
    (tx) => tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
  );
  final revision = await commitWorkflowState(
    db,
    PreparedWorkflowState(
      db,
      {'draftId': id},
      {'draftId': id, 'restStart': null, 'restTotal': 0},
      draft?['revision'] as int? ?? 0,
    ),
  );
  final evidence = CatalogSetEvidence(
    selection: selection,
    metrics: {
      for (final metric in selection.profile.metrics)
        metric: CatalogMetricEvidence.fromInput(
          '10',
          metric: metric,
          unit: CatalogMetricEvidence.defaultUnit(metric),
        ),
    },
  );
  final repo = WorkoutRepository.local(db);
  await repo.commitPrepared(
    repo.prepareFinish(
      write: SessionWrite(
        id: id,
        dateIso: date,
        sets: [
          SetWrite(
            id: '$id-set',
            exerciseId: selection.exerciseId,
            setNumber: 1,
            weightKg: null,
            reps: 0,
            rir: null,
            isWarmup: false,
            catalog: evidence,
            blockId: '$id-block',
          ),
        ],
      ),
      baseRevision: 0,
      setBases: {},
      recovery: const {'synthetic': true},
      draftRevision: revision,
      draftId: id,
    ),
  );
}
