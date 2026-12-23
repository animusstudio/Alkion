import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_fixture.dart';

/// Storage footprint T1: Progress's exact-setup series reads its stored set
/// evidence through the catalog set resolver (D6). Real SQLite, synthetic
/// catalog only.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  AlkionRuntime? runtime;
  setUp(() async {
    runtime = null;
    temporary = await Directory.systemTemp.createTemp('alkion-series-');
  });
  tearDown(() async {
    await runtime?.close();
    await temporary.delete(recursive: true);
  });

  test('the series keeps its points, and an unreadable set is skipped, '
      'never a zero point', () async {
    final app = runtime = await AlkionRuntime.open(
      Directory('${temporary.path}/dev.animusstudio.alkion.dev'),
      catalogBundle: CatalogBundle.fromJsonString(
        jsonEncode(syntheticCatalog()),
      ),
    );
    final store = app.store;
    final sessions = SessionRepository.local(store);
    final state = app.catalog!;
    final choice = CatalogChoice.variant(state.bundle.variants.values.first.id);
    final exercise = await state.materialize(
      choice,
      ExerciseRepository.local(store),
      locale: 'en',
    );
    final selection = state.selectionFor(choice)!;
    expect(selection.supportsLoadProgression, isTrue);

    /// One workout of working sets at [working] kg, 8 reps each.
    Future<String> workout(List<String> working) async {
      final c = ActiveSessionController(draftStore: app.sessions.draftStore)
        ..seedEmpty(name: 'Catalog', focus: '');
      app.sessions.register(c);
      await c.addCatalogBlock(exercise, selection, sessionRepo: sessions);
      final block = c.draft.blocks.single;
      while (block.workingSets.length < working.length) {
        c.addSet(block);
      }
      for (var i = 0; i < working.length; i++) {
        final set = block.workingSets[i];
        c.updateCatalogMetric(set, 'reported_load', working[i]);
        c.updateCatalogMetric(set, 'repetitions', '8');
        c.focusSet(set);
        c.logLivePart(showRir: false);
      }
      return finishWorkout(
        c,
        app.sessions,
        repository: WorkoutRepository.local(store),
      );
    }

    await workout(['40', '42.5']);
    final second = await workout(['45']);
    final progress = ProgressRepository.local(store);
    final series = await progress.watchCatalogSeriesFor(selection).first;
    expect(series.map((p) => (p.topWeightKg, p.topReps, p.isPr)), [
      (42.5, 8, false),
      (45.0, 8, true),
    ]);

    // One stored set of the second workout becomes unreadable.
    final target = (await store.getAll(
      'SELECT id FROM sets WHERE session_id=? AND is_warmup=0',
      [second],
    )).single['id'];
    await store.writeTransaction(
      (tx) => tx.execute(
        'UPDATE sets SET catalog_set_bytes=? WHERE profile_id=? AND id=?',
        [utf8.encode('{not json'), tx.profileId, target],
      ),
    );
    // Its workout has no other working set, so it has no point; the
    // readable workout keeps its own (sync stage review: an unreadable set
    // never fails its whole context).
    final kept = await progress.watchCatalogSeriesFor(selection).first;
    expect(kept.map((p) => (p.topWeightKg, p.topReps, p.isPr)), [
      (42.5, 8, false),
    ]);
  });
}
