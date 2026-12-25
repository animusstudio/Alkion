import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog_ui/catalog_loading.dart';
import 'package:alkion/main.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/ui/alkion_recovery/legacy_profile_screen.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../session/session_manager_test.dart' show FakeWorkoutNotification;
import '../../support/backup_proof.dart' as proof;
import '../../support/link_free_temp.dart';
import 'kept_generation_fixtures.dart';

// Store follow-ups spec D1 (kept-generation adoption), F1, F3 and F5–F9 at
// the real launch: real SQLite and real restores over synthetic profiles in
// disposable roots.

Map<String, Object?> _payload(Map<String, dynamic> row) =>
    jsonDecode(utf8.decode((row['payload_bytes'] as List).cast<int>()))
        as Map<String, Object?>;

Future<Map<String, dynamic>> _row(
  AlkionRuntime runtime,
  LocalStateKind kind,
  String key,
) async => (await runtime.store.readTransaction<Map<String, dynamic>?>(
  (tx) => tx.localState(kind, key),
))!;

Matcher _refusal(String category) =>
    isA<StoreException>().having((e) => e.category, 'category', category);

/// The tables migration 10 adds on the launch that opens the kept
/// generation; their rows derive from the ones compared.
const _migration10 = {...syncStateTables, ...syncHistoryTables};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  final opened = <AlkionRuntime>[];
  setUp(() async {
    temp = await linkFreeTemp('alkion-kept-generation-');
  });
  tearDown(() async {
    try {
      for (final runtime in opened) {
        try {
          await runtime.close();
        } on Object {
          // Owed work that cannot land (a failed case) keeps close's
          // barrier shut; release the disposable store anyway.
          await runtime.store.close();
        }
      }
    } finally {
      opened.clear();
      await temp.delete(recursive: true);
    }
  });

  Directory caseRoot(String name) =>
      Directory(p.join(temp.path, name))..createSync();

  Future<AlkionRuntime> open(
    FencedProfile f, {
    Future<void> Function(String phase)? openCheckpoint,
  }) async {
    final runtime = await AlkionRuntime.open(
      f.root,
      notifications: FakeWorkoutNotification(),
      openCheckpoint: openCheckpoint,
    );
    opened.add(runtime);
    return runtime;
  }

  /// A launch whose store is read raw right after adoption and the
  /// quarantine, before any session, notification or autosave owns a row.
  Future<(AlkionRuntime, ExactTables)> openAndCapture(FencedProfile f) async {
    ExactTables? atOpen;
    final runtime = await open(
      f,
      openCheckpoint: (phase) async {
        if (phase == 'quarantined') atOpen = await f.exact();
      },
    );
    return (runtime, atOpen!);
  }

  /// The launch the user runs: [launchAlkion] with the real composition.
  Future<List<Widget>> launch(FencedProfile f) async {
    final presented = <Widget>[];
    await launchAlkion(f.root, present: presented.add);
    for (final app in presented.whereType<AlkionApp>()) {
      opened.add(app.runtime);
    }
    return presented;
  }

  /// Asserts the kept draft resumed with its running rest, then proves that
  /// the next autosave and a settings change commit at [generation].
  Future<void> expectResumedAndWritable(
    AlkionRuntime runtime,
    SessionDraft draft,
    int generation,
  ) async {
    final active = runtime.sessions.active!;
    expect(active.draft.draftId, draft.draftId);
    expect(active.restStart, draft.restStart);
    expect(active.restTotal, 3600);

    final draftBase = (await _row(
      runtime,
      LocalStateKind.draft,
      'active',
    ))['revision'];
    final timerBase = (await _row(
      runtime,
      LocalStateKind.timer,
      'active',
    ))['revision'];
    active.startRest(120);
    await runtime.sessions.flushPersistence();
    expect(runtime.sessions.persistenceError, isNull);
    final saved = await _row(runtime, LocalStateKind.draft, 'active');
    expect(saved['generation'], generation);
    expect(saved['revision'], greaterThan(draftBase as int));
    expect(_payload(saved)['restTotal'], 120);
    final timer = await _row(runtime, LocalStateKind.timer, 'active');
    expect(timer['generation'], generation);
    expect(timer['revision'], greaterThan(timerBase as int));
    expect(_payload(timer)['restTotal'], 120);

    await runtime.settings.setProfileName('Kept Athlete');
    final settings = await _row(
      runtime,
      LocalStateKind.semanticSetting,
      'settings',
    );
    expect(settings['generation'], generation);
    expect(settings['revision'], 2);
    expect(_payload(settings)['profile_name'], 'Kept Athlete');
  }

  group('an older-build restore abandoned at launch after the fence', () {
    test('F1 a readable draft with a running rest resumes on the next '
        'launch; its autosave and a settings change commit', () async {
      final draft = runningDraft();
      final f = await fencedProfile(
        caseRoot('f1'),
        olderBuild: true,
        seed: (store) async {
          await seedReadableDraft(store, draft);
          await seedSettingsAndOnboarding(store);
        },
      );
      final presented = await launch(f);
      final notice = presented.single as AlkionLegacyProfileApp;
      expect(notice.isSetAside, isTrue);
      expect(notice.restoreIds, [f.restoreId]);
      final before = await f.exact();
      final kept = int.parse(before['profile_state']!.single['generation']!);
      expect(stamps(before).values.toSet(), {kept - 1});

      // The next launch.
      final (runtime, atOpen) = await openAndCapture(f);
      expect(runtime.store.token.generation, kept);
      expect(runtime.workflowNotices.value, isEmpty);
      await expectResumedAndWritable(runtime, draft, kept);
      // The launch changed only the stamps; the migrations add only their
      // history rows and migration 10's tables.
      expectOnlyAdopted(
        before,
        atOpen,
        to: kept,
        ignoring: const {'schema_migrations'},
        added: _migration10,
      );

      // A second launch finds nothing to adopt and writes nothing.
      await runtime.close();
      opened.remove(runtime);
      final relaunched = await f.exact();
      final (again, atSecondOpen) = await openAndCapture(f);
      expect(atSecondOpen, relaunched);
      expect(again.sessions.active!.restTotal, 120);
    });

    test(
      'F9 settings and onboarding rows alone: after the next launch a '
      'settings change, a unit change and the onboarding state commit',
      () async {
        final f = await fencedProfile(
          caseRoot('f9'),
          olderBuild: true,
          seed: seedSettingsAndOnboarding,
        );
        final notice = (await launch(f)).single as AlkionLegacyProfileApp;
        expect(notice.isSetAside, isTrue);
        final before = await f.exact();
        final kept = int.parse(before['profile_state']!.single['generation']!);
        expect(localStateRows(before).keys, {
          'onboarding|complete',
          'semanticSetting|settings',
          'semanticSetting|units',
        });
        final (runtime, atOpen) = await openAndCapture(f);
        expect(runtime.sessions.hasActive, isFalse);
        expect(runtime.settings.profileName, 'Synthetic Athlete');
        expect(runtime.units.unit, Unit.lb);
        expect(runtime.identity.onboardingComplete, isTrue);

        await runtime.settings.setProfileName('Kept Athlete');
        await runtime.units.setUnit(Unit.kg);
        await runtime.identity.completeOnboarding();
        for (final (kind, key) in [
          (LocalStateKind.semanticSetting, 'settings'),
          (LocalStateKind.semanticSetting, 'units'),
          (LocalStateKind.onboarding, 'complete'),
        ]) {
          final row = await _row(runtime, kind, key);
          expect(row['generation'], kept, reason: key);
          expect(row['revision'], 2, reason: key);
        }
        expectOnlyAdopted(
          before,
          atOpen,
          to: kept,
          ignoring: const {'schema_migrations'},
          added: _migration10,
        );
      },
    );
  });

  test('F3 explicit Keep current after the fence, then a relaunch: only the '
      'stamps change, the draft resumes and its autosave and a settings '
      'change commit', () async {
    final draft = runningDraft();
    final f = await fencedProfile(
      caseRoot('f3'),
      olderBuild: false,
      seed: (store) async {
        await seedReadableDraft(store, draft);
        await seedSettingsAndOnboarding(store);
      },
    );
    await f.keepCurrent();
    expect(f.abandonedMarker.existsSync(), isTrue);
    final before = await f.exact();
    final kept = int.parse(before['profile_state']!.single['generation']!);
    expect(stamps(before).values.toSet(), {kept - 1});

    final (runtime, atOpen) = await openAndCapture(f);
    expect(runtime.store.token.generation, kept);
    await expectResumedAndWritable(runtime, draft, kept);
    // Every table but local_state is exact; there only the stamps moved.
    expectOnlyAdopted(before, atOpen, to: kept);
  });

  group('without the proof nothing is adopted and the refusal stands', () {
    Future<void> expectRefused(
      FencedProfile f,
      String category, {
      bool afterCatalogLoading = true,
    }) async {
      final before = await f.exact();
      final presented = await launch(f);
      // A refusal inside the runtime open replaces the catalog loading
      // screen; one before any store opens comes first.
      expect(presented, [
        if (afterCatalogLoading) isA<CatalogLoadingApp>(),
        isA<AlkionPreflightApp>(),
      ]);
      final failure = presented.last as AlkionPreflightApp;
      expect(failure.error, _refusal(category));
      expect(await f.exact(), before);
    }

    test('F5 older stamps without an abandoned entry', () async {
      final c = caseRoot('f5-no-entry');
      final store = await proof.openStore(c);
      try {
        await proof.draft(store, 0, 'unreadable');
        // The generation advances with no journaled decision.
        await store.fenceForReplacement();
      } finally {
        await store.close();
      }
      final f = FencedProfile(c, '', await proof.profileDirectoryOf(c));
      f.sql("UPDATE profile_state SET write_state='writable'");
      final tables = await f.exact();
      expect(tables['restore_journal'], isEmpty);
      expect(stamps(tables).values.toSet(), {1});
      await expectRefused(f, 'stale_local_state');
    });

    test('F6 an abandoned entry for an earlier generation', () async {
      final f = await fencedProfile(
        caseRoot('f6'),
        olderBuild: false,
        seed: (store) => proof.draft(store, 0, 'unreadable'),
      );
      await f.keepCurrent();
      // The profile advanced again since, without another abandonment.
      final store = await proof.openStore(f.caseRoot);
      try {
        await store.fenceForReplacement();
      } finally {
        await store.close();
      }
      f.sql("UPDATE profile_state SET write_state='writable'");
      final tables = await f.exact();
      final generation = int.parse(
        tables['profile_state']!.single['generation']!,
      );
      final abandoned = tables['restore_journal']!.singleWhere(
        (row) => row['entry_id'] == "'abandoned'",
      );
      expect(abandoned['from_generation'], '${generation - 1}');
      expect(abandoned['to_generation'], '${generation - 1}');
      expect(stamps(tables).values.toSet(), {generation - 2});
      await expectRefused(f, 'stale_local_state');
    });

    test('F5 a fenced profile with the proof is refused before any store '
        'opens', () async {
      final f = await fencedProfile(
        caseRoot('f5-fenced'),
        olderBuild: false,
        seed: (store) => proof.draft(store, 0, 'unreadable'),
      );
      await f.keepCurrent();
      f.sql("UPDATE profile_state SET write_state='fenced'");
      await expectRefused(f, 'profile_fenced', afterCatalogLoading: false);
    });
  });

  test('F7 a fault inside the adoption transaction leaves every row as it '
      'was; the next launch adopts', () async {
    final draft = runningDraft();
    final f = await fencedProfile(
      caseRoot('f7'),
      olderBuild: false,
      seed: (store) async {
        await seedReadableDraft(store, draft);
        await seedSettingsAndOnboarding(store);
      },
    );
    await f.keepCurrent();
    final before = await f.exact();
    final kept = int.parse(before['profile_state']!.single['generation']!);
    final phases = <String>[];
    await expectLater(
      open(
        f,
        openCheckpoint: (phase) async {
          phases.add(phase);
          if (phase == 'adoption-restamped') throw StateError('fault');
        },
      ),
      throwsStateError,
    );
    expect(phases, ['adoption-restamped']);
    expect(await f.exact(), before);

    final (runtime, atOpen) = await openAndCapture(f);
    await expectResumedAndWritable(runtime, draft, kept);
    expectOnlyAdopted(before, atOpen, to: kept);
  });

  group('F8 while a restore is pending nothing is adopted', () {
    test('a fenced restore: the opener refuses before adoption', () async {
      final f = await fencedProfile(
        caseRoot('f8-pending'),
        olderBuild: false,
        seed: (store) => seedReadableDraft(store, runningDraft()),
      );
      final before = await f.exact();
      expect(before['profile_state']!.single['write_state'], "'fenced'");
      await expectLater(
        open(f),
        throwsA(
          isA<GenerationSelectionException>().having(
            (e) => e.category,
            'category',
            'restore_interrupted',
          ),
        ),
      );
      expect(await f.exact(), before);
    });

    test('a committed Keep current without its marker: launches refuse and '
        'adopt nothing, so the retry bridge still validates; then the '
        'launch adopts', () async {
      final draft = runningDraft();
      final f = await fencedProfile(
        caseRoot('f8-bridge'),
        olderBuild: false,
        seed: (store) async {
          await seedReadableDraft(store, draft);
          await seedSettingsAndOnboarding(store);
        },
      );
      final obstacle = await Directory(
        p.join(
          generationDirectory(f.directory, f.restoreId),
          '$restoreAbandonedName.tmp',
        ),
      ).create();
      await expectLater(f.keepCurrent(), throwsA(isA<FileSystemException>()));
      await obstacle.delete();
      final committed = await f.exact();
      final kept = int.parse(committed['profile_state']!.single['generation']!);
      expect(committed['profile_state']!.single['write_state'], "'writable'");
      expect(
        committed['restore_journal']!.where(
          (row) => row['entry_id'] == "'abandoned'",
        ),
        hasLength(1),
      );
      for (var i = 0; i < 2; i++) {
        await expectLater(
          open(f),
          throwsA(
            isA<GenerationSelectionException>().having(
              (e) => e.category,
              'category',
              'restore_interrupted',
            ),
          ),
        );
      }
      expect(await f.exact(), committed);

      // The retry re-checks every covered byte against the intent.
      await f.keepCurrent();
      expect(f.abandonedMarker.existsSync(), isTrue);
      expect(await f.exact(), committed);
      final (runtime, atOpen) = await openAndCapture(f);
      await expectResumedAndWritable(runtime, draft, kept);
      expectOnlyAdopted(committed, atOpen, to: kept);
    });
  });
}
