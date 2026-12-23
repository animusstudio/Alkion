import 'dart:async';
import 'dart:convert';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_media_widgets.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/ui/body_figure.dart';
import 'package:alkion/ui/character_body.dart';
import 'package:alkion/ui/day_view.dart';
import 'package:alkion/widgets/plan_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/catalog_rows.dart';
import '../support/memory_catalog_state.dart';
import '../support/screen_harness.dart';

final en = lookupAppLocalizations(const Locale('en'));

/// Two custom exercises; an active scheduled day, an inactive day and a day
/// whose active flag is unqualified. With [bench], `ex1`'s place in the days
/// is taken by a catalog-bound exercise of [bench]'s artwork variant.
Future<void> _seed(FixtureDatabase d, {CatalogBundle? bench}) async {
  final ex1 = bench == null
      ? await seedExercise(d, 'ex1', 'Bench Press', muscle: 'chest')
      : (await seedCatalogExercise(
          d,
          bench,
          SyntheticVariant.artworkBench,
        )).exercise.id;
  await seedExercise(d, 'ex2', 'Barbell Row', muscle: 'back');
  await seedDay(
    d,
    'd1',
    'Push A',
    position: 0,
    focus: 'Chest and back',
    exerciseIds: [ex1, 'ex2'],
    weekday: 0,
  );
  await seedDay(d, 'd2', 'Rest Pull', position: 1, exerciseIds: ['ex2']);
  await d.execute("UPDATE day_templates SET is_active=0 WHERE id='d2'");
  await seedDay(d, 'd3', 'Odd Day', position: 2, exerciseIds: [ex1]);
  await d.execute("UPDATE day_templates SET is_active=7 WHERE id='d3'");
}

/// Real store reads, with seams to hold or fail the exercise read, fail the
/// days watch, or move the store token while the exercises are read.
class _GateDatabase extends RealZoneDatabase {
  _GateDatabase(FixtureDatabase db) : super(db, db.zone);

  Completer<void>? hold;
  Object? failExercises;
  bool failDays = false;
  bool moveTokenOnFirstRead = false;
  StoreToken? _token;
  int exerciseReads = 0;

  @override
  StoreToken get token => _token ?? super.token;

  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) {
    if (sql.startsWith('SELECT * FROM exercises')) {
      exerciseReads++;
      if (moveTokenOnFirstRead && exerciseReads == 1) {
        final now = super.token;
        _token = StoreToken(now.profileId, now.generation + 1);
      }
      if (failExercises case final error?) return Stream.error(error);
      if (hold case final gate?) {
        return Stream.fromFuture(
          gate.future,
        ).asyncExpand((_) => super.watch(sql, parameters: parameters));
      }
    }
    if (failDays && sql.startsWith('SELECT d.id,d.revision')) {
      return Stream.error(const StoreException('synthetic_days_failure'));
    }
    return super.watch(sql, parameters: parameters);
  }
}

/// A memory catalog with one variant that has reviewed owner artwork. A
/// slot's stored selection names its choice.
MemoryCatalogState _catalog() => MemoryCatalogState.synthetic(artwork: true);

class _Calls {
  int edit = 0, close = 0;
  final starts = <DayTemplate>[];
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  Future<_Calls> mount(
    WidgetTester tester, {
    String id = 'd1',
    LocalDatabase? database,
    bool withStart = true,
    bool visible = true,
    MemoryCatalogState? catalog,
  }) async {
    setPhone(tester, width: 412, height: 2400);
    final calls = _Calls();
    final Widget page = Scaffold(
      body: Visibility(
        visible: visible,
        maintainState: true,
        child: DayView(
          id: id,
          onEdit: () => calls.edit++,
          onClose: () => calls.close++,
          onStart: withStart ? calls.starts.add : null,
        ),
      ),
    );
    await tester.pumpWidget(
      harness.wrap(
        catalog == null ? page : CatalogScope(state: catalog, child: page),
        extra: [
          if (database != null) Provider<LocalDatabase>.value(value: database),
        ],
      ),
    );
    return calls;
  }

  final workingSets = find.byKey(const Key('day-view-working-sets'));

  testWidgets('shows the saved day, its counts and one body figure', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await harness.open(tester, seed: _seed);
    final calls = await mount(tester);
    await settleUntilFound(tester, workingSets, where: 'day view');

    expect(find.text('Push A'), findsOneWidget);
    expect(find.text('Chest and back'), findsOneWidget);
    expect(find.text(en.dayViewTitle.toUpperCase()), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('day-view-weekday')),
        matching: find.text('MON'),
      ),
      findsOneWidget,
    );
    expect(find.text(en.todayExerciseCount(2)), findsOneWidget);
    // Three working sets per slot: what Start builds, not the warm-ups.
    expect(
      find.descendant(of: workingSets, matching: find.text('6 sets')),
      findsOneWidget,
    );

    // One figure. The seeded exercises are not catalog-backed, so their
    // stored muscle groups list no top muscle.
    expect(find.byType(BodyFigure), findsOneWidget);
    expect(find.byKey(const Key('workload-top-muscles')), findsNothing);

    // One row per exercise: neutral tile (legacy), name and chips, read as
    // one node.
    expect(find.byKey(const Key('slot-thumbnail-neutral')), findsNWidgets(2));
    for (final name in ['Bench Press', 'Barbell Row']) {
      expect(find.text(name), findsOneWidget);
      expect(
        find.bySemanticsLabel('$name, 3×6–10, RIR 1–2, 1 warm-up'),
        findsOneWidget,
      );
    }
    expect(find.text('3×6–10'), findsNWidgets(2));

    // Read-only: no field, stepper or toggle.
    expect(find.byType(EditableText), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(calls.close, 0);
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('a superset has a label and a bracket, planned drops a chip', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await harness.open(
      tester,
      seed: (d) async {
        await _seed(d);
        await seedDay(
          d,
          'd4',
          'Pairs',
          position: 3,
          exerciseIds: ['ex1', 'ex2', 'ex1'],
        );
        await d.execute(
          "UPDATE day_template_items SET superset_id='x' "
          "WHERE id IN ('d4-i0','d4-i1','d1-i0')",
        );
        await d.execute(
          "UPDATE day_template_items SET target_drops=2 WHERE id='d4-i1'",
        );
      },
    );
    await mount(tester, id: 'd4');
    await settleUntilFound(tester, workingSets, where: 'day view');
    final label = find.text(en.superset.toUpperCase());
    await scrollIntoView(tester, find.byType(DayView), label);
    expect(label, findsOneWidget);
    expect(
      find.bySemanticsLabel('Superset: Bench Press, Barbell Row'),
      findsOneWidget,
    );
    expect(find.text('2 drops'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Barbell Row, 3×6–10, RIR 1–2, 1 warm-up, 2 drops'),
      findsOneWidget,
    );
    // The bracket holds the first two rows and not the third.
    final bracket = tester.getRect(find.byKey(const Key('superset-bracket')));
    Rect row(int i) =>
        tester.getRect(find.byKey(ValueKey('day-view-row-d4-i$i')));
    expect(label.evaluate(), isNotEmpty);
    expect(tester.getRect(label).bottom, lessThanOrEqualTo(row(0).top));
    expect(bracket.top, inInclusiveRange(row(0).top, row(0).bottom));
    expect(bracket.bottom, inInclusiveRange(row(1).top, row(1).bottom));
    expect(bracket.left, greaterThanOrEqualTo(0));
    expect(bracket.right, lessThan(row(0).left));
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('one ID on one exercise shows no superset', (tester) async {
    await harness.open(
      tester,
      seed: (d) async {
        await _seed(d);
        await d.execute(
          "UPDATE day_template_items SET superset_id='x' WHERE id='d1-i0'",
        );
      },
    );
    await mount(tester);
    await settleUntilFound(tester, workingSets, where: 'day view');
    expect(find.byKey(const ValueKey('day-view-row-d1-i0')), findsOneWidget);
    expect(find.byKey(const Key('superset-bracket')), findsNothing);
    expect(find.text(en.superset.toUpperCase()), findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('Start and Edit each fire their callback once', (tester) async {
    await harness.open(tester, seed: _seed);
    final calls = await mount(tester);
    await settleUntilFound(tester, workingSets, where: 'day view');

    final start = find.widgetWithText(PrimaryBtn, en.splitStartWorkout);
    expect(start, findsOneWidget);
    expect(find.text(en.todayResumeWorkout), findsNothing);
    await tester.tap(start);
    await tester.pump();
    expect(calls.starts.map((d) => d.id), ['d1']);

    await tester.tap(find.widgetWithText(PrimaryBtn, en.dayViewEdit));
    await tester.pump();
    expect(calls.edit, 1);
    expect(calls.starts, hasLength(1));
    expect(calls.close, 0);
    await settleReal(tester, ticks: 4);
    await harness.unmount(tester);
  });

  testWidgets('a running workout turns Start into Resume', (tester) async {
    await harness.open(tester, seed: _seed);
    const exercise = Exercise(
      id: 'synthetic-resume',
      name: 'Synthetic press',
      slug: 'synthetic-resume',
      compound: true,
      isTemplate: false,
    );
    final controller = ActiveSessionController()
      ..seedForTest(
        SessionDraft(
          templateId: null,
          name: 'Synthetic live',
          focus: '',
          startedAt: DateTime.now(),
          blocks: [
            BlockState(
              exercise: exercise,
              resolved: const ResolvedSlot(
                exercise: exercise,
                workSets: 1,
                warmupSets: 0,
                repLow: 8,
                repHigh: 10,
                rirLow: 1,
                rirHigh: 1,
              ),
              warmupSets: [],
              workingSets: [
                SetState(
                  id: 'a',
                  weightKg: 20,
                  reps: 8,
                  rir: 1,
                  isWarmup: false,
                  done: false,
                ),
              ],
              expanded: true,
            ),
          ],
        ),
      );
    addTearDown(controller.dispose);
    harness.manager.register(controller);
    final calls = await mount(tester);
    await settleUntilFound(tester, workingSets, where: 'day view');

    expect(find.text(en.splitStartWorkout), findsNothing);
    final resume = find.widgetWithText(PrimaryBtn, en.todayResumeWorkout);
    expect(resume, findsOneWidget);
    await tester.tap(resume);
    await tester.pump();
    expect(calls.starts.map((d) => d.id), ['d1']);
    harness.manager.clear();
    await settleReal(tester, ticks: 4);
    expect(find.text(en.splitStartWorkout), findsOneWidget);
    await harness.unmount(tester);
  });

  testWidgets('an inactive day has no Start, only its state and Edit', (
    tester,
  ) async {
    await harness.open(tester, seed: _seed);
    final calls = await mount(tester, id: 'd2');
    await settleUntilFound(tester, workingSets, where: 'inactive day');
    expect(find.text('Rest Pull'), findsOneWidget);
    expect(find.byKey(const Key('day-view-start')), findsNothing);
    expect(find.text(en.splitStartWorkout), findsNothing);
    expect(find.text(en.dayViewInactive), findsOneWidget);
    expect(find.widgetWithText(PrimaryBtn, en.dayViewEdit), findsOneWidget);
    await tester.tap(find.widgetWithText(PrimaryBtn, en.dayViewEdit));
    await tester.pump();
    expect(calls.edit, 1);
    expect(calls.starts, isEmpty);
    await settleReal(tester, ticks: 4);
    await harness.unmount(tester);
  });

  testWidgets('an unqualified active flag has no Start and says so', (
    tester,
  ) async {
    await harness.open(tester, seed: _seed);
    await mount(tester, id: 'd3');
    await settleUntilFound(tester, workingSets, where: 'unqualified day');
    expect(find.byKey(const Key('day-view-start')), findsNothing);
    expect(find.text(en.trainingDayUnavailable), findsOneWidget);
    await harness.unmount(tester);
  });

  testWidgets('no onStart hides Start', (tester) async {
    await harness.open(tester, seed: _seed);
    await mount(tester, withStart: false);
    await settleUntilFound(tester, workingSets, where: 'day view');
    expect(find.byKey(const Key('day-view-start')), findsNothing);
    expect(find.byKey(const Key('day-view-status')), findsNothing);
    expect(find.byKey(const Key('day-view-edit')), findsOneWidget);
    await harness.unmount(tester);
  });

  testWidgets('loading shows skeletons, never zero counts', (tester) async {
    await harness.open(tester, seed: _seed);
    final gate = _GateDatabase(harness.database)..hold = Completer<void>();
    await mount(tester, database: gate);
    await settleUntilFound(
      tester,
      find.byKey(const Key('day-view-working-sets-loading')),
      where: 'loading day view',
    );
    expect(find.text('Push A'), findsOneWidget);
    expect(find.text(en.todayExerciseCount(2)), findsOneWidget);
    expect(workingSets, findsNothing);
    expect(find.byKey(const Key('day-view-rows-skeleton')), findsOneWidget);
    expect(find.byType(BodyFigure), findsOneWidget);
    expect(find.text('0'), findsNothing);
    expect(find.textContaining('0 working'), findsNothing);
    expect(find.text(en.bodyReadUnavailable), findsNothing);

    gate.hold!.complete();
    await settleUntilFound(tester, workingSets, where: 'released day view');
    expect(find.text('6 sets'), findsOneWidget);
    expect(find.byKey(const Key('day-view-rows-skeleton')), findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('a failed read shows the unavailable line, never zeros', (
    tester,
  ) async {
    await harness.open(tester, seed: _seed);
    final gate = _GateDatabase(harness.database)
      ..failExercises = const StoreException('synthetic_read_failure');
    final calls = await mount(tester, database: gate);
    await settleUntilFound(
      tester,
      find.text(en.bodyReadUnavailable),
      where: 'failed day view',
    );
    expect(gate.exerciseReads, 1);
    expect(find.text('Push A'), findsOneWidget);
    expect(workingSets, findsNothing);
    expect(
      find.byKey(const Key('day-view-working-sets-loading')),
      findsNothing,
    );
    expect(find.text('0'), findsNothing);
    expect(find.byType(BodyFigure), findsOneWidget);
    // Start keeps its own refusal; the view still offers it and Edit.
    expect(find.byKey(const Key('day-view-start')), findsOneWidget);
    expect(calls.close, 0);
    await harness.unmount(tester);
  });

  testWidgets('a token change while reading re-runs the read', (tester) async {
    await harness.open(tester, seed: _seed);
    final gate = _GateDatabase(harness.database)..moveTokenOnFirstRead = true;
    await mount(tester, database: gate);
    await settleUntilFound(tester, workingSets, where: 're-read day view');
    expect(gate.exerciseReads, 2);
    expect(find.text('6 sets'), findsOneWidget);
    expect(find.text(en.bodyReadUnavailable), findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('a failed days read before any data is unavailable', (
    tester,
  ) async {
    await harness.open(tester, seed: _seed);
    final gate = _GateDatabase(harness.database)..failDays = true;
    final calls = await mount(tester, database: gate);
    await settleUntilFound(
      tester,
      find.byKey(const Key('day-view-unavailable')),
      where: 'days failure',
    );
    expect(find.text(en.bodyReadUnavailable), findsOneWidget);
    expect(find.byKey(const Key('day-view-start')), findsNothing);
    expect(calls.close, 0);
    await harness.unmount(tester);
  });

  testWidgets('a saved change shows; a deleted day closes the view once', (
    tester,
  ) async {
    await harness.open(tester, seed: _seed);
    final calls = await mount(tester);
    await settleUntilFound(tester, workingSets, where: 'day view');

    await tester.runAsync(
      () => harness.database.execute(
        "UPDATE day_templates SET name='Push B' WHERE id='d1'",
      ),
    );
    await settleUntilFound(tester, find.text('Push B'), where: 'renamed day');
    expect(find.text('Push A'), findsNothing);
    expect(calls.close, 0);

    await tester.runAsync(
      () => harness.database.execute("DELETE FROM day_templates WHERE id='d1'"),
    );
    for (var i = 0; i < 60 && calls.close == 0; i++) {
      await settleReal(tester, ticks: 1);
    }
    expect(calls.close, 1);
    await settleReal(tester, ticks: 4);
    expect(calls.close, 1);
    expect(calls.edit, 0);
    expect(calls.starts, isEmpty);
    await harness.unmount(tester);
  });

  testWidgets('a day that does not exist closes the view', (tester) async {
    await harness.open(tester, seed: _seed);
    final calls = await mount(tester, id: 'missing');
    for (var i = 0; i < 60 && calls.close == 0; i++) {
      await settleReal(tester, ticks: 1);
    }
    expect(calls.close, 1);
    await harness.unmount(tester);
  });

  testWidgets('loading the day itself shows the skeleton', (tester) async {
    await harness.open(tester, seed: _seed);
    await mount(tester);
    // Before the first days emission lands.
    expect(find.byKey(const Key('day-view-skeleton')), findsOneWidget);
    expect(find.text('Push A'), findsNothing);
    await settleUntilFound(tester, workingSets, where: 'day view');
    await harness.unmount(tester);
  });

  testWidgets('a hidden view holds no body figure', (tester) async {
    await harness.open(tester, seed: _seed);
    await mount(tester, visible: false);
    await settleUntilFound(
      tester,
      find.byKey(const Key('day-view-figure-hidden'), skipOffstage: false),
      where: 'hidden day view',
    );
    expect(find.byType(BodyFigure, skipOffstage: false), findsNothing);
    await harness.unmount(tester);
  });

  testWidgets('the figure takes the page background, not the card surface', (
    tester,
  ) async {
    await harness.open(tester, seed: _seed);
    await mount(tester);
    await settleUntilFound(tester, workingSets, where: 'day view');
    final tokens = tester.element(find.byType(DayView)).tokens;
    expect(tokens.bg, isNot(tokens.surface));
    expect(
      tester.widget<BodyFigure>(find.byType(BodyFigure)).background,
      tokens.bg,
    );
    // The colour the native view and its loading cover receive.
    expect(
      tester.widget<CharacterBody>(find.byType(CharacterBody)).background,
      tokens.bg,
    );
    await harness.unmount(tester);
  });

  testWidgets('a catalog row opens its read-only catalog details', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final catalog = _catalog();
    addTearDown(catalog.dispose);
    // The day's first slot pins a catalog-bound exercise of the artwork
    // variant, under the catalog's own bundle.
    await harness.open(tester, seed: (d) => _seed(d, bench: catalog.bundle));
    await mount(tester, catalog: catalog);
    await settleUntilFound(tester, workingSets, where: 'catalog day view');

    // The catalog row reads as one button node at least 48 dp tall.
    final row = find.byKey(const ValueKey('day-view-row-d1-i0'));
    expect(row, findsOneWidget);
    expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
    final node = tester.getSemantics(row);
    expect(node.label, startsWith('Synthetic bench, 3×6–10'));
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(row);
    await settleReal(tester, ticks: 8);
    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text(en.catalogDetails)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Synthetic bench')),
      findsOneWidget,
    );
    // The bigger image, and no second native figure beside the view's.
    expect(
      find.descendant(of: sheet, matching: find.byType(CatalogArtworkDetails)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.byType(BodyFigure)),
      findsNothing,
    );
    expect(find.byType(CharacterBody), findsOneWidget);
    // Read-only: no favourite star and no edit, add or remove action.
    expect(find.byKey(const Key('catalog-details-favorite')), findsNothing);
    expect(find.text(en.planEditExercise), findsNothing);
    expect(catalog.favorites, isEmpty);
    expect(catalog.recents, isEmpty);

    await tester.tap(find.byTooltip(en.commonDone));
    await settleReal(tester, ticks: 8);
    expect(find.byType(BottomSheet), findsNothing);
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('a custom row opens its custom details, read-only', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final catalog = _catalog();
    addTearDown(catalog.dispose);
    await harness.open(tester, seed: _seed);
    await mount(tester, catalog: catalog);
    await settleUntilFound(tester, workingSets, where: 'catalog day view');
    final row = find.byKey(const ValueKey('day-view-row-d1-i1'));
    expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
    final node = tester.getSemantics(row);
    expect(node.label, 'Barbell Row, 3×6–10, RIR 1–2, 1 warm-up');
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(row);
    await settleReal(tester, ticks: 8);
    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text(en.catalogDetails)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Barbell Row')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.byType(CatalogArtworkDetails)),
      findsNothing,
    );
    expect(find.byType(CharacterBody), findsOneWidget);
    expect(find.byKey(const Key('catalog-details-favorite')), findsNothing);
    expect(find.text(en.planEditExercise), findsNothing);
    expect(catalog.favorites, isEmpty);
    expect(catalog.recents, isEmpty);

    await tester.tap(find.byTooltip(en.commonDone));
    await settleReal(tester, ticks: 8);
    expect(find.byType(BottomSheet), findsNothing);
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('a row whose choice cannot be resolved opens nothing', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    // A bundle need not carry every measurement profile: this one lacks
    // the profile of the custom selection `d1-i1` pins.
    const missing = 'reps_distance_optional';
    final source = syntheticCatalogSource(artwork: true);
    final variants = source['variants'] as List;
    final gone = {
      for (final v in variants)
        if (v['measurement_profile'] == missing) v['id'],
    };
    variants.removeWhere((v) => gone.contains(v['id']));
    (source['muscle_profiles'] as List).removeWhere(
      (m) => gone.contains(m['variant_id']),
    );
    (source['measurement_profiles'] as List).removeWhere(
      (p) => p['key'] == missing,
    );
    final catalog = MemoryCatalogState(
      CatalogBundle.fromBytes(utf8.encode(jsonEncode(source))),
    );
    addTearDown(catalog.dispose);
    expect(catalog.bundle.measurementProfiles.containsKey(missing), isFalse);
    await harness.open(
      tester,
      seed: (d) async {
        await _seed(d);
        await d.execute(
          "UPDATE day_template_items SET catalog_selection_bytes=? "
          "WHERE id='d1-i1'",
          [
            localBytes(
              syntheticSelection(
                'ex2',
                profile: missing,
                label: 'Barbell Row',
              ).toJson(),
            ),
          ],
        );
      },
    );
    await mount(tester, catalog: catalog);
    await settleUntilFound(tester, workingSets, where: 'catalog day view');
    final row = find.byKey(const ValueKey('day-view-row-d1-i1'));
    expect(row, findsOneWidget);
    expect(tester.getSemantics(row).flagsCollection.isButton, isFalse);
    expect(
      find.descendant(of: row, matching: find.byType(InkWell)),
      findsNothing,
    );
    await tester.tap(row);
    await settleReal(tester, ticks: 8);
    expect(find.byType(BottomSheet), findsNothing);
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('without a catalog the rows are inert', (tester) async {
    final semantics = tester.ensureSemantics();
    await harness.open(tester, seed: _seed);
    await mount(tester);
    await settleUntilFound(tester, workingSets, where: 'day view');
    final row = find.byKey(const ValueKey('day-view-row-d1-i0'));
    expect(tester.getSemantics(row).flagsCollection.isButton, isFalse);
    await tester.tap(row);
    await settleReal(tester, ticks: 8);
    expect(find.byType(BottomSheet), findsNothing);
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('an unavailable exercise row is not tappable', (tester) async {
    final semantics = tester.ensureSemantics();
    final catalog = _catalog();
    addTearDown(catalog.dispose);
    await harness.open(
      tester,
      seed: (d) async {
        await _seed(d);
        // A slot whose exercise was deleted: the day keeps its id.
        await seedExercise(d, 'gone', 'Gone Press');
        await seedDay(d, 'd4', 'Gone Day', position: 3, exerciseIds: ['gone']);
        await d.execute("UPDATE exercises SET deleted=1 WHERE id='gone'");
      },
    );
    // The missing id is even known to the catalog: the row stays inert.
    catalog.exercises['gone'] = CatalogChoice.variant(
      syntheticArtworkVariantId,
    );
    await mount(tester, id: 'd4', catalog: catalog);
    final unavailable = find.text(en.dayViewExerciseUnavailable);
    await settleUntilFound(tester, unavailable, where: 'unavailable row');
    final row = find.ancestor(
      of: unavailable,
      matching: find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('day-view-row-'),
      ),
    );
    expect(row, findsOneWidget);
    expect(tester.getSemantics(row).flagsCollection.isButton, isFalse);
    expect(
      find.descendant(of: row, matching: find.byType(InkWell)),
      findsNothing,
    );
    await tester.tap(row);
    await settleReal(tester, ticks: 8);
    expect(find.byType(BottomSheet), findsNothing);
    semantics.dispose();
    await harness.unmount(tester);
  });
}
