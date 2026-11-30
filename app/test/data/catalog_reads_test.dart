import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/util/calendar_keys.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_fixture.dart';

CatalogBundle _bundle() =>
    CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog()));

/// S1 (data layer): the session, stats, progress and top/PR readers that
/// read the sets table directly answer catalog workouts from the catalog
/// rows and their stored `catalog-load/1` results. Real SQLite.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  AlkionRuntime? runtime;
  setUp(() async {
    runtime = null;
    temporary = await Directory.systemTemp.createTemp('alkion-catalog-reads-');
  });
  tearDown(() async {
    await runtime?.close();
    await temporary.delete(recursive: true);
  });

  test('catalog sessions, counts, top/PR flags and progress', () async {
    final app = runtime = await AlkionRuntime.open(
      Directory('${temporary.path}/dev.animusstudio.alkion.dev'),
      catalogBundle: _bundle(),
    );
    final store = app.store;
    final sessions = SessionRepository.local(store);
    final stats = StatsRepository.local(store);
    final state = app.catalog!;
    final choice = CatalogChoice.variant(state.bundle.variants.values.first.id);
    final exercise = await state.materialize(
      choice,
      ExerciseRepository.local(store),
      locale: 'en',
    );
    final selection = state.selectionFor(choice)!;
    expect(selection.supportsLoadProgression, isTrue);

    /// One workout: a warm-up, then the working loads in order, 8 reps each.
    Future<String> workout(List<String> working) async {
      final c = ActiveSessionController(draftStore: app.sessions.draftStore)
        ..seedEmpty(name: 'Catalog', focus: '');
      app.sessions.register(c);
      await c.addCatalogBlock(exercise, selection, sessionRepo: sessions);
      final block = c.draft.blocks.single;
      c.addWarmupSet(block);
      while (block.workingSets.length < working.length) {
        c.addSet(block);
      }
      final loads = {
        block.warmupSets.single: '20',
        for (var i = 0; i < working.length; i++)
          block.workingSets[i]: working[i],
      };
      for (final MapEntry(key: set, value: kg) in loads.entries) {
        c.updateCatalogMetric(set, 'reported_load', kg);
        c.updateCatalogMetric(set, 'repetitions', '8');
        c.focusSet(set);
        c.logLiveSet(showRir: false);
      }
      return finishWorkout(
        c,
        app.sessions,
        repository: WorkoutRepository.local(store),
      );
    }

    final first = await workout(['40', '42.5']);
    final second = await workout(['45']);

    // History rows and their sets, in workout order.
    final rows = {
      for (final r in await sessions.watchSessionStats().first) r.id: r,
    };
    expect(rows.keys.toSet(), {first, second});
    expect(rows[first]!.exerciseCount, 1);
    expect(rows[first]!.prCount, 0);
    expect(rows[second]!.prCount, 1);
    final firstSets = await sessions.setsForSession(first);
    expect(firstSets.map((s) => (s.isWarmup, s.isTopSet, s.isPr)), [
      (true, false, false),
      (false, false, false),
      (false, true, false),
    ]);
    expect(firstSets.every((s) => s.catalog != null), isTrue);
    final secondSets = await sessions.setsForSession(second);
    expect(secondSets.map((s) => (s.isWarmup, s.isTopSet, s.isPr)), [
      (true, false, false),
      (false, true, true),
    ]);
    final blocks = sessions.groupIntoBlocks(secondSets);
    expect(blocks.single.isPr, isTrue);

    // Today and Progress counts read the same rows: three working sets.
    final week = weekStart(DateTime.now());
    expect(await stats.watchSetsThisWeek(weekStart: week).first, 3);
    expect(await stats.watchSetsLastWeek(weekStart: week).first, 0);
    expect(await stats.watchPrsThisWeek(weekStart: week).first, 1);
    expect(await stats.lastTrainedExerciseId(), exercise.id);
    final recent = await stats.watchRecentPrs().first;
    expect(recent.map((r) => (r.exerciseId, r.weight, r.reps)), [
      (exercise.id, 45.0, 8),
    ]);
    final volume = await stats.watchWeeklyVolumeByMuscle(weekStart: week).first;
    expect(volume.groups, isEmpty);
    expect(volume.unlabeled.map((r) => (r.exerciseId, r.sets)), [
      (exercise.id, 3),
    ]);

    // The exact-setup Progress series.
    final series = await ProgressRepository.local(
      store,
    ).watchCatalogSeriesFor(selection).first;
    expect(series.map((p) => (p.topWeightKg, p.topReps, p.isPr)), [
      (42.5, 8, false),
      (45.0, 8, true),
    ]);

    // The pre-catalog lookups answer nothing for a catalog exercise.
    expect(await sessions.bestTopSet(exercise.id), isNull);
    final last = await sessions.lastTopSetEvidence(exercise.id);
    expect((last.value, last.unavailable), (null, false));
    expect(
      await ExerciseRepository.local(store).watchPrTopSets().first,
      isEmpty,
    );
  });
}
