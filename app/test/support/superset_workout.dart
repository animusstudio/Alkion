import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/util/dates.dart';

import 'catalog_rows.dart';

/// A live exercise with [sets] working sets of [load] kg × 8, the first [done]
/// logged with RIR 1, and [drops] planned drops after the last one. The day
/// before last it was done with 57.5 kg × 8.
BlockState liveExercise(
  String name, {
  int sets = 3,
  int done = 0,
  int warm = 0,
  int drops = 0,
  int rest = 90,
  String load = '60',
  bool expanded = true,
}) {
  final exercise = Exercise(
    id: name,
    name: name,
    slug: name,
    compound: true,
    defaultRestSeconds: rest,
    isTemplate: false,
  );
  final selection = syntheticSelection(name, label: name, externalLoad: true);
  final block = BlockState(
    exercise: exercise,
    catalogSelection: selection,
    resolved: ResolvedSlot(
      exercise: exercise,
      workSets: sets,
      warmupSets: warm,
      repLow: 8,
      repHigh: 12,
      rirLow: null,
      rirHigh: null,
    ),
    lastTop: (
      weight: 57.5,
      reps: 8,
      date: isoDate(DateTime.now().subtract(const Duration(days: 2))),
    ),
    warmupSets: [
      for (var i = 1; i <= warm; i++)
        syntheticLiveSet(
          '$name-w$i',
          selection,
          load: '20',
          reps: '8',
          warmup: true,
        ),
    ],
    workingSets: [
      for (var i = 1; i <= sets; i++)
        syntheticLiveSet(
          '$name-$i',
          selection,
          load: load,
          reps: '8',
          rir: i <= done ? 1 : null,
          done: i <= done,
        ),
    ],
    expanded: expanded,
  );
  block.catalogLastMetrics[selection.compatibilityKey] = {
    for (final (metric, text) in [
      ('reported_load', '57.5'),
      ('repetitions', '8'),
    ])
      metric: CatalogMetricEvidence.fromInput(
        text,
        metric: metric,
        unit: CatalogMetricEvidence.defaultUnit(metric),
      ),
  };
  for (var i = 1; i <= drops; i++) {
    block.workingSets.last.drops.add(DropState(id: '$name-$sets.$i'));
  }
  refillDrops(block, block.workingSets.last, 'kg');
  return block;
}

/// A workout of [blocks]. Those [together] (places in [blocks]) are made one
/// superset, as the exercise menu does it.
ActiveSessionController liveWorkout(
  List<BlockState> blocks, {
  List<int> together = const [],
}) {
  final members = [for (final i in together) blocks[i]];
  final controller = ActiveSessionController()
    ..seedForTest(
      SessionDraft(
        templateId: 't',
        name: 'Upper A',
        focus: '',
        startedAt: DateTime.now().subtract(const Duration(minutes: 9)),
        blocks: [...blocks],
      ),
    );
  for (final added in members.skip(1)) {
    controller.joinSuperset(members.first, added);
  }
  return controller;
}
