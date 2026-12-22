import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/bodies/record_body_support.dart';
import 'package:alkion/sync/bodies/record_formats.dart';
import 'package:alkion/sync/engine/body_format.dart';
import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../catalog/muscle_fixture.dart';
import '../engine/engine_support.dart';
import 'record_support.dart';

// Sync engine plan C2 and C4: a list without an `order` part (an exercise's
// `contexts`, a workout's `selections`) is compared by its entries, never by
// position (protocol 6.2), and a selection's ID only names it inside one
// body (protocol 7.3). Real stores, the record formats and the in-process
// reference server. Synthetic data only.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];
  final catalog = SyntheticMuscleCatalog().load();

  Future<ReferenceServer> serve() async {
    final server = await ReferenceServer.start(policy: SyncPolicy.merge);
    servers.add(server);
    return server;
  }

  Future<Phone> phone(ReferenceServer server) async {
    final phone = await Phone.open(
      server,
      formats: (store) => recordFormats(store, catalog: () => catalog),
    );
    phones.add(phone);
    return phone;
  }

  tearDown(() async {
    for (final phone in phones) {
      await phone.close();
    }
    for (final server in servers) {
      await server.close();
    }
    phones.clear();
    servers.clear();
  });

  /// The exercise picked as the catalog picker picks it; another [setupId]
  /// adds a tracking context to it.
  Future<CatalogOwnedSelection> pick(
    LocalStore store, {
    String setupId = 'default',
  }) async {
    final repo = CatalogExecutionRepository.local(store);
    return repo.commitPrepared(
      await repo.prepareSelection(
        bundle: catalog,
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Synthetic press',
        setupId: setupId,
        nickname: setupId == 'default' ? null : 'Synthetic setup $setupId',
      ),
    );
  }

  String exerciseOn(Phone p) => CatalogLocalIds(
    p.store.profileId,
  ).exercise('alkion-exercises', SyntheticMuscleCatalog.variantId);

  /// A finished workout with one set per selection.
  Future<void> finish(
    LocalStore store,
    String id,
    List<CatalogSelectionEvidence> selections,
  ) async {
    final draftJson = {
      'draftId': id,
      'blocks': [
        for (final selection in selections)
          {
            'exerciseId': selection.exerciseId,
            'catalogSelection': selection.toJson(),
          },
      ],
    };
    final revision = await commitWorkflowState(
      store,
      PreparedWorkflowState(store, draftJson, {
        'draftId': id,
        'restStart': null,
        'restTotal': 0,
      }, 0),
    );
    final workouts = WorkoutRepository.local(store);
    await workouts.commitPrepared(
      workouts.prepareFinish(
        write: SessionWrite(
          id: id,
          dateIso: '2026-07-01',
          splitLabel: 'Synthetic day',
          durationMin: 30,
          sets: [
            for (final (index, selection) in selections.indexed)
              SetWrite(
                id: '$id-set-$index',
                exerciseId: selection.exerciseId,
                setNumber: index + 1,
                weightKg: null,
                reps: 0,
                rir: 2,
                isWarmup: false,
                catalog: CatalogSetEvidence(
                  selection: selection,
                  metrics: {
                    'reported_load': CatalogMetricEvidence.fromInput(
                      '60',
                      metric: 'reported_load',
                      unit: 'kg',
                    ),
                    'repetitions': CatalogMetricEvidence.fromInput(
                      '8',
                      metric: 'repetitions',
                      unit: 'count',
                    ),
                  },
                ),
                blockId: '$id-block-$index',
              ),
          ],
        ),
        baseRevision: 0,
        setBases: {},
        recovery: {
          'sessionId': id,
          'sessionDate': '2026-07-01',
          'draft': draftJson,
        },
        draftRevision: revision,
        draftId: id,
      ),
    );
  }

  /// The workout [body] as another client may hold it: the selections in
  /// the opposite sequence and under IDs of its own.
  Map<String, Object?> rekeyed(Map<String, Object?> body) {
    final selections = (body['selections']! as List).cast<Map>();
    final other = {
      for (final (index, entry) in selections.indexed)
        entry['id']: 'selection-$index',
    };
    return {
      ...body,
      'selections': [
        for (final entry in selections.reversed)
          {'id': other[entry['id']], 'selection': entry['selection']},
      ],
      'sets': [
        for (final set in (body['sets']! as List).cast<Map>())
          {
            for (final MapEntry(:key, :value) in set.entries)
              key as String: key == 'selection_id' ? other[value] : value,
          },
      ],
    };
  }

  test('E-A21 a first connection that meets the same exercise with its '
      'contexts in another sequence matches it: nothing is sent, written or '
      'duplicated', () async {
    final server = await serve();
    final a = await phone(server);
    await pick(a.store);
    await pick(a.store, setupId: newId());
    await pick(a.store, setupId: newId());
    final local = exerciseOn(a);
    final built = (await a.built(SyncLocalKind.exercise, local))!;
    final contexts = built.body['contexts']! as List;
    expect(contexts, hasLength(3));
    final held = await a.serverPut(ex, built.wireId, {
      ...built.body,
      'contexts': contexts.reversed.toList(),
    });

    final result = await a.synced();
    expect(
      [
        result.firstConnection,
        result.sent,
        result.downloaded,
        result.keptAside,
      ],
      [true, 0, 0, 0],
    );
    expect(a.api.pushes, isEmpty);
    expect(await a.rows('exercises'), hasLength(1));
    expect(await a.rows('exercise_tracking_contexts'), hasLength(3));
    expect(await a.rows('sync_revision_origins'), isEmpty);
    expect(
      (await a.state(ex, built.wireId))!.serverVersion,
      held.record!.version,
    );
    expect(await a.marks(), isEmpty);
    expect(await a.drift(), isEmpty);
    // A context that differs is still a difference.
    final format = a.formats.firstWhere((f) => f.collection == ex);
    final changed = {
      ...built.body,
      'contexts': [
        {...contexts.first as Map, 'label': 'Another label'},
        ...contexts.skip(1),
      ].reversed.toList(),
    };
    expect(
      canonicalJson(comparableBody(format, changed)),
      isNot(canonicalJson(comparableBody(format, built.body))),
    );
  });

  test('E-A21 a first connection that meets the same workout with its '
      'selections in another sequence and under another client\'s IDs '
      'matches it: nothing is sent, written or duplicated', () async {
    final server = await serve();
    final a = await phone(server);
    final first = await pick(a.store);
    final second = await pick(a.store, setupId: newId());
    final workout = newId();
    await finish(a.store, workout, [first.selection, second.selection]);
    final exercise = (await a.built(SyncLocalKind.exercise, exerciseOn(a)))!;
    final built = (await a.built(SyncLocalKind.workout, workout))!;
    final selections = (built.body['selections']! as List).cast<Map>();
    expect(selections, hasLength(2));
    // This app names a selection by the digest of its content.
    for (final entry in selections) {
      expect(
        entry['id'],
        wireSelectionId(entry['selection'] as Map<String, Object?>),
      );
    }
    final other = rekeyed(built.body);
    expect(schemaProblems('workouts', other), isEmpty);
    expect(canonicalJson(other), isNot(canonicalJson(built.body)));
    await a.serverPut(ex, exercise.wireId, exercise.body);
    final held = await a.serverPut(wo, built.wireId, other);

    final result = await a.synced();
    expect(
      [
        result.firstConnection,
        result.sent,
        result.downloaded,
        result.keptAside,
      ],
      [true, 0, 0, 0],
    );
    expect(a.api.pushes, isEmpty);
    expect(await a.rows('sessions'), hasLength(1));
    expect(await a.rows('sets'), hasLength(2));
    expect(await a.rows('sync_revision_origins'), isEmpty);
    expect(
      (await a.state(wo, built.wireId))!.serverVersion,
      held.record!.version,
    );
    expect(await a.marks(), isEmpty);
    expect(await a.drift(), isEmpty);

    // Another selection, or a set that names the other one, is a difference.
    final format = a.formats.firstWhere((f) => f.collection == wo);
    final expected = canonicalJson(comparableBody(format, built.body));
    expect(canonicalJson(comparableBody(format, other)), expected);
    final sets = (other['sets']! as List).cast<Map>();
    final swapped = {
      ...other,
      'sets': [
        {...sets[0], 'selection_id': sets[1]['selection_id']},
        {...sets[1], 'selection_id': sets[0]['selection_id']},
      ],
    };
    expect(canonicalJson(comparableBody(format, swapped)), isNot(expected));
    // A body the format cannot name the selections of is left as given.
    final broken = {
      ...other,
      'sets': [
        {...sets[0], 'selection_id': 'unknown'},
        sets[1],
      ],
    };
    expect(comparableBody(format, broken), same(broken));
  });
}
