import 'dart:convert';

import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart' show UnsavedEditors;
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/catalog_set_values_editor.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/catalog_history_editor.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/finished_catalog_workout.dart';
import '../support/l10n_harness.dart';
import '../support/screen_harness.dart' show setPhone;

CatalogSetEvidence _evidence({bool valid = true}) => CatalogSetEvidence(
  selection: CatalogSelectionEvidence(
    exerciseId: 'synthetic',
    contextId: 'dumbbell',
    contextRevision: 1,
    profile: CatalogMeasurementProfileEvidence.forKey(
      'reps_duration_optional_load',
    ),
    displayLabel: 'Synthetic dumbbell sit-up',
  ),
  metrics: valid
      ? {
          'repetitions': CatalogMetricEvidence.fromInput(
            '8',
            metric: 'repetitions',
            unit: 'count',
          ),
        }
      : const {},
);

LoggedSet _row(
  String id, {
  CatalogSetEvidence? evidence,
  bool isWarmup = false,
}) => LoggedSet(
  id: id,
  localRevision: 1,
  workoutRevision: 4,
  exerciseId: 'synthetic',
  setNumber: 1,
  weightKg: 0,
  reps: 0,
  isWarmup: isWarmup,
  isTopSet: false,
  isPr: false,
  blockId: 'block',
  catalog: evidence ?? _evidence(),
);

/// Records prepared inputs; commits fail while [failure] is set.
class _Repository implements SessionRepository {
  final prepared = <Map<String, Object?>>[];
  final committed = <String>[];
  final edited = <CatalogSetEvidence>[];
  Object? failure;

  PreparedDomainAction _prepare(int base, Map<String, Object?> input) {
    prepared.add(input);
    return PreparedDomainAction(
      LocalAction(
        operationId: domainUuid.v4(),
        target: const LocalRef('test-profile', RecordKind.workout, 'w'),
        action: LocalActionKind.catalogWorkoutEdit,
        baseLocalRevision: base,
        createdAt: OperationInstant.now(),
        input: jsonDecode(jsonEncode(input)) as Map<String, Object?>,
      ),
      const StoreToken('test-profile', 1),
    );
  }

  @override
  PreparedDomainAction prepareHistoryEdit(
    String sessionId,
    int base,
    Map<String, Object?> input, {
    String? operationId,
  }) => _prepare(base, input);

  @override
  PreparedDomainAction prepareCatalogSetEdit({
    required String sessionId,
    required int workoutRevision,
    required String setId,
    required int setRevision,
    required CatalogSetEvidence evidence,
    String? operationId,
    List<OperationDependency> dependencies = const [],
  }) {
    edited.add(evidence);
    return _prepare(workoutRevision, {
      'mode': 'edit',
      'set': {'id': setId, 'base': setRevision},
    });
  }

  @override
  Future<LocalActionResult> commitPrepared(PreparedDomainAction intent) async {
    final error = failure;
    if (error != null) throw error;
    committed.add(intent.action.operationId);
    final id = (intent.input['set'] as Map)['id'];
    return LocalActionResult(
      localBytes({
        'revision': intent.action.baseLocalRevision + 1,
        'sets': {id: 2},
      }),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(preloadAppFonts);
  setUp(UnsavedEditors.instance.resetForTesting);
  tearDown(UnsavedEditors.instance.resetForTesting);

  Future<void> open(
    WidgetTester tester,
    _Repository repository,
    List<LoggedSet> sets, {
    Locale locale = const Locale('en'),
    Unit unit = Unit.kg,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<UnitService>.value(
        value: UnitService()..setUnit(unit),
        child: wrapL10n(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                isDismissible: false,
                enableDrag: false,
                builder: (_) => CatalogHistoryEditor(
                  sessionId: 'w',
                  block: ExerciseBlockData(
                    exerciseId: 'synthetic',
                    sets: sets,
                    topWeight: 0,
                    topReps: 0,
                    isPr: false,
                  ),
                  repository: repository,
                ),
              ),
              child: const Text('open'),
            ),
          ),
          locale: locale,
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.tap(find.byType(IconButton).first);
    await tester.pumpAndSettle();
  }

  testWidgets('a neutral Save label; invalid sets show an inline message '
      'above Save and commit nothing', (tester) async {
    final repository = _Repository();
    setPhone(tester, width: 412, height: 2400);
    await open(tester, repository, [_row('a')]);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Save changes'), findsNothing);
    await tester.tap(find.text('Add set'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final message = find.text(
      'Enter the required values for each set before saving.',
    );
    expect(message, findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(
      tester.getRect(message).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('Save')).top),
    );
    expect(repository.prepared, isEmpty);
    expect(repository.committed, isEmpty);
    expect(find.byType(CatalogHistoryEditor), findsOneWidget);
  });

  for (final (locale, keep, discard) in [
    ('en', 'Keep editing', 'Discard'),
    ('it', 'Continua a modificare', 'Scarta'),
  ]) {
    testWidgets('the one discard dialog counts unsaved sets; Keep editing '
        'keeps the editor and its edits, Discard closes it ($locale)', (
      tester,
    ) async {
      final l = lookupAppLocalizations(Locale(locale));
      final repository = _Repository();
      setPhone(tester, width: 412, height: 2400);
      await open(tester, repository, [
        _row('a'),
        _row('b'),
      ], locale: Locale(locale));
      final remove = find.byTooltip(l.commonRemove);
      await tester.tap(remove.first);
      await tester.pumpAndSettle();
      await close(tester);
      expect(find.text(l.plainHistoryDiscardTitle), findsOneWidget);
      expect(find.text(l.plainHistoryDiscardSets(1)), findsOneWidget);
      await tester.tap(find.text(keep));
      await tester.pumpAndSettle();
      expect(find.byType(CatalogHistoryEditor), findsOneWidget);
      // The edit survived Keep editing: the row is still marked removed.
      expect(find.text(l.historySetRemoved), findsOneWidget);
      await tester.tap(find.byTooltip(l.commonRemove));
      await tester.pumpAndSettle();
      await close(tester);
      expect(find.text(l.plainHistoryDiscardSets(2)), findsOneWidget);
      for (final word in ['owed', 'stored', 'pending']) {
        expect(find.textContaining(word), findsNothing, reason: word);
      }
      await tester.tap(find.text(discard));
      await tester.pumpAndSettle();
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      expect(repository.committed, isEmpty);
      expect(repository.prepared, isEmpty);
    });

    testWidgets('a failed save says Couldn\'t save with the mapped message '
        'and one action, never the exception text ($locale)', (tester) async {
      final l = lookupAppLocalizations(Locale(locale));
      final repository = _Repository()
        ..failure = StateError('SqliteException: disk I/O error at /tmp/x');
      await open(tester, repository, [_row('a')], locale: Locale(locale));
      await tester.tap(find.byTooltip(l.commonRemove));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.commonSave));
      await tester.pumpAndSettle();
      expect(find.text(l.editorSaveFailed), findsOneWidget);
      expect(find.text(l.errorUnexpected), findsOneWidget);
      expect(find.textContaining('Sqlite'), findsNothing);
      expect(find.textContaining('/tmp'), findsNothing);
      final dialog = find.ancestor(
        of: find.text(l.editorSaveFailed),
        matching: find.byType(Container),
      );
      expect(
        find.descendant(of: dialog.first, matching: find.byType(TextButton)),
        findsOneWidget,
      );
      await tester.tap(find.text(l.commonOk));
      await tester.pumpAndSettle();
      expect(find.text(l.historyNotSavedWillRetry), findsOneWidget);
    });
  }

  testWidgets('supersets and drop sets A2: a changed value keeps the drops of '
      'the set', (tester) async {
    final repository = _Repository();
    final set = _evidence();
    await open(tester, repository, [
      _row('a', evidence: set.withDrops([set.metrics])),
    ]);
    tester
        .widget<CatalogSetValuesEditor>(
          find.byType(CatalogSetValuesEditor).first,
        )
        .onMetricChanged('repetitions', '6', 'count');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved = repository.edited.single;
    expect(saved.metrics['repetitions']!.raw, '6');
    expect(saved.drops.single['repetitions']!.raw, '8');
  });

  testWidgets('drops: none on a warm-up or without a load, at most 20, and '
      'each needs its values', (tester) async {
    CatalogSetEvidence set(String profile) => CatalogSetEvidence(
      selection: CatalogSelectionEvidence(
        exerciseId: 'synthetic',
        contextId: 'dumbbell',
        contextRevision: 1,
        profile: CatalogMeasurementProfileEvidence.forKey(profile),
        displayLabel: 'Synthetic curl',
      ),
      metrics: {
        if (profile == 'load_reps') ...loadAndReps('20', '8'),
        if (profile != 'load_reps')
          'repetitions': loadAndReps('20', '8')['repetitions']!,
      },
    );
    final add = find.text('Add drop', skipOffstage: false);
    setPhone(tester, width: 412, height: 2400);
    final loaded = set('load_reps');
    for (final (row, offered) in [
      (_row('warm-up', evidence: loaded, isWarmup: true), false),
      (_row('reps', evidence: set('reps_distance_optional')), false),
      (
        _row(
          'full',
          evidence: loaded.withDrops(List.filled(20, loaded.metrics)),
        ),
        false,
      ),
      (_row('plain', evidence: loaded), true),
    ]) {
      await open(tester, _Repository(), [row]);
      await tester.drag(find.byType(ListView).last, const Offset(0, -9000));
      await tester.pumpAndSettle();
      expect(add, offered ? findsOneWidget : findsNothing, reason: row.id);
      await close(tester);
    }

    final repository = _Repository();
    await open(tester, repository, [_row('a', evidence: loaded)]);
    await tester.tap(add);
    await tester.pumpAndSettle();
    void type(String load) => tester
        .widgetList<CatalogSetValuesEditor>(find.byType(CatalogSetValuesEditor))
        .last
        .onMetricChanged('reported_load', load, 'kg');
    type('');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('history-sets-required')), findsOneWidget);
    expect(repository.prepared, isEmpty);
    type('15');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved = repository.edited.single;
    expect(saved.metrics['reported_load']!.raw, '20');
    expect(saved.drops.single['reported_load']!.raw, '15');
    expect(saved.drops.single['repetitions']!.raw, '8');
  });

  for (final (name, source, load, unit, opened) in [
    ('80 % in kg', 'external', '60', Unit.kg, '47.5 kg'),
    ('80 % in the displayed lb', 'external', '60', Unit.lb, '105 lb'),
    ('no external load: as before it', 'unknown', '60', Unit.kg, '60 kg'),
    ('an external load of 0: as before it', 'external', '0', Unit.kg, '0 kg'),
    ('no valid load: none', 'external', 'abc', Unit.kg, null),
  ]) {
    testWidgets('S10 a new drop opens lighter than the part before: $name', (
      tester,
    ) async {
      final set = CatalogSetEvidence(
        selection: CatalogSelectionEvidence(
          exerciseId: 'synthetic',
          contextId: 'dumbbell',
          contextRevision: 1,
          profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
          displayLabel: 'Synthetic curl',
          resistanceSource: source,
        ),
        metrics: loadAndReps(load, '8'),
      );
      setPhone(tester, width: 412, height: 2400);
      final repository = _Repository();
      await open(tester, repository, [_row('a', evidence: set)], unit: unit);
      await tester.tap(find.text('Add drop'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      if (opened == null) {
        // The drop misses its load, so nothing is saved.
        expect(find.byKey(const Key('history-sets-required')), findsOneWidget);
        expect(repository.prepared, isEmpty);
        return;
      }
      final saved = repository.edited.single;
      expect(saved.metrics['reported_load']!.raw, load);
      final drop = saved.drops.single;
      final value = drop['reported_load']!;
      expect('${value.raw} ${value.unit}', opened);
      expect(drop['repetitions']!.raw, '8');
    });
  }

  testWidgets('rows are numbered among the sets that stay', (tester) async {
    setPhone(tester, width: 412, height: 2400);
    await open(tester, _Repository(), [_row('a'), _row('b'), _row('c')]);
    await tester.tap(find.byTooltip('Remove').at(1));
    await tester.pumpAndSettle();
    expect(find.text('SET 1'), findsOneWidget);
    expect(find.text('Set removed'), findsOneWidget);
    expect(find.text('SET 2'), findsOneWidget);
    expect(find.text('SET 3'), findsNothing);
  });

  testWidgets(
    'a failed save uses the shared dialog and mapper and can be closed; '
    'the owed write retries once with its own identity',
    (tester) async {
      final repository = _Repository()
        ..failure = const StoreException('document_busy');
      await open(tester, repository, [_row('a'), _row('b')]);
      await tester.tap(find.byTooltip('Remove').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't save"), findsOneWidget);
      expect(
        find.text('Alkion is still busy. Try again in a moment.'),
        findsOneWidget,
      );
      expect(find.text('Could not add exercise. Try again.'), findsNothing);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Not saved yet'), findsOneWidget);
      // The owed delete cannot be undone, but other sets stay editable.
      final undo = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip('Undo'),
          matching: find.byType(IconButton),
        ),
      );
      expect(undo.onPressed, isNull);
      final prepared = repository.prepared.length;
      // Only an owed write remains: closing needs no prompt.
      await close(tester);
      expect(find.text('Discard unsaved changes?'), findsNothing);
      expect(find.byType(CatalogHistoryEditor), findsNothing);
      expect(UnsavedEditors.instance.unsaved(), ['catalog_history']);
      repository.failure = null;
      await UnsavedEditors.instance.retryOwed();
      expect(repository.committed, hasLength(1));
      expect(repository.prepared, hasLength(prepared));
      expect(UnsavedEditors.instance.unsaved(), isEmpty);
      await UnsavedEditors.instance.retryOwed();
      expect(repository.committed, hasLength(1));
    },
  );

  testWidgets('a permanent failure shows the mapped conflict, not "will '
      'retry"', (tester) async {
    final repository = _Repository()
      ..failure = const StoreException('revision_conflict');
    await open(tester, repository, [_row('a')]);
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Not saved yet'), findsNothing);
    expect(
      find.text('This changed since you opened it. Open it again and retry.'),
      findsOneWidget,
    );
  });
}
