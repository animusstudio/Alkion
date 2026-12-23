import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog_ui/catalog_loading.dart';
import 'package:alkion/data/workflow_state_quarantine.dart'
    show workflowQuarantineCategory;
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/domain/local_action.dart' show LocalActionKind;
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/identity/entry_journal.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/main.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart' show domainTables;
import 'package:alkion/ui/alkion_recovery/first_start_screen.dart';
import 'package:alkion/ui/alkion_recovery/legacy_profile_screen.dart';
import 'package:alkion/ui/alkion_recovery/recovery_app.dart';
import 'package:alkion/widgets/kept_data_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../support/app_fonts.dart';
import '../../support/backup_proof.dart' as proof;
import '../../support/legacy_store_fixtures.dart';
import '../../support/move_aside_fixtures.dart';
import '../domains/local_screen_harness.dart'
    show expectCompleteTextAndActions, press, settleReal, settleUntil;
import '../files/fake_documents.dart';
import 'profile_move_aside_test.dart' show archived, readTar;

// Plan T4: the refusal screen's three actions (spec D2, D3, D4, D9), the
// launch routing for each code, and the notice for an unfinished restore an
// older version began (spec D7). Real files in disposable roots.

final _en = lookupAppLocalizations(const Locale('en'));

/// A version-7 profile with work before and after its version-7 backup.
/// Without [workflowState] it holds workouts and bodyweight actions but no
/// draft or timer.
Future<(Directory, BackupReceipt)> _olderProfile(
  Directory temp,
  String name, {
  bool workflowState = true,
}) async {
  final profile = await AlkionProfile.open(
    supportRoot: proof.supportRootOf(Directory(p.join(temp.path, name))),
  );
  final store = await LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    schema: schemaRegistryAt(7),
  );
  try {
    if (workflowState) {
      await proof.seedBeforeBackup(store);
    } else {
      await proof.seedWorkout(store);
      await proof.bodyweight(
        store,
        'op-bw-1',
        'bw-1',
        LocalActionKind.bodyweightRecord,
        0,
        '70.10',
      );
    }
    final receipt = await createBackup(
      store,
      await Directory(p.join(temp.path, '$name-backups')).create(),
    );
    if (workflowState) {
      await proof.postBackupWork(store);
    } else {
      await proof.bodyweight(
        store,
        'op-bw-1-edit',
        'bw-1',
        LocalActionKind.bodyweightEdit,
        1,
        '71.25',
      );
    }
    return (profile.root, receipt);
  } finally {
    await store.close();
  }
}

/// A replace restore an older build began from a version-7 backup and was
/// interrupted: pending. With [refused], the previous generation changed
/// after staging, so abandoning it is refused and it stays pending.
Future<(Directory, String)> _pendingOlderRestore(
  Directory temp,
  String name, {
  bool refused = false,
  String cut = 'restore-intent',
  bool workflowState = true,
}) async {
  final (root, receipt) = await _olderProfile(
    temp,
    name,
    workflowState: workflowState,
  );
  await expectLater(
    RestoreService(
      root,
      schema: schemaRegistryAt(7),
      workDirectory: temp,
      checkpoint: (phase) async {
        if (phase == cut) throw StateError('interrupted');
      },
    ).restore(File(receipt.path)),
    throwsStateError,
  );
  final directory = await proof.profileDirectoryOf(root.parent);
  final id = pendingRestoreIds(directory).single;
  if (refused) {
    final db = sqlite.sqlite3.open(p.join(directory, generationDatabaseName));
    try {
      db.execute(
        "UPDATE bodyweight_logs SET weight_kg='70.11' WHERE id='bw-1'",
      );
    } finally {
      db.close();
    }
  }
  return (root, id);
}

/// The system language, as the screen (no settings readable) follows it.
void _useDevice(WidgetTester tester, String locale) {
  tester.platformDispatcher.localesTestValue = [Locale(locale)];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
}

void _narrowLargeText(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 760);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _settleWhile(WidgetTester tester, bool Function() waiting) async {
  for (var i = 0; i < 400 && waiting(); i++) {
    await settleReal(tester, ticks: 1);
  }
  expect(waiting(), isFalse);
}

/// Taps the dialog's own button labelled [label] (the screen may show the
/// same label behind it).
Future<void> _tapDialogAction(WidgetTester tester, String label) async {
  final action = find.text(label).last;
  await tester.ensureVisible(action);
  await tester.pump();
  await tester.tap(action);
  await tester.pump();
}

Future<void> _openDetails(WidgetTester tester) async {
  final toggle = find.byKey(const Key('legacy-details'));
  await tester.ensureVisible(toggle);
  await tester.pump();
  await tester.tap(toggle);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preloadAppFonts);
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('alkion-legacy-screen-');
  });
  tearDown(() => temp.delete(recursive: true));

  Directory caseRoot(String name) =>
      Directory(p.join(temp.path, name))..createSync();

  group('launch routing in _presentLaunchFailure', () {
    test('legacy_profile_preserved shows the refusal screen; nothing '
        'changes', () async {
      final root = await legacyProfile(caseRoot('legacy'));
      final before = fileTree(root.path);
      final presented = <Widget>[];
      await launchAlkion(root, present: presented.add);
      final screen = presented.single as AlkionLegacyProfileApp;
      expect(screen.reason, LegacyProfileReason.olderData);
      expect(screen.supportRoot!.path, root.path);
      expect(screen.isSetAside, isFalse);
      expect(fileTree(root.path), before);
    });

    test('restore_backup_too_old from a leftover older-build fresh '
        'preparation shows the same screen, not a retry dead end', () async {
      final root = await olderFreshPreparation(temp, 'older-fresh');
      final presented = <Widget>[];
      await launchAlkion(root, present: presented.add);
      final screen = presented.single as AlkionLegacyProfileApp;
      expect(screen.reason, LegacyProfileReason.olderRestore);
      expect(screen.pending, isNull);
    });

    test('an older-build restore abandoned at this launch shows the plain '
        'notice with its id, never the interrupted screen', () async {
      final (root, id) = await _pendingOlderRestore(temp, 'abandoned');
      final presented = <Widget>[];
      await launchAlkion(root, present: presented.add);
      final notice = presented.single as AlkionLegacyProfileApp;
      expect(notice.isSetAside, isTrue);
      expect(notice.restoreIds, [id]);
      final directory = await proof.profileDirectoryOf(root.parent);
      expect(pendingRestoreIds(directory), isEmpty);
      expect(
        File(
          p.join(generationDirectory(directory, id), restoreAbandonedName),
        ).existsSync(),
        isTrue,
      );
    });

    test('an older-build restore whose abandonment is refused is never '
        'offered for completion', () async {
      final (root, id) = await _pendingOlderRestore(
        temp,
        'refused',
        refused: true,
      );
      final presented = <Widget>[];
      await launchAlkion(root, present: presented.add);
      final screen = presented.single as AlkionLegacyProfileApp;
      expect(screen.isSetAside, isFalse);
      expect(screen.reason, LegacyProfileReason.olderRestore);
      expect(screen.pending!.restoreId, id);
      expect(pendingRestorable(screen.service!, screen.pending!), isFalse);
    });

    testWidgets('a malformed pending intent shows the launch failure screen '
        'with Try again, and changes nothing', (tester) async {
      _useDevice(tester, 'en');
      final (root, before, presented) = (await tester.runAsync(() async {
        final (root, id) = await _pendingOlderRestore(temp, 'malformed');
        final directory = await proof.profileDirectoryOf(root.parent);
        final file = File(
          p.join(generationDirectory(directory, id), restoreIntentName),
        );
        final intent = Map<String, Object?>.from(
          jsonDecode(file.readAsStringSync()) as Map,
        )..remove('backup');
        file.writeAsStringSync(jsonEncode(intent), flush: true);
        final before = fileTree(root.path);
        final presented = <Widget>[];
        await launchAlkion(root, present: presented.add);
        return (root, before, presented);
      }))!;
      final failure = presented.single as AlkionPreflightApp;
      expect(
        (failure.error as StoreException).category,
        'restore_intent_invalid',
      );
      expect(failure.relaunch, isNotNull);
      await tester.pumpWidget(failure);
      expect(find.byKey(const Key('launch-failure-retry')), findsOneWidget);
      expect(find.byKey(const Key('launch-failure-message')), findsOneWidget);
      await tester.runAsync(() async {
        expect(fileTree(root.path), before);
      });
      await tester.pumpWidget(const SizedBox());
    });

    test('other preserved codes keep the generic launch failure', () async {
      final caseDirectory = caseRoot('journal');
      final store = await proof.openStore(caseDirectory);
      await store.close();
      final root = proof.supportRootOf(caseDirectory);
      final database = p.join(
        await proof.profileDirectoryOf(caseDirectory),
        generationDatabaseName,
      );
      File('$database-journal').writeAsStringSync('synthetic journal');
      final presented = <Widget>[];
      await launchAlkion(root, present: presented.add);
      final failure = presented.single as AlkionPreflightApp;
      expect(
        (failure.error as StoreException).category,
        'unsupported_journal_preserved',
      );
    });
  });

  group('launch chain', () {
    testWidgets('an older-build restore is set aside with a notice whose '
        'Continue relaunches over exactly one journal row and a reset write '
        'state; every other row and file is unchanged', (tester) async {
      _useDevice(tester, 'en');
      late final Directory root;
      late final String id, profileDirectory, storePath;
      late final CoveredState before;
      late final Map<String, String> treeBefore;
      final presented = <Widget>[];
      await tester.runAsync(() async {
        // Cut after the fence: the kept generation is fenced, so the
        // abandonment both journals its decision and makes it writable.
        // No draft or timer: the variant below keeps an unreadable one.
        (root, id) = await _pendingOlderRestore(
          temp,
          'chain',
          cut: 'restore-fenced',
          workflowState: false,
        );
        profileDirectory = await proof.profileDirectoryOf(root.parent);
        storePath = p.join(profileDirectory, generationDatabaseName);
        (before, _) = await proof.rawGeneration(storePath, temp);
        treeBefore = fileTree(root.path);
        await launchAlkion(root, present: presented.add);
      });
      final notice = presented.single as AlkionLegacyProfileApp;
      expect(notice.isSetAside, isTrue);
      expect(notice.restoreIds, [id]);

      late final CoveredState after;
      await tester.runAsync(() async {
        (after, _) = await proof.rawGeneration(storePath, temp);
        expect(after.tables.keys, before.tables.keys);
        for (final table in before.tables.keys) {
          if (table == 'profile_state' || table == 'restore_journal') continue;
          expect(
            after.tableDigest(table),
            before.tableDigest(table),
            reason: table,
          );
        }
        // profile_state: only write_state, from fenced back to writable.
        final was = before.tables['profile_state']!.single;
        final now = after.tables['profile_state']!.single;
        expect(was['write_state'], 'fenced');
        expect(now['write_state'], 'writable');
        expect(
          {...now}..remove('write_state'),
          {...was}..remove('write_state'),
        );
        // restore_journal: every earlier row, plus exactly this decision.
        String key(Map<String, Object?> row) => utf8.decode(localBytes(row));
        final earlier = before.tables['restore_journal']!.map(key).toSet();
        final journal = after.tables['restore_journal']!;
        expect(journal, hasLength(earlier.length + 1));
        expect(journal.map(key).toSet().containsAll(earlier), isTrue);
        final added = journal.singleWhere((r) => !earlier.contains(key(r)));
        expect(added['restore_id'], id);
        expect(added['entry_id'], 'abandoned');
        expect(
          (jsonDecode(
                utf8.decode(
                  base64.decode(
                    (added['entry_bytes'] as Map)['blob_base64'] as String,
                  ),
                ),
              )
              as Map)['decision'],
          unrestorableAbandonReason,
        );
        // Files: only the kept database and the abandoned marker differ.
        final database = p.relative(storePath, from: root.path);
        final marker = p.relative(
          p.join(
            generationDirectory(profileDirectory, id),
            restoreAbandonedName,
          ),
          from: root.path,
        );
        bool kept(String path) => !path.startsWith(database);
        final treeAfter = fileTree(root.path);
        expect(
          {
            for (final MapEntry(:key, :value) in treeAfter.entries)
              if (kept(key) && key != marker) key: value,
          },
          {
            for (final MapEntry(:key, :value) in treeBefore.entries)
              if (kept(key)) key: value,
          },
        );
        expect(treeAfter.keys, contains(marker));
        expect(treeBefore.keys, isNot(contains(marker)));
      });

      // Continue: the same relaunch the button runs, from the notice.
      await tester.pumpWidget(notice);
      expect(find.byKey(const Key('legacy-continue')), findsOneWidget);
      AlkionRuntime? runtime;
      try {
        await tester.runAsync(() async {
          tester
              .widget<FilledButton>(find.byKey(const Key('legacy-continue')))
              .onPressed!();
          // The relaunch loads the bundled catalog behind its loading
          // screen, then presents the app.
          for (
            var i = 0;
            i < 600 &&
                (presented.length < 2 || presented.last is CatalogLoadingApp);
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        });
        // The kept generation is clean, so the next launch opens it, and
        // migrating to 8 keeps every domain row as the notice left it.
        expect(presented, hasLength(3));
        expect(presented[1], isA<CatalogLoadingApp>());
        runtime = (presented.last as AlkionApp).runtime;
        await tester.runAsync(() async {
          final opened = proof.beforeSupersets(
            await proof.coveredOf(runtime!.store),
          );
          for (final table in [...domainTables, 'operations']) {
            expect(
              opened.tableDigest(table),
              after.tableDigest(table),
              reason: table,
            );
          }
          expect(
            opened.tableDigest('restore_journal'),
            after.tableDigest('restore_journal'),
          );
          expect(pendingRestoreIds(profileDirectory), isEmpty);
        });
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async => runtime?.close());
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('with an unreadable draft and timer kept after the fence, '
        'Continue adopts their stamps, keeps them in reviews with the '
        'notice and opens the runtime', (tester) async {
      _useDevice(tester, 'en');
      late final Directory root;
      late final String storePath;
      late final CoveredState after;
      final presented = <Widget>[];
      await tester.runAsync(() async {
        // Store follow-ups spec F2: before kept-generation adoption this
        // relaunch failed with stale_local_state at the quarantine.
        late final String id;
        (root, id) = await _pendingOlderRestore(
          temp,
          'chain-workflow',
          cut: 'restore-fenced',
        );
        storePath = p.join(
          await proof.profileDirectoryOf(root.parent),
          generationDatabaseName,
        );
        await launchAlkion(root, present: presented.add);
        expect((presented.single as AlkionLegacyProfileApp).restoreIds, [id]);
        (after, _) = await proof.rawGeneration(storePath, temp);
      });
      final notice = presented.single as AlkionLegacyProfileApp;
      final kept = after.tables['profile_state']!.single['generation'] as int;
      bool workflowRow(Map<String, Object?> row) =>
          row['state_key'] == 'active' &&
          {'draft', 'timer'}.contains(row['state_kind']);
      final rows = after.tables['local_state']!.where(workflowRow).toList();
      expect(rows, hasLength(2));
      for (final row in rows) {
        expect(row['generation'], kept - 1);
        expect(row['status'], 'active');
      }

      await tester.pumpWidget(notice);
      AlkionRuntime? runtime;
      try {
        await tester.runAsync(() async {
          tester
              .widget<FilledButton>(find.byKey(const Key('legacy-continue')))
              .onPressed!();
          // The relaunch loads the bundled catalog behind its loading
          // screen, then presents the app.
          for (
            var i = 0;
            i < 600 &&
                (presented.length < 2 || presented.last is CatalogLoadingApp);
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        });
        expect(presented, hasLength(3));
        expect(presented[1], isA<CatalogLoadingApp>());
        expect(presented.last, isA<AlkionApp>());
        runtime = (presented.last as AlkionApp).runtime;
        expect(runtime.sessions.hasActive, isFalse);
        final notices = runtime.workflowNotices.value;
        expect(keptDataNotice(notices)!.variant, KeptDataNoticeVariant.draft);
        await tester.runAsync(() async {
          final opened = proof.beforeSupersets(
            await proof.coveredOf(runtime!.store),
          );
          // Retired in place at the adopted stamp: only generation, status,
          // revision and time differ; the payload keeps its bytes.
          final retired = opened.tables['local_state']!
              .where(workflowRow)
              .toList();
          expect(retired, hasLength(2));
          for (var i = 0; i < rows.length; i++) {
            final (was, now) = (rows[i], retired[i]);
            expect(now['state_kind'], was['state_kind']);
            expect(now['generation'], kept);
            expect(now['status'], 'quarantined');
            expect(now['revision'], (was['revision'] as int) + 1);
            expect(now['payload_bytes'], was['payload_bytes']);
          }
          final review = opened.tables['reviews']!.singleWhere(
            (row) => row['category'] == workflowQuarantineCategory,
          );
          expect(notices.single.reviewId, review['review_id']);
          final evidence =
              jsonDecode(
                    utf8.decode(
                      base64.decode(
                        (review['evidence_bytes'] as Map)['blob_base64']
                            as String,
                      ),
                    ),
                  )
                  as Map;
          expect(evidence['kind'], 'draft');
          expect(evidence['reason'], 'draft_unreadable');
          // The review copies every column, so it records the adopted stamp.
          expect(
            [
              for (final row in evidence['rows'] as List)
                (row as Map)['generation'],
            ],
            [kept, kept],
          );
          for (final table in [...domainTables, 'operations']) {
            expect(
              opened.tableDigest(table),
              after.tableDigest(table),
              reason: table,
            );
          }
          expect(
            opened.tableDigest('restore_journal'),
            after.tableDigest('restore_journal'),
          );
        });
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async => runtime?.close());
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a legacy profile with a leftover sign-in journal still opens the '
        'refusal screen, and nothing changes on disk', () async {
      final root = await legacyProfile(caseRoot('sign-in-launch'));
      plantPendingEntry(root);
      final before = fileTree(root.path);
      final journals = journalTrees(root);
      final names = siblingNames(root);
      final presented = <Widget>[];
      await launchAlkion(root, present: presented.add);
      expect(presented.single, isA<AlkionLegacyProfileApp>());
      expect(fileTree(root.path), before);
      expect(journalTrees(root), journals);
      expect(siblingNames(root), names);
    });
  });

  group('the refusal screen', () {
    testWidgets('Start new asks first, moves the whole profile aside and '
        'relaunches into the normal first start', (tester) async {
      _useDevice(tester, 'en');
      final (root, before) = (await tester.runAsync(() async {
        final root = await legacyProfile(caseRoot('start'));
        return (root, fileTree(root.path));
      }))!;
      var relaunches = 0;
      await tester.pumpWidget(
        AlkionLegacyProfileApp(
          supportRoot: root,
          relaunch: () async => relaunches++,
          present: (_) => fail('no failure screen'),
        ),
      );
      expect(find.text(_en.alkionLegacyProfileTitle), findsOneWidget);
      expect(find.text(_en.alkionLegacyProfileBody), findsOneWidget);
      // Collapsed: no technical words on the front.
      expect(find.text(legacyProfilePreserved), findsNothing);
      expect(find.text(_en.alkionLegacyProfileDetailsBody), findsNothing);

      // Cancel changes nothing.
      await press(tester, find.byKey(const Key('legacy-start-new')));
      await settleUntil(
        tester,
        find.text(_en.alkionLegacyProfileStartConfirmTitle),
      );
      expect(
        find.text(_en.alkionLegacyProfileStartConfirmBody),
        findsOneWidget,
      );
      await _tapDialogAction(tester, _en.commonCancel);
      await settleReal(tester, ticks: 5);
      expect(relaunches, 0);
      expect(await tester.runAsync(() async => fileTree(root.path)), before);

      await press(tester, find.byKey(const Key('legacy-start-new')));
      await settleUntil(
        tester,
        find.text(_en.alkionLegacyProfileStartConfirmTitle),
      );
      await _tapDialogAction(tester, _en.alkionLegacyProfileStartNew);
      await _settleWhile(tester, () => relaunches == 0);
      await tester.runAsync(() async {
        final names = siblingNames(root);
        final preserved = names.singleWhere(
          (n) => n.startsWith('.${AlkionIdentity.applicationId}-preserved-2'),
        );
        expect(fileTree(p.join(root.parent.path, preserved)), before);
        expect(root.listSync(), isEmpty);
        final presented = <Widget>[];
        await launchAlkion(root, present: presented.add);
        expect(presented.single, isA<AlkionFirstStartApp>());
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S16: a leftover sign-in reservation does not stop Start new: '
        'the profile moves aside, the reservation is kept inside its '
        'journal and the screen relaunches', (tester) async {
      _useDevice(tester, 'en');
      final (root, before) = (await tester.runAsync(() async {
        final root = await legacyProfile(caseRoot('sign-in'));
        plantPendingEntry(root);
        return (root, fileTree(root.path));
      }))!;
      var relaunches = 0;
      await tester.pumpWidget(
        AlkionLegacyProfileApp(
          supportRoot: root,
          relaunch: () async => relaunches++,
          present: (_) => fail('no failure screen'),
        ),
      );
      await press(tester, find.byKey(const Key('legacy-start-new')));
      await settleUntil(
        tester,
        find.text(_en.alkionLegacyProfileStartConfirmTitle),
      );
      await _tapDialogAction(tester, _en.alkionLegacyProfileStartNew);
      await _settleWhile(tester, () => relaunches == 0);
      await tester.runAsync(() async {
        final preserved = siblingNames(root).singleWhere(
          (n) => n.startsWith('.${AlkionIdentity.applicationId}-preserved-2'),
        );
        expect(fileTree(p.join(root.parent.path, preserved)), before);
        expect(root.listSync(), isEmpty);
        expect(await EntryJournal(root).read(), isNull);
        expect(
          File(
            p.join(
              EntryJournal(root).directory,
              'retained-$plantedEntryId',
              'reservation.json',
            ),
          ).existsSync(),
          isTrue,
          reason: 'its bytes are kept',
        );
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S10: Restore backup checks the backup, moves the old profile '
        'aside and restores through the first-start flow; the old profile '
        'stays intact', (tester) async {
      _useDevice(tester, 'en');
      final (root, before, receipt) = (await tester.runAsync(() async {
        final root = await legacyProfile(caseRoot('restore'));
        return (
          root,
          fileTree(root.path),
          await currentBackup(temp, 'v8-source'),
        );
      }))!;
      var relaunches = 0;
      await tester.pumpWidget(
        AlkionLegacyProfileApp(
          supportRoot: root,
          relaunch: () async => relaunches++,
          present: (_) => fail('no failure screen'),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('legacy-backup-path')),
        receipt.path,
      );
      await press(tester, find.byKey(const Key('legacy-restore')));
      await settleUntil(
        tester,
        find.text(_en.alkionLegacyProfileRestoreConfirmTitle),
      );
      expect(
        find.textContaining('${p.basename(receipt.path)}, made '),
        findsOneWidget,
        reason: 'the confirmation names the chosen backup',
      );
      await tester.runAsync(() async {
        expect(fileTree(root.path), before, reason: 'checked before moving');
      });
      await _tapDialogAction(tester, _en.alkionLegacyProfileRestore);
      await _settleWhile(tester, () => relaunches == 0);
      await tester.runAsync(() async {
        final preserved = siblingNames(root).singleWhere(
          (n) => n.startsWith('.${AlkionIdentity.applicationId}-preserved-2'),
        );
        expect(fileTree(p.join(root.parent.path, preserved)), before);
        final restored = (await AlkionProfile.existing(supportRoot: root))!;
        expect(restored.profileId, receipt.verified.profileId);
        final store = await openAlkionStore(restored);
        try {
          expect(store.profileId, receipt.verified.profileId);
        } finally {
          await store.close();
        }
        final directory = await proof.profileDirectoryOf(root.parent);
        final intent =
            jsonDecode(
                  File(
                    p.join(
                      generationDirectory(
                        directory,
                        selectedRestoreId(directory)!,
                      ),
                      restoreIntentName,
                    ),
                  ).readAsStringSync(),
                )
                as Map;
        expect(
          intent['mode'],
          'fresh',
          reason: 'the first-start fresh restore, never a replace',
        );
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a restore that fails after the move shows the restore '
        'failure screen; the old profile stays intact and a relaunch reaches '
        'the first start', (tester) async {
      _useDevice(tester, 'en');
      final (root, before, receipt) = (await tester.runAsync(() async {
        final root = await legacyProfile(caseRoot('restore-fails'));
        return (
          root,
          fileTree(root.path),
          await currentBackup(temp, 'v8-unreadable'),
        );
      }))!;
      final presented = <Widget>[];
      await tester.pumpWidget(
        AlkionLegacyProfileApp(
          supportRoot: root,
          relaunch: () => launchAlkion(root, present: presented.add),
          present: presented.add,
        ),
      );
      await tester.enterText(
        find.byKey(const Key('legacy-backup-path')),
        receipt.path,
      );
      await press(tester, find.byKey(const Key('legacy-restore')));
      await settleUntil(
        tester,
        find.text(_en.alkionLegacyProfileRestoreConfirmTitle),
      );
      // Checked and confirmed, then unreadable before the restore reads it.
      await tester.runAsync(
        () async => File(
          receipt.path,
        ).writeAsStringSync('no longer a backup', flush: true),
      );
      await _tapDialogAction(tester, _en.alkionLegacyProfileRestore);
      await _settleWhile(tester, () => presented.isEmpty);
      final failed = presented.single as AlkionRecoveryApp;
      expect(failed.error, isA<StoreException>());
      await tester.runAsync(() async {
        final preserved = siblingNames(root).singleWhere(
          (n) => n.startsWith('.${AlkionIdentity.applicationId}-preserved-2'),
        );
        expect(fileTree(p.join(root.parent.path, preserved)), before);
        expect(await AlkionProfile.existing(supportRoot: root), isNull);
        await failed.relaunch();
      });
      expect(presented.last, isA<AlkionFirstStartApp>());
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Restore backup refuses an older backup before anything '
        'moves', (tester) async {
      _useDevice(tester, 'en');
      final (root, before, receipt) = (await tester.runAsync(() async {
        final root = await legacyProfile(caseRoot('restore-older'));
        return (root, fileTree(root.path), await olderBackup(temp, 'v7'));
      }))!;
      final names = siblingNames(root);
      var relaunches = 0;
      await tester.pumpWidget(
        AlkionLegacyProfileApp(
          supportRoot: root,
          relaunch: () async => relaunches++,
          present: (_) => fail('no failure screen'),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('legacy-backup-path')),
        receipt.path,
      );
      await press(tester, find.byKey(const Key('legacy-restore')));
      await settleUntil(tester, find.text(_en.alkionLegacyProfileBackupTooOld));
      expect(
        find.text(_en.alkionLegacyProfileRestoreConfirmTitle),
        findsNothing,
      );
      expect(relaunches, 0);
      await tester.runAsync(() async {
        expect(fileTree(root.path), before);
        expect(siblingNames(root), names);
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Save a copy hands a raw archive of the profile to the '
        'document saver and checks the readback; cancel saves nothing', (
      tester,
    ) async {
      _useDevice(tester, 'en');
      final (root, before, provider, staging) = (await tester.runAsync(
        () async {
          final root = await legacyProfile(caseRoot('copy'));
          return (
            root,
            fileTree(root.path),
            caseRoot('provider'),
            caseRoot('staging'),
          );
        },
      ))!;
      final documents = FakeDocuments(provider);
      await tester.pumpWidget(
        AlkionLegacyProfileApp(
          supportRoot: root,
          relaunch: () async => fail('no relaunch'),
          present: (_) => fail('no failure screen'),
          documents: documents,
          copyDirectory: () => staging.createTemp('copy-'),
        ),
      );
      expect(find.byKey(const Key('legacy-backup-path')), findsNothing);
      await press(tester, find.byKey(const Key('legacy-save-copy')));
      await settleUntil(
        tester,
        find.text(_en.alkionLegacyProfileCopySavedTitle),
      );
      expect(documents.sources, hasLength(1));
      await tester.runAsync(() async {
        final received = provider
            .listSync(recursive: true)
            .whereType<File>()
            .single;
        expect(
          readTar(received.readAsBytesSync()),
          archived(AlkionIdentity.applicationId, before),
        );
        expect(fileTree(root.path), before);
      });
      await _tapDialogAction(tester, _en.commonOk);
      await settleReal(tester, ticks: 5);

      documents.cancelSave = true;
      await press(tester, find.byKey(const Key('legacy-save-copy')));
      await settleUntil(
        tester,
        find.text(_en.alkionLegacyProfileCopyCancelledTitle),
      );
      expect(documents.sources, hasLength(2));
      await _tapDialogAction(tester, _en.commonOk);
      await settleReal(tester, ticks: 5);

      documents
        ..cancelSave = false
        ..corruptReadback = true;
      await press(tester, find.byKey(const Key('legacy-save-copy')));
      await settleUntil(tester, find.byKey(const Key('legacy-failure')));
      expect(find.text('document_readback_mismatch'), findsOneWidget);
      await tester.runAsync(() async {
        expect(fileTree(root.path), before);
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('without a document provider Save a copy writes the archive '
        'and names where', (tester) async {
      _useDevice(tester, 'en');
      final (root, out) = (await tester.runAsync(() async {
        return (await legacyProfile(caseRoot('copy-dev')), caseRoot('out'));
      }))!;
      await tester.pumpWidget(
        AlkionLegacyProfileApp(
          supportRoot: root,
          relaunch: () async => fail('no relaunch'),
          present: (_) => fail('no failure screen'),
          copyDirectory: () async => out,
        ),
      );
      await press(tester, find.byKey(const Key('legacy-save-copy')));
      await settleUntil(
        tester,
        find.text(_en.alkionLegacyProfileCopySavedTitle),
      );
      final archive = (await tester.runAsync(
        () async => out.listSync().single.path,
      ))!;
      expect(
        find.text(_en.alkionLegacyProfileCopySavedBody(archive)),
        findsOneWidget,
      );
      await _tapDialogAction(tester, _en.commonOk);
      await settleReal(tester, ticks: 5);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an older-build restore that stays pending offers Keep current '
        'data, never Complete; a refused abandonment is shown plainly', (
      tester,
    ) async {
      _useDevice(tester, 'en');
      final (presented, id) = (await tester.runAsync(() async {
        final (root, id) = await _pendingOlderRestore(
          temp,
          'stuck',
          refused: true,
        );
        final presented = <Widget>[];
        await launchAlkion(root, present: presented.add);
        return (presented, id);
      }))!;
      await tester.pumpWidget(presented.single);
      expect(find.text(_en.alkionLegacyProfileRestoreTitle), findsOneWidget);
      expect(find.byKey(const Key('legacy-keep-current')), findsOneWidget);
      expect(find.byKey(const Key('restore-complete')), findsNothing);
      expect(find.text(_en.alkionRestoreComplete), findsNothing);
      await _openDetails(tester);
      expect(find.text(id), findsOneWidget);
      expect(find.text(backupTooOld), findsOneWidget);
      await press(tester, find.byKey(const Key('legacy-keep-current')));
      await settleUntil(tester, find.byKey(const Key('legacy-failure')));
      expect(presented, hasLength(1), reason: 'nothing relaunched');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the set-aside notice continues the normal launch; its '
        'restore ids sit behind Details', (tester) async {
      _useDevice(tester, 'en');
      var relaunches = 0;
      const id = 'rs-0123456789abcdef0123456789abcdef';
      await tester.pumpWidget(
        AlkionLegacyProfileApp.setAside(
          relaunch: () async => relaunches++,
          restoreIds: const [id],
        ),
      );
      expect(find.text(_en.alkionLegacyProfileSetAsideTitle), findsOneWidget);
      expect(find.text(_en.alkionLegacyProfileSetAsideBody), findsOneWidget);
      expect(find.text(_en.alkionRestoreInterruptedTitle), findsNothing);
      expect(find.text(_en.alkionRestoreInterruptedBody), findsNothing);
      expect(find.byKey(const Key('legacy-start-new')), findsNothing);
      expect(find.text(id), findsNothing);
      await _openDetails(tester);
      expect(find.text(id), findsOneWidget);
      expect(find.text(unrestorableAbandonReason), findsOneWidget);
      await press(tester, find.byKey(const Key('legacy-continue')));
      await tester.pump();
      expect(relaunches, 1);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('every variant renders in every locale at 320dp and 2x text '
      'without overflow, front and Details', (tester) async {
    _narrowLargeText(tester);
    final root = Directory(
      p.join('/nonexistent-synthetic', AlkionIdentity.applicationId),
    );
    final variants = <String, Widget Function()>{
      'older data, path field': () => AlkionLegacyProfileApp(
        supportRoot: root,
        relaunch: () async {},
        present: (_) {},
      ),
      'older data, provider': () => AlkionLegacyProfileApp(
        supportRoot: root,
        relaunch: () async {},
        present: (_) {},
        documents: FakeDocuments(Directory.systemTemp),
      ),
      'older restore, pending': () => AlkionLegacyProfileApp(
        supportRoot: root,
        relaunch: () async {},
        present: (_) {},
        reason: LegacyProfileReason.olderRestore,
        service: RestoreService(root),
        pending: const PendingRestore('rs-0123456789abcdef0123456789abcdef', {
          'backup': {'schema_user_version': 7},
        }),
      ),
      'set aside': () => AlkionLegacyProfileApp.setAside(
        relaunch: () async {},
        restoreIds: const ['rs-0123456789abcdef0123456789abcdef'],
      ),
    };
    for (final locale in const ['en', 'de', 'es', 'it']) {
      tester.platformDispatcher.localesTestValue = [Locale(locale)];
      for (final MapEntry(key: name, value: build) in variants.entries) {
        await tester.pumpWidget(KeyedSubtree(key: UniqueKey(), child: build()));
        await tester.pump();
        expectCompleteTextAndActions(tester);
        expect(tester.takeException(), isNull, reason: '$locale $name');
        await _openDetails(tester);
        expectCompleteTextAndActions(tester);
        expect(tester.takeException(), isNull, reason: '$locale $name details');
      }
    }
    tester.platformDispatcher.clearLocalesTestValue();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failure lines, the progress row and every dialog fit in every '
      'locale at 320dp and 2x text', (tester) async {
    _narrowLargeText(tester);
    final (root, current, older, staging, provider) = (await tester.runAsync(
      () async {
        // Nothing taps Start new through its dialog's action, so nothing
        // ever moves.
        final root = await legacyProfile(caseRoot('sweep'));
        return (
          root,
          await currentBackup(temp, 'sweep-v8'),
          await olderBackup(temp, 'sweep-v7'),
          caseRoot('sweep-staging'),
          caseRoot('sweep-provider'),
        );
      },
    ))!;
    void fits(String where) {
      expectCompleteTextAndActions(tester);
      expect(tester.takeException(), isNull, reason: where);
    }

    for (final locale in const ['en', 'de', 'es', 'it']) {
      tester.platformDispatcher.localesTestValue = [Locale(locale)];
      final l = lookupAppLocalizations(Locale(locale));
      final gate = Completer<void>();
      await tester.pumpWidget(
        KeyedSubtree(
          key: UniqueKey(),
          child: AlkionLegacyProfileApp(
            supportRoot: root,
            relaunch: () async => fail('$locale: nothing relaunches'),
            present: (_) => fail('$locale: nothing replaces the screen'),
            copyDirectory: () async {
              await gate.future;
              return staging.createTemp('copy-');
            },
          ),
        ),
      );
      await tester.pump();

      await press(tester, find.byKey(const Key('legacy-start-new')));
      await settleUntil(
        tester,
        find.text(l.alkionLegacyProfileStartConfirmTitle),
      );
      fits('$locale start confirmation');
      await _tapDialogAction(tester, l.commonCancel);
      await settleReal(tester, ticks: 5);

      await tester.enterText(
        find.byKey(const Key('legacy-backup-path')),
        older.path,
      );
      await press(tester, find.byKey(const Key('legacy-restore')));
      await settleUntil(tester, find.text(l.alkionLegacyProfileBackupTooOld));
      fits('$locale older-backup line');

      await tester.enterText(
        find.byKey(const Key('legacy-backup-path')),
        current.path,
      );
      await press(tester, find.byKey(const Key('legacy-restore')));
      await settleUntil(
        tester,
        find.text(l.alkionLegacyProfileRestoreConfirmTitle),
      );
      fits('$locale restore confirmation');
      await _tapDialogAction(tester, l.commonCancel);
      await settleReal(tester, ticks: 5);

      await press(tester, find.byKey(const Key('legacy-save-copy')));
      await tester.pump();
      expect(find.byKey(const Key('legacy-progress')), findsOneWidget);
      fits('$locale progress row');
      gate.complete();
      await settleUntil(tester, find.text(l.alkionLegacyProfileCopySavedTitle));
      fits('$locale copy saved');
      await _tapDialogAction(tester, l.commonOk);
      await settleReal(tester, ticks: 5);

      await tester.pumpWidget(
        KeyedSubtree(
          key: UniqueKey(),
          child: AlkionLegacyProfileApp(
            supportRoot: root,
            relaunch: () async => fail('$locale: nothing relaunches'),
            present: (_) => fail('$locale: nothing replaces the screen'),
            documents: FakeDocuments(provider)..cancelSave = true,
            copyDirectory: () => staging.createTemp('copy-'),
          ),
        ),
      );
      await press(tester, find.byKey(const Key('legacy-save-copy')));
      await settleUntil(
        tester,
        find.text(l.alkionLegacyProfileCopyCancelledTitle),
      );
      fits('$locale copy not saved');
      await _tapDialogAction(tester, l.commonOk);
      await settleReal(tester, ticks: 5);
    }
    tester.platformDispatcher.clearLocalesTestValue();
    await tester.pumpWidget(const SizedBox());
  });
}
