import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/catalog_load_history.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/history_numeric_evidence.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/synthetic_catalog.dart';

// Catalog workouts in History volume (plan 2026-12-06, T1): a catalog working
// set counts toward History and summary volume exactly when Progress and PRs
// count it (catalogWorkingLoad); every other working set counts in the total
// and never as zero. Synthetic selections and stores only.

/// A synthetic selection measured by [profile] with [resistance].
CatalogSelectionEvidence selection(
  String key, {
  String resistance = 'external',
  String? convention,
  String profile = 'load_reps',
}) => CatalogSelectionEvidence(
  exerciseId: 'exercise-$key',
  contextId: 'context-$key',
  contextRevision: 1,
  profile: CatalogMeasurementProfileEvidence.forKey(profile),
  displayLabel: 'Synthetic $key',
  resistanceSource: resistance,
  loadConvention:
      convention ?? (resistance == 'external' ? 'reported_mass' : 'unknown'),
);

final weighted = selection('weighted');

/// Set evidence of [load] (in [unit]) and [reps], exactly as typed; a null
/// value leaves its metric out.
CatalogSetEvidence evidence(
  CatalogSelectionEvidence of,
  String? load,
  String? reps, {
  String unit = 'kg',
}) => CatalogSetEvidence(
  selection: of,
  metrics: {
    if (load != null)
      'reported_load': CatalogMetricEvidence.fromInput(
        load,
        metric: 'reported_load',
        unit: unit,
      ),
    if (reps != null)
      'repetitions': CatalogMetricEvidence.fromInput(
        reps,
        metric: 'repetitions',
        unit: 'count',
      ),
  },
);

/// A stored catalog set row, its evidence in version 2 (by selection digest)
/// or, with [v1], version 1 (embedding its selection). Catalog sets leave
/// `weight_kg`/`reps` null.
Map<String, dynamic> catalogRow(
  String id,
  CatalogSetEvidence set, {
  Object? warmup = 0,
  bool v1 = false,
}) => {
  'id': id,
  'session_id': 'session',
  'exercise_id': set.selection.exerciseId,
  'set_number': 1,
  'weight_kg': null,
  'reps': null,
  'rir': null,
  'is_warmup': warmup,
  'catalog_set_bytes': v1 ? localBytes(set.toJson()) : set.storedBytes,
};

/// [row] read as History reads it: version 2 evidence resolves [of], as a
/// resolver over the read does.
LoggedSet logged(Map<String, dynamic> row, CatalogSelectionEvidence of) =>
    LoggedSet.fromRow(
      row,
      catalog: CatalogSetResolver.preResolved({of.digest: of}),
    );

LoggedSet catalogSet(
  String id,
  CatalogSetEvidence set, {
  Object? warmup = 0,
  bool v1 = false,
}) => logged(catalogRow(id, set, warmup: warmup, v1: v1), set.selection);

/// A set without catalog evidence: the unchanged `weight_kg`/`reps` rule.
LoggedSet legacySet(String id, Object? load, Object? reps) =>
    LoggedSet.fromRow({
      'id': id,
      'exercise_id': 'legacy',
      'set_number': 1,
      'weight_kg': load,
      'reps': reps,
      'rir': null,
      'is_warmup': 0,
    });

HistoryDecimal exact(String text) =>
    HistoryDecimal.of(ExactDecimal.parse(text));

/// Volume evidence as plain data: total, known and the exact sum.
(int, int, String) volume(HistoryVolumeEvidence v) =>
    (v.total, v.known, '${v.knownSum.coefficient}e-${v.knownSum.scale}');

(int, int, double) coverage(CompatibilityCoverage c) =>
    (c.total, c.known, c.knownSubtotal);

void expectSum(HistoryVolumeEvidence v, String text) => expect(
  v.knownSum.compareTo(exact(text)),
  0,
  reason: '${v.knownSum.coefficient}e-${v.knownSum.scale} is not $text',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('one catalog set rule', () {
    // A warm-up, two kg working sets and one in lb: 40 × 8 + 42.5 × 8 +
    // 100 lb (45.359237 kg) × 5.
    List<CatalogSetEvidence> workout(CatalogSelectionEvidence of) => [
      evidence(of, '20', '10'),
      evidence(of, '40', '8'),
      evidence(of, '42.5', '8'),
      evidence(of, '100', '5', unit: 'lb'),
    ];
    List<LoggedSet> sets({bool v1 = false}) => [
      for (final (i, set) in workout(weighted).indexed)
        catalogSet('s$i', set, warmup: i == 0 ? 1 : 0, v1: v1),
    ];

    test('A1: weighted working sets count exact load × reps, warm-ups '
        'excluded, with full coverage', () {
      final history = historyVolumeOf(sets());
      expect(history.state, HistoryVolumeState.full);
      expect((history.total, history.known), (3, 3));
      expectSum(history, '886.796185');
      final summary = CompatibilityCoverage.sets(sets());
      expect((summary.total, summary.known, summary.complete), (3, 3, true));
      expect(summary.knownSubtotal, closeTo(886.796185, 1e-9));
    });

    test('A1: a weighted warm-up alone is no working set', () {
      final warmup = [
        catalogSet('w', evidence(weighted, '60', '5'), warmup: 1),
      ];
      expect(historyVolumeOf(warmup).state, HistoryVolumeState.empty);
      expect(coverage(CompatibilityCoverage.sets(warmup)), (0, 0, 0.0));
    });

    test('A4: version 1 and version 2 evidence of the same sets read the '
        'same', () {
      final v1 = sets(v1: true), v2 = sets();
      expect(
        v1.map((s) => s.catalog!.toJson()),
        v2.map((s) => s.catalog!.toJson()),
      );
      expect(volume(historyVolumeOf(v1)), volume(historyVolumeOf(v2)));
      expect(
        coverage(CompatibilityCoverage.sets(v1)),
        coverage(CompatibilityCoverage.sets(v2)),
      );
    });

    test(
      'A2: sets without a counted load stay in the total, never as zero',
      () {
        final cases = <String, CatalogSetEvidence>{
          'bodyweight': evidence(
            selection('bw', resistance: 'bodyweight'),
            '10',
            '8',
          ),
          'assistance': evidence(
            selection('as', resistance: 'assistance'),
            '20',
            '8',
          ),
          'band': evidence(selection('band', resistance: 'band'), '15', '8'),
          'unknown resistance': evidence(
            selection('unknown', resistance: 'unknown'),
            '30',
            '8',
          ),
          'external, unknown convention': evidence(
            selection('convention', convention: 'unknown'),
            '30',
            '8',
          ),
          'not load and reps': evidence(
            selection('optional', profile: 'reps_duration_optional_load'),
            '30',
            '8',
          ),
          'empty load': evidence(weighted, '', '8'),
          'invalid load': evidence(weighted, 'x', '8'),
          'negative load': evidence(weighted, '-5', '8'),
          'no load': evidence(weighted, null, '8'),
          'zero reps': evidence(weighted, '30', '0'),
          'fractional reps': evidence(weighted, '30', '2.5'),
          'empty reps': evidence(weighted, '30', ''),
          'no reps': evidence(weighted, '30', null),
          'reps beyond an integer': evidence(weighted, '30', '9' * 30),
        };
        for (final MapEntry(key: name, value: set) in cases.entries) {
          final sets = [catalogSet(name, set)];
          expect(catalogWorkingLoad(set), isNull, reason: name);
          final history = historyVolumeOf(sets);
          expect(
            (history.total, history.known, history.state),
            (1, 0, HistoryVolumeState.none),
            reason: name,
          );
          expectSum(history, '0');
          final summary = CompatibilityCoverage.sets(sets);
          expect(
            (summary.total, summary.known, summary.unavailable),
            (1, 0, true),
            reason: name,
          );
        }
        // Beside a counted set they make a partial workout.
        final mixed = historyVolumeOf([
          catalogSet('a', evidence(weighted, '50', '4')),
          for (final MapEntry(key: name, value: set) in cases.entries)
            catalogSet(name, set),
        ]);
        expect((mixed.total, mixed.known), (cases.length + 1, 1));
        expect(mixed.state, HistoryVolumeState.partial);
        expectSum(mixed, '200');
      },
    );

    test(
      'A2: a working set whose warm-up flag is not an integer is unknown',
      () {
        final sets = [
          catalogSet('a', evidence(weighted, '50', '4'), warmup: null),
        ];
        expect(volume(historyVolumeOf(sets)), (1, 0, '0e-0'));
        expect(coverage(CompatibilityCoverage.sets(sets)), (1, 0, 0.0));
      },
    );

    test('Progress and PRs count exactly the sets volume counts', () {
      final rows = [
        for (final (i, set) in [
          ...workout(weighted),
          evidence(weighted, 'x', '8'),
          evidence(weighted, '30', '0'),
        ].indexed)
          {...catalogRow('s$i', set, warmup: i == 0 ? 1 : 0), 'set_number': i},
      ];
      final observations = catalogLoadObservations(
        rows,
        weighted,
        catalog: CatalogSetResolver.preResolved({weighted.digest: weighted}),
      );
      final history = historyVolumeOf([
        for (final row in rows) logged(row, weighted),
      ]);
      expect((history.total, history.known), (5, 3));
      expect(observations, hasLength(history.known));
      expect(
        observations
            .fold(
              HistoryDecimal.zero,
              (sum, o) => sum + HistoryDecimal.of(o.load).times(o.reps),
            )
            .compareTo(history.knownSum),
        0,
      );
    });

    test('A5: sets without catalog evidence keep their rule, also beside '
        'catalog sets', () {
      final legacy = [
        legacySet('l1', '80.25', 5),
        legacySet('l2', 'x', 5),
        legacySet('l3', '60', 0),
      ];
      final catalog = [
        catalogSet('c1', evidence(weighted, '40', '8')),
        catalogSet(
          'c2',
          evidence(selection('bw', resistance: 'bodyweight'), '10', '8'),
        ),
      ];
      final alone = historyVolumeOf(legacy);
      expect((alone.total, alone.known), (3, 2));
      expectSum(alone, '401.25');
      expect(coverage(CompatibilityCoverage.sets(legacy)), (3, 2, 401.25));
      final mixed = historyVolumeOf([...legacy, ...catalog]);
      expect(volume(mixed), volume(alone + historyVolumeOf(catalog)));
      expect((mixed.total, mixed.known), (5, 3));
      expectSum(mixed, '721.25');
      expect(coverage(CompatibilityCoverage.sets([...legacy, ...catalog])), (
        5,
        3,
        721.25,
      ));
    });
  });

  group('History, its 4-week tile and the summary over a real store', () {
    late Directory temporary;
    AlkionRuntime? runtime;
    setUp(() async {
      runtime = null;
      temporary = await Directory.systemTemp.createTemp(
        'alkion-catalog-volume-',
      );
    });
    tearDown(() async {
      await runtime?.close();
      await temporary.delete(recursive: true);
    });

    test('A1-A4: catalog workouts count by their resolved evidence, and the '
        'History card, tile, summary and Progress agree', () async {
      final app = runtime = await AlkionRuntime.open(
        Directory('${temporary.path}/dev.animusstudio.alkion.dev'),
        catalogBundle: syntheticCatalogBundle(),
      );
      final store = app.store;
      final sessions = SessionRepository.local(store);
      final progress = ProgressRepository.local(store);
      final state = app.catalog!;
      final choice = CatalogChoice.variant(
        state.bundle.variantByKey(SyntheticVariant.curl).id,
      );
      final curl = await state.materialize(
        choice,
        ExerciseRepository.local(store),
        locale: 'en',
      );
      final curlSelection = state.selectionFor(choice)!;
      expect(curlSelection.supportsLoadProgression, isTrue);
      // A custom load and reps exercise: its resistance is unknown.
      final custom = await seedCustomExercise(
        store,
        state.bundle,
        'Synthetic band row',
      );
      expect(custom.selection.supportsLoadProgression, isFalse);

      /// One workout of blocks: an optional warm-up, then working sets, each
      /// (load, reps) as typed.
      Future<String> workout(
        List<
          (
            Exercise,
            CatalogSelectionEvidence,
            (String, String)?,
            List<(String, String)>,
          )
        >
        blocks,
      ) async {
        final c = ActiveSessionController(draftStore: app.sessions.draftStore)
          ..seedEmpty(name: 'Synthetic', focus: '');
        app.sessions.register(c);
        for (final (exercise, selection, warmup, working) in blocks) {
          await c.addCatalogBlock(exercise, selection, sessionRepo: sessions);
          final block = c.draft.blocks.last;
          if (warmup != null) c.addWarmupSet(block);
          while (block.workingSets.length < working.length) {
            c.addSet(block);
          }
          expect(block.workingSets, hasLength(working.length));
          final values = {
            if (warmup != null) block.warmupSets.single: warmup,
            for (var i = 0; i < working.length; i++)
              block.workingSets[i]: working[i],
          };
          for (final MapEntry(key: set, value: (load, reps))
              in values.entries) {
            c.updateCatalogMetric(set, 'reported_load', load);
            c.updateCatalogMetric(set, 'repetitions', reps);
            c.focusSet(set);
            c.logLivePart(showRir: false);
          }
        }
        return finishWorkout(
          c,
          app.sessions,
          repository: WorkoutRepository.local(store),
        );
      }

      final mixed = await workout([
        (curl, curlSelection, ('20', '10'), [('40', '8'), ('42.5', '8')]),
        (custom.exercise, custom.selection, null, [('30', '10'), ('30', '8')]),
      ]);
      final unweighted = await workout([
        (custom.exercise, custom.selection, null, [('35', '10')]),
      ]);
      Future<Map<String, HistorySessionRow>> history() async => {
        for (final row in await sessions.watchSessionStats().first) row.id: row,
      };
      Future<Set<Object?>> versions() async => {
        for (final row in await store.getAll(
          'SELECT catalog_set_bytes FROM sets',
        ))
          decodeCatalogBytes(row['catalog_set_bytes']!)['version'],
      };

      // Stored as version 2: History resolves each selection over its read.
      expect(await versions(), {2});
      final rows = await history();
      // A1, A2: the curl's working sets count 40 × 8 + 42.5 × 8; its
      // warm-up is excluded; the unknown-resistance sets count in the total.
      final counted = rows[mixed]!.volumeEvidence!;
      expect(
        (counted.total, counted.known, counted.state),
        (4, 2, HistoryVolumeState.partial),
      );
      expectSum(counted, '660');
      expect(coverage(rows[mixed]!.coverage!), (4, 2, 660.0));
      final none = rows[unweighted]!.volumeEvidence!;
      expect(
        (none.total, none.known, none.state),
        (1, 0, HistoryVolumeState.none),
      );
      expect(coverage(rows[unweighted]!.coverage!), (1, 0, 0.0));

      // A3: the summary reads the same counts and volume from its sets; the
      // 4-week tile sums the cards.
      for (final id in [mixed, unweighted]) {
        final blocks = sessions.groupIntoBlocks(
          await sessions.setsForSession(id),
        );
        final summary = CompatibilityCoverage.sets(
          blocks.expand((b) => b.sets),
        );
        final card = rows[id]!.volumeEvidence!;
        expect((summary.total, summary.known), (card.total, card.known));
        expect(summary.knownSubtotal, card.knownSum.displayKg());
      }
      final tile = historyWindowVolume(
        historyWindow(rows.values, DateTime.now()),
      )!;
      expect(volume(tile), volume(counted + none));
      expect((tile.total, tile.known), (5, 2));

      // D1: Progress counts the same curl sets, and none of the others.
      final series = await progress.watchCatalogSeriesFor(curlSelection).first;
      expect(series.map((p) => coverage(p.coverage!)), [(2, 2, 660.0)]);
      expect(
        await progress.watchCatalogSeriesFor(custom.selection).first,
        isEmpty,
      );

      // A4: the same sets stored as version 1 read the same.
      final stored = await store.getAll(
        'SELECT id,catalog_set_bytes FROM sets',
      );
      final catalog = catalogSetResolverFor(store);
      await catalog.resolve(stored.map((row) => row['catalog_set_bytes']));
      await store.writeTransaction((tx) async {
        for (final row in stored) {
          await tx.execute(
            'UPDATE sets SET catalog_set_bytes=? WHERE profile_id=? AND id=?',
            [
              localBytes(catalog.decode(row['catalog_set_bytes']!).toJson()),
              tx.profileId,
              row['id'],
            ],
          );
        }
      });
      expect(await versions(), {1});
      final v1 = await history();
      for (final id in [mixed, unweighted]) {
        expect(
          (volume(v1[id]!.volumeEvidence!), coverage(v1[id]!.coverage!)),
          (volume(rows[id]!.volumeEvidence!), coverage(rows[id]!.coverage!)),
        );
      }
    });

    test('evidence that cannot be decoded or resolved leaves its set '
        'unknown, and History still reads', () async {
      final app = runtime = await AlkionRuntime.open(
        Directory('${temporary.path}/dev.animusstudio.alkion.dev'),
        catalogBundle: syntheticCatalogBundle(),
      );
      final store = app.store;
      final sessions = SessionRepository.local(store);
      final state = app.catalog!;
      final choice = CatalogChoice.variant(
        state.bundle.variantByKey(SyntheticVariant.curl).id,
      );
      final curl = await state.materialize(
        choice,
        ExerciseRepository.local(store),
        locale: 'en',
      );
      final c = ActiveSessionController(draftStore: app.sessions.draftStore)
        ..seedEmpty(name: 'Synthetic', focus: '');
      app.sessions.register(c);
      await c.addCatalogBlock(
        curl,
        state.selectionFor(choice)!,
        sessionRepo: sessions,
      );
      final block = c.draft.blocks.single;
      c.addSet(block);
      for (final (i, load) in ['40', '42.5'].indexed) {
        final set = block.workingSets[i];
        c.updateCatalogMetric(set, 'reported_load', load);
        c.updateCatalogMetric(set, 'repetitions', '8');
        c.focusSet(set);
        c.logLivePart(showRir: false);
      }
      final id = await finishWorkout(
        c,
        app.sessions,
        repository: WorkoutRepository.local(store),
      );
      final ids = [
        for (final row in await store.getAll(
          'SELECT id FROM sets WHERE session_id=? ORDER BY set_number',
          [id],
        ))
          row['id'] as String,
      ];
      Future<void> overwrite(String set, List<int> bytes) =>
          store.writeTransaction(
            (tx) => tx.execute(
              'UPDATE sets SET catalog_set_bytes=? WHERE profile_id=? AND id=?',
              [bytes, tx.profileId, set],
            ),
          );
      Future<HistoryVolumeEvidence> read() async =>
          (await sessions.watchSessionStats().first).single.volumeEvidence!;

      expect(
        volume(await read()),
        volume(
          historyVolumeOf([
            catalogSet('a', evidence(weighted, '40', '8')),
            catalogSet('b', evidence(weighted, '42.5', '8')),
          ]),
        ),
      );
      // Not JSON: the 42.5 kg set is unknown, never zero.
      await overwrite(ids[1], utf8.encode('{not json'));
      var damaged = await read();
      expect((damaged.total, damaged.known), (2, 1));
      expectSum(damaged, '320');
      // Version 2 naming a selection the store has no pin for.
      await overwrite(
        ids[0],
        localBytes({
          'format': 'alkion-catalog-set',
          'version': 2,
          'selectionDigest': 'f' * 64,
          'metrics': {
            'reported_load': {'state': 'valid', 'raw': '40', 'unit': 'kg'},
            'repetitions': {'state': 'valid', 'raw': '8', 'unit': 'count'},
          },
        }),
      );
      damaged = await read();
      expect(
        (damaged.total, damaged.known, damaged.state),
        (2, 0, HistoryVolumeState.none),
      );
    });
  });
}
