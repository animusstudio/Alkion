import 'dart:convert';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/planned_workload.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/shell/session_launcher.dart' as launcher;
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/bodies/record_body_support.dart';
import 'package:alkion/sync/bodies/record_formats.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../../catalog/muscle_fixture.dart';
import '../../catalog/public_catalog_fixture.dart';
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
  /// contexts in another order than the phones read them; the drift check
  /// compares them by ID, as the format says (protocol 6.2).
  Future<void> agree(Phone a, Phone b) async {
    expect(await recordBodies(a), await recordBodies(b));
    for (final p in [a, b]) {
      expect(await p.drift(), isEmpty);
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

  // Saved data across catalogs C5 to C7: phones whose apps bundle different
  // catalogs. The later bundle describes the same exercise.
  group('phones with different catalog bundles', () {
    final nextFixture = SyntheticMuscleCatalog(previous: fixture);
    final next = nextFixture.load();
    final third = SyntheticMuscleCatalog(previous: nextFixture).load();

    /// Holds a pin row for [selection] that is not its pin.
    Future<void> corruptPin(
      LocalStore store,
      CatalogSelectionEvidence selection,
    ) => store.writeTransaction(
      (tx) => tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
        store.profileId,
        selection.musclePinNamespace,
        selection.musclePinDigest,
        selection.musclePinDigest,
        'alkion-muscle-pin/3',
        localBytes({'synthetic': 'corrupt'}),
        localBytes({}),
        '2026-07-03T10:00:00.000Z',
      ]),
    );

    Matcher refusal(Object category) => throwsA(
      isA<StoreException>().having((e) => e.category, 'category', category),
    );

    Future<CatalogOwnedSelection> use(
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
          resistanceSource: 'external',
          loadConvention: 'reported_mass',
        ),
      );
    }

    /// The muscles recorded for [selection]: the refusal, or null.
    Future<String?> unknown(
      LocalStore store,
      CatalogSelectionEvidence selection,
    ) async => (await CatalogExecutionRepository.local(
      store,
    ).resolveMuscles([selection])).values.single.reason;

    Future<List<LoggedSet>> setsOf(LocalStore store, String id) =>
        SessionRepository.local(store).setsForSession(id);

    /// Saves [dayId] again as the day editor does, renamed, or a [copy] of it.
    Future<void> saveDayAgain(
      LocalStore store,
      String dayId, {
      bool copy = false,
    }) async {
      final days = DayTemplateRepository.local(store);
      final day = (await days.byId(dayId))!;
      await days.commitPrepared(
        days.prepareDay(
          DayDraft(
            name: '${day.name} again',
            weekday: day.scheduledWeekday,
            localRevision: copy ? null : day.localRevision,
            slots: [
              for (final slot in day.slots)
                SlotDraft(
                  itemId: slot.id,
                  localRevision: slot.localRevision,
                  exerciseId: slot.exerciseId,
                  workSets: slot.workSets,
                  warmupSets: slot.warmupSets,
                  repLow: slot.repLow,
                  repHigh: slot.repHigh,
                  catalog: slot.catalog,
                  catalogTargets: slot.catalogTargets,
                ),
            ],
          ),
          id: copy ? null : dayId,
          cloneId: copy ? dayId : null,
          cloneRevision: copy ? day.localRevision : null,
        ),
      );
    }

    /// A workout started from [dayId] with [bundle], before the deferred
    /// upgrade.
    Future<ActiveSessionController> start(
      LocalStore store,
      String dayId,
      CatalogBundle? bundle, {
      bool disposeLater = true,
    }) async {
      final drafts = DraftStore.local(store);
      await drafts.load();
      final controller = ActiveSessionController(draftStore: drafts);
      if (disposeLater) addTearDown(controller.dispose);
      await controller.buildFromTemplate(
        (await DayTemplateRepository.local(store).byId(dayId))!,
        exerciseRepo: ExerciseRepository.local(store),
        sessionRepo: SessionRepository.local(store),
        currentBundle: bundle,
      );
      await controller.flushPersistence();
      return controller;
    }

    Future<String> finish(
      LocalStore store,
      ActiveSessionController controller,
      String load,
    ) async {
      for (final set in controller.draft.blocks.single.allSets) {
        controller
          ..updateCatalogMetric(set, 'reported_load', load)
          ..updateCatalogMetric(set, 'repetitions', '8');
        set.done = true;
      }
      await controller.flushPersistence();
      return launcher.finishWorkout(
        controller,
        null,
        repository: WorkoutRepository.local(store),
      );
    }

    /// The first phone's work with its bundle: a workout and a plan day with
    /// the default setup and with a second one.
    Future<
      ({
        Phone a,
        String second,
        List<String> workouts,
        List<String> days,
        List<CatalogSelectionEvidence> selections,
      })
    >
    first(ReferenceServer server, CatalogBundle bundle) async {
      final a = await phone(server, catalog: bundle);
      final second = newId();
      final chosen = [
        await use(a.store, bundle),
        await use(a.store, bundle, setupId: second),
      ];
      final workouts = [newId(), newId()];
      await finishWorkout(
        a.store,
        workouts[0],
        '2026-07-01',
        chosen[0].selection,
        load: '60',
      );
      await finishWorkout(
        a.store,
        workouts[1],
        '2026-07-02',
        chosen[1].selection,
        load: '40',
      );
      final days = [
        await catalogDay(a.store, 'Synthetic day', chosen[0]),
        await catalogDay(a.store, 'Synthetic other day', chosen[1]),
      ];
      return (
        a: a,
        second: second,
        workouts: workouts,
        days: days,
        selections: [for (final c in chosen) c.selection],
      );
    }

    for (final (name, theirs, mine) in [
      ('the next bundle', current, next),
      ('the earlier bundle', next, current),
    ]) {
      test('a phone with $name uses, edits, plans and finishes what another '
          'phone saved with the other bundle', () async {
        final server = await serve();
        final work = await first(server, theirs);
        final a = work.a;
        await a.synced();
        final b = await phone(server, catalog: mine);
        expect((await b.synced()).keptAside, 0);
        final setsBefore = await b.store.getAll('SELECT * FROM sets');
        final slotsBefore = await b.store.getAll(
          'SELECT * FROM day_template_items',
        );

        // The plan shows this bundle's muscles; History and Progress, which
        // read recorded sets, show none.
        final day = (await DayTemplateRepository.local(
          b.store,
        ).byId(work.days[0]))!;
        final slot = day.slots.single.catalog!;
        final planned = (await PlanWorkloadInputs.load(b.store, [
          day,
        ], mine)).resolutions[slot.muscleResolutionKey]!;
        expect(planned.profile, isNotNull);
        expect(planned.recordedProfile, isNull);
        final shown =
            (await CatalogExecutionRepository.local(b.store).resolveMuscles(
              [slot],
              currentBundle: mine,
              currentAssessment: true,
            )).values.single;
        expect((shown.profile, shown.reason), (null, 'missing_pin'));

        // A workout started from the synced plan and changed before its
        // upgrade lands stays on the recorded selection and can be finished.
        final early = await start(b.store, work.days[0], mine);
        final recorded = early.draft.blocks.single.catalogSelection!;
        expect(recorded.bundleDigest, theirs.digest);
        early.updateCatalogMetric(
          early.draft.blocks.single.workingSets.first,
          'repetitions',
          '7',
        );
        await early.upgradeSelections(SessionRepository.local(b.store));
        expect(
          early.draft.blocks.single.catalogSelection!.digest,
          recorded.digest,
        );
        final earlyId = await finish(b.store, early, '62.5');
        for (final set in await setsOf(b.store, earlyId)) {
          expect(set.catalog!.selection.digest, recorded.digest);
        }
        expect(await unknown(b.store, recorded), 'missing_pin');

        // The next one takes the upgrade: this bundle's pin, and the values
        // of the sets before.
        final later = await start(b.store, work.days[1], mine);
        expect(
          later
              .draft
              .blocks
              .single
              .workingSets
              .first
              .catalog!
              .metrics['reported_load']!
              .raw,
          '40',
        );
        await later.upgradeSelections(SessionRepository.local(b.store));
        final moved = later.draft.blocks.single.catalogSelection!;
        expect(moved.bundleDigest, mine.digest);
        expect(moved.contextLabel, 'Synthetic setup');
        expect(await unknown(b.store, moved), isNull);
        expect(
          later
              .draft
              .blocks
              .single
              .workingSets
              .first
              .catalog!
              .metrics['reported_load']!
              .raw,
          '40',
        );
        final laterId = await finish(b.store, later, '45');
        final marks = await setsOf(b.store, laterId);
        expect(marks.where((s) => s.isPr), hasLength(1));

        // The picker moves the default setup.
        final picked = (await use(b.store, mine)).selection;
        expect(picked.bundleDigest, mine.digest);
        expect(await unknown(b.store, picked), isNull);
        final reference = await SessionRepository.local(
          b.store,
        ).catalogLoadReference(picked);
        expect(reference.bestKg, 62.5);

        // The downloaded rows are as they came, their muscles unknown.
        for (final row in setsBefore) {
          expect(await b.row('sets', row['id'] as String), row);
        }
        expect(
          await b.store.getAll('SELECT * FROM day_template_items'),
          slotsBefore,
        );
        for (final id in work.workouts) {
          final set = (await setsOf(b.store, id)).single;
          expect(await unknown(b.store, set.catalog!.selection), 'missing_pin');
        }
        for (final (i, id) in work.workouts.indexed) {
          await editInHistory(b.store, id, '${50 + i}');
        }
        for (final day in work.days) {
          await saveDayAgain(b.store, day);
        }

        await b.synced();
        await a.synced();
        await agree(a, b);
      });
    }

    test('a phone that joins after only one setup has moved uses, edits, '
        'plans and finishes with revisions it never received', () async {
      final server = await serve();
      final work = await first(server, current);
      final a = work.a;
      // The first phone's app is updated and moves only the default setup.
      final moved = (await use(a.store, next)).selection;
      expect(moved.bindingRevision, 2);
      await a.synced();
      final b = await phone(server, catalog: next);
      expect((await b.synced()).keptAside, 0);

      Future<void> refused(CatalogSelectionEvidence s, String category) async {
        await expectLater(validate(b.store, s), refusal(category));
      }

      final old = [
        for (final id in work.workouts)
          (await setsOf(b.store, id)).single.catalog!.selection,
      ];
      await refused(old[0], 'catalog_context_mismatch');
      await refused(old[1], 'catalog_binding_mismatch');
      // Only the setup's live selection may lack its binding revision.
      await expectLater(
        owned(b.store, old[0]),
        refusal('catalog_context_mismatch'),
      );

      // Both workouts edited and a set added, both days saved again.
      for (final (i, id) in work.workouts.indexed) {
        await editInHistory(b.store, id, '${50 + i}');
        final history = SessionRepository.local(b.store);
        final set = (await setsOf(b.store, id)).single;
        await history.commitPrepared(
          history.prepareCatalogSetAdd(
            sessionId: id,
            workoutRevision: (await history.sessionById(id))!.localRevision!,
            evidence: set.catalog!,
            blockId: set.blockId!,
          ),
        );
        expect(await setsOf(b.store, id), hasLength(2));
      }
      for (final day in work.days) {
        await saveDayAgain(b.store, day);
      }

      // The old workout finished again with one more set, as a resume does.
      final id = work.workouts[0];
      final sets = await setsOf(b.store, id);
      final session = (await SessionRepository.local(b.store).sessionById(id))!;
      final draft = await b.store.getOptional(
        "SELECT revision FROM local_state WHERE state_kind='draft' AND "
        "state_key='active'",
      );
      final revision = await commitWorkflowState(
        b.store,
        PreparedWorkflowState(
          b.store,
          {'draftId': 'resumed'},
          {'draftId': 'resumed', 'restStart': null, 'restTotal': 0},
          draft?['revision'] as int? ?? 0,
        ),
      );
      final workouts = WorkoutRepository.local(b.store);
      await workouts.commitPrepared(
        workouts.prepareFinish(
          write: SessionWrite(
            id: id,
            dateIso: session.date,
            sets: [
              for (final (i, setId) in [
                ...sets.map((s) => s.id),
                newId(),
              ].indexed)
                SetWrite(
                  id: setId,
                  exerciseId: sets.first.exerciseId,
                  setNumber: i + 1,
                  weightKg: null,
                  reps: 0,
                  rir: null,
                  isWarmup: false,
                  catalog: sets.first.catalog,
                  blockId: sets.first.blockId,
                ),
            ],
          ),
          baseRevision: session.localRevision!,
          setBases: {for (final set in sets) set.id: set.localRevision!},
          recovery: {'sessionId': id},
          draftRevision: revision,
          draftId: 'resumed',
        ),
      );
      expect(await setsOf(b.store, id), hasLength(3));

      // Without a catalog a workout starts on what the slot recorded, and
      // can be finished on it.
      final asPlanned = await start(b.store, work.days[0], null);
      expect(
        asPlanned.draft.blocks.single.catalogSelection!.digest,
        old[0].digest,
      );
      await finish(b.store, asPlanned, '47.5');

      // A new workout from the day whose slot quotes the replaced revision
      // starts on the setup's current selection; the other setup moves.
      final onMoved = await start(b.store, work.days[0], next);
      expect(
        onMoved.draft.blocks.single.catalogSelection!.bundleDigest,
        next.digest,
      );
      await finish(b.store, onMoved, '70');
      final onOther = await start(b.store, work.days[1], next);
      await finish(b.store, onOther, '42.5');
      final localSecond = old[1].contextId;
      final other = (await use(b.store, next, setupId: localSecond)).selection;
      expect(other.bundleDigest, next.digest);
      expect(await unknown(b.store, other), isNull);
      expect((await use(b.store, next)).selection.bundleDigest, next.digest);

      await b.synced();
      await a.synced();
      await agree(a, b);
    });

    test('a corrupt pin refuses saved work and never moves', () async {
      final server = await serve();
      final work = await first(server, current);
      await work.a.synced();
      final b = await phone(server, catalog: next);
      await b.synced();
      final set = (await setsOf(b.store, work.workouts[0])).single;
      final selection = set.catalog!.selection;
      await corruptPin(b.store, selection);
      final corrupt = refusal('catalog_corrupt_pin');
      await expectLater(
        editInHistory(b.store, work.workouts[0], '61'),
        corrupt,
      );
      await expectLater(saveDayAgain(b.store, work.days[0]), corrupt);
      await expectLater(
        finishWorkout(b.store, newId(), '2026-07-04', selection),
        corrupt,
      );
      await expectLater(use(b.store, next), corrupt);
    });

    /// The second phone joins with the third bundle after the first one has
    /// moved both setups to the next bundle and only the default one to the
    /// third: the second setup's plan slot quotes a context revision it never
    /// received, and its live selection a binding revision it never received.
    Future<({Phone a, Phone b, String day, CatalogSelectionEvidence live})>
    joinedLate() async {
      final server = await serve();
      final work = await first(server, current);
      await use(work.a.store, next);
      await use(work.a.store, next, setupId: work.second);
      await use(work.a.store, third);
      await work.a.synced();
      final b = await phone(server, catalog: third);
      expect((await b.synced()).keptAside, 0);
      final slot = (await DayTemplateRepository.local(
        b.store,
      ).byId(work.days[1]))!.slots.single.catalog!;
      final live = await contextSelection(b.store, slot.contextId);
      expect(
        (slot.bundleDigest, live.bundleDigest),
        (current.digest, next.digest),
      );
      return (a: work.a, b: b, day: work.days[1], live: live);
    }

    for (final (name, killed) in [
      ('changed before its setup moves', false),
      ('killed after its setup has moved, before the draft is saved', true),
    ]) {
      test('a workout on a setup whose binding revision never came can be '
          'finished when it was $name', () async {
        final (:a, :b, :day, :live) = await joinedLate();
        var controller = await start(b.store, day, third);
        expect(
          controller.draft.blocks.single.catalogSelection!.digest,
          live.digest,
        );
        final history = SessionRepository.local(b.store);
        if (killed) {
          // A disposed workout commits the move and changes nothing else.
          final ended = await start(b.store, day, third, disposeLater: false);
          ended.dispose();
          await ended.upgradeSelections(history);
          final manager = SessionManager(draftStore: DraftStore.local(b.store));
          expect(await manager.resumeFromDraft(), isTrue);
          controller = manager.active!;
        } else {
          controller.updateCatalogMetric(
            controller.draft.blocks.single.workingSets.first,
            'repetitions',
            '7',
          );
          await controller.upgradeSelections(history);
        }
        expect(
          (await contextSelection(b.store, live.contextId)).bundleDigest,
          third.digest,
        );
        expect(
          controller.draft.blocks.single.catalogSelection!.digest,
          live.digest,
        );
        final id = await finish(b.store, controller, '45');
        for (final set in await setsOf(b.store, id)) {
          expect(set.catalog!.selection.digest, live.digest);
        }
        await editInHistory(b.store, id, '46');
        await b.synced();
        await a.synced();
        await agree(a, b);
      });
    }

    test('saved work with a selection this phone neither received nor stored '
        'is refused', () async {
      final (a: _, :b, :day, :live) = await joinedLate();
      final slot = (await DayTemplateRepository.local(
        b.store,
      ).byId(day))!.slots.single.catalog!;
      final repo = CatalogExecutionRepository.local(b.store);
      Future<CatalogSelectionEvidence> held(CatalogSelectionEvidence s) =>
          b.store.readTransaction((tx) => repo.heldSelectionIn(tx, s));
      CatalogSelectionEvidence change(
        CatalogSelectionEvidence s,
        Map<String, Object?> fields,
      ) => CatalogSelectionEvidence.fromJson({...s.toJson(), ...fields});
      Future<void> save(CatalogSelectionEvidence s) =>
          finishWorkout(b.store, newId(), '2026-07-04', s);

      expect((await held(slot)).digest, live.digest);
      final moved = (await use(b.store, third, setupId: live.contextId));
      expect(moved.selection.bundleDigest, third.digest);
      expect((await held(live)).digest, moved.selection.digest);
      final unknown = isIn([
        'catalog_context_unavailable',
        'catalog_context_mismatch',
        'catalog_binding_unavailable',
        'catalog_binding_mismatch',
      ]);
      for (final (name, fields) in <(String, Map<String, Object?>)>[
        ('revision', {'contextRevision': 9}),
        ('setup', {'contextId': repo.defaultContextIdFor(live.exerciseId)}),
        ('unknown setup', {'contextId': newId()}),
        ('execution', {'executionSha256': 'e' * 64}),
        ('pin', {'musclePinDigest': 'e' * 64}),
        ('load convention', {'loadConvention': 'unknown'}),
        ('resistance source', {'resistanceSource': 'assistance'}),
      ]) {
        final other = change(live, fields);
        await expectLater(save(other), refusal(unknown), reason: name);
        // Nor does new work take the live selection of a setup that differs.
        if (other.contextId == live.contextId &&
            other.setupKey != live.setupKey) {
          expect((await held(other)).digest, other.digest, reason: name);
        }
      }

      // The live binding must still be the exercise the revision names.
      for (final (column, value) in [
        ('deleted', 1),
        ('variant_revision', 2),
        ('variant_id', 'synthetic-other'),
        ('family_id', 'synthetic-other'),
        ('exercise_id', 'synthetic-other'),
        ('catalog_namespace', 'synthetic-other'),
        ('measurement_profile_bytes', localBytes({'key': 'other'})),
      ]) {
        await b.store.writeTransaction((tx) async {
          Future<void> put(Object? value) => tx.execute(
            'UPDATE exercise_catalog_bindings SET $column=? WHERE id=?',
            [value, live.bindingId],
          );
          final before = (await tx.getOptional(
            'SELECT $column AS value FROM exercise_catalog_bindings WHERE id=?',
            [live.bindingId],
          ))!['value'];
          await put(value);
          await expectLater(
            validateSavedCatalogSelection(tx, live),
            refusal(unknown),
            reason: column,
          );
          await put(before);
        });
      }

      await save(live);
      await corruptPin(b.store, live);
      await expectLater(save(live), refusal('catalog_corrupt_pin'));
    });

    test('a day can be copied whose slot quotes a setup revision this phone '
        'never received', () async {
      final (:a, :b, :day, live: _) = await joinedLate();
      final days = DayTemplateRepository.local(b.store);
      final slot = (await days.byId(day))!.slots.single.catalog!;
      await expectLater(
        validate(b.store, slot),
        refusal('catalog_context_mismatch'),
      );
      await saveDayAgain(b.store, day, copy: true);
      final copy = (await days.allDays()).singleWhere(
        (d) => d.name.endsWith(' again'),
      );
      expect(copy.id, isNot(day));
      expect(copy.slots.single.catalog!.digest, slot.digest);
      await b.synced();
      await a.synced();
      await agree(a, b);
    });

    test('a setup that may not move leaves the workout on what its slot '
        'recorded', () async {
      final (a: _, :b, :day, :live) = await joinedLate();
      await corruptPin(b.store, live);
      final slot = (await DayTemplateRepository.local(
        b.store,
      ).byId(day))!.slots.single.catalog!;
      final controller = await start(b.store, day, third);
      await controller.upgradeSelections(SessionRepository.local(b.store));
      expect(
        controller.draft.blocks.single.catalogSelection!.digest,
        slot.digest,
      );
      await finish(b.store, controller, '45');
    });

    test('a setup of an unassessed catalog does not move with a binding that '
        'has', () async {
      final server = await serve();
      final a = await phone(server);
      final second = newId();
      await use(a.store, v1);
      await use(a.store, v1, setupId: second);
      await use(a.store, current);
      await a.synced();
      final b = await phone(server, catalog: next);
      await b.synced();
      final setup =
          (await b.store.getAll('SELECT id FROM exercise_tracking_contexts'))
              .map((r) => r['id'] as String)
              .singleWhere(
                (id) =>
                    id !=
                    CatalogExecutionRepository.local(
                      b.store,
                    ).defaultContextIdFor(exerciseOn(b)),
              );
      await expectLater(
        use(b.store, next, setupId: setup),
        refusal('incompatible_catalog_revision'),
      );
      expect((await use(b.store, next)).selection.bundleDigest, next.digest);
    });

    /// The next bundle with a [change] under the same variant revision.
    CatalogBundle changed(void Function(SyntheticMuscleCatalog) change) {
      final catalog = SyntheticMuscleCatalog(previous: fixture);
      change(catalog);
      catalog.rebind();
      return catalog.load();
    }

    test('another execution or measurement definition under the same variant '
        'revision never moves, with or without the pin', () async {
      final execution = changed((catalog) {
        final variant =
            (catalog.catalog['variants'] as List).single
                as Map<String, dynamic>;
        final before = publicExecutionSha256(variant);
        variant['facets'] = {'grip': 'supinated'};
        final after = publicExecutionSha256(variant);
        Map<String, dynamic> renamed(Object value) =>
            jsonDecode(jsonEncode(value).replaceAll(before, after))
                as Map<String, dynamic>;
        catalog
          ..bundle = renamed(catalog.bundle)
          ..scopes = renamed(catalog.scopes);
      });
      final definition = changed(
        (catalog) =>
            (catalog.catalog['measurement_profiles'] as List).single['notes'] =
                'Synthetic: the load is now counted for one side.',
      );
      final server = await serve();
      final work = await first(server, current);
      await work.a.synced();
      final b = await phone(server, catalog: execution);
      await b.synced();
      for (final (store, bundle) in [
        (work.a.store, execution),
        (work.a.store, definition),
        (b.store, execution),
      ]) {
        await expectLater(
          use(store, bundle),
          refusal('incompatible_catalog_revision'),
        );
        final controller = await start(store, work.days[0], bundle);
        await controller.upgradeSelections(SessionRepository.local(store));
        expect(
          controller.draft.blocks.single.catalogSelection!.bundleDigest,
          current.digest,
        );
        await finish(store, controller, '45');
      }
    });
  });
}
