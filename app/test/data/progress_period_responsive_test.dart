import 'dart:async';
import 'dart:io';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/progress_period_bins.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/bulk_store.dart';
import 'muscle_resolve_off_isolate_test.dart' show yearCatalog, yearVariantId;

// A13: on a synthetic year, choosing 52 weeks keeps the UI isolate running
// queued work at least every 100 ms through the wider read and the
// summaries, and the default period reads 26 weeks, not 52. A periodic
// timer on the test's own isolate stands in for input dispatch, as in
// `muscle_resolve_off_isolate_test.dart`. Synthetic catalogs and stores only.

/// The longest the UI isolate may go without running a queued timer.
const _responsive = Duration(milliseconds: 100);

/// Monday 2026-11-23: the newest week is 2026-11-23..29.
final _today = DateTime(2026, 11, 23);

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

/// The longest UI-isolate stall while [work] runs, its result and how long
/// it took.
Future<({Duration stall, Duration took, T result})> _measure<T>(
  Future<T> Function() work,
) async {
  final probe = _Probe()..start();
  final clock = Stopwatch()..start();
  final T result;
  try {
    result = await work();
  } finally {
    probe.stop();
  }
  return (stall: probe.longest, took: clock.elapsed, result: result);
}

/// One work item a frame would run: synchronous, then a yield, as a build
/// over the arrived snapshot does.
Future<T> _frame<T>(T Function() work) async {
  final result = work();
  await Future<void>.delayed(Duration.zero);
  return result;
}

void main() {
  late Directory temp;
  late LocalStore store;
  var sets = 0;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('alkion-progress-year-');
    final profile = await AlkionProfile.open(
      supportRoot: Directory(
        p.join(temp.path, 'year', 'dev.animusstudio.alkion.dev'),
      ),
    );
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    final bundle = yearCatalog().load();
    await addSyntheticBulk(store, 4 * 1024 * 1024);
    final catalog = CatalogExecutionRepository.local(store);
    final selections = <CatalogSelectionEvidence>[
      for (var i = 0; i < 24; i++)
        (await catalog.commitPrepared(
          await catalog.prepareSelection(
            bundle: bundle,
            variantId: yearVariantId(i),
            displayLabel: 'Synthetic year lift $i',
          ),
        )).selection,
    ];
    // A training year: three workouts a week for 52 weeks, four exercises
    // of four working sets each, with rising loads.
    final first = DateTime.utc(2025, 12, 1);
    final workouts = WorkoutRepository.local(store);
    var n = 0;
    for (var week = 0; week < 52; week++) {
      for (var day = 0; day < 3; day++) {
        final date = first.add(Duration(days: week * 7 + day * 2));
        final iso = date.toIso8601String().substring(0, 10);
        final id = 'year-$week-$day';
        final draft = await store.readTransaction(
          (tx) =>
              tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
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
        final writes = <SetWrite>[];
        for (var e = 0; e < 4; e++) {
          final selection = selections[(week * 3 + day * 4 + e) % 24];
          for (var s = 0; s < 4; s++) {
            final evidence = CatalogSetEvidence(
              selection: selection,
              metrics: {
                for (final metric in selection.profile.metrics)
                  metric: CatalogMetricEvidence.fromInput(
                    metric == 'reported_load'
                        ? '${20 + week + s}'
                        : metric == 'repetitions'
                        ? '8'
                        : '30',
                    metric: metric,
                    unit: CatalogMetricEvidence.defaultUnit(metric),
                  ),
              },
            );
            writes.add(
              SetWrite(
                id: '$id-$e-$s',
                exerciseId: selection.exerciseId,
                setNumber: writes.length + 1,
                weightKg: null,
                reps: 0,
                rir: null,
                isWarmup: false,
                catalog: evidence,
                blockId: '$id-block-$e',
              ),
            );
          }
        }
        await workouts.commitPrepared(
          workouts.prepareFinish(
            write: SessionWrite(id: id, dateIso: iso, sets: writes),
            baseRevision: 0,
            setBases: {},
            recovery: const {'synthetic': true},
            draftRevision: revision,
            draftId: id,
          ),
        );
        n += writes.length;
      }
    }
    sets = n;
  });

  tearDownAll(() async {
    await store.close();
    await temp.delete(recursive: true);
  });

  test('the default period reads 26 weeks, not 52', () async {
    final window = ProgressWindow.ending(_today);
    expect(window.weekCount, progressReadWeeks);
    expect(window.weekCount, 26);
    final snapshot = await ProgressSetsRepository.local(
      store,
    ).watch(window).first;
    expect(snapshot.isReady, isTrue);
    expect(snapshot.window, window);
    expect(snapshot.rows.every((row) => window.contains(row.day)), isTrue);
    expect(snapshot.rows.length, lessThan(sets ~/ 2 + 3 * 16));
    final prs = await StatsRepository.local(store).watchPrWeeks(window).first;
    expect(prs.window, window);
    expect(prs.counts.keys.every(window.contains), isTrue);
  });

  test('choosing 52 weeks keeps the UI isolate responsive through the wider '
      'read and the summaries', () async {
    final wide = ProgressWindow.ending(_today).widened(progressMaxWeeks);
    final repo = ProgressSetsRepository.local(store);
    final stats = StatsRepository.local(store);
    // The default read first, as the screen holds it when 52 is chosen.
    await repo.watch(ProgressWindow.ending(_today)).first;

    final read = await _measure(() => repo.watch(wide).first);
    final snapshot = read.result;
    expect(snapshot.isReady, isTrue);
    expect(snapshot.rows, hasLength(sets));
    final prs = await _measure(() => stats.watchPrWeeks(wide).first);
    // The PR subquery runs for every set of the year whether or not the
    // fixture's derivations mark any PR.
    expect(prs.result.window, wide);

    final overview = await _measure(
      () => _frame(() {
        final summary = progressWeeklySummary(snapshot, weeks: 52);
        return progressOverviewFigures(summary, prs: prs.result);
      }),
    );
    expect(overview.result.workouts, 156);
    expect(overview.result.workingSets, sets);
    expect(overview.result.activeWeeks, 52);
    expect(overview.result.prs, isNotNull);

    final muscles = await _measure(
      () => _frame(() {
        final summary = progressMuscleSummary(snapshot, weeks: 52);
        return progressMusclesView(snapshot, weeks: 52, summary: summary);
      }),
    );
    expect(muscles.result.eligibleSets, sets);

    // Recorded for the plan's task state.
    // ignore: avoid_print
    print(
      'A13 synthetic year: $sets sets; longest stall / elapsed: '
      'read ${read.stall.inMilliseconds}/${read.took.inMilliseconds} ms, '
      'PR weeks ${prs.stall.inMilliseconds}/${prs.took.inMilliseconds} ms, '
      'Overview summary ${overview.stall.inMilliseconds}/'
      '${overview.took.inMilliseconds} ms, '
      'Muscles summary ${muscles.stall.inMilliseconds}/'
      '${muscles.took.inMilliseconds} ms',
    );
    for (final (name, stall) in [
      ('read', read.stall),
      ('PR weeks', prs.stall),
      ('Overview summary', overview.stall),
      ('Muscles summary', muscles.stall),
    ]) {
      expect(stall, lessThan(_responsive), reason: name);
    }
  });
}
