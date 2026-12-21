import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/sync_tables.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/muscle_fixture.dart';

// Sync engine plan C4: the catalog repository finds a context or binding
// revision a server record wrote by the revision label the record gave it,
// so a selection made on another phone stays usable here. A store that
// never applied a server record answers exactly as before. Synthetic data
// only.

void main() {
  late Directory root;
  final stores = <LocalStore>[];
  final fixture = SyntheticMuscleCatalog();
  final current = fixture.load();

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-revision-labels-');
  });
  tearDown(() async {
    for (final store in stores) {
      await store.close();
    }
    stores.clear();
    await root.delete(recursive: true);
  });

  Future<LocalStore> open(String name) async {
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/$name/dev.animusstudio.alkion.dev'),
    );
    final store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
    stores.add(store);
    return store;
  }

  Future<CatalogOwnedSelection> pick(
    LocalStore store, {
    String setupId = 'default',
  }) async {
    final repo = CatalogExecutionRepository.local(store);
    return repo.commitPrepared(
      await repo.prepareSelection(
        bundle: current,
        variantId: SyntheticMuscleCatalog.variantId,
        displayLabel: 'Synthetic press',
        setupId: setupId,
        nickname: setupId == 'default' ? null : 'Synthetic setup',
      ),
    );
  }

  ServerRecordSource source() => ServerRecordSource(
    serverAddress: 'http://sync.invalid',
    serverId: 'synthetic-server',
    accountId: 'synthetic-account',
    collection: 'exercises',
    wireId: 'synthetic-wire',
    serverVersion: 'v-1',
    appliedAt: DateTime.utc(2026, 7, 1),
  );

  /// Writes [selection]'s context, and its binding unchanged, as a server
  /// record does: under the labels the selection quotes.
  Future<void> serverWrite(
    LocalStore store,
    CatalogSelectionEvidence selection,
  ) => store.writeTransaction(
    (tx) => tx.asServerRecord(source(), () async {
      final context = LocalRef(
        tx.profileId,
        RecordKind.trackingContext,
        selection.contextId,
      );
      final binding = LocalRef(
        tx.profileId,
        RecordKind.catalogBinding,
        selection.bindingId!,
      );
      await putDomain(tx, binding, {
        ...projectionFields((await tx.record(binding))!),
      }, label: selection.bindingRevision);
      await putDomain(tx, context, {
        ...projectionFields((await tx.record(context))!),
        'label': selection.contextLabel,
        'binding_revision': selection.bindingRevision,
        'execution_bytes': localBytes(selection.toJson()),
      }, label: selection.contextRevision);
    }),
  );

  CatalogSelectionEvidence relabel(
    CatalogSelectionEvidence selection, {
    required int context,
    required int binding,
    String label = 'Synthetic server grip',
  }) => CatalogSelectionEvidence.fromJson({
    ...selection.toJson(),
    'contextRevision': context,
    'bindingRevision': binding,
    'contextLabel': label,
  });

  Matcher refused(String category) => throwsA(
    isA<StoreException>().having((e) => e.category, 'category', category),
  );

  test('a selection is found by the labels a server record gave its '
      'revisions, never by a label nobody carries or by other content; '
      'the repository names the labels in new selections', () async {
    final store = await open('a');
    final own = await pick(store);
    Future<void> validate(CatalogSelectionEvidence s) =>
        store.readTransaction((tx) => validateCatalogSelection(tx, s));
    final repo = CatalogExecutionRepository.local(store);
    Future<List<String>> dependencies(CatalogSelectionEvidence s) async => [
      for (final d in await repo.dependenciesForSelection(s)) d.operationId,
    ];
    final ownDependencies = await dependencies(own.selection);
    expect(ownDependencies, isNotEmpty);

    final server = relabel(own.selection, context: 7, binding: 5);
    await serverWrite(store, server);
    // This phone numbered them 2; selections name them 7 and 5.
    for (final (table, id) in [
      ('exercise_tracking_contexts', server.contextId),
      ('exercise_catalog_bindings', server.bindingId!),
    ]) {
      expect(
        (await store.getOptional('SELECT revision FROM $table WHERE id=?', [
          id,
        ]))!['revision'],
        2,
      );
    }
    await validate(server);
    await validate(own.selection);
    await expectLater(
      validate(relabel(own.selection, context: 7, binding: 5, label: 'x')),
      refused('catalog_context_mismatch'),
    );
    await expectLater(
      validate(relabel(own.selection, context: 8, binding: 5)),
      refused('catalog_context_unavailable'),
    );
    await expectLater(
      validate(
        CatalogSelectionEvidence.fromJson({
          ...server.toJson(),
          'variantRevision': 9,
        }),
      ),
      refused('catalog_context_mismatch'),
    );
    // A server's revision has no local operation to wait for.
    expect(await dependencies(server), isEmpty);
    expect(await dependencies(own.selection), ownDependencies);
    expect(
      await store.readTransaction(
        (tx) => catalogRevisionLabel(
          tx,
          RecordKind.catalogBinding,
          server.bindingId!,
          2,
        ),
      ),
      5,
    );
    expect(
      await store.readTransaction(
        (tx) => catalogRevisionLabel(
          tx,
          RecordKind.catalogBinding,
          server.bindingId!,
          1,
        ),
      ),
      1,
    );

    // Picking returns the context's current selection; a new setup names
    // the binding by its label.
    expect((await pick(store)).selection.toJson(), server.toJson());
    final setup = await pick(store, setupId: 'synthetic-setup');
    expect(setup.selection.bindingRevision, 5);
    // The muscles of the server's selection resolve as its own did.
    final muscles = await repo.resolveMuscles([server, own.selection]);
    expect(muscles[server.muscleResolutionKey]!.available, isTrue);
    expect(muscles[own.selection.muscleResolutionKey]!.available, isTrue);
  });

  test('a label is only recorded for a server record', () async {
    final store = await open('a');
    final own = await pick(store);
    final ref = LocalRef(
      store.profileId,
      RecordKind.catalogBinding,
      own.selection.bindingId!,
    );
    await expectLater(
      store.apply(
        LocalAction(
          operationId: 'synthetic-label-operation',
          target: LocalRef(
            store.profileId,
            RecordKind.exercise,
            own.exercise.id,
          ),
          action: LocalActionKind.catalogDefinitionCreate,
          baseLocalRevision: 1,
          createdAt: OperationInstant.now(),
          input: const {'synthetic': true},
        ),
        (tx) async => putDomain(tx, ref, {
          ...projectionFields((await tx.record(ref))!),
        }, label: 4),
      ),
      refused('server_record_scope'),
    );
  });

  test('a muscle pin is rebuilt from a bundle that holds it exactly, and '
      'from no other', () async {
    final a = await open('a');
    final own = await pick(a);
    final b = await open('b');
    Future<List<List<Object?>>> rows(LocalStore store, CatalogBundle bundle) =>
        store.readTransaction(
          (tx) => catalogMusclePinRows(
            tx,
            own.selection,
            bundle,
            createdAt: OperationInstant.now().text,
          ),
        );
    expect(await rows(a, current), isEmpty, reason: 'held already');
    expect(await rows(b, fixture.loadV1()), isEmpty);
    expect(
      await rows(b, SyntheticMuscleCatalog(previous: fixture).load()),
      isEmpty,
      reason: 'another muscle revision hashes to another digest',
    );
    final rebuilt = await rows(b, current);
    expect(rebuilt, isNotEmpty);
    await b.writeTransaction((tx) => insertCatalogPinRows(tx, rebuilt));
    expect(await rows(b, current), isEmpty);
    Future<List<Map<String, Object?>>> pins(LocalStore store) async => [
      for (final row in await store.getAll(
        'SELECT namespace,pin_id,digest,schema_version,raw_bytes FROM catalog_pins '
        'WHERE namespace IN (?,?) ORDER BY namespace,pin_id',
        [catalogMusclePinNamespace, catalogMuscleSharedNamespace],
      ))
        {...row},
    ];
    expect(await pins(b), await pins(a));
  });
}
