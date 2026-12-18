import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/progress_sets.dart' show ProgressWindow;
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

/// Plants the stored catalog PR result of set [setId] under the machine
/// [key], as a derivation written for the set's current revisions would.
/// Two such results in one workout for one exercise and machine are the
/// case D3 of the Today plan counts once.
Future<void> _plantPr(
  FixtureDatabase d,
  String setId,
  String key,
) => d.writeTransaction((tx) async {
  final row = (await tx.getAll(
    'SELECT s.session_id, s.revision AS sr, se.revision AS wr '
    'FROM sets s JOIN sessions se ON se.id=s.session_id WHERE s.id=?',
    [setId],
  )).single;
  await tx.execute('INSERT INTO derived_results VALUES(?,?,?,?,?,?,?,?)', [
    tx.profileId,
    'catalog-workout:${row['session_id']}:${row['wr']}:set:$setId:${row['sr']}',
    'catalog-load/1',
    'exact-context',
    localBytes({'set': setId}),
    localBytes({'is_top_set': 1, 'is_pr': 1}),
    localBytes({'compatibilityKey': key}),
    DateTime.now().toUtc().toIso8601String(),
  ]);
});

void main() {
  final bundle = syntheticCatalogBundle(targetGroups: syntheticTargetGroups);
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('two PR sets on one exercise and machine in one workout are '
      'one PR on Today, in History and in Progress', (tester) async {
    late CatalogOwnedSelection curl, press;
    final now = DateTime.now();
    await harness.open(
      tester,
      catalog: bundle,
      seed: (d) async {
        curl = await seedCatalogExercise(d, bundle, SyntheticVariant.curl);
        press = await seedCatalogExercise(
          d,
          bundle,
          SyntheticVariant.standingPress,
        );
        await seedSession(
          d,
          'w',
          date: now,
          label: 'Synthetic week',
          sets: [
            (curl.exercise.id, 20, 8, 1, false),
            (curl.exercise.id, 22.5, 6, 1, false),
            (press.exercise.id, 40, 5, 1, false),
          ],
        );
        // Both curl sets on the same machine are stored PRs.
        await _plantPr(d, 'w-s0', 'curl-machine');
        await _plantPr(d, 'w-s1', 'curl-machine');
      },
    );
    final db = harness.database;
    final stats = StatsRepository.local(db);
    late int today;
    late String? latest;
    late int history;
    late int progress;
    await tester.runAsync(() async {
      today = await stats.watchPrsThisWeek(weekStart: weekStart(now)).first;
      latest = (await stats.watchLatestPrDate().first).lastDate;
      history = (await SessionRepository.local(
        db,
      ).watchSessionStats().first).single.prCount;
      final window = ProgressWindow.ending(now, weeks: 4);
      progress = (await stats.watchPrWeeks(window).first).counts.values.fold(
        0,
        (n, c) => n + c,
      );
    });
    expect(history, 1, reason: 'History');
    expect(progress, 1, reason: 'Progress');
    expect(today, 1, reason: 'Today: PRs this week');
    // The band's "last <date>" line reads the latest PR's day.
    expect(latest, isoDate(now));

    // Today shows that one PR in the band, and no list of PR rows.
    setPhone(tester, width: 412, height: 1600);
    await tester.pumpWidget(
      harness.wrap(
        Scaffold(
          body: TodayScreen(
            onStart: (_) {},
            onOpenExercise: (_) {},
            onOpenProfile: () {},
            onResume: () {},
          ),
        ),
      ),
    );
    await settleUntilFound(
      tester,
      find.byKey(const Key('today-stat-prs')),
      where: 'Today',
    );
    await settleReal(tester, ticks: 10);
    expect(
      find.descendant(
        of: find.byKey(const Key('today-stat-prs')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(find.text(curl.exercise.name), findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('two machines of one exercise in one workout stay two PRs', (
    tester,
  ) async {
    final now = DateTime.now();
    await harness.open(
      tester,
      catalog: bundle,
      seed: (d) async {
        final curl = await seedCatalogExercise(
          d,
          bundle,
          SyntheticVariant.curl,
        );
        await seedSession(
          d,
          'w',
          date: now,
          label: 'Synthetic week',
          sets: [
            (curl.exercise.id, 20, 8, 1, false),
            (curl.exercise.id, 22.5, 6, 1, false),
          ],
        );
        await _plantPr(d, 'w-s0', 'machine-a');
        await _plantPr(d, 'w-s1', 'machine-b');
      },
    );
    final stats = StatsRepository.local(harness.database);
    await tester.runAsync(() async {
      expect(await stats.watchPrsThisWeek(weekStart: weekStart(now)).first, 2);
      expect((await stats.watchLatestPrDate().first).lastDate, isoDate(now));
      expect(
        (await SessionRepository.local(
          harness.database,
        ).watchSessionStats().first).single.prCount,
        2,
      );
    });
    await harness.unmount(tester);
  });

  testWidgets('a PR on the week\'s Monday counts this week; one on the '
      'Sunday before does not', (tester) async {
    final monday = weekStart(DateTime.now());
    final sunday = monday.subtract(const Duration(days: 1));
    await harness.open(
      tester,
      catalog: bundle,
      seed: (d) async {
        final curl = await seedCatalogExercise(
          d,
          bundle,
          SyntheticVariant.curl,
        );
        for (final (id, date) in [('mon', monday), ('sun', sunday)]) {
          await seedSession(
            d,
            id,
            date: date,
            label: 'Synthetic $id',
            sets: [(curl.exercise.id, 20, 8, 1, false)],
          );
          await _plantPr(d, '$id-s0', 'curl-machine');
        }
      },
    );
    final stats = StatsRepository.local(harness.database);
    await tester.runAsync(() async {
      expect(await stats.watchPrsThisWeek(weekStart: monday).first, 1);
    });
    await harness.unmount(tester);
  });

  group('the latest PR date', () {
    final today = DateTime.now();
    final older = today.subtract(const Duration(days: 9));
    final newer = today.subtract(const Duration(days: 2));

    Future<String?> latestAfter(
      WidgetTester tester,
      Future<void> Function(FixtureDatabase d, String exerciseId) seed,
    ) async {
      await harness.open(
        tester,
        catalog: bundle,
        seed: (d) async {
          final curl = await seedCatalogExercise(
            d,
            bundle,
            SyntheticVariant.curl,
          );
          await seed(d, curl.exercise.id);
        },
      );
      final stats = StatsRepository.local(harness.database);
      late String? latest;
      await tester.runAsync(() async {
        latest = (await stats.watchLatestPrDate().first).lastDate;
      });
      await harness.unmount(tester);
      return latest;
    }

    testWidgets('skips newer PRs in a deleted workout, on a deleted set and '
        'on a warm-up set', (tester) async {
      final latest = await latestAfter(tester, (d, curl) async {
        await seedSession(
          d,
          'live',
          date: older,
          label: 'Synthetic live',
          sets: [(curl, 20, 8, 1, false)],
        );
        await seedSession(
          d,
          'gone',
          date: newer,
          label: 'Synthetic deleted workout',
          sets: [(curl, 22.5, 8, 1, false)],
        );
        await seedSession(
          d,
          'set',
          date: newer,
          label: 'Synthetic deleted set',
          sets: [(curl, 25, 8, 1, false)],
        );
        await seedSession(
          d,
          'warm',
          date: newer,
          label: 'Synthetic warm-up',
          sets: [(curl, 27.5, 8, null, true)],
        );
        // A fixture update republishes every row of its table under new
        // revisions, so the PR results are planted after the deletions.
        await d.execute("UPDATE sessions SET deleted=1 WHERE id='gone'");
        await d.execute("UPDATE sets SET deleted=1 WHERE id='set-s0'");
        // A PR flag on a warm-up set is stored but never counts.
        for (final set in ['live-s0', 'gone-s0', 'set-s0', 'warm-s0']) {
          await _plantPr(d, set, 'curl-machine');
        }
      });
      expect(latest, isoDate(older));
    });

    testWidgets('PRs on two days read the newer day', (tester) async {
      final latest = await latestAfter(tester, (d, curl) async {
        for (final (id, date) in [('old', older), ('new', newer)]) {
          await seedSession(
            d,
            id,
            date: date,
            label: 'Synthetic $id',
            sets: [(curl, 20, 8, 1, false)],
          );
          await _plantPr(d, '$id-s0', 'curl-machine');
        }
      });
      expect(latest, isoDate(newer));
    });

    testWidgets('a PR in a workout without a date reads as empty text', (
      tester,
    ) async {
      final latest = await latestAfter(tester, (d, curl) async {
        await seedSession(
          d,
          'undated',
          date: older,
          label: 'Synthetic undated',
          sets: [(curl, 20, 8, 1, false)],
        );
        await d.execute("UPDATE sessions SET date=NULL WHERE id='undated'");
        await _plantPr(d, 'undated-s0', 'curl-machine');
      });
      expect(latest, '');
    });

    testWidgets('no PR reads as no date', (tester) async {
      final latest = await latestAfter(tester, (d, curl) async {
        await seedSession(
          d,
          'plain',
          date: older,
          label: 'Synthetic plain',
          sets: [(curl, 20, 8, 1, false)],
        );
      });
      expect(latest, isNull);
    });
  });
}
