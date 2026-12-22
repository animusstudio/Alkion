import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_bundle_change.dart';

// Checks that the committed catalog bundle may follow an earlier one, and
// that a synthetic history of several years saved with the earlier bundle
// continues in it. Not part of the suite; run it before a new bundle ships:
//
//   EARLIER_CATALOG_BUNDLE=<folder of the earlier app/assets/catalog> \
//     make -C app test TEST=tool/catalog_bundle_change_test.dart
//
// It writes only to a disposable store and prints `TIMING` lines.

const _years = 4, _exercises = 12, _perWorkout = 5;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final folder = Platform.environment['EARLIER_CATALOG_BUNDLE'];
  final skip = folder == null
      ? 'set EARLIER_CATALOG_BUNDLE to the earlier bundle'
      : false;

  CatalogBundle earlierBundle() {
    final dir = Directory(folder!);
    return readPublicCatalogBundle({
      for (final file in dir.listSync(recursive: true).whereType<File>())
        file.path.substring(dir.path.length + 1): file.readAsBytesSync(),
    }).bundle;
  }

  test('the committed bundle may follow the earlier one', () async {
    final now = (await loadBundledCatalog(
      approval: approvedPublicCatalog,
    )).bundle!;
    expect(catalogBundleChangeProblems(earlierBundle(), now), isEmpty);
  }, skip: skip);

  test(
    'several years saved with the earlier bundle continue',
    () async {
      final earlier = earlierBundle();
      final now = (await loadBundledCatalog(
        approval: approvedPublicCatalog,
      )).bundle!;
      final temporary = await Directory.systemTemp.createTemp(
        'alkion-bundles-',
      );
      addTearDown(() => temporary.delete(recursive: true));
      final root = Directory('${temporary.path}/dev.animusstudio.alkion.dev');
      var runtime = await AlkionRuntime.open(root, catalogBundle: earlier);
      var state = runtime.catalog!;
      Future<T> timed<T>(String name, Future<T> Function() run) async {
        final clock = Stopwatch()..start();
        final value = await run();
        // ignore: avoid_print
        print('TIMING $name ${clock.elapsedMicroseconds / 1000} ms');
        return value;
      }

      Future<Exercise> use(CatalogChoice choice) => state.materialize(
        choice,
        ExerciseRepository.local(runtime.store),
        locale: 'en',
      );

      // Every exercise both bundles have is saved; a dozen get a history.
      final shared = [
        for (final v in earlier.variants.values)
          if (now.variants[v.id]?.revision == v.revision) v,
      ];
      for (final variant in shared) {
        await use(CatalogChoice.variant(variant.id));
      }
      final trained = [
        for (final v in shared)
          if (state
              .selectionFor(CatalogChoice.variant(v.id))!
              .supportsLoadProgression)
            CatalogChoice.variant(v.id),
      ].take(_exercises).toList();
      trained.add(state.newSetup(trained.first, 'Synthetic second setup'));
      await use(trained.last);
      final old = [for (final c in trained) state.selectionFor(c)!];
      state
        ..toggleFavorite(trained[3])
        ..toggleFavorite(trained[7]);
      final favorites = {...state.favorites};
      final recents = [for (final c in state.recents) c.key];

      Future<void> finish(
        String id,
        DateTime day,
        List<(CatalogSelectionEvidence, double)> blocks,
      ) async {
        final store = runtime.store;
        final held = await store.getOptional(
          "SELECT revision FROM local_state WHERE state_kind='draft' AND "
          "state_key='active'",
        );
        final draftRevision = await commitWorkflowState(
          store,
          PreparedWorkflowState(
            store,
            {'draftId': id},
            {'draftId': id, 'restStart': null, 'restTotal': 0},
            held?['revision'] as int? ?? 0,
          ),
        );
        final workouts = WorkoutRepository.local(store);
        CatalogMetricEvidence metric(String key, String text) =>
            CatalogMetricEvidence.fromInput(
              text,
              metric: key,
              unit: CatalogMetricEvidence.defaultUnit(key),
            );
        await workouts.commitPrepared(
          workouts.prepareFinish(
            write: SessionWrite(
              id: id,
              dateIso: day.toIso8601String().substring(0, 10),
              sets: [
                for (final (b, (selection, load)) in blocks.indexed)
                  for (var s = 0; s < 4; s++)
                    SetWrite(
                      id: '$id-$b-$s',
                      exerciseId: selection.exerciseId,
                      setNumber: b * 4 + s + 1,
                      weightKg: null,
                      reps: 0,
                      rir: null,
                      isWarmup: s == 0,
                      catalog: CatalogSetEvidence(
                        selection: selection,
                        metrics: {
                          'reported_load': metric(
                            'reported_load',
                            '${s == 0 ? load / 2 : load}',
                          ),
                          'repetitions': metric('repetitions', '${10 - s}'),
                        },
                      ),
                      blockId: '$id-block-$b',
                    ),
              ],
            ),
            baseRevision: 0,
            setBases: {},
            recovery: {
              'draft': {'draftId': id},
            },
            draftRevision: draftRevision,
            draftId: id,
          ),
        );
      }

      final start = DateTime.utc(2022, 11, 7);
      var workouts = 0;
      for (var day = 0; day < _years * 365; day++) {
        if (!const {0, 1, 3, 5}.contains(day % 7)) continue;
        await finish('w$workouts', start.add(Duration(days: day)), [
          for (var b = 0; b < _perWorkout; b++)
            () {
              final i = (workouts * _perWorkout + b) % old.length;
              // Rises slowly, with lighter weeks.
              return (
                old[i],
                40.0 + i * 5 + workouts ~/ 20 * 2.5 - day % 3 * 2.5,
              );
            }(),
        ]);
        workouts++;
      }
      await DayTemplateRepository.local(runtime.store).saveDay(
        draft: DayDraft(
          name: 'Synthetic day',
          slots: [
            for (final selection in old.take(8))
              SlotDraft(
                exerciseId: selection.exerciseId,
                workSets: 3,
                warmupSets: 1,
                catalog: selection,
              ),
          ],
        ),
      );

      Future<String> shown(CatalogSelectionEvidence selection) async {
        final reference = await SessionRepository.local(
          runtime.store,
        ).catalogLoadReference(selection, includeLastSets: true);
        final line = await ProgressRepository.local(
          runtime.store,
        ).watchCatalogSeriesFor(selection).first;
        return jsonEncode([
          reference.bestKg,
          '${reference.last}',
          for (final set in reference.lastSets)
            [
              set.isWarmup,
              for (final e in set.metrics.entries) [e.key, e.value.raw],
            ],
          for (final p in line) [p.date, p.topWeightKg, p.topReps, p.isPr],
        ]);
      }

      Future<Map<String, Set<String>>> stored() async => {
        for (final table in [
          'sets',
          'sessions',
          'day_template_items',
          'record_revisions',
          'derived_results',
          'catalog_pins',
          'operations',
        ])
          table: {
            for (final row in await runtime.store.getAll(
              'SELECT * FROM $table',
            ))
              '$row',
          },
      };

      Future<void> measure(String when, CatalogSelectionEvidence s) async {
        final sessions = SessionRepository.local(runtime.store);
        for (var i = 0; i < 3; i++) {
          await timed(
            '$when load reference',
            () => sessions.catalogLoadReference(s, includeLastSets: true),
          );
          await timed(
            '$when progress line',
            () => ProgressRepository.local(
              runtime.store,
            ).watchCatalogSeriesFor(s).first,
          );
        }
      }

      final before = [for (final s in old) await shown(s)];
      final rows = await stored();
      // ignore: avoid_print
      print(
        'TIMING history $workouts workouts, ${rows['sets']!.length} sets, '
        '${shared.length} exercises',
      );
      await measure('earlier bundle', old.first);
      await timed(
        'earlier bundle finish',
        () => finish('timed', DateTime.utc(2026, 11, 20), [
          for (final s in old.take(_perWorkout)) (s, 20.0),
        ]),
      );
      await SessionRepository.local(
        runtime.store,
      ).deleteSession('timed', observedRevision: 1);
      await runtime.flushPersistence();
      await runtime.close();

      runtime = await timed(
        'open with the next bundle',
        () => AlkionRuntime.open(root, catalogBundle: now),
      );
      state = runtime.catalog!;
      expect(state.favorites, favorites);
      expect([for (final c in state.recents) c.key], recents);
      expect(state.exercises.values.where((c) => c.variantId == null), isEmpty);
      expect(state.exercises, hasLength(shared.length));
      expect([for (final s in old) await shown(s)], before);

      // The first workout from the plan, then every other exercise by use.
      final drafts = DraftStore.local(runtime.store);
      await drafts.load();
      final live = ActiveSessionController(draftStore: drafts);
      final day = (await DayTemplateRepository.local(
        runtime.store,
      ).allDays()).single;
      await timed(
        'first workout start with the next bundle',
        () => live.buildFromTemplate(
          day,
          exerciseRepo: ExerciseRepository.local(runtime.store),
          sessionRepo: SessionRepository.local(runtime.store),
          currentBundle: now,
        ),
      );
      await timed(
        'moving its setups',
        () => live.upgradeSelections(SessionRepository.local(runtime.store)),
      );
      expect(
        {for (final b in live.draft.blocks) b.catalogSelection!.bundleDigest},
        {now.digest},
      );
      await live.flushPersistence();
      live.dispose();
      await runtime.close();
      runtime = await AlkionRuntime.open(root, catalogBundle: now);
      state = runtime.catalog!;
      for (final variant in shared) {
        await use(CatalogChoice.variant(variant.id));
      }
      await use(trained.last);
      final moved = [for (final c in trained) state.selectionFor(c)!];
      for (final (i, selection) in moved.indexed) {
        expect(selection.bundleDigest, now.digest);
        expect(selection.setupKey, old[i].setupKey);
        expect(await shown(selection), before[i]);
      }
      await measure('next bundle', moved.first);

      Future<int> prs(String id) async => (await SessionRepository.local(
        runtime.store,
      ).setsForSession(id)).where((s) => s.isPr).length;
      await timed(
        'next bundle finish',
        () => finish('lower', DateTime.utc(2026, 12, 1), [
          for (final s in moved.take(_perWorkout)) (s, 20.0),
        ]),
      );
      expect(await prs('lower'), 0);
      await finish('higher', DateTime.utc(2026, 12, 2), [
        for (final s in moved.take(_perWorkout)) (s, 900.0),
      ]);
      expect(await prs('higher'), _perWorkout);

      final after = await stored();
      for (final MapEntry(key: table, value: held) in rows.entries) {
        expect(after[table]!.containsAll(held), isTrue, reason: table);
      }

      // The keys alone, over every stored selection use.
      final selections = [...old, ...moved];
      for (final (name, key)
          in <(String, String Function(CatalogSelectionEvidence))>[
            ('compatibilityKey', (s) => s.compatibilityKey),
            ('setupKey', (s) => s.setupKey),
          ]) {
        final clock = Stopwatch()..start();
        var equal = 0;
        for (var i = 0; i < 20000; i++) {
          if (key(selections[i % selections.length]) == key(selections.first)) {
            equal++;
          }
        }
        // ignore: avoid_print
        print(
          'TIMING 20000 comparisons by $name '
          '${clock.elapsedMicroseconds / 1000} ms ($equal equal)',
        );
      }
      await runtime.close();
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
