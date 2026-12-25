import 'dart:convert';
import 'dart:io';

import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/main.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/recovery_host.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/notification_action.dart';
import 'package:alkion/session/notification_background.dart';
import 'package:alkion/session/notification_envelope.dart'
    show notificationJournalDirectory;
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart' show supersetsVersion;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../../tool/alkion_verify_backup.dart';
import '../../support/finished_catalog_workout.dart';
import '../../support/link_free_temp.dart';
import '../../support/recording_notification.dart';
import '../../support/synthetic_catalog.dart';

import '../../support/backup_proof.dart' as proof;

Matcher storeCategory(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

Matcher selectionCategory(String category) => throwsA(
  isA<GenerationSelectionException>().having(
    (e) => e.category,
    'category',
    category,
  ),
);

FileSystemException diskFull() => const FileSystemException(
  'No space left on device',
  'injected',
  OSError('No space left on device', 28),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await linkFreeTemp('alkion-recovery-test-');
  });
  tearDown(() => temp.delete(recursive: true));

  Future<Directory> seeded([String name = 'case']) async {
    final root = await Directory(p.join(temp.path, name)).create();
    final store = await proof.openStore(root);
    try {
      await proof.seedBeforeBackup(store);
    } finally {
      await store.close();
    }
    return root;
  }

  Future<Directory> destination() =>
      Directory(p.join(temp.path, 'dest')).create();

  Future<BackupReceipt> backupOf(Directory root) async {
    final store = await proof.openStore(root);
    try {
      return await createBackup(store, await destination());
    } finally {
      await store.close();
    }
  }

  Future<CoveredState> coveredAt(Directory root) async {
    final store = await proof.openStore(root);
    try {
      return await proof.coveredOf(store);
    } finally {
      await store.close();
    }
  }

  test(
    'backup includes a WAL-only commit, publishes once and verifies on a receiving copy',
    () async {
      final root = await seeded();
      final store = await proof.openStore(root);
      late BackupReceipt receipt;
      late CoveredState committed;
      try {
        await proof.bodyweight(
          store,
          'op-wal',
          'bw-wal',
          LocalActionKind.bodyweightRecord,
          0,
          '72.500000000000000001',
        );
        expect(File('${store.path}-wal').lengthSync(), greaterThan(0));
        committed = await proof.coveredOf(store);
        receipt = await createBackup(store, await destination());
      } finally {
        await store.close();
      }
      final names = Directory(
        p.join(temp.path, 'dest'),
      ).listSync().map((e) => p.basename(e.path)).toList();
      expect(names, [p.basename(receipt.path)]);
      final receiving = await Directory(
        p.join(temp.path, 'receiving'),
      ).create();
      final copy = await File(
        receipt.path,
      ).copy(p.join(receiving.path, 'copy$backupExtension'));
      final verified = await verifyBackupFile(copy, workDirectory: temp);
      expect(verified.containerSha256, receipt.verified.containerSha256);
      expect(verified.facts.state.digest(), committed.digest());
      expect(
        verified.facts.state.tables['bodyweight_logs']!.map((r) => r['id']),
        contains('bw-wal'),
      );
      expect(verified.manifest['format'], backupFormat);
      expect(verified.manifest['version'], backupVersion);
      expect(
        (verified.manifest['boundary'] as Map)['committed_wal_content'],
        'included',
      );
      expect(
        (verified.manifest['exclusions'] as Map).keys,
        containsAll([
          'credentials',
          'installation_identity',
          'sqlite_sidecars',
        ]),
      );
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );

  test('backup accepts a temporary consumed at publication', () async {
    final root = await seeded();
    final store = await proof.openStore(root);
    final dest = await destination();
    late BackupReceipt receipt;
    try {
      receipt = await createBackup(
        store,
        dest,
        checkpoint: (phase) async {
          if (phase == 'backup-published') {
            // Linux link retains the temporary. Removing that owned name here
            // reproduces Android's consumed-source state before caller cleanup.
            for (final file in dest.listSync().whereType<File>()) {
              if (p.basename(file.path).contains('.partial-')) {
                await file.delete();
              }
            }
          }
        },
      );
    } finally {
      await store.close();
    }
    expect(dest.listSync().map((e) => e.path), [receipt.path]);
    expect(
      (await verifyBackupFile(
        File(receipt.path),
        workDirectory: temp,
      )).containerSha256,
      receipt.verified.containerSha256,
    );
  });

  for (final cut in ['backup-before-publish', 'backup-published']) {
    test(
      'backup interruption at $cut preserves source and any final',
      () async {
        final root = await seeded();
        final before = await coveredAt(root);
        final store = await proof.openStore(root);
        final dest = await destination();
        try {
          await expectLater(
            createBackup(
              store,
              dest,
              checkpoint: (phase) async {
                if (phase == cut) throw StateError('publication cut');
              },
            ),
            throwsStateError,
          );
        } finally {
          await store.close();
        }
        final files = dest.listSync();
        if (cut == 'backup-before-publish') {
          expect(files, isEmpty);
        } else {
          expect(files, hasLength(1));
          final verified = await verifyBackupFile(
            files.single as File,
            workDirectory: temp,
          );
          expect(verified.facts.state.digest(), before.digest());
        }
        expect((await coveredAt(root)).digest(), before.digest());
      },
    );
  }

  test('supersets and drop sets A2, A5: a backup keeps both, passes the host '
      'verification, and restores fresh and over the same profile without '
      'newer work', () async {
    final root = await Directory(p.join(temp.path, 'supersets')).create();
    var store = await proof.openStore(root);
    final BackupReceipt receipt;
    Future<List<Object?>> stored(LocalStore of) async => [
      await of.getAll(
        'SELECT id,superset_id,target_drops FROM day_template_items ORDER BY id',
      ),
      await of.getAll(
        'SELECT id,superset_id,catalog_set_bytes FROM sets ORDER BY id',
      ),
      [
        for (final set in await SessionRepository.local(of).setsForSession('w'))
          [
            for (final drop in set.catalog!.drops)
              [drop['reported_load']!.raw, drop['repetitions']!.raw],
          ],
      ],
    ];
    final List<Object?> kept;
    try {
      final bundle = syntheticCatalogBundle();
      final pair = [
        for (final key in [
          SyntheticVariant.curl,
          SyntheticVariant.standingPress,
        ])
          await seedCatalogExercise(store, bundle, key),
      ];
      await DayTemplateRepository.local(store).saveDay(
        draft: DayDraft(
          name: 'Synthetic day',
          slots: [
            for (final owned in pair)
              SlotDraft(
                exerciseId: owned.exercise.id,
                catalog: owned.selection,
                supersetId: 'x',
                targetDrops: 2,
              ),
          ],
        ),
      );
      await finishCatalogWorkout(
        store,
        'w',
        DateTime(2026, 12, 7),
        [for (final owned in pair) (owned, '60', '8', false)],
        drops: const {
          1: [('47.50', '8'), ('37.5', '7')],
        },
        supersets: {for (final owned in pair) owned.exercise.id: 'x'},
      );
      receipt = await createBackup(store, await destination());
      kept = await stored(store);
      expect(kept.last, [
        <Object?>[],
        [
          ['47.50', '8'],
          ['37.5', '7'],
        ],
      ]);
    } finally {
      await store.close();
    }
    final report = await verifyReceivedBackup(
      input: receipt.path,
      output: p.join(temp.path, 'host'),
    );
    expect(report['in_app_restore'], 'restorable here');
    expect((report['schema'] as Map)['user_version'], supersetsVersion);

    for (final target in [
      await Directory(p.join(temp.path, 'supersets-fresh')).create(),
      root,
    ]) {
      final outcome = await RestoreService(
        proof.supportRootOf(target),
        workDirectory: temp,
      ).restore(File(receipt.path));
      if (target == root) {
        expect(outcome.reconciliation['newer_work'], 'none');
      }
      store = await proof.openStore(target);
      try {
        expect(await stored(store), kept);
      } finally {
        await store.close();
      }
    }
  }, timeout: const Timeout(Duration(seconds: 120)));

  test(
    'injected disk-full while writing publishes nothing and keeps the source',
    () async {
      final root = await seeded();
      final before = await coveredAt(root);
      final store = await proof.openStore(root);
      try {
        await expectLater(
          createBackup(
            store,
            await destination(),
            checkpoint: (phase) async {
              if (phase == 'backup-partial-written') throw diskFull();
            },
          ),
          throwsA(isA<FileSystemException>()),
        );
      } finally {
        await store.close();
      }
      expect(Directory(p.join(temp.path, 'dest')).listSync(), isEmpty);
      expect((await coveredAt(root)).digest(), before.digest());
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );

  test(
    'injected disk-full while staging keeps the current generation writable and the staging retained',
    () async {
      final root = await seeded();
      final receipt = await backupOf(root);
      final before = await coveredAt(root);
      await expectLater(
        RestoreService(
          proof.supportRootOf(root),
          workDirectory: temp,
          checkpoint: (phase) async {
            if (phase == 'restore-staged-bytes') throw diskFull();
          },
        ).restore(File(receipt.path)),
        throwsA(isA<FileSystemException>()),
      );
      expect((await coveredAt(root)).digest(), before.digest());
      final directory = await proof.profileDirectoryOf(root);
      final staged = Directory(
        p.join(directory, generationsDirectoryName),
      ).listSync();
      expect(staged, hasLength(1));
      expect(
        File(p.join(staged.single.path, generationDatabaseName)).existsSync(),
        isTrue,
      );
      expect(
        File(p.join(staged.single.path, restoreIntentName)).existsSync(),
        isFalse,
      );
      final store = await proof.openStore(root);
      try {
        await proof.bodyweight(
          store,
          'op-after-failure',
          'bw-after-failure',
          LocalActionKind.bodyweightRecord,
          0,
          '70.00',
        );
      } finally {
        await store.close();
      }
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );

  test(
    'held, closed and stale handles and an old +30s action are refused after restore',
    () async {
      final root = await seeded();
      final support = proof.supportRootOf(root);
      final start = OperationInstant.now().text;
      var store = await proof.openStore(root);
      final profileId = store.profileId;
      final oldGeneration = store.token.generation;
      await store.writeTransaction((tx) async {
        await tx.putLocalState(
          LocalStateKind.draft,
          'active',
          localBytes({'draftId': 'd1', 'restStart': start, 'restTotal': 600}),
          expectedRevision: 1,
        );
        await tx.putLocalState(
          LocalStateKind.timer,
          'active',
          localBytes({'draftId': 'd1', 'restStart': start, 'restTotal': 600}),
          expectedRevision: 1,
        );
      });
      final firstAction = (await issueNotificationAction(store))!;
      expect(await consumeNotificationAction(store, firstAction), isNotNull);
      final oldAction = (await issueNotificationAction(store))!;
      await store.close();
      final receipt = await backupOf(root);
      store = await proof.openStore(root);
      final service = RestoreService(support, workDirectory: temp);
      await expectLater(
        service.restore(File(receipt.path)),
        storeCategory('profile_in_use'),
      );
      await store.close();
      final outcome = await service.restore(File(receipt.path));
      await expectLater(
        store.writeTransaction((tx) async {}),
        storeCategory('recovery_required'),
      );
      final current = await proof.openStore(root);
      final CoveredState before;
      try {
        expect(current.token.generation, outcome.selectedGeneration);
        expect(outcome.selectedGeneration, greaterThan(oldGeneration));
        await expectLater(
          current.writeTransaction(
            (tx) async {},
            expected: StoreToken(profileId, oldGeneration),
          ),
          storeCategory('stale_generation'),
        );
        before = await proof.coveredOf(current);
        expect(await consumeNotificationAction(current, oldAction), isNull);
        expect((await proof.coveredOf(current)).digest(), before.digest());
      } finally {
        await current.close();
      }
      expect((await coveredAt(root)).digest(), before.digest());
      // Restored local state was adopted into the selected generation.
      final owner = await proof.openStore(root);
      try {
        final refreshed = (await issueNotificationAction(owner))!;
        expect(await consumeNotificationAction(owner, refreshed), isNotNull);
      } finally {
        await owner.close();
      }
      final timer = (await coveredAt(root)).tables['local_state']!.firstWhere(
        (r) => r['state_kind'] == 'timer' && r['state_key'] == 'active',
      );
      final payload = jsonDecode(
        utf8.decode(
          base64.decode(
            (timer['payload_bytes'] as Map)['blob_base64'] as String,
          ),
        ),
      );
      expect(payload['restTotal'], 660);
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );

  test(
    'an interrupted selection refuses every opener until it is explicitly completed',
    () async {
      final root = await seeded();
      final receipt = await backupOf(root);
      var store = await proof.openStore(root);
      try {
        await proof.postBackupWork(store);
      } finally {
        await store.close();
      }
      final previous = await coveredAt(root);
      final support = proof.supportRootOf(root);
      await expectLater(
        RestoreService(
          support,
          workDirectory: temp,
          checkpoint: (phase) async {
            if (phase == 'restore-intent') throw StateError('interrupted');
          },
        ).restore(File(receipt.path)),
        throwsStateError,
      );
      await expectLater(
        proof.openStore(root),
        selectionCategory('restore_interrupted'),
      );
      final service = RestoreService(support, workDirectory: temp);
      final pending = await service.pending();
      expect(pending, hasLength(1));
      final outcome = await service.complete(pending.single.restoreId);
      store = await proof.openStore(root);
      try {
        final restored = await proof.coveredOf(store);
        expect(
          proof.restoreViolations(
            backup: receipt.verified.facts.state,
            previous: previous,
            restored: restored,
            intent: outcome.intent,
          ),
          isEmpty,
        );
        final reviews = RestoreReviews(store);
        final open = await reviews.pending();
        expect(open, isNotEmpty);
        expect((await reviews.transportGate())['transport'], 'blocked');
        for (final review in open) {
          await reviews.keep(review['review_id'] as String);
        }
        await expectLater(
          reviews.keep(open.first['review_id'] as String),
          storeCategory('review_already_decided'),
        );
        expect(
          (await reviews.transportGate())['transport'],
          'no_restore_review_blocking',
        );
        expect(await reviews.history(), hasLength(1));
      } finally {
        await store.close();
      }
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );

  test(
    'abandoning after the fence keeps the previous generation exact and writable',
    () async {
      final root = await seeded();
      final receipt = await backupOf(root);
      final previous = await coveredAt(root);
      final support = proof.supportRootOf(root);
      await expectLater(
        RestoreService(
          support,
          workDirectory: temp,
          checkpoint: (phase) async {
            if (phase == 'restore-fenced') throw StateError('interrupted');
          },
        ).restore(File(receipt.path)),
        throwsStateError,
      );
      final service = RestoreService(support, workDirectory: temp);
      final id = (await service.pending()).single.restoreId;
      await service.abandon(id);
      await expectLater(
        service.complete(id),
        storeCategory('restore_not_pending'),
      );
      final kept = await coveredAt(root);
      const excluded = {'profile_state', 'restore_journal'};
      expect(
        kept.digest(excluding: excluded),
        previous.digest(excluding: excluded),
      );
      expect(kept.tables['restore_journal']!.single['entry_id'], 'abandoned');
      final directory = await proof.profileDirectoryOf(root);
      expect(File(generationDatabasePath(directory, id)).existsSync(), isTrue);
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );

  test(
    'unknown newer work of an unreadable previous generation is an undecided review that gates transport',
    () async {
      final root = await seeded();
      final receipt = await backupOf(root);
      final directory = await proof.profileDirectoryOf(root);
      final main = File(p.join(directory, generationDatabaseName));
      main.writeAsBytesSync(
        main.readAsBytesSync()..fillRange(0, 100, 0),
        flush: true,
      );
      final damaged = main.readAsBytesSync();
      final outcome = await RestoreService(
        proof.supportRootOf(root),
        workDirectory: temp,
      ).restore(File(receipt.path));
      expect(outcome.previousState, 'unreadable');
      expect(main.readAsBytesSync(), damaged);
      final store = await proof.openStore(root);
      try {
        final reviews = RestoreReviews(store);
        final pending = await reviews.pending();
        expect(pending, hasLength(1));
        final evidence = pending.single['evidence'] as Map;
        expect(evidence['disposition'], unknownNewerWork);
        expect((evidence['previous'] as Map)['state'], 'unreadable');
        expect((await reviews.transportGate())['transport'], 'blocked');
        await reviews.keep(pending.single['review_id'] as String);
        expect(
          (await reviews.transportGate())['transport'],
          'no_restore_review_blocking',
        );
        expect(await reviews.pending(), isEmpty);
      } finally {
        await store.close();
      }
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );

  test(
    'invalid or missing selected generations are refused, never recreated empty',
    () async {
      final root = await seeded();
      final directory = await proof.profileDirectoryOf(root);
      List<String> listing() =>
          Directory(directory)
              .listSync(recursive: true)
              .map((e) => p.relative(e.path, from: directory))
              .toList()
            ..sort();
      final selection = File(p.join(directory, selectionFileName));
      await selection.writeAsString('{"format":', flush: true);
      final before = listing();
      await expectLater(
        proof.openStore(root),
        selectionCategory('selected_generation_invalid'),
      );
      expect(listing(), before);
      await selection.writeAsString(
        jsonEncode({
          'format': selectionFormat,
          'version': 1,
          'restore_id': 'rs-0123456789abcdef0123456789abcdef',
        }),
        flush: true,
      );
      final missing = listing();
      await expectLater(
        proof.openStore(root),
        selectionCategory('selected_generation_missing'),
      );
      expect(listing(), missing);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  group('notification intent journal', () {
    Map<String, List<int>> journalBytes(Directory directory) => {
      for (final entity in directory.listSync())
        if (entity is File) p.basename(entity.path): entity.readAsBytesSync(),
    };

    Future<NotificationBackgroundOutcome> tapAdd(
      Directory journal,
      String? payload, {
      required bool wake,
    }) => deliverNotificationResponse(
      NotificationResponse(
        notificationResponseType:
            NotificationResponseType.selectedNotificationAction,
        id: 4101,
        actionId: AlkionIdentity.addRestAction,
        payload: payload,
      ),
      background: NotificationBackground(
        journalDirectory: () async => journal,
        wakeOwner: wake ? wakeNotificationOwner : () => false,
        render: (_) async {},
        exact: () async => true,
      ),
    );

    test(
      'A23 a flush drains before backup, so the backup holds the applied rest '
      'and no journal; after a restore old-generation entries are refused '
      'and removed',
      () async {
        final support = Directory(
          p.join(temp.path, 'live', AlkionIdentity.applicationId),
        );
        final journal = notificationJournalDirectory(support);
        final notifier = RecordingNotification();
        var runtime = await AlkionRuntime.open(
          support,
          notifications: notifier,
        );
        final controllers = <ActiveSessionController>[];
        try {
          final c = ActiveSessionController(
            draftStore: runtime.sessions.draftStore,
          );
          controllers.add(c);
          c.seedEmpty(name: 'Synthetic workout', focus: '');
          c.startRest(600);
          runtime.sessions.register(c);
          await runtime.flushPersistence();
          // A tap whose wake-up never arrived waits in the journal.
          expect(
            await tapAdd(journal, notifier.payload, wake: false),
            NotificationBackgroundOutcome.rendered,
          );
          final dest = await destination();
          final host = RuntimeRecoveryHost(
            runtime,
            relaunch: () async {},
            backupDirectory: () async => dest,
          );
          final receipt = await host.createBackup();
          expect(c.restTotal, 630);
          expect(journalBytes(journal), isEmpty);
          expect(
            dest.listSync().map((e) => p.basename(e.path)),
            [p.basename(receipt.path)],
            reason: 'the backup is one file; the journal is not in it',
          );
          final schema = runtime.store.schema;
          final stale = notifier.payload;
          await runtime.close();
          // A tap after close, on the old generation's token.
          expect(
            await tapAdd(journal, stale, wake: true),
            NotificationBackgroundOutcome.rendered,
          );
          expect(journalBytes(journal), hasLength(1));
          await RestoreService(
            support,
            schema: schema,
            workDirectory: temp,
          ).restore(File(receipt.path));
          runtime = await AlkionRuntime.open(
            support,
            notifications: RecordingNotification(),
          );
          await runtime.sessions.notificationWorkIdle();
          final owner = runtime.sessions.active!;
          controllers.add(owner);
          expect(owner.restTotal, 630, reason: 'the backup held the +30s');
          expect(journalBytes(journal), isEmpty);
          final timer = await runtime.store.readTransaction(
            (tx) => tx.localState(LocalStateKind.timer, 'active'),
          );
          expect(
            jsonDecode(
              utf8.decode((timer!['payload_bytes'] as List).cast<int>()),
            )['restTotal'],
            630,
            reason: 'the refused old-generation tap wrote nothing',
          );
        } finally {
          if (runtime.store.admission != StoreAdmission.closed) {
            await runtime.close();
          }
          for (final c in controllers) {
            c.dispose();
          }
        }
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test('a populated journal changes neither the fresh-start nor the restore '
        'inventory checks, and they leave its bytes alone', () async {
      Directory populated(String name) {
        final support = proof.supportRootOf(Directory(p.join(temp.path, name)));
        final journal = notificationJournalDirectory(support)
          ..createSync(recursive: true);
        File(
          p.join(journal.path, '1-00000000-0000-4000-8000-000000000001.json'),
        ).writeAsStringSync('{"synthetic":"intent"}');
        File(
          p.join(journal.path, '2-x.json.partial'),
        ).writeAsBytesSync([0, 1, 2]);
        return support;
      }

      // Fresh start: no profile, only a sibling journal.
      final fresh = populated('fresh');
      final freshJournal = notificationJournalDirectory(fresh);
      final before = journalBytes(freshJournal);
      final state = (await RestoreService(fresh).freshState())!;
      expect(state.canStartLocal, isTrue);
      expect(state.pending, isNull);
      final profile = await AlkionProfile.open(supportRoot: fresh);
      expect(profile.profileId, isNotEmpty);
      expect(await RestoreService(fresh).freshState(), isNull);
      expect(journalBytes(freshJournal), before);

      // First-start restore into a target that holds only a journal.
      final source = await seeded('source');
      final receipt = await backupOf(source);
      final target = populated('target');
      final targetJournal = notificationJournalDirectory(target);
      final kept = journalBytes(targetJournal);
      expect(
        (await RestoreService(target).freshState())!.canStartLocal,
        isTrue,
      );
      final outcome = await RestoreService(
        target,
        workDirectory: temp,
      ).restore(File(receipt.path));
      expect(outcome.selectedGeneration, greaterThan(0));
      expect(await RestoreService(target).freshState(), isNull);
      expect(journalBytes(targetJournal), kept);

      // Replacing restore over an existing profile with a journal.
      final existingJournal = notificationJournalDirectory(
        proof.supportRootOf(source),
      )..createSync(recursive: true);
      File(
        p.join(existingJournal.path, 'unrelated.json'),
      ).writeAsStringSync('kept');
      final existing = journalBytes(existingJournal);
      await RestoreService(
        proof.supportRootOf(source),
        workDirectory: temp,
      ).restore(File(receipt.path));
      expect(journalBytes(existingJournal), existing);
    }, timeout: const Timeout(Duration(seconds: 120)));
  });
}
