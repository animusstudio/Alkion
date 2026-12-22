import 'dart:convert';
import 'dart:io';

import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import '../support/sync_engine_fixtures.dart';
import '../support/synthetic_catalog.dart';

// A working set whose evidence cannot be read may hold the real best load:
// while one exists in a context, the load reference names no best and a
// finish stores no PR there. Real SQLite, synthetic data only.

void main() {
  late Directory root;
  late LocalStore store;
  final bundle = syntheticCatalogBundle();

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-load-unreadable-');
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  /// The stored PR flag of the one set of [session].
  Future<Object?> prOf(String session) async => jsonDecode(
    utf8.decode(
      ((await store.get(
                "SELECT result_bytes FROM derived_results WHERE result_id LIKE 'catalog-workout:$session:%'",
              ))['result_bytes']
              as List)
          .cast<int>(),
    ),
  )['is_pr'];

  Future<void> unreadable(String session) => store.writeTransaction(
    (tx) => tx.execute(
      'UPDATE sets SET catalog_set_bytes=? WHERE profile_id=? AND session_id=?',
      [utf8.encode('{not json'), tx.profileId, session],
    ),
  );

  Future<String> finish(
    CatalogSelectionEvidence selection,
    String date,
    String load,
  ) async {
    final id = const Uuid().v4();
    await finishWorkout(store, id, date, selection, load: load);
    return id;
  }

  test('an unreadable 100 kg set and a readable 90 kg set: finishing at 95 kg '
      'stores no PR and the reference names no best, while last sets still '
      'read', () async {
    final curl = (await seedCatalogExercise(
      store,
      bundle,
      SyntheticVariant.curl,
    )).selection;
    await unreadable(await finish(curl, '2026-05-01', '100'));
    await finish(curl, '2026-05-02', '90');
    final today = await finish(curl, '2026-05-03', '95');

    expect(await prOf(today), 0);
    final reference = await SessionRepository.local(
      store,
    ).catalogLoadReference(curl, includeLastSets: true);
    expect(reference.bestKg, isNull);
    expect(reference.bestMetrics, isNull);
    expect(reference.last?.weightKg, 95);
    expect(reference.lastSets.single.metrics['reported_load']!.raw, '95');
  });

  test('a context with no unreadable set is unchanged: a higher load is a PR '
      'and the best is named', () async {
    final curl = (await seedCatalogExercise(
      store,
      bundle,
      SyntheticVariant.curl,
    )).selection;
    await finish(curl, '2026-05-01', '90');
    final today = await finish(curl, '2026-05-02', '95');

    expect(await prOf(today), 1);
    final reference = await SessionRepository.local(
      store,
    ).catalogLoadReference(curl);
    expect(reference.bestKg, 95);
    expect(reference.bestMetrics?['reported_load']?.raw, '95');
  });

  test('Progress marks no point a PR while a set of the setup cannot be read: '
      'an unreadable 100 kg set, then 90 and 95 kg', () async {
    final curl = (await seedCatalogExercise(
      store,
      bundle,
      SyntheticVariant.curl,
    )).selection;
    final lost = await finish(curl, '2026-05-01', '100');
    await finish(curl, '2026-05-02', '90');
    await finish(curl, '2026-05-03', '95');
    final progress = ProgressRepository.local(store);
    Future<List<(String, bool)>> series() async => [
      for (final p in await progress.watchCatalogSeriesFor(curl).first)
        (p.date, p.isPr),
    ];
    // All readable: 90 and 95 are below 100, so no PR either way.
    expect(await series(), [
      ('2026-05-01', false),
      ('2026-05-02', false),
      ('2026-05-03', false),
    ]);
    await unreadable(lost);
    expect(await series(), [('2026-05-02', false), ('2026-05-03', false)]);
  });

  test('Progress in a setup with no unreadable set is unchanged', () async {
    final curl = (await seedCatalogExercise(
      store,
      bundle,
      SyntheticVariant.curl,
    )).selection;
    await finish(curl, '2026-05-02', '90');
    await finish(curl, '2026-05-03', '95');
    expect(
      [
        for (final p in await ProgressRepository.local(
          store,
        ).watchCatalogSeriesFor(curl).first)
          p.isPr,
      ],
      [false, true],
    );
  });
}
