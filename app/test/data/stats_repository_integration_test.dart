import '../support/catalog_rows.dart';
import '../support/screen_harness.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_weeks.dart';
import 'package:alkion/data/progress_year.dart';
import 'package:alkion/data/stats_repository.dart';

import '../ui/progress_exercise_fixture.dart';

/// [StatsRepository.lastTrainedExerciseId] and
/// [StatsRepository.watchTrainingSummary] against a REAL PowerSync database.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FixtureDatabase db;
  late StatsRepository repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('reps-stats');
    db = await FixtureDatabase.open(dir);
    await db.initialize();
    repo = StatsRepository.local(db);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> seedSession(String id, String date) => db.execute(
    'INSERT INTO sessions (id, date, split_label, duration_min) VALUES (?, ?, ?, ?)',
    [id, date, 'Upper A', 40],
  );

  Future<void> seedSet(
    String id,
    String sessionId,
    String exerciseId,
    int n, {
    bool warmup = false,
  }) {
    // A catalog set of the exercise's synthetic custom context, as every
    // set on a profile the app opens carries.
    final catalog = syntheticSetFields(
      exerciseId,
      '50.00',
      '5',
      blockId: '$sessionId-$exerciseId',
    );
    return db.execute(
      'INSERT INTO sets (id, session_id, exercise_id, set_number, weight_kg, reps, rir, '
      'is_warmup, is_top_set, is_pr, tracking_context_id, block_id, '
      'catalog_set_bytes) VALUES (?, ?, ?, ?, ?, 5, 1, ?, 0, 0, ?, ?, ?)',
      [
        id,
        sessionId,
        exerciseId,
        n,
        '50.00',
        warmup ? 1 : 0,
        catalog['tracking_context_id'],
        catalog['block_id'],
        catalog['catalog_set_bytes'],
      ],
    );
  }

  test('no history: returns null', () async {
    expect(await repo.lastTrainedExerciseId(), isNull);
  });

  test('returns the exercise of the most recent working set', () async {
    await seedSession('s1', '2026-09-01');
    await seedSession('s2', '2026-09-10');
    await seedSet('a1', 's1', 'squat', 1);
    await seedSet('b1', 's2', 'bench', 1);
    expect(await repo.lastTrainedExerciseId(), 'bench');
  });

  test(
    'warm-up-only most recent session is skipped in favour of an earlier working set',
    () async {
      await seedSession('s1', '2026-09-01');
      await seedSession('s2', '2026-09-10');
      await seedSet('a1', 's1', 'squat', 1);
      await seedSet('b1', 's2', 'bench', 1, warmup: true);
      expect(await repo.lastTrainedExerciseId(), 'squat');
    },
  );

  test(
    'ties within the same session break on the highest set number',
    () async {
      await seedSession('s1', '2026-09-01');
      await seedSet('a1', 's1', 'squat', 1);
      await seedSet('a2', 's1', 'bench', 2);
      expect(await repo.lastTrainedExerciseId(), 'bench');
    },
  );

  group('watchTrainingSummary', () {
    Future<void> seedDay(String id, int? isTemplate) => db.execute(
      'INSERT INTO day_templates (id, name, position, is_template) '
      'VALUES (?, ?, 0, ?)',
      [id, 'Day $id', isTemplate],
    );

    test('counts only owned days: a template day sits next to its absorbed '
        'copy, and a NULL flag counts as owned', () async {
      await seedDay('tpl', 1);
      await seedDay('copy', 0);
      await seedDay('legacy', null);
      final summary = await repo.watchTrainingSummary().first;
      expect(summary.dayCount, 2);
    });

    test('an empty database emits no date and no days', () async {
      expect(await repo.watchTrainingSummary().first, (
        firstSessionDate: null,
        dayCount: 0,
      ));
    });

    test(
      'sessions inserted out of date order give the earliest date',
      () async {
        await seedSession('s2', '2026-05-02');
        await seedSession('s1', '2026-03-14');
        await seedSession('s3', '2026-04-20');
        final summary = await repo.watchTrainingSummary().first;
        expect(summary.firstSessionDate, '2026-03-14');
      },
    );

    test('one stream can be listened to twice', () async {
      await seedSession('s1', '2026-03-14');
      final stream = repo.watchTrainingSummary();
      final first = await stream.first; // listens, then cancels
      final second = await stream.first; // re-listens
      expect(first.firstSessionDate, '2026-03-14');
      expect(second.firstSessionDate, '2026-03-14');
    });

    // PowerSync also infers both tables from the query plan, so this passes
    // with or without triggerOnTables; it fails if an explicit list leaves
    // day_templates out. The listen can still catch the seeding write's late
    // notification and re-emit the old count first, so skip emissions until
    // the count moves.
    test(
      'a change to day_templates alone re-emits with one more day',
      () async {
        await seedSession('s1', '2026-03-14');
        await seedDay('d1', 0);
        final emissions = StreamIterator(repo.watchTrainingSummary());
        addTearDown(emissions.cancel);
        expect(await emissions.moveNext(), isTrue);
        expect(emissions.current, (
          firstSessionDate: '2026-03-14',
          dayCount: 1,
        ));
        await seedDay('d2', 0);
        do {
          expect(
            await emissions.moveNext().timeout(const Duration(seconds: 5)),
            isTrue,
          );
        } while (emissions.current.dayCount == 1);
        expect(emissions.current, (
          firstSessionDate: '2026-03-14',
          dayCount: 2,
        ));
      },
    );
  });

  group('watchYear', () {
    // Thursday 2026-12-10: weeks from Monday 2025-12-08 to Sunday 2026-12-13.
    final window = ProgressWindow.ending(
      DateTime(2026, 12, 10),
      weeks: progressYearWeeks,
    );
    Future<List<(String, String, String, int)>> read() async => [
      for (final w in (await repo.watchYear(window).first).workouts)
        (w.id, w.day, w.name, w.workingSets),
    ];

    test(
      'groups working sets per workout, oldest first: no warm-ups, no '
      'deleted sets or workouts, and a workout without working sets',
      () async {
        await seedSession('b', '2026-12-09');
        await seedSet('b1', 'b', 'ex-1', 1, warmup: true);
        await seedSet('b2', 'b', 'ex-1', 2);
        await seedSet('b3', 'b', 'ex-2', 3);
        await seedSet('b4', 'b', 'ex-2', 4);
        await db.execute("UPDATE sets SET deleted=1 WHERE id='b4'");
        await seedSession('a', '2026-03-02');
        await seedSet('a1', 'a', 'ex-1', 1, warmup: true);
        await seedSession('none', '2026-03-03');
        await seedSession('gone', '2026-12-08');
        await seedSet('g1', 'gone', 'ex-1', 1);
        await db.execute("UPDATE sessions SET deleted=1 WHERE id='gone'");
        await db.execute(
          "UPDATE sessions SET split_label='Push · Chest' WHERE id='b'",
        );
        await db.execute(
          "UPDATE sessions SET split_label=NULL WHERE id='none'",
        );
        expect(await read(), [
          ('a', '2026-03-02', 'Upper A', 0),
          ('none', '2026-03-03', '', 0),
          ('b', '2026-12-09', 'Push', 2),
        ]);
      },
    );

    test('reads the 53 weeks only, and no unqualified day', () async {
      for (final date in [
        '2025-12-07',
        '2025-12-08',
        '2026-12-13',
        '2026-12-14',
        '2026-02-30',
      ]) {
        await seedSession(date, date);
        await seedSet('s-$date', date, 'ex-1', 1);
      }
      expect((await read()).map((w) => w.$1), ['2025-12-08', '2026-12-13']);
    });

    test('is live and can be listened to again', () async {
      final stream = repo.watchYear(window);
      expect((await stream.first).workouts, isEmpty);
      final counts = <int>[];
      final both = Completer<void>();
      final sub = stream.listen((year) {
        counts.add(year.workouts.fold(0, (n, w) => n + w.workingSets));
        if (counts.last == 1 && !both.isCompleted) both.complete();
      });
      await seedSession('a', '2026-12-09');
      await seedSet('a1', 'a', 'ex-1', 1);
      await both.future.timeout(const Duration(seconds: 10));
      await sub.cancel();
    });
  });

  testWidgets('watchPrWeeks counts each workout\'s PR units per week inside '
      'its window, on a real store', (tester) async {
    final f = ProgressCatalogFixture();
    await f.open(tester);
    final curl = await f.setup(tester, key: 'neutral_curl');
    final press = await f.setup(tester, key: 'standing_press');
    // In date order: a first-ever lift is no PR.
    await f.log(tester, '2026-10-05', [fixtureSet(curl, '40')]);
    await f.log(tester, '2026-10-12', [fixtureSet(curl, '42')]);
    await f.log(tester, '2026-11-16', [
      fixtureSet(curl, '45'),
      fixtureSet(press, '50'),
    ]);
    // Two PR sets of one exercise are one PR unit in the workout.
    await f.log(tester, '2026-11-23', [
      fixtureSet(curl, '50'),
      fixtureSet(curl, '52.5'),
      fixtureSet(press, '55'),
    ]);
    final repo = StatsRepository.local(f.database);
    final today = DateTime(2026, 11, 23);
    final four = ProgressWindow.ending(today, weeks: 4);
    final twelve = ProgressWindow.ending(today, weeks: 12);
    late ProgressPrWeeks narrow, wide, again;
    await tester.runAsync(() async {
      final stream = repo.watchPrWeeks(four);
      narrow = await stream.first;
      again = await stream.first; // Re-listenable.
      wide = await repo.watchPrWeeks(twelve).first;
    });
    expect(narrow.window, four);
    expect(narrow.counts, {'2026-11-16': 1, '2026-11-23': 2});
    expect(again.counts, narrow.counts);
    expect(wide.counts, {'2026-10-12': 1, '2026-11-16': 1, '2026-11-23': 2});
    expect(
      StatsRepository.progressPrWeeksSql,
      allOf(contains('se.date>=?'), contains('se.date<?')),
      reason: 'one bounded read',
    );
    await f.close(tester);
  });
}
