import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show IsolateNameServer;

import 'package:alkion/files/document_access.dart';
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/identity/entry_journal.dart';
import 'package:alkion/main.dart';
import 'package:alkion/recovery/profile_move_aside.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/notification_background.dart';
import 'package:alkion/session/notification_envelope.dart';
import 'package:alkion/session/notification_journal.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart' show currentSchemaVersion;
import 'package:alkion/ui/alkion_recovery/first_start_screen.dart';
import 'package:alkion/ui/alkion_recovery/legacy_profile_screen.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/backup_proof.dart' as proof;
import '../../support/link_free_temp.dart';
import '../../support/move_aside_fixtures.dart';
import '../../support/recording_notification.dart';

// Spec D3 Start new, D9 Save a copy (plan T4; acceptance S9, S13, S16) on
// real files in disposable temporary roots.

final _appId = AlkionIdentity.applicationId;

/// Which originals a Start new moves.
enum _Layout { both, rootOnly, preparationOnly }

/// Reads back a ustar archive: entry name (directories with no trailing
/// slash) to SHA-256 of its bytes, or 'directory'. Checks every header's
/// magic and checksum, and that nothing but files and directories appears.
Map<String, String> readTar(Uint8List bytes, {List<String>? longNames}) {
  final entries = <String, String>{};
  var offset = 0;
  while (offset + 512 <= bytes.length) {
    final header = bytes.sublist(offset, offset + 512);
    if (header.every((b) => b == 0)) break;
    String field(int start, int length) {
      final raw = header.sublist(start, start + length);
      final end = raw.indexOf(0);
      return utf8.decode(end < 0 ? raw : raw.sublist(0, end));
    }

    expect(field(257, 6), 'ustar');
    final checksum = Uint8List.fromList(header)..fillRange(148, 156, 0x20);
    expect(
      checksum.fold<int>(0, (sum, b) => sum + b),
      int.parse(field(148, 8).trim(), radix: 8),
    );
    final prefix = field(345, 155);
    final name = prefix.isEmpty ? field(0, 100) : '$prefix/${field(0, 100)}';
    if (prefix.isNotEmpty) longNames?.add(name);
    final size = int.parse(field(124, 12), radix: 8);
    offset += 512;
    final key = name.endsWith('/') ? name.substring(0, name.length - 1) : name;
    switch (header[156]) {
      case 0x35:
        expect(size, 0);
        entries[key] = 'directory';
      case 0x30:
        entries[key] = sha256
            .convert(bytes.sublist(offset, offset + size))
            .toString();
        offset += (size + 511) ~/ 512 * 512;
      default:
        fail('unexpected tar entry type ${header[156]} for $name');
    }
  }
  expect(bytes.length % 512, 0);
  return entries;
}

/// [tree] of [directory] as archive entries under [name].
Map<String, String> archived(String name, Map<String, String> tree) => {
  name: 'directory',
  for (final MapEntry(:key, :value) in tree.entries)
    '$name/${p.posix.joinAll(p.split(key))}': value,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    // The crash child refuses any root outside an `alkion-move-aside-` temp.
    temp = await linkFreeTemp('alkion-move-aside-');
  });
  tearDown(() => temp.delete(recursive: true));

  Directory caseRoot(String name) =>
      Directory(p.join(temp.path, name))..createSync();

  String preserved(Directory root, String stamp) =>
      preservedRootPath(root.path, stamp);
  String preservedPreparation(Directory root, String stamp) =>
      preservedPreparationPath(root.path, stamp);
  String preparation(Directory root) =>
      freshPreparationDirectory(root.path, _appId);

  /// [path] holds exactly [before], or is absent when [before] is null.
  void expectTree(String path, Map<String, String>? before, {String? reason}) {
    if (before == null) {
      expect(
        FileSystemEntity.typeSync(path, followLinks: false),
        FileSystemEntityType.notFound,
        reason: reason,
      );
    } else {
      expect(Directory(path).existsSync(), isTrue, reason: reason);
      expect(fileTree(path), before, reason: reason);
    }
  }

  /// The finished move: each original that existed preserved byte for byte,
  /// an empty new root, no intent, the journals where and as they were.
  void expectMoved(
    Directory root,
    MovedAside moved, {
    required Map<String, String>? rootBefore,
    Map<String, String>? preparationBefore,
    required Map<String, Map<String, String>> journals,
  }) {
    if (rootBefore != null) {
      expect(moved.root, preserved(root, moved.stamp));
      expectTree(moved.root!, rootBefore);
    } else {
      expect(moved.root, isNull);
      expectTree(preserved(root, moved.stamp), null);
    }
    if (preparationBefore != null) {
      expect(moved.preparation, preservedPreparation(root, moved.stamp));
      expectTree(moved.preparation!, preparationBefore);
    } else {
      expect(moved.preparation, isNull);
    }
    expect(root.listSync(), isEmpty);
    expect(Directory(preparation(root)).existsSync(), isFalse);
    final intent = preservedIntentPath(root.path);
    expect(File(intent).existsSync(), isFalse);
    expect(File('$intent.tmp').existsSync(), isFalse);
    expect(journalTrees(root), journals, reason: 'the journals never move');
    expect(siblingNames(root), {
      _appId,
      if (rootBefore != null) p.basename(preserved(root, moved.stamp)),
      if (preparationBefore != null)
        p.basename(preservedPreparation(root, moved.stamp)),
      for (final journal in siblingJournals(root)) p.basename(journal.path),
    });
  }

  group('S9: Start new moves the whole support root aside (spec D3)', () {
    test('the old root is preserved byte for byte; the new root is empty '
        'and accepted by AlkionProfile; the journals stay put', () async {
      final root = await legacyProfile(caseRoot('plain'));
      final before = fileTree(root.path);
      final journals = journalTrees(root);
      final old = (await AlkionProfile.existing(supportRoot: root))!;
      expect(before.keys, contains('local-profile.json'));
      expect(before.keys, contains('.identity.lock'));
      final profileDirectory = p.join('profiles', old.profileId);
      expect(before.keys, contains(p.join(profileDirectory, 'alkion.sqlite')));
      expect(
        before.keys,
        contains(p.join(profileDirectory, '.store-owner.lock')),
      );

      final moved = (await ProfileMoveAside(root).moveAside())!;
      expectMoved(root, moved, rootBefore: before, journals: journals);
      expect(
        RegExp(r'^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}$').hasMatch(moved.stamp),
        isTrue,
      );

      // The normal first start: a fresh, empty root.
      expect((await RestoreService(root).freshState())!.canStartLocal, isTrue);
      final profile = await AlkionProfile.open(supportRoot: root);
      expect(profile.profileId, isNot(old.profileId));
      expect(profile.installationId, isNot(old.installationId));
      final store = await openAlkionStore(profile);
      try {
        expect(
          (await store.get('PRAGMA user_version')).values.single,
          currentSchemaVersion,
        );
      } finally {
        await store.close();
      }
      expect(fileTree(moved.root!), before, reason: 'never touched again');
      expect(journalTrees(root), journals);
      expect(await ProfileMoveAside(root).resume(), isNull);
    });

    test(
      'a leftover first-start sign-in reservation no longer refuses Start '
      'new: its bytes are renamed inside the journal, never deleted',
      () async {
        final root = await legacyProfile(caseRoot('sign-in'));
        plantPendingEntry(root);
        final before = fileTree(root.path);
        final journalsBefore = journalTrees(root);
        final entryName = p.basename(EntryJournal(root).directory);
        final reservationBytes = File(
          p.join(EntryJournal(root).directory, 'pending', 'reservation.json'),
        ).readAsStringSync();

        final moved = (await ProfileMoveAside(root).moveAside())!;

        expect(moved.root, preserved(root, moved.stamp));
        expectTree(moved.root!, before);
        expect(root.listSync(), isEmpty);
        expect(
          await EntryJournal(root).read(),
          isNull,
          reason: 'nothing pending',
        );
        final retained = p.join(
          EntryJournal(root).directory,
          'retained-$plantedEntryId',
        );
        expect(
          File(p.join(retained, 'reservation.json')).readAsStringSync(),
          reservationBytes,
        );
        // Only that rename differs; the other journals and files are as before.
        final expected = {
          for (final entry in journalsBefore[entryName]!.entries)
            if (entry.key == 'pending')
              'retained-$plantedEntryId': entry.value
            else if (entry.key.startsWith('pending${p.separator}'))
              'retained-$plantedEntryId${entry.key.substring(7)}': entry.value
            else
              entry.key: entry.value,
        };
        expect(journalTrees(root)[entryName], expected);
        expect(
          journalTrees(root)[p.basename(
            notificationJournalDirectory(root).path,
          )],
          journalsBefore[p.basename(notificationJournalDirectory(root).path)],
        );
        expect(await ProfileMoveAside(root).resume(), isNull);
      },
    );

    test(
      'the new root receives a first-start fresh restore (spec D4)',
      () async {
        final root = await legacyProfile(caseRoot('restore'));
        final before = fileTree(root.path);
        final receipt = await currentBackup(temp, 'v8-source');
        final moved = (await ProfileMoveAside(root).moveAside())!;
        final outcome = await RestoreService(
          root,
          workDirectory: temp,
        ).restore(File(receipt.path));
        expect(outcome.mode, RestoreMode.fresh);
        final restored = (await AlkionProfile.existing(supportRoot: root))!;
        expect(restored.profileId, receipt.verified.profileId);
        final store = await openAlkionStore(restored);
        try {
          expect(store.profileId, receipt.verified.profileId);
        } finally {
          await store.close();
        }
        expect(
          fileTree(moved.root!),
          before,
          reason: 'the old profile is kept',
        );
      },
    );

    test('a leftover older-build fresh preparation moves aside under the '
        "root's stamp; the next start is an ordinary first start", () async {
      final root = await olderFreshPreparation(temp, 'older-fresh');
      seedSiblingJournals(root);
      final rootBefore = fileTree(root.path);
      final preparationBefore = fileTree(preparation(root));
      expect(preparationBefore.keys, contains('preparation.json'));
      final journals = journalTrees(root);
      final moved = (await ProfileMoveAside(root).moveAside())!;
      expectMoved(
        root,
        moved,
        rootBefore: rootBefore,
        preparationBefore: preparationBefore,
        journals: journals,
      );
      expect((await RestoreService(root).freshState())!.canStartLocal, isTrue);
      final presented = <Widget>[];
      await launchAlkion(root, present: presented.add);
      expect(presented.single, isA<AlkionFirstStartApp>());
      expect(root.listSync(), isEmpty, reason: 'first start creates nothing');
    });

    test('nothing to move: no intent and no root is an ordinary first '
        'start; nothing is created', () async {
      final root = Directory(p.join(caseRoot('empty').path, _appId));
      expect(await ProfileMoveAside(root).resume(), isNull);
      expect(await ProfileMoveAside(root).moveAside(), isNull);
      expect(root.parent.listSync(), isEmpty);
    });
  });

  /// Where an interrupted move stands after [cut], before any resume. A
  /// null tree is an original that never existed.
  void expectStoppedAt(
    String cut,
    Directory root, {
    required Map<String, String>? rootBefore,
    required Map<String, String>? preparationBefore,
  }) {
    final intent = preservedIntentPath(root.path);
    final targets = root.parent
        .listSync()
        .map((e) => p.basename(e.path))
        .where((name) => name.startsWith('.$_appId-preserved-2'))
        .toList();
    final moving = [rootBefore, preparationBefore].nonNulls.length;
    switch (cut) {
      case 'move-aside-intent-written':
        expect(File('$intent.tmp').existsSync(), isTrue);
        expect(File(intent).existsSync(), isFalse);
        expect(targets, isEmpty);
        expectTree(root.path, rootBefore);
        expectTree(preparation(root), preparationBefore);
      case 'move-aside-intent':
        expect(File(intent).existsSync(), isTrue);
        expect(targets, isEmpty);
        expectTree(root.path, rootBefore);
        expectTree(preparation(root), preparationBefore);
      case 'move-aside-root-moved':
        expect(rootBefore, isNotNull, reason: 'reached only with a root');
        expect(File(intent).existsSync(), isTrue);
        expect(root.existsSync(), isFalse);
        expect(targets, hasLength(1));
        expectTree(p.join(root.parent.path, targets.single), rootBefore);
        expectTree(preparation(root), preparationBefore);
      case 'move-aside-moved':
        expect(File(intent).existsSync(), isTrue);
        expect(root.existsSync(), isFalse);
        expect(Directory(preparation(root)).existsSync(), isFalse);
        expect(targets, hasLength(moving));
      case 'move-aside-root-created':
        expect(File(intent).existsSync(), isTrue);
        expect(root.listSync(), isEmpty);
        expect(targets, hasLength(moving));
      default:
        fail('unknown cut $cut');
    }
  }

  /// One layout of the moves D3 makes: (root, its tree or null, the
  /// preparation's tree or null, the journals). Every layout carries both
  /// sibling journals.
  Future<
    (
      Directory,
      Map<String, String>?,
      Map<String, String>?,
      Map<String, Map<String, String>>,
    )
  >
  layoutFixture(_Layout layout, String name) async {
    final Directory root;
    switch (layout) {
      case _Layout.both:
        // A legacy root and a leftover preparation beside it: every move.
        root = await legacyProfile(caseRoot(name));
        seedSyntheticPreparation(root);
      case _Layout.rootOnly:
        root = await legacyProfile(caseRoot(name));
      case _Layout.preparationOnly:
        // An older build's first-start restore stopped after its
        // preparation, before any root byte: no root exists yet.
        root = await olderFreshPreparation(
          temp,
          name,
          cut: 'fresh-preparation',
        );
        seedSiblingJournals(root);
    }
    Map<String, String>? treeOf(String path) =>
        Directory(path).existsSync() ? fileTree(path) : null;
    final rootBefore = treeOf(root.path);
    final preparationBefore = treeOf(preparation(root));
    expect(rootBefore == null, layout == _Layout.preparationOnly);
    expect(preparationBefore == null, layout == _Layout.rootOnly);
    return (root, rootBefore, preparationBefore, journalTrees(root));
  }

  /// The boundaries a layout reaches: without a root nothing is renamed
  /// before the preparation.
  List<String> phasesOf(_Layout layout) => [
    for (final phase in moveAsidePhases)
      if (layout != _Layout.preparationOnly || phase != 'move-aside-root-moved')
        phase,
  ];

  group('S9: a fault at each step resumes to the same end state', () {
    for (final layout in _Layout.values) {
      for (final cut in phasesOf(layout)) {
        test(
          '${layout.name}: fault at $cut',
          () async {
            final (root, rootBefore, preparationBefore, journals) =
                await layoutFixture(layout, 'fault-${layout.name}-$cut');
            await expectLater(
              ProfileMoveAside(
                root,
                checkpoint: (phase) async {
                  if (phase == cut) throw StateError('injected at $cut');
                },
              ).moveAside(),
              throwsStateError,
            );
            expectStoppedAt(
              cut,
              root,
              rootBefore: rootBefore,
              preparationBefore: preparationBefore,
            );
            var moved = await ProfileMoveAside(root).resume();
            if (cut == 'move-aside-intent-written') {
              // Step 1 never completed: nothing moved and Start new starts
              // over.
              expect(moved, isNull);
              expectTree(root.path, rootBefore);
              expectTree(preparation(root), preparationBefore);
              moved = await ProfileMoveAside(root).moveAside();
            }
            expectMoved(
              root,
              moved!,
              rootBefore: rootBefore,
              preparationBefore: preparationBefore,
              journals: journals,
            );
            expect(await ProfileMoveAside(root).resume(), isNull);
          },
          timeout: const Timeout(Duration(minutes: 2)),
        );
      }
    }
  });

  group('S9: a process killed at each step resumes at the next launch', () {
    for (final layout in _Layout.values) {
      for (final cut in phasesOf(layout)) {
        test(
          '${layout.name}: killed at $cut',
          () async {
            final (root, rootBefore, preparationBefore, journals) =
                await layoutFixture(layout, 'kill-${layout.name}-$cut');
            // A second makefile, not --eval: the make of macOS (3.81) has none.
            final rule = File(p.join(temp.path, 'crash.mk'))
              ..writeAsStringSync(
                r'move-aside-crash:;$(DART) run test/support/profile_move_aside_crash.dart "$$MA_ROOT" "$$MA_CUT"'
                '\n',
              );
            final result = await Process.run(
              'make',
              [
                '--no-print-directory',
                '-C',
                Directory.current.path,
                '-f',
                'Makefile',
                '-f',
                rule.path,
                if (Platform.environment['ALKION_TEST_DART'] case final dart?)
                  'DART=$dart',
                'move-aside-crash',
              ],
              environment: {'MA_ROOT': root.path, 'MA_CUT': cut},
            ).timeout(const Duration(seconds: 90));
            // make maps the child's intentional exit 86 to its own failure 2.
            expect(result.exitCode, 2, reason: result.stderr.toString());
            expect(result.stdout.toString(), contains('move-aside-cut:$cut'));
            expectStoppedAt(
              cut,
              root,
              rootBefore: rootBefore,
              preparationBefore: preparationBefore,
            );

            // The next launch resumes before any profile is resolved.
            final presented = <Widget>[];
            await launchAlkion(root, present: presented.add);
            late final MovedAside moved;
            if (cut == 'move-aside-intent-written') {
              // Nothing moved: still refused, and Start new starts over from
              // step 1.
              expect(
                (presented.single as AlkionLegacyProfileApp).reason,
                layout == _Layout.preparationOnly
                    ? LegacyProfileReason.olderRestore
                    : LegacyProfileReason.olderData,
              );
              expectTree(root.path, rootBefore);
              expectTree(preparation(root), preparationBefore);
              moved = (await ProfileMoveAside(root).moveAside())!;
            } else {
              expect(presented.single, isA<AlkionFirstStartApp>());
              const suffix = '-fresh-restore';
              final name = siblingNames(
                root,
              ).firstWhere((n) => n.startsWith('.$_appId-preserved-2'));
              final rest = name.substring('.$_appId-preserved-'.length);
              final stamp = rest.endsWith(suffix)
                  ? rest.substring(0, rest.length - suffix.length)
                  : rest;
              moved = MovedAside(
                stamp: stamp,
                root: rootBefore == null ? null : preserved(root, stamp),
                preparation: preparationBefore == null
                    ? null
                    : preservedPreparation(root, stamp),
              );
            }
            expectMoved(
              root,
              moved,
              rootBefore: rootBefore,
              preparationBefore: preparationBefore,
              journals: journals,
            );
          },
          timeout: const Timeout(Duration(minutes: 3)),
        );
      }
    }
  });

  group('refusals change nothing', () {
    test(
      'a profile still owned elsewhere is refused as profile_in_use',
      () async {
        final caseDirectory = caseRoot('in-use');
        final store = await proof.openStore(caseDirectory);
        try {
          final root = proof.supportRootOf(caseDirectory);
          final before = fileTree(root.path);
          final names = siblingNames(root);
          await expectLater(
            ProfileMoveAside(root).moveAside(),
            refusedWith('profile_in_use'),
          );
          expect(fileTree(root.path), before);
          expect(siblingNames(root), names);
        } finally {
          await store.close();
        }
      },
    );

    test(
      'a malformed intent is kept and refuses launch; nothing moves',
      () async {
        final root = await legacyProfile(caseRoot('malformed'));
        final before = fileTree(root.path);
        final intent = File(preservedIntentPath(root.path))
          ..writeAsStringSync('{"format":"something-else"}');
        await expectLater(
          ProfileMoveAside(root).resume(),
          refusedWith(moveAsideIntentPreserved),
        );
        await expectLater(
          ProfileMoveAside(root).moveAside(),
          refusedWith(moveAsideIntentPreserved),
        );
        final presented = <Widget>[];
        await launchAlkion(root, present: presented.add);
        final failure = presented.single as AlkionPreflightApp;
        expect(
          (failure.error as StoreException).category,
          moveAsideIntentPreserved,
        );
        expect(intent.readAsStringSync(), '{"format":"something-else"}');
        expect(fileTree(root.path), before);
      },
    );

    test('an intent whose recorded root vanished is refused, not '
        'finished', () async {
      final root = Directory(p.join(caseRoot('vanished').path, _appId));
      const stamp = '20261130T101500Z-0123abcd';
      final intent = File(preservedIntentPath(root.path))
        ..writeAsStringSync(
          jsonEncode({
            'format': preservedIntentFormat,
            'application_id': _appId,
            'stamp': stamp,
            'target': '.$_appId-preserved-$stamp',
            'preparation_target': null,
            'created_at': '2026-11-30T10:15:00.000Z',
          }),
        );
      await expectLater(
        ProfileMoveAside(root).resume(),
        refusedWith(moveAsideIntentPreserved),
      );
      expect(intent.existsSync(), isTrue);
      expect(root.existsSync(), isFalse, reason: 'no root is invented');
    });
  });

  group('S13: notification taps for the old profile after Start new', () {
    setUp(() => IsolateNameServer.removePortNameMapping(notificationPortName));
    tearDown(
      () => IsolateNameServer.removePortNameMapping(notificationPortName),
    );

    test('are refused as foreign and removed from the journal; the new '
        'profile runs, and the journal never moved', () async {
      final caseDirectory = caseRoot('s13');
      final root = proof.supportRootOf(caseDirectory);
      // An old profile with a resting workout and its posted notification.
      final notifier = RecordingNotification();
      final first = await AlkionRuntime.open(root, notifications: notifier);
      final controller = ActiveSessionController(
        draftStore: first.sessions.draftStore,
      );
      late final String payload;
      try {
        controller.seedEmpty(name: 'Synthetic workout', focus: '');
        controller.startRest(600);
        first.sessions.register(controller);
        await first.flushPersistence();
        payload = notifier.payload!;
      } finally {
        await first.close();
        controller.dispose();
      }
      final old = (await AlkionProfile.existing(supportRoot: root))!;
      final legacy = await openAlkionStore(old);
      try {
        await writeLegacyMarker(legacy);
      } finally {
        await legacy.close();
      }
      final presented = <Widget>[];
      await launchAlkion(root, present: presented.add);
      expect(presented.single, isA<AlkionLegacyProfileApp>());

      final journal = notificationJournalDirectory(root);
      Future<NotificationBackgroundOutcome> tap() =>
          deliverNotificationResponse(
            NotificationResponse(
              notificationResponseType:
                  NotificationResponseType.selectedNotificationAction,
              id: 4101,
              actionId: AlkionIdentity.addRestAction,
              payload: payload,
            ),
            background: NotificationBackground(
              journalDirectory: () async => journal,
              wakeOwner: () => false,
              render: (_) async {},
              exact: () async => true,
            ),
          );
      // One tap while the refusal screen shows, one after Start new.
      expect(await tap(), NotificationBackgroundOutcome.rendered);
      final moved = (await ProfileMoveAside(root).moveAside())!;
      final preservedTree = fileTree(moved.root!);
      expect(await tap(), NotificationBackgroundOutcome.rendered);
      expect(await NotificationJournal(journal).read(), hasLength(2));
      expect(notificationJournalDirectory(root).path, journal.path);

      final runtime = await AlkionRuntime.open(
        root,
        notifications: RecordingNotification(),
      );
      try {
        expect(runtime.store.profileId, isNot(old.profileId));
        expect(
          await NotificationJournal(journal).read(),
          isEmpty,
          reason: 'both foreign intents were decided and deleted',
        );
        expect(runtime.sessions.active, isNull);
        expect(runtime.sessions.persistenceError, isNull);
        expect(runtime.persistenceFailure.value, isNull);
      } finally {
        await runtime.close();
      }
      expect(fileTree(moved.root!), preservedTree);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('Save a copy (spec D9)', () {
    test('a raw archive of every file of the profile, byte for byte; the '
        'profile is unchanged', () async {
      final root = await legacyProfile(caseRoot('copy'));
      final before = fileTree(root.path);
      final out = caseRoot('copy-out');
      final copy = await writeProfileCopy(
        supportRoot: root,
        into: out,
        now: DateTime.utc(2026, 11, 30, 10, 15, 7),
      );
      expect(copy.name, 'alkion-profile-copy-20261130T101507Z.tar');
      expect(copy.path, p.join(out.path, copy.name));
      final bytes = File(copy.path).readAsBytesSync();
      expect(copy.length, bytes.length);
      expect(copy.sha256, sha256.convert(bytes).toString());
      expect(readTar(bytes), archived(_appId, before));
      expect(out.listSync().map((e) => p.basename(e.path)), [copy.name]);
      expect(fileTree(root.path), before);
    });

    test('a leftover preparation is included, and long staging paths keep '
        'their full names', () async {
      final root = await olderFreshPreparation(temp, 'copy-older');
      final rootBefore = fileTree(root.path);
      final preparationBefore = fileTree(preparation(root));
      final copy = await writeProfileCopy(
        supportRoot: root,
        into: caseRoot('copy-older-out'),
      );
      final long = <String>[];
      expect(readTar(File(copy.path).readAsBytesSync(), longNames: long), {
        ...archived(_appId, rootBefore),
        ...archived(p.basename(preparation(root)), preparationBefore),
      });
      expect(long, isNotEmpty, reason: 'generation paths exceed 100 bytes');
    });

    test(
      'a link inside the profile is refused before anything is written',
      () async {
        final root = await legacyProfile(caseRoot('copy-link'));
        Link(
          p.join(root.path, 'synthetic-link'),
        ).createSync('local-profile.json');
        final out = caseRoot('copy-link-out');
        await expectLater(
          writeProfileCopy(supportRoot: root, into: out),
          throwsA(
            isA<DocumentException>().having(
              (e) => e.category,
              'category',
              'profile_copy_unsupported_entry',
            ),
          ),
        );
        expect(out.listSync(), isEmpty);
      },
    );

    test('a FIFO inside the profile is refused before anything is written, '
        'and never opened', () async {
      final root = await legacyProfile(caseRoot('copy-fifo'));
      final fifo = p.join(root.path, 'synthetic-fifo');
      final made = await Process.run('mkfifo', [fifo]);
      expect(made.exitCode, 0, reason: made.stderr.toString());
      expect(
        FileSystemEntity.typeSync(fifo, followLinks: false),
        FileSystemEntityType.pipe,
      );
      final out = caseRoot('copy-fifo-out');
      await expectLater(
        writeProfileCopy(supportRoot: root, into: out),
        throwsA(
          isA<DocumentException>().having(
            (e) => e.category,
            'category',
            'profile_copy_unsupported_entry',
          ),
        ),
      );
      expect(out.listSync(), isEmpty);
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('a socket inside the profile is refused before anything is '
        'written', () async {
      final root = await legacyProfile(caseRoot('copy-socket'));
      // Bound on a short path, of which macOS takes 104 bytes, then moved in.
      final short = caseRoot('x');
      final server = await ServerSocket.bind(
        InternetAddress(
          p.join(short.path, 's'),
          type: InternetAddressType.unix,
        ),
        0,
      );
      try {
        final path = p.join(short.renameSync(p.join(root.path, 'x')).path, 's');
        expect(
          FileSystemEntity.typeSync(path, followLinks: false),
          FileSystemEntityType.unixDomainSock,
        );
        final out = caseRoot('copy-socket-out');
        await expectLater(
          writeProfileCopy(supportRoot: root, into: out),
          throwsA(
            isA<DocumentException>().having(
              (e) => e.category,
              'category',
              'profile_copy_unsupported_entry',
            ),
          ),
        );
        expect(out.listSync(), isEmpty);
      } finally {
        await server.close();
      }
    });
  });
}
