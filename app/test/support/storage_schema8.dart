import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/exercise_repository.dart' show PreparedDomainAction;
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/local_action.dart' show OperationDependency;
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:crypto/crypto.dart';

import '../catalog/muscle_fixture.dart';

// The frozen schema-8 storage fixture (storage footprint T2), in
// test/fixtures/storage_schema8. It was written once, at commit fb1e5daa, by
// that commit's own writers, from the synthetic catalog in
// test/fixtures/catalog_muscle_v2 only:
//
// - base.alkionbackup.gz: a backup-container-v2 file (gzip-compressed for the
//   tree; the test decompresses it to its exact bytes) of a profile holding
//   one catalog exercise with two setups and one day template over both;
// - full.alkionbackup.gz: the same profile after plan.json's steps: four
//   finished workouts with set evidence version 1, one setup rename between
//   them, and one PR (in the renamed setup, after the rename);
// - plan.json: the steps, with every id, value and date, and the digests of
//   both uncompressed containers.
//
// Restoring `base` and replaying the steps with this build's writers gives the
// same workouts, ids included, written as set evidence version 2.

const storageSchema8Directory = 'test/fixtures/storage_schema8';

/// The fixture's plan.json.
Map<String, dynamic> storageSchema8Plan() =>
    jsonDecode(File('$storageSchema8Directory/plan.json').readAsStringSync())
        as Map<String, dynamic>;

/// The exact bytes of the fixture backup [name] (`base` or `full`), checked
/// against the digest plan.json recorded when it was written.
List<int> storageSchema8BackupBytes(String name) {
  final bytes = gzip.decode(
    File('$storageSchema8Directory/$name.alkionbackup.gz').readAsBytesSync(),
  );
  final expected =
      ((storageSchema8Plan()['backups'] as Map)[name] as Map)['sha256'];
  if (sha256.convert(bytes).toString() != expected) {
    throw StateError('storage_schema8/$name differs from plan.json');
  }
  return bytes;
}

/// The current bundle the fixture's reads assess against. The fixture was
/// written from the private schema-2 catalog in
/// test/fixtures/catalog_muscle_v2, which this build no longer loads (public
/// catalog part A reads only the public format); the public synthetic
/// catalog, with the same variant, stands in. Both sides of every
/// comparison use it, and the stored version 2 pins stay as written.
CatalogBundle storageSchema8Bundle() => SyntheticMuscleCatalog().load();

/// Restores the fixture backup [name] into a fresh support root under
/// [root] (the in-app restore path) and opens it with this build's registry,
/// which migrates it to the current schema.
Future<LocalStore> restoreStorageSchema8(
  Directory root,
  String name, {
  String? as,
}) async {
  final support = Directory(
    '${root.path}/${as ?? name}/dev.animusstudio.alkion.dev',
  );
  await support.parent.create(recursive: true);
  final file = File('${root.path}/${as ?? name}.alkionbackup')
    ..writeAsBytesSync(storageSchema8BackupBytes(name));
  await RestoreService(
    support,
    workDirectory: Directory('${root.path}/${as ?? name}-work')..createSync(),
  ).restore(file);
  return openStorageSchema8(root, as ?? name);
}

/// Opens again the profile [restoreStorageSchema8] restored under [root] as
/// [as].
Future<LocalStore> openStorageSchema8(Directory root, String as) async {
  final profile = await AlkionProfile.open(
    supportRoot: Directory('${root.path}/$as/dev.animusstudio.alkion.dev'),
  );
  return LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    schema: remoteRecoverySchemaRegistry(),
  );
}

/// The current selection of each of the plan's setups, by setup key.
Future<Map<String, CatalogSelectionEvidence>> storageSchema8Selections(
  LocalStore db,
  Map<String, dynamic> plan,
) async {
  final byContext = {
    for (final selection in await db.readTransaction(
      (tx) => CatalogExecutionRepository.local(
        db,
      ).selectionsForExerciseIn(tx, plan['exercise_id'] as String),
    ))
      selection.contextId: selection,
  };
  return {
    for (final MapEntry(:key, :value) in (plan['setups'] as Map).entries)
      key as String: byContext[value]!,
  };
}

/// The set evidence of one plan set, under [selection].
CatalogSetEvidence storageSchema8Evidence(
  CatalogSelectionEvidence selection,
  Map<String, dynamic> set,
) => CatalogSetEvidence(
  selection: selection,
  metrics: {
    'reported_load': CatalogMetricEvidence.fromInput(
      set['load'] as String,
      metric: 'reported_load',
      unit: set['unit'] as String,
    ),
    'repetitions': CatalogMetricEvidence.fromInput(
      set['reps'] as String,
      metric: 'repetitions',
      unit: 'count',
    ),
  },
);

/// Prepares one finish step of the plan with this build's writer, after
/// moving the workflow draft to it, as a live workout leaves it.
Future<PreparedDomainAction> prepareStorageSchema8Finish(
  LocalStore db,
  Map<String, dynamic> step,
  Map<String, CatalogSelectionEvidence> selections, {
  String? operationId,
}) async {
  final executions = CatalogExecutionRepository.local(db);
  final sessionId = step['session_id'] as String;
  final draftState = await db.readTransaction(
    (tx) => tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
  );
  final draftRevision = await commitWorkflowState(
    db,
    PreparedWorkflowState(
      db,
      {'draftId': sessionId},
      {'draftId': sessionId, 'restStart': null, 'restTotal': 0},
      draftState?['revision'] as int? ?? 0,
    ),
  );
  final writes = <SetWrite>[];
  final dependencies = <String, OperationDependency>{};
  var number = 1;
  for (final block in (step['blocks'] as List).cast<Map>()) {
    final selection = selections[block['setup']]!;
    for (final d in await executions.dependenciesForSelection(selection)) {
      dependencies[d.operationId] = d;
    }
    for (final set in (block['sets'] as List).cast<Map<String, dynamic>>()) {
      writes.add(
        SetWrite(
          id: set['id'] as String,
          exerciseId: selection.exerciseId,
          setNumber: number++,
          weightKg: null,
          reps: 0,
          rir: set['rir'] as int?,
          isWarmup: set['warmup'] as bool,
          catalog: storageSchema8Evidence(selection, set),
          blockId: block['block_id'] as String,
          originSlotId: block['origin_slot_id'] as String?,
          originSlotRevision: block['origin_slot_revision'] as int?,
        ),
      );
    }
  }
  return WorkoutRepository.local(db).prepareFinish(
    write: SessionWrite(
      id: sessionId,
      dateIso: step['date'] as String,
      dayTemplateId: step['day_template_id'] as String?,
      splitLabel: step['split_label'] as String?,
      durationMin: step['duration_min'] as int,
      sets: writes,
    ),
    baseRevision: 0,
    setBases: const {},
    recovery: const {'synthetic_fixture': 'storage-schema8'},
    draftRevision: draftRevision,
    draftId: sessionId,
    finishTimeEvidence: Map<String, Object?>.from(
      step['finish_time_evidence'] as Map,
    ),
    operationId: operationId,
    dependencies: dependencies.values.toList(),
  );
}

/// Replays [steps] (default: all of the plan's) with this build's writers.
///
/// The setup rename is a catalog dependency of every later set, recorded by
/// its operation id. Pass the fixture's [renameOperationId]
/// ([storageSchema8RenameOperation]) to replay it as the same operation, so
/// the replayed profile names the same dependency.
Future<void> replayStorageSchema8(
  LocalStore db,
  Map<String, dynamic> plan, {
  Iterable<Map<String, dynamic>>? steps,
  String? renameOperationId,
}) async {
  final executions = CatalogExecutionRepository.local(db);
  for (final step
      in steps ?? (plan['steps'] as List).cast<Map<String, dynamic>>()) {
    final selections = await storageSchema8Selections(db, plan);
    if (step['kind'] == 'rename') {
      final selection = selections[step['setup']]!;
      await executions.commitContextPrepared(
        executions.prepareRenameContext(
          selection,
          step['label'] as String,
          operationId: renameOperationId,
          dependencies: await executions.dependenciesForSelection(selection),
        ),
      );
      continue;
    }
    await WorkoutRepository.local(
      db,
    ).commitPrepared(await prepareStorageSchema8Finish(db, step, selections));
  }
}

/// The operation id of the setup rename stored in [db], restored from the
/// `full` fixture.
Future<String> storageSchema8RenameOperation(LocalStore db) async =>
    (await db.get(
          "SELECT operation_id FROM operations WHERE action='catalogContextRename'",
        ))['operation_id']
        as String;
