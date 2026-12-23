import 'package:alkion/catalog_ui/catalog_choice_details.dart';
import 'package:alkion/catalog_ui/catalog_muscle_explorer.dart';
import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/data/body_workload.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/progress_exercise_history.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/reorder_exercises_sheet.dart';
import 'package:alkion/session/weekly_volume_sheet.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/ui/add_weight_sheet.dart';
import 'package:alkion/ui/body_figure.dart';
import 'package:alkion/ui/catalog_history_editor.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/ui/progress_exercise_picker.dart';
import 'package:alkion/ui/progress_muscles.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/ui/sync/sync_activity.dart';
import 'package:alkion/ui/sync/sync_record_mark.dart';
import 'package:alkion/ui/training_preferences_sheet.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/number_entry_sheet.dart';
import 'package:alkion/widgets/superset_sheet.dart';
import 'package:alkion/widgets/w_action_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/memory_catalog_state.dart';
import '../support/sheet_motion_expect.dart';
import '../ui/sync_ui_support.dart';

/// Every sheet the app opens, opened for real through the code a tap runs,
/// on a 412 × 915 dp phone. Each one opens on the one helper, compact or
/// tall by its height, travels at most 11 % on its first frame, has moved
/// by the second frame of its exit and keeps one height while it slides.
///
/// Not seen here: the soft keyboard. Three sheets focus a field when they
/// open (number entry, custom exercise, setup nickname); on a phone the
/// keyboard then raises the sheet on the system's own curve, after the
/// slide has started.

CatalogSelectionEvidence _selection(String id, String label) =>
    CatalogSelectionEvidence(
      exerciseId: id,
      contextId: 'dumbbell',
      contextRevision: 1,
      profile: CatalogMeasurementProfileEvidence.forKey(
        'reps_duration_optional_load',
      ),
      displayLabel: label,
    );

ProgressPickerEntry _entry(String key, String label) => ProgressPickerEntry(
  setup: ProgressSetupHistory(selection: _selection(key, label)),
  exerciseKey: 'synthetic',
  exerciseLabel: 'Synthetic press',
  variationKey: key,
  variationLabel: label,
  muscles: 'Chest',
  machineLabel: 'Standard',
  plainMachine: true,
);

BlockState _block(String id) {
  final e = Exercise(
    id: id,
    name: id,
    slug: id,
    compound: true,
    isTemplate: false,
  );
  return BlockState(
    exercise: e,
    resolved: ResolvedSlot(
      exercise: e,
      workSets: 3,
      warmupSets: 0,
      repLow: 8,
      repHigh: 10,
      rirLow: 1,
      rirHigh: 1,
    ),
    warmupSets: [],
    workingSets: [
      for (var i = 0; i < 3; i++)
        SetState(
          id: '$id$i',
          weightKg: 50,
          reps: 8,
          rir: 1,
          isWarmup: false,
          done: false,
        ),
    ],
    expanded: true,
  );
}

/// History's card reads its sets once; nothing here writes.
class _Sessions implements SessionRepository {
  _Sessions(this.sets);
  final List<LoggedSet> sets;

  @override
  Future<List<LoggedSet>> setsForSession(String sessionId) =>
      Future.value(sets);

  @override
  Future<SessionSummaryRow?> sessionById(String id) => Future.value(
    SessionSummaryRow(id: id, localRevision: 1, date: '2026-09-23'),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _catalogSet = LoggedSet(
  id: 'c1',
  localRevision: 1,
  workoutRevision: 4,
  exerciseId: 'synthetic',
  setNumber: 1,
  weightKg: 0,
  reps: 0,
  isWarmup: false,
  isTopSet: false,
  isPr: false,
  blockId: 'block',
  catalog: CatalogSetEvidence(
    selection: _selection('synthetic', 'Synthetic dumbbell sit-up'),
    metrics: {
      'repetitions': CatalogMetricEvidence.fromInput(
        '8',
        metric: 'repetitions',
        unit: 'count',
      ),
    },
  ),
);

/// A sheet and how a tap opens it: [host] is the page, [open] the tap.
class _Site {
  const _Site(
    this.name, {
    required this.tall,
    required this.host,
    required this.open,
    this.prepare,
    this.ownSurface = false,
    this.share = true,
    this.content,
  });

  final String name;
  final bool tall;
  final bool ownSurface;
  final Widget Function() host;
  final Future<void> Function(WidgetTester tester) open;

  /// What the page needs before the tap.
  final Future<void> Function(WidgetTester tester)? prepare;

  /// Whether the height seen here is the sheet's usual one.
  final bool share;

  /// What the sheet shows, where the same page could open another.
  final Finder? content;
}

/// A page with one button that runs [onOpen].
Widget _button(void Function(BuildContext context) onOpen) => Builder(
  builder: (context) => Center(
    child: TextButton(
      onPressed: () => onOpen(context),
      child: const Text('open'),
    ),
  ),
);

Future<void> _tapOpen(WidgetTester tester) => tester.tap(find.text('open'));

late MemoryCatalogState _catalog;
late SettingsService _settings;
late ActiveSessionController _controller;

Widget _history(SessionRepository repo) => SessionCard(
  session: HistorySessionRow(
    localRevision: 1,
    id: 'S',
    date: '2026-09-23',
    splitLabel: 'Upper A',
    durationMin: 40,
    exerciseCount: 1,
    prCount: 0,
    tonnageKg: 500,
  ),
  catalogMap: const {
    'bench': Exercise(
      id: 'bench',
      name: 'Bench',
      slug: 'bench',
      compound: true,
      isTemplate: false,
    ),
  },
  catalogLoaded: true,
  sessionRepo: repo,
  units: UnitService(),
);

/// Expands the History card.
Future<void> _expand(WidgetTester tester) async {
  await tester.tap(find.text('Upper A'));
  await tester.pumpAndSettle();
}

/// Taps the History row named [row].
Future<void> Function(WidgetTester) _openRow(String row) =>
    (tester) => tester.tap(find.text(row).first);

final _sites = <_Site>[
  _Site(
    'action sheet',
    tall: false,
    host: () => _button(
      (context) => showWActionSheet<String>(
        context,
        title: 'Workout',
        actions: const [
          WSheetAction(label: 'Rename', value: 'rename'),
          WSheetAction(label: 'Reorder', value: 'reorder'),
          WSheetAction(label: 'Discard', value: 'discard', destructive: true),
        ],
      ),
    ),
    open: _tapOpen,
  ),
  _Site(
    'changed on the other phone',
    tall: false,
    host: () => ChangeNotifierProvider<SyncActivity?>(
      create: (_) => SyncActivity(
        ValueNotifier<SyncActivitySource?>(null),
        disconnect: () async {},
      ),
      child: SyncNotesMark(
        notes: SyncRecordNotes(
          collection: SyncCollection.workouts,
          wireId: 'w',
          local: const SyncLocalRecord(SyncLocalKind.workout, 'r1'),
          notes: const [SyncNote(SyncNoteKind.changedElsewhere)],
          clashes: clashesOf(SyncLocalKind.workout, [
            clashOf(
              'workoutSet',
              setSide('71', '8'),
              setSide('61', '8'),
              place: benchPlace(1),
            ),
          ]),
        ),
      ),
    ),
    open: (tester) => tester.tap(find.text('Changed on your other phone')),
  ),
  _Site(
    'number entry',
    tall: false,
    host: () => _button(
      (context) => showExactNumberEntrySheet(
        context,
        title: 'Weight',
        initialText: '60',
        allowDecimal: true,
        parse: (text) => double.tryParse(text) == null ? null : text,
      ),
    ),
    open: _tapOpen,
  ),
  _Site(
    'reorder exercises',
    tall: false,
    host: () => _button(
      (context) => showReorderExercisesSheet(context, controller: _controller),
    ),
    open: _tapOpen,
  ),
  _Site(
    'superset',
    tall: true,
    host: () => _button(
      (context) => showSupersetSheet(
        context,
        exercise: 'Bench',
        others: [
          for (final (i, name) in ['Fly', 'Dips', 'Row', 'Curl'].indexed)
            SupersetSheetExercise(
              name: name,
              detail: '3×8',
              member: i < 2,
              onTap: () {},
            ),
        ],
        onAnotherExercise: () {},
        onSplit: () {},
        onTakeOut: () {},
      ),
    ),
    open: _tapOpen,
  ),
  _Site(
    'weekly volume',
    tall: true,
    // Without a store it shows one line; its rows follow the week.
    share: false,
    host: () => _button(
      (context) => showWeeklyVolumeSheet(
        context,
        controller: _controller,
        database: null,
      ),
    ),
    open: _tapOpen,
  ),
  _Site(
    'add weight',
    tall: false,
    ownSurface: true,
    host: () => _button(
      (context) => showAddWeightSheet(
        context,
        selected: const BodyweightEntry(
          date: '2026-09-23',
          weightKg: 80,
          id: 'b1',
          localRevision: 1,
        ),
      ),
    ),
    open: _tapOpen,
  ),
  _Site(
    'body workload',
    tall: true,
    host: () => _button(
      (context) => showBodyWorkloadSheet(
        context,
        workload: () => calculateWorkoutWorkload(
          mode: WorkoutWorkloadMode.planned,
          exercises: const [],
        ),
      ),
    ),
    open: _tapOpen,
  ),
  _Site(
    'muscles info',
    tall: true,
    host: () => _button(
      (context) =>
          showProgressMusclesInfo(context, weeks: 4, unattributedSets: 3),
    ),
    open: _tapOpen,
  ),
  _Site(
    'training preferences',
    tall: true,
    host: () =>
        _button((context) => showTrainingPreferencesSheet(context, _settings)),
    open: _tapOpen,
  ),
  _Site(
    'muscle explorer',
    tall: true,
    host: () => _button(
      (context) =>
          showCatalogMuscleExplorer(context, index: _catalog.index('en')),
    ),
    open: _tapOpen,
  ),
  _Site(
    'catalog choice details',
    tall: true,
    host: () => _button((context) {
      final index = _catalog.index('en');
      showCatalogChoiceDetails(
        context,
        title: 'Synthetic press',
        index: index,
        variant: index.bundle.variants.values.first,
        metrics: const [],
        actions: const [WSheetAction(label: 'Edit', value: 'edit')],
      );
    }),
    open: _tapOpen,
  ),
  _Site(
    'catalog picker',
    tall: true,
    host: () =>
        _button((context) => showCatalogPicker(context, state: _catalog)),
    open: _tapOpen,
  ),
  _Site(
    'custom exercise',
    tall: false,
    host: () => CatalogPicker(state: _catalog),
    open: (tester) => tester.tap(find.byKey(const Key('catalog-create'))),
  ),
  _Site(
    'catalog filters',
    tall: true,
    host: () => CatalogPicker(state: _catalog, multiple: true),
    open: (tester) => tester.tap(find.byKey(const Key('catalog-filters'))),
  ),
  _Site(
    'setup nickname',
    tall: false,
    host: () => _button(showCatalogSetupNickname),
    open: _tapOpen,
  ),
  _Site(
    'progress exercise picker',
    tall: true,
    host: () => _button(
      (context) => showProgressExercisePicker(
        context,
        entries: [
          _entry('press_a', 'Synthetic press A'),
          _entry('press_b', 'Synthetic press B'),
        ],
        today: DateTime(2026, 12, 10),
      ),
    ),
    open: _tapOpen,
  ),
  _Site(
    'progress variation picker',
    tall: false,
    host: () => _button((context) {
      final entries = [
        _entry('press_a', 'Synthetic press A'),
        _entry('press_b', 'Synthetic press B'),
      ];
      showProgressVariationPicker(
        context,
        group: ProgressExerciseGroup.from(entries).single,
        options: entries,
        today: DateTime(2026, 12, 10),
      );
    }),
    open: _tapOpen,
  ),
  _Site(
    'History catalog editor',
    tall: true,
    host: () => _history(_Sessions([_catalogSet])),
    prepare: _expand,
    open: _openRow('Synthetic dumbbell sit-up'),
    content: find.byType(CatalogHistoryEditor),
  ),
];

Future<void> _pumpHost(WidgetTester tester, _Site site) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsService>.value(value: _settings),
        ChangeNotifierProvider<UnitService>.value(value: UnitService()),
      ],
      child: wrapL10n(site.host()),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(() async {
    await preloadAppFonts();
    await initializeDateFormatting();
  });
  setUp(() {
    _catalog = MemoryCatalogState.synthetic();
    _settings = SettingsService();
    _controller = ActiveSessionController()
      ..seedForTest(
        SessionDraft(
          templateId: null,
          name: 'W',
          focus: '',
          startedAt: DateTime(2026, 9, 24),
          blocks: [_block('Bench'), _block('Fly'), _block('Dips')],
        ),
      );
  });
  tearDown(() {
    _catalog.dispose();
    _settings.dispose();
    _controller.dispose();
  });

  test('every sheet the app opens is listed once', () {
    expect(_sites.map((s) => s.name).toSet(), hasLength(_sites.length));
    expect(_sites, hasLength(18));
  });

  for (final site in _sites) {
    testWidgets('${site.name} opens and closes on the helper', (tester) async {
      await _pumpHost(tester, site);
      await site.prepare?.call(tester);
      final trace = await expectSheetMotion(
        tester,
        open: () => site.open(tester),
        tall: site.tall,
        ownSurface: site.ownSurface,
        content: site.content,
        name: site.name,
      );
      // Tall means about half the screen or more.
      final share = trace.restHeight! / 915;
      if (!site.share) {
      } else if (site.tall) {
        expect(share, greaterThan(.4), reason: '${site.name} is $share');
      } else {
        expect(share, lessThan(.5), reason: '${site.name} is $share');
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('${site.name} under reduced motion', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures.allOn;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await _pumpHost(tester, site);
      await site.prepare?.call(tester);
      await expectSheetReducedMotion(
        tester,
        open: () => site.open(tester),
        tall: site.tall,
        ownSurface: site.ownSurface,
        name: site.name,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
