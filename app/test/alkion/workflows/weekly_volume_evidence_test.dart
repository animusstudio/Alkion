import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/volume_bars.dart';
import '../domains/best_load_consumers_test.dart' show ConsumerHarness;
import '../domains/local_screen_harness.dart';
import '../../support/catalog_rows.dart';
import '../../support/stored_rows.dart';

Uint8List weeklyBytes({bool onlyUnknown = false}) {
  final muscles = <String, Object?>{
    if (!onlyUnknown) 'known': 'chest',
    'null': null,
    'missing': null,
    if (!onlyUnknown) 'custom': 'forearms',
    if (!onlyUnknown) 'empty': '',
  };
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'format': 'reps-export',
        'version': 1,
        'kind': 'full',
        'settings': {},
        'data': {
          'exercises': [
            for (final entry in muscles.entries)
              {
                'id': entry.key,
                'name': 'Synthetic ${entry.key}',
                if (entry.key != 'missing') 'muscle_group': entry.value,
                'compound': 0,
                'is_template': 0,
              },
          ],
          'sessions': [
            {'id': 'week', 'date': isoDate(DateTime.now())},
          ],
          'sets': [
            for (final entry in muscles.entries)
              {
                'id': entry.key,
                'session_id': 'week',
                'exercise_id': entry.key,
                'set_number': muscles.keys.toList().indexOf(entry.key) + 1,
                'weight_kg': '20.0000',
                'reps': 5,
                'is_warmup': 0,
                'is_top_set': 0,
                'is_pr': 0,
              },
          ],
          'day_templates': [],
          'day_template_items': [],
          'bodyweight_logs': [],
          'muscle_targets': [],
        },
      }),
    ),
  );
}

/// The weekly rows as synthetic catalog data (spec D1: pre-catalog ones make
/// the profile legacy and it would not reopen). Custom definitions have no
/// catalog binding, so their volume stays unattributed as before.
Future<void> seedWeekly(LocalDatabase db, Uint8List bytes) async {
  final data = catalogStoredRows(dataOf(bytes));
  await seedStoredRows(db, data);
  await seedSyntheticContexts(db, data);
}

/// Faults the actual weekly query stream only; all values and invalidations
/// still come from the real SQLite store and production repository.
class WeeklyFaultDatabase extends RealZoneDatabase {
  WeeklyFaultDatabase(super.database, super.zone);
  bool hold = false;
  final faults = StreamController<void>.broadcast(sync: true);
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) {
    final source = super.watch(sql, parameters: parameters);
    if (!sql.startsWith('SELECT ex.id AS exercise_id')) return source;
    return Stream.multi((controller) {
      final subscription = source.listen(
        (rows) {
          if (!hold) controller.add(rows);
        },
        onError: controller.addError,
        onDone: controller.close,
      );
      final fault = faults.stream.listen(
        (_) => controller.addError(
          StateError('synthetic weekly read failure'),
          StackTrace.current,
        ),
      );
      controller.onCancel = () async {
        await subscription.cancel();
        await fault.cancel();
      };
    });
  }
}

Widget today(ConsumerHarness h, LocalDatabase database, String locale) =>
    h.wrap(
      Provider<LocalDatabase>.value(
        value: database,
        child: Builder(
          builder: (context) => Localizations.override(
            context: context,
            locale: Locale(locale),
            child: Scaffold(
              body: TodayScreen(
                onStart: (_) {},
                onOpenExercise: (_) {},
                onOpenProfile: () {},
                onResume: () {},
              ),
            ),
          ),
        ),
      ),
    );

/// Imported exercises carry no catalog link, so every set, whatever its
/// stored `muscle_group`, joins the unknown note and no bar is drawn.
Future<void> assertUnknownVolume(
  WidgetTester tester,
  int unknown,
  AppLocalizations l,
) async {
  await scrollIntoView(
    tester,
    find.byType(TodayScreen),
    find.text(l.todayWeeklyVolume.toUpperCase()),
  );
  await settleReal(tester, ticks: 4);
  expect(find.byType(VolumeBars), findsNothing);
  expect(find.text(l.plainTodayBasedOnSets(0, unknown)), findsOneWidget);
  expect(find.text(l.todayNoSetsLogged), findsNothing);
  expectLayoutHolds(tester, 'weekly volume');
}

Future<void> changeParent(LocalDatabase db, bool restore) async {
  const id = 'week';
  final row = await db.get('SELECT revision FROM sessions WHERE id=?', [id]);
  final repo = SessionRepository.local(db);
  await repo.commitPrepared(
    repo.prepareDelete(id, row['revision'] as int, restore: restore),
  );
}

void main() {
  test(
    'stored rows emit unknown coverage for every stored label, re-listens',
    () async {
      final h = await StoreHarness.open('weekly-volume');
      try {
        await seedWeekly(h.store, weeklyBytes());
        final repo = StatsRepository.local(h.store);
        final stream = repo.watchWeeklyVolumeByMuscle(
          weekStart: weekStart(DateTime.now()),
        );
        for (var i = 0; i < 2; i++) {
          final value = await stream.first;
          // A stored label is not attribution: known, custom, null, missing
          // and empty labels are all unknown (no row at all).
          expect(value.groups, isEmpty);
          expect(value.unknownSets, 5);
        }
        final before = await h.store.inventory();
        expect(await h.reopenTwice(), before);
        expect(
          (await StatsRepository.local(h.store)
                  .watchWeeklyVolumeByMuscle(
                    weekStart: weekStart(DateTime.now()),
                  )
                  .first)
              .unknownSets,
          5,
        );
      } finally {
        await h.close();
      }
    },
  );

  for (final locale in ['en', 'de', 'es', 'it']) {
    for (final width in [320.0, 412.0]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
          'Today stored rows/stream errors/reopens $locale ${width}dp ${scale}x',
          (tester) async {
            final h = ConsumerHarness();
            await h.open(tester, seed: (db) => seedWeekly(db, weeklyBytes()));
            final l = lookupAppLocalizations(Locale(locale));
            final faults = WeeklyFaultDatabase(h.database, h.owner)
              ..hold = true;
            try {
              setPhone(tester, width: width, textScale: scale);
              await tester.pumpWidget(today(h, faults, locale));
              await settleReal(tester, ticks: 8);
              await scrollIntoView(
                tester,
                find.byType(TodayScreen),
                find.text(l.todayWeeklyVolume.toUpperCase()),
              );
              expect(
                find.byKey(const Key('today-volume-loading')),
                findsOneWidget,
              );
              expect(
                tester
                    .widget<Semantics>(
                      find.byKey(const Key('today-volume-loading')),
                    )
                    .properties
                    .label,
                l.todayVolumeLoading,
              );
              expect(find.text(l.todayNoSetsLogged), findsNothing);
              faults.faults.add(null);
              await settleReal(tester, ticks: 2);
              expect(find.text(l.plainTodayCouldntLoad), findsOneWidget);
              expect(find.byType(VolumeBars), findsNothing);
              expectLayoutHolds(tester, 'first stream error');
              faults.hold = false;
              // Actual parent changes drive subsequent production watch emissions.
              await tester.runAsync(() => changeParent(h.localDatabase, false));
              await settleReal(tester, ticks: 5);
              expect(find.text(l.todayNoSetsLogged), findsOneWidget);
              await tester.runAsync(() => changeParent(h.localDatabase, true));
              await assertUnknownVolume(tester, 5, l);
              final state = tester.state(find.byType(TodayScreen));
              // A real set tombstone changes the counts; later error must hide the stale note.
              await tester.runAsync(() async {
                final repo = SessionRepository.local(h.localDatabase);
                final known = (await repo.setsForSession(
                  'week',
                )).singleWhere((s) => s.id == 'known');
                // The History editor's delete of a catalog set.
                await repo.commitPrepared(
                  repo.prepareHistoryEdit(
                    'week',
                    (await repo.sessionById('week'))!.localRevision!,
                    {
                      'catalog_contract': 1,
                      'mode': 'delete',
                      'set': {'id': known.id, 'base': known.localRevision},
                    },
                  ),
                );
              });
              await settleReal(tester, ticks: 5);
              final value = await tester.runAsync(
                () => StatsRepository.local(h.localDatabase)
                    .watchWeeklyVolumeByMuscle(
                      weekStart: weekStart(DateTime.now()),
                    )
                    .first,
              );
              expect(value!.groups, isEmpty);
              expect(value.unknownSets, 4);
              expect(tester.state(find.byType(TodayScreen)), same(state));
              faults.faults.add(null);
              await settleReal(tester, ticks: 2);
              expect(find.text(l.plainTodayCouldntLoad), findsOneWidget);
              expect(find.byType(VolumeBars), findsNothing);
              expect(find.text(l.todayNoSetsLogged), findsNothing);
              expectLayoutHolds(tester, 'later stream error');
              await tester.runAsync(() => changeParent(h.localDatabase, false));
              await settleReal(tester, ticks: 5);
              expect(find.text(l.todayNoSetsLogged), findsOneWidget);
              await tester.runAsync(() => changeParent(h.localDatabase, true));
              await settleReal(tester, ticks: 5);
              expect(find.text(l.plainTodayBasedOnSets(0, 4)), findsOneWidget);
              for (var reopen = 1; reopen <= 2; reopen++) {
                await h.reopen(tester, reopen);
                final reopened = WeeklyFaultDatabase(h.database, h.owner);
                await tester.pumpWidget(today(h, reopened, locale));
                await settleReal(tester, ticks: 8);
                await scrollIntoView(
                  tester,
                  find.byType(TodayScreen),
                  find.text(l.todayWeeklyVolume.toUpperCase()),
                );
                expect(
                  find.text(l.plainTodayBasedOnSets(0, 4)),
                  findsOneWidget,
                );
                expect(find.byType(VolumeBars), findsNothing);
                reopened.faults.add(null);
                await settleReal(tester, ticks: 2);
                expect(find.text(l.plainTodayCouldntLoad), findsOneWidget);
                expect(find.byType(VolumeBars), findsNothing);
                expectLayoutHolds(tester, 'reopened stream error');
                await h.unmount(tester);
                await reopened.faults.close();
              }
            } finally {
              await h.unmount(tester);
              await faults.faults.close();
              await h.close(tester);
            }
          },
        );
      }
    }
  }

  testWidgets(
    'unknown-only volume is not no activity or fabricated zero bars',
    (tester) async {
      final h = ConsumerHarness();
      await h.open(
        tester,
        seed: (db) => seedWeekly(db, weeklyBytes(onlyUnknown: true)),
      );
      try {
        setPhone(tester, width: 320, textScale: 2);
        await tester.pumpWidget(today(h, h.localDatabase, 'en'));
        await settleReal(tester, ticks: 8);
        await scrollIntoView(
          tester,
          find.byType(TodayScreen),
          find.text('WEEKLY VOLUME'),
        );
        expect(
          find.text(
            lookupAppLocalizations(
              const Locale('en'),
            ).plainTodayBasedOnSets(0, 2),
          ),
          findsOneWidget,
        );
        expect(find.byType(VolumeBars), findsNothing);
        expect(find.text('No sets logged'), findsNothing);
        expectLayoutHolds(tester, 'unknown only');
      } finally {
        await h.unmount(tester);
        await h.close(tester);
      }
    },
  );
}
