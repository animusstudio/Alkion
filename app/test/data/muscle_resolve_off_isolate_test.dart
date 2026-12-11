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
import '../catalog/public_catalog_fixture.dart' show publicExecutionSha256;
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

/// Bytes of shared muscle data each year pin names (its own scope part), so
/// the 24 pins name about 6.9 MiB, as the restored year's pins carried.
const _yearSharedBytes = 288 * 1024;

/// Variant id of year execution [i].
String yearVariantId(int i) =>
    '10000000-0000-4000-8000-${(300 + i).toString().padLeft(12, '0')}';

/// A synthetic public catalog with [variants] more executions, each with its
/// own scope. Each scope is padded to about [sharedBytes] with synthetic
/// exclusions, so every version 3 muscle pin names its own large shared
/// scope part, which the worker loads and verifies by digest.
SyntheticMuscleCatalog yearCatalog({
  int variants = _yearVariants,
  int sharedBytes = _yearSharedBytes,
}) {
  final fixture = SyntheticMuscleCatalog();
  Map<String, dynamic> clone(Object? value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
  final variant = clone((fixture.catalog['variants'] as List).single);
  final scope = clone((fixture.scopes['scopes'] as List).single);
  final profile = clone((fixture.bundle['profiles'] as List).single);
  final assessment = clone((fixture.bundle['assessments'] as List).single);
  String exclusion(int i, int n) =>
      'Synthetic year scope $i exclusion $n, padded like shared pin data. '
          .padRight(1900, 'x');
  final exclusions = sharedBytes ~/ (exclusion(0, 0).length + 3);
  for (var i = 0; i < variants; i++) {
    final id = yearVariantId(i);
    // A family per execution keeps each execution signature unique.
    final family = {
      'id': '10000000-0000-4000-8000-${(600 + i).toString().padLeft(12, '0')}',
      'key': 'synthetic_year_family_$i',
      'names': {
        'en': 'Synthetic year family $i',
        'it': 'Famiglia sintetica $i',
      },
    };
    final execution = clone(variant)
      ..addAll({
        'id': id,
        'key': 'synthetic_year_$i',
        'family_id': family['id'],
        'names': {
          'en': 'Synthetic year lift $i',
          'it': 'Esercizio sintetico $i',
        },
      });
    final hash = publicExecutionSha256(execution);
    final ownScope = clone(scope)
      ..addAll({
        'id': 'synthetic_year_scope_$i',
        'execution_bindings': [
          {'variant_id': id, 'variant_revision': 1, 'execution_sha256': hash},
        ],
        if (exclusions > 0)
          'exclusions': [for (var n = 0; n < exclusions; n++) exclusion(i, n)],
      });
    final ownProfile = clone(profile)
      ..addAll({
        'id': 'synthetic_year_profile_$i',
        'revision': 1,
        'variant_id': id,
        'execution_sha256': hash,
        'scope_ref': {'id': ownScope['id'], 'revision': 1, 'sha256': ''},
        'assessment_id': 'synthetic_year_assessment_$i',
        'coverage': 'unknown',
        'relationships': <dynamic>[],
      });
    final ownAssessment = clone(assessment)
      ..addAll({
        'id': ownProfile['assessment_id'],
        'variant_id': id,
        'execution_sha256': hash,
        'assessment_status': 'pending',
      });
    (fixture.catalog['families'] as List).add(family);
    (fixture.catalog['variants'] as List).add(execution);
    (fixture.scopes['scopes'] as List).add(ownScope);
    (fixture.bundle['profiles'] as List).add(ownProfile);
    (fixture.bundle['assessments'] as List).add(ownAssessment);
  }
  fixture.catalog['catalog_revision'] = 'synthetic-year.1';
  fixture.rebind();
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
          'SELECT raw_bytes FROM catalog_pins WHERE namespace=?',
          [catalogMusclePinNamespace],
        );
        expect(pins, hasLength(_yearVariants));
        // Version 3 pins name their shared parts, stored once each.
        final shared = await store.getAll(
          'SELECT raw_bytes FROM catalog_pins WHERE namespace=?',
          [catalogMuscleSharedNamespace],
        );
        expect(
          [
            ...pins,
            ...shared,
          ].fold<int>(0, (n, row) => n + (row['raw_bytes'] as List).length),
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
    for (final version in [2, 3]) {
      test(
        'the same v$version selections decode no pin a second time',
        () async {
          final store = await openStore('cached-v$version');
          try {
            final fixture = yearCatalog(variants: 3, sharedBytes: 0);
            final bundle = fixture.load();
            var selections = await selectYear(store, bundle, variants: 3);
            if (version == 2) {
              // Version 2 pins as earlier builds stored them, shared parts
              // inline: what a restored year holds.
              selections = [
                for (final (i, selection) in selections.indexed)
                  await substitute(store, selection, 40, {
                    'musclePinDigest': await insertV2Pin(
                      store,
                      bundle.muscleProfileFor(yearVariantId(i))!,
                    ),
                  }),
              ];
            }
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
            final recorded = await CatalogExecutionRepository.local(
              store,
            ).resolveMuscles(selections);
            expect(debugResolvedMusclePinDecodes - before, 0);
            expect(recorded.values.map((r) => r.profile!.version).toSet(), {
              version,
            });
            expect(cached, mixed);
            expect({for (final key in first.keys) key: mixed[key]}, first);
            expect(cached.values.every((r) => r['available'] == true), isTrue);
          } finally {
            await store.close();
          }
        },
      );
    }

    test('a cached v3 year call checks each distinct shared part once and '
        're-hashes none a worker verified', () async {
      final store = await openStore('cached-year');
      try {
        final bundle = yearCatalog().load();
        final selections = await selectYear(store, bundle);
        final repo = CatalogExecutionRepository.local(store);
        final distinct = {
          for (final selection in selections)
            for (final MapEntry(:key, :value)
                in bundle
                    .muscleProfileFor(selection.variantId!)!
                    .sharedPartDigests!
                    .entries)
              (key, value),
        }.length;
        // One scope part per execution beside the three common parts.
        expect(distinct, _yearVariants + 3);
        var checks = debugResolvedSharedPartChecks;
        await repo.resolveMuscles(selections);
        expect(
          debugResolvedSharedPartChecks - checks,
          distinct,
          reason: 'cold: each part hashed and checked once',
        );
        checks = debugResolvedSharedPartChecks;
        final times = <Duration>[];
        for (var call = 0; call < 6; call++) {
          final rechecked = debugRecheckedSharedParts;
          final decodes = debugResolvedMusclePinDecodes;
          final clock = Stopwatch()..start();
          final results = await repo.resolveMuscles(selections);
          times.add(clock.elapsed);
          expect(results.values.every((r) => r.available), isTrue);
          expect(
            debugRecheckedSharedParts - rechecked,
            distinct,
            reason: 'each distinct part once per call, not once per selection',
          );
          expect(debugResolvedMusclePinDecodes - decodes, 0);
        }
        // A worker compares a part it verified inside SQLite. Only the
        // other reader connection, if it served a call, hashed the year's
        // parts, once.
        expect(
          debugResolvedSharedPartChecks - checks,
          lessThanOrEqualTo(distinct),
        );
        // About 1-2 ms on a development host; the bound only catches a
        // regression to re-reading or re-hashing the year's parts.
        times.sort();
        expect(times.first, lessThan(const Duration(milliseconds: 50)));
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
          catalogMusclePinNamespace,
          catalogMusclePinSchema,
          musclePin,
        );
        // The version 3 pin is held, but a shared part it names is not yet:
        // refused, never served, until that part is written too.
        final held = {
          for (final row in await store.getAll(
            'SELECT pin_id FROM catalog_pins WHERE namespace=?',
            [catalogMuscleSharedNamespace],
          ))
            row['pin_id'],
        };
        final parts = {
          for (final MapEntry(:key, :value)
              in profile.sharedPartDigests!.entries)
            if (!held.contains(value)) key,
        };
        expect(parts, isNotEmpty);
        expect(
          (await repo.resolveMuscles([pending])).values.single.reason,
          'corrupt_pin',
        );
        for (final key in parts) {
          await insertPin(
            store,
            catalogMuscleSharedNamespace,
            catalogMuscleSharedSchema,
            localBytes(profile.sharedPart(key)),
          );
        }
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

  group('version 3 pins load and verify shared parts on the worker', () {
    tearDown(() => debugFailMuscleResolutionWorker = false);

    /// Commits the synthetic public execution, a version 3 pin whose shared
    /// parts the commit stores, in [store].
    Future<(CatalogBundle, CatalogSelectionEvidence)> selectV3(
      LocalStore store,
    ) async {
      final bundle = SyntheticMuscleCatalog().load();
      final repo = CatalogExecutionRepository.local(store);
      final selection = (await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: bundle,
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic',
        ),
      )).selection;
      final pin = await store.get(
        'SELECT schema_version FROM catalog_pins WHERE namespace=? AND pin_id=?',
        [catalogMusclePinNamespace, selection.musclePinDigest],
      );
      expect(pin['schema_version'], catalogMusclePinSchema);
      return (bundle, selection);
    }

    /// Replaces the stored shared part [digest] with [bytes], or deletes it
    /// when [bytes] is null: storage damage the app itself never writes.
    Future<void> damage(
      LocalStore store,
      String digest,
      List<int>? bytes,
    ) => store.writeTransaction((tx) async {
      await tx.execute('DROP TRIGGER IF EXISTS catalog_pins_update_immutable');
      await tx.execute('DROP TRIGGER IF EXISTS catalog_pins_delete_immutable');
      await tx.execute(
        bytes == null
            ? 'DELETE FROM catalog_pins WHERE namespace=? AND pin_id=?'
            : 'UPDATE catalog_pins SET raw_bytes=? WHERE namespace=? AND '
                  'pin_id=?',
        [
          if (bytes != null) Uint8List.fromList(bytes),
          catalogMuscleSharedNamespace,
          digest,
        ],
      );
    });

    Future<void> restorePart(
      LocalStore store,
      String digest,
      List<int> bytes,
    ) => store.writeTransaction(
      (tx) => tx.execute(
        'INSERT OR REPLACE INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)',
        [
          store.profileId,
          catalogMuscleSharedNamespace,
          digest,
          digest,
          catalogMuscleSharedSchema,
          Uint8List.fromList(bytes),
          utf8.encode('{"part":"anatomy"}'),
          '2026-12-05T00:00:00Z',
        ],
      ),
    );

    test('a v3 pin resolves with its shared parts through the worker, then '
        'from the kept success', () async {
      final store = await openStore('v3-worker');
      try {
        final (bundle, selection) = await selectV3(store);
        final repo = CatalogExecutionRepository.local(store);
        // The cold resolution runs on the connection worker.
        debugFailMuscleResolutionWorker = true;
        await expectLater(
          repo.resolveMuscles([selection]),
          throwsA(
            isA<StoreException>().having(
              (e) => e.category,
              'category',
              muscleResolutionWorkerFailed,
            ),
          ),
        );
        debugFailMuscleResolutionWorker = false;
        final checks = catalogSharedPartChecks;
        var before = debugResolvedMusclePinDecodes;
        final resolved = (await repo.resolveMuscles([selection])).values.single;
        expect(debugResolvedMusclePinDecodes - before, 1);
        // Its shared parts were loaded and checked there, not here.
        expect(catalogSharedPartChecks, checks);
        expect(resolved.available, isTrue);
        final expected = bundle.muscleProfileFor(
          SyntheticMuscleCatalog.variantId,
        )!;
        expect(resolved.profile!.toJson(), expected.toJson());
        for (final key in catalogMuscleSharedParts) {
          expect(resolved.profile!.sharedPart(key), expected.sharedPart(key));
        }
        // Kept: no pin decoded again, and the profile is the same one.
        before = debugResolvedMusclePinDecodes;
        final again = (await repo.resolveMuscles([selection])).values.single;
        expect(debugResolvedMusclePinDecodes - before, 0);
        expect(identical(again.profile, resolved.profile), isTrue);
        // The kept success still rechecks its parts on the worker.
        debugFailMuscleResolutionWorker = true;
        await expectLater(
          repo.resolveMuscles([selection]),
          throwsA(isA<StoreException>()),
        );
      } finally {
        await store.close();
      }
    });

    test('a missing or corrupt shared part is refused there, cold and '
        'warm, and never kept', () async {
      final store = await openStore('v3-damaged');
      try {
        final (bundle, selection) = await selectV3(store);
        final anatomy = bundle
            .muscleProfileFor(SyntheticMuscleCatalog.variantId)!
            .sharedPartDigests!['anatomy']!;
        final original =
            (await store.get(
                  'SELECT raw_bytes FROM catalog_pins WHERE namespace=? AND '
                  'pin_id=?',
                  [catalogMuscleSharedNamespace, anatomy],
                ))['raw_bytes']
                as List<int>;
        // Same length, still a valid anatomy part, but not its digest.
        final tampered = utf8.encode(
          utf8
              .decode(original)
              .replaceFirst('Synthetic elbow muscle', 'Synthetic elbow musclf'),
        );
        expect(tampered, hasLength(original.length));
        expect(tampered, isNot(original));
        Future<String?> reason() async =>
            (await CatalogExecutionRepository.local(
              store,
            ).resolveMuscles([selection])).values.single.reason;

        // Cold: nothing resolved yet in this store.
        await damage(store, anatomy, tampered);
        expect(await reason(), 'corrupt_pin');
        await damage(store, anatomy, null);
        expect(await reason(), 'corrupt_pin');
        await restorePart(store, anatomy, original);
        expect(await reason(), isNull);

        // Warm: the kept success is refused once its part drifts or goes.
        await damage(store, anatomy, tampered);
        expect(await reason(), 'corrupt_pin');
        expect(await reason(), 'corrupt_pin', reason: 'never kept');
        await damage(store, anatomy, original);
        expect(await reason(), isNull);
        await damage(store, anatomy, null);
        expect(await reason(), 'corrupt_pin');
        await restorePart(store, anatomy, original);
        expect(await reason(), isNull);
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
        final bundle = yearCatalog(variants: 2, sharedBytes: 0).load();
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
        final bundle = yearCatalog(variants: 1, sharedBytes: 0).load();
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

/// Stores [profile] as an earlier build's version 2 pin (shared parts
/// inline, no `sharedParts`) and returns its digest.
Future<String> insertV2Pin(
  LocalStore store,
  CatalogMuscleProfile profile,
) async {
  final pin = inlineMuscleSnapshot(profile)
    ..['version'] = 2
    ..remove('sharedParts');
  final bytes = localBytes(pin);
  await insertPin(
    store,
    catalogMusclePinNamespace,
    'alkion-muscle-pin/2',
    bytes,
  );
  return sha256.convert(bytes).toString();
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
