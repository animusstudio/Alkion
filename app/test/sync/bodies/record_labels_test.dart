import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/bodies/record_body_support.dart';
import 'package:alkion/sync/bodies/record_formats.dart';
import 'package:alkion/sync/engine/canonical_json.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../catalog/muscle_fixture.dart';
import '../../support/sync_engine_fixtures.dart';
import '../engine/engine_support.dart';
import 'record_support.dart';

// Sync engine plan C4: the revision labels a catalog selection quotes
// (`contextRevision`, `bindingRevision`) travel unchanged between phones
// that number their own revisions differently, over real stores and the
// in-process reference server. Synthetic data only.

void main() {
  final phones = <Phone>[];
  final servers = <ReferenceServer>[];
  final fixture = SyntheticMuscleCatalog();
  final v1 = fixture.loadV1();
  final current = fixture.load();

  Future<ReferenceServer> serve() async {
    final server = await ReferenceServer.start(policy: SyncPolicy.merge);
    servers.add(server);
    return server;
  }

  Future<Phone> phone(
    ReferenceServer server, {
    CatalogBundle? catalog,
    bool withCatalog = true,
  }) async {
    final bundle = catalog ?? current;
    final phone = await Phone.open(
      server,
      formats: (store) =>
          recordFormats(store, catalog: withCatalog ? () => bundle : null),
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

  /// The exercise picked as the catalog picker picks it.
  Future<CatalogOwnedSelection> pick(
    LocalStore store,
    CatalogBundle bundle, {
    String setupId = 'default',
  }) async {
    final repo = CatalogExecutionRepository.local(store);
    return repo.commitPrepared(
      await repo.prepareSelection(
        bundle: bundle,
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Synthetic press',
        setupId: setupId,
        nickname: setupId == 'default' ? null : 'Synthetic setup',
      ),
    );
  }

  Future<CatalogSelectionEvidence> contextSelection(
    LocalStore store,
    String contextId,
  ) async {
    final row = (await store.getOptional(
      'SELECT execution_bytes FROM exercise_tracking_contexts WHERE id=?',
      [contextId],
    ))!;
    return CatalogSelectionEvidence.fromJson(
      decodeCatalogBytes(row['execution_bytes'] as Object),
    );
  }

  /// A History edit of the first set of [sessionId] to [load] kg.
  Future<void> editInHistory(
    LocalStore store,
    String sessionId,
    String load,
  ) async {
    final history = SessionRepository.local(store);
    final session = (await history.sessionById(sessionId))!;
    final set = (await history.setsForSession(sessionId)).first;
    final selection = set.catalog!.selection;
    await history.commitPrepared(
      history.prepareCatalogSetEdit(
        sessionId: sessionId,
        workoutRevision: session.localRevision!,
        setId: set.id,
        setRevision: set.localRevision!,
        evidence: CatalogSetEvidence(
          selection: selection,
          metrics: {
            'reported_load': CatalogMetricEvidence.fromInput(
              load,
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
        dependencies: await CatalogExecutionRepository.local(
          store,
        ).dependenciesForSelection(selection),
      ),
    );
  }

  Future<void> validate(LocalStore store, CatalogSelectionEvidence s) =>
      store.readTransaction((tx) => validateCatalogSelection(tx, s));

  Future<CatalogOwnedSelection> owned(
    LocalStore store,
    CatalogSelectionEvidence s,
  ) => store.readTransaction(
    (tx) => CatalogExecutionRepository.local(store).ownedSelectionIn(tx, s),
  );

  /// Both phones read the same bodies, and each matches the server's. The
  /// exercise body has no `order` part, so a server merge may list the
  /// contexts in another order than the phones read them (by ID); the contexts
  /// themselves must agree.
  Future<void> agree(Phone a, Phone b) async {
    expect(await recordBodies(a), await recordBodies(b));
    for (final p in [a, b]) {
      expect(await driftIgnoringContextOrder(p), isEmpty);
    }
  }

  Future<int> revisionOf(Phone p, String table, String id) async =>
      (await p.row(table, id))!['revision'] as int;

  /// [selection] as it travels: the same on every phone that holds it.
  Map<String, Object?> wire(LocalStore store, CatalogSelectionEvidence s) =>
      CatalogLocalIds(store.profileId).selectionToWire(s);

  CatalogLocalIds names(Phone p) => CatalogLocalIds(p.store.profileId);
  String exerciseOn(Phone p) =>
      names(p).exercise('alkion-exercises', SyntheticMuscleCatalog.variantId);

  test('a phone that joins after a context rename and a binding upgrade '
      'picks the exercise, finishes, edits in History and plans with it; '
      'its work reaches the first phone, which uses it the same way; the '
      'labels read back byte-equal', () async {
    final server = await serve();
    final a = await phone(server);
    final repoA = CatalogExecutionRepository.local(a.store);
    final old = await pick(a.store, v1);
    final upgraded = await pick(a.store, current);
    expect(upgraded.selection.bindingRevision, 2);
    expect(upgraded.selection.musclePinDigest, isNotNull);
    await repoA.commitContextPrepared(
      repoA.prepareRenameContext(upgraded.selection, 'Synthetic grip'),
    );
    final renamed = await contextSelection(a.store, old.selection.contextId);
    expect([renamed.contextRevision, renamed.bindingRevision], [3, 2]);
    final fromA = newId();
    await finishWorkout(a.store, fromA, '2026-07-01', renamed);
    await a.synced();
    final sentBody = await readBody(a, SyncLocalKind.exercise, exerciseOn(a));
    expect((sentBody['binding']! as Map)['revision'], 2);

    // B numbers its own revisions: one each, labelled as A's.
    final b = await phone(server);
    final got = await b.synced();
    expect([got.downloaded, got.keptAside], [2, 0]);
    final exerciseB = exerciseOn(b);
    expect(
      await revisionOf(
        b,
        'exercise_catalog_bindings',
        names(b).binding('alkion-exercises', SyntheticMuscleCatalog.variantId),
      ),
      1,
    );
    expect(
      await revisionOf(
        b,
        'exercise_tracking_contexts',
        names(b).defaultContext(exerciseB),
      ),
      1,
    );
    expect(await readBody(b, SyncLocalKind.exercise, exerciseB), sentBody);
    // The muscle pin the selection names is rebuilt from the catalog.
    expect(
      await b.store.getAll(
        'SELECT 1 FROM catalog_pins WHERE namespace=? AND pin_id=?',
        [catalogMusclePinNamespace, renamed.musclePinDigest],
      ),
      hasLength(1),
    );
    await agree(a, b);

    // B picks the exercise: its own selection is A's, labels and all.
    final picked = await pick(b.store, current);
    expect(wire(b.store, picked.selection), wire(a.store, renamed));
    // A new setup on B names the binding by its label.
    final setup = await pick(b.store, current, setupId: newId());
    expect(setup.selection.bindingRevision, 2);
    final fromB = newId();
    await finishWorkout(b.store, fromB, '2026-07-02', picked.selection);
    final onSetup = newId();
    await finishWorkout(b.store, onSetup, '2026-07-03', setup.selection);
    await editInHistory(b.store, fromB, '70');
    await editInHistory(b.store, fromA, '65');
    final dayB = await catalogDay(b.store, 'Synthetic B day', picked);
    await catalogDay(b.store, 'Synthetic B setup day', setup);
    final sent = await b.synced();
    expect(sent.keptAside, 0);

    final back = await a.synced();
    expect(back.keptAside, 0);
    expect(await a.row('sessions', fromB), isNotNull);
    expect(await a.row('day_templates', dayB), isNotNull);
    // A uses what B made, as its own.
    final setupOnA = names(a).selectionToLocal(
      CatalogSelectionEvidence.fromJson(wire(b.store, setup.selection)),
    );
    await validate(a.store, setupOnA);
    expect((await pick(a.store, current)).selection.toJson(), renamed.toJson());
    await editInHistory(a.store, fromB, '72.5');
    await editInHistory(a.store, onSetup, '40');
    await catalogDay(
      a.store,
      'Synthetic A setup day',
      await owned(a.store, setupOnA),
    );
    await a.synced();
    await b.synced();
    await agree(a, b);
  });

  test('a concurrent change of one context converges to what the server '
      'decided, and both phones use the result', () async {
    final server = await serve();
    final a = await phone(server);
    final b = await phone(server);
    final first = await pick(a.store, current);
    await a.synced();
    await b.synced();
    final contextId = first.selection.contextId;
    final contextB = names(b).defaultContext(exerciseOn(b));

    final repoA = CatalogExecutionRepository.local(a.store);
    final repoB = CatalogExecutionRepository.local(b.store);
    await later();
    await repoA.commitContextPrepared(
      repoA.prepareRenameContext(first.selection, 'Synthetic grip A'),
    );
    await later();
    await repoB.commitContextPrepared(
      repoB.prepareRenameContext(
        await contextSelection(b.store, contextB),
        'Synthetic grip B',
      ),
    );
    final mine = await contextSelection(b.store, contextB);
    expect(mine.contextRevision, 2);
    await b.synced();
    final lost = await a.synced();
    expect(lost.superseded, 1);

    // A holds both label-2 states: its own as revision 2 and the server's
    // as revision 3, which is current.
    expect(await revisionOf(a, 'exercise_tracking_contexts', contextId), 3);
    final decided = await contextSelection(a.store, contextId);
    expect(wire(a.store, decided), wire(b.store, mine));
    await agree(a, b);

    final picked = await pick(a.store, current);
    expect(picked.selection.toJson(), decided.toJson());
    final setup = await pick(a.store, current, setupId: newId());
    final onA = newId();
    await finishWorkout(a.store, onA, '2026-07-04', picked.selection);
    await finishWorkout(a.store, newId(), '2026-07-05', setup.selection);
    await editInHistory(a.store, onA, '75');
    await catalogDay(a.store, 'Synthetic A day', picked);
    await a.synced();
    final got = await b.synced();
    expect(got.keptAside, 0);
    await validate(
      b.store,
      names(b).selectionToLocal(
        CatalogSelectionEvidence.fromJson(wire(a.store, setup.selection)),
      ),
    );
    await editInHistory(b.store, onA, '77.5');
    expect((await pick(b.store, current)).selection.toJson(), mine.toJson());
    await b.synced();
    await a.synced();
    await agree(a, b);
  });

  test('without a catalog that holds the muscle pin, the exercise and its '
      'workouts still arrive and show, and picking it refuses until the pin '
      'is there', () async {
    final server = await serve();
    final a = await phone(server);
    final chosen = await pick(a.store, current);
    final id = newId();
    await finishWorkout(a.store, id, '2026-07-06', chosen.selection);
    await a.synced();

    final b = await phone(server, withCatalog: false);
    expect((await b.synced()).keptAside, 0);
    expect(await b.row('sessions', id), isNotNull);
    expect(
      wire(
        b.store,
        (await SessionRepository.local(
          b.store,
        ).setsForSession(id)).single.catalog!.selection,
      ),
      wire(a.store, chosen.selection),
    );
    await expectLater(
      pick(b.store, current),
      throwsA(
        isA<StoreException>().having(
          (e) => e.category,
          'category',
          'catalog_missing_pin',
        ),
      ),
    );
    await agree(a, b);

    // A phone whose catalog holds the pin rebuilds it.
    final c = await phone(server);
    expect((await c.synced()).keptAside, 0);
    expect(
      wire(c.store, (await pick(c.store, current)).selection),
      wire(a.store, chosen.selection),
    );
  });
}

/// [Phone.drift] with each exercise's `contexts` compared as a set by ID.
Future<List<String>> driftIgnoringContextOrder(Phone p) async {
  Object? sorted(Object? body) {
    if (body is! Map<String, Object?>) return body;
    final contexts = body['contexts'];
    if (contexts is! List) return body;
    return {
      ...body,
      'contexts': [
        ...contexts,
      ]..sort((x, y) => '${(x as Map)['id']}'.compareTo('${(y as Map)['id']}')),
    };
  }

  // Exercises that differ from the server's only by the order of contexts.
  final orderOnly = <String>{};
  for (final entry in (await p.serverRecords()).entries) {
    if (!entry.key.startsWith('exercises/')) continue;
    final record = entry.value;
    final format = p.formats.firstWhere(
      (f) => f.collection.name == 'exercises',
    );
    final state = await p.state(format.collection, record.id);
    final local = state?.local;
    final built = local == null ? null : await p.built(local.kind, local.id);
    if (state?.serverVersion == record.version &&
        built != null &&
        built.deleted == record.deleted &&
        canonicalJson(sorted(built.body)) ==
            canonicalJson(sorted(record.body), strict: false)) {
      orderOnly.add('${entry.key}: ');
    }
  }
  return [
    for (final line in await p.drift())
      if (!orderOnly.any(line.startsWith)) line,
  ];
}
