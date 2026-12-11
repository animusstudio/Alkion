import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../support/backup_proof.dart' as proof;
import '../../support/bulk_store.dart';

// Storage footprint T6: backup creation, receiving verification and restore
// staging do their byte and covered-state work on worker isolates, so the UI
// isolate keeps dispatching input while a multi-MB backup is handled (the
// device check's 58.9 MB restore raised Android's "not responding" dialog).
// A periodic timer on the test's own isolate stands in for input dispatch:
// it must keep firing at least every 100 ms. Worker refusals must reach the
// caller as the same StoreException categories.

/// The longest the UI isolate may go without running a queued timer.
const _responsive = Duration(milliseconds: 100);

/// Synthetic bulk added to the profile: about 10 MB of snapshot, which the
/// UI isolate needed several hundred milliseconds for before T6.
const _bulkBytes = 8 * 1024 * 1024;

Matcher _category(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

/// A 5 ms periodic timer on this isolate that records the longest gap
/// between its ticks while it runs.
final class _Probe {
  final _clock = Stopwatch();
  Timer? _timer;
  var _last = Duration.zero;
  var longest = Duration.zero;

  bool get started => _timer != null;

  void start() {
    _clock.start();
    _last = _clock.elapsed;
    _timer = Timer.periodic(const Duration(milliseconds: 5), (_) => _tick());
  }

  void _tick() {
    final now = _clock.elapsed;
    if (now - _last > longest) longest = now - _last;
    _last = now;
  }

  Duration stop() {
    _timer?.cancel();
    _tick();
    return longest;
  }
}

/// An error holding a receive port, which cannot be sent between isolates.
final class _UnsendableFailure implements Exception {
  _UnsendableFailure(this.port);
  final RawReceivePort port;
}

Never _throwUnsendable() => throw _UnsendableFailure(RawReceivePort());

void _endWithoutResult() => Isolate.current.kill(priority: Isolate.immediate);

/// Data a worker reads through a holder its caller clears right after
/// starting it, as restore staging clears the previous rows.
final class _Holder {
  _Holder(this.data);
  List<int>? data;
}

Future<int?> _lengthOffUi(_Holder holder) =>
    runOffUiIsolate(() => holder.data?.length);

Future<Duration> _longestStall(Future<void> Function() work) async {
  final probe = _Probe()..start();
  try {
    await work();
  } finally {
    probe.stop();
  }
  return probe.longest;
}

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('alkion-off-ui-');
  });
  tearDown(() async {
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  /// A closed multi-MB profile under [name] and its published backup.
  Future<(Directory, LocalStore, BackupReceipt)> bulkProfile(
    String name,
  ) async {
    final caseRoot = Directory(p.join(temp.path, name));
    final store = await proof.openStore(caseRoot);
    await proof.seedBeforeBackup(store);
    await addSyntheticBulk(store, _bulkBytes);
    final out = await Directory(p.join(temp.path, '$name-out')).create();
    final receipt = await createBackup(store, out);
    expect(
      receipt.verified.databaseBytes.length,
      greaterThan(_bulkBytes),
      reason: 'a multi-MB snapshot',
    );
    return (caseRoot, store, receipt);
  }

  test('a worker copies what it captures before runOffUiIsolate returns, '
      'so its caller may release it before awaiting', () async {
    final holder = _Holder(List<int>.filled(4096, 7));
    final pending = _lengthOffUi(holder);
    holder.data = null;
    expect(
      await pending,
      4096,
      reason:
          'SDK spawn-copy assumption broken: Isolate.run no longer copies the '
          "computation's captures within the call (Isolate.spawn must copy its "
          'message before its first await). RestoreService._stage releases '
          'the previous rows right after starting the staging worker '
          '(_Previous.releaseRows) and relies on it; keep the rows until the '
          'worker result arrives instead.',
    );
  });

  group('the UI isolate stays responsive', () {
    test('the probe sees a blocked UI isolate (negative control)', () async {
      final stall = await _longestStall(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final busy = Stopwatch()..start();
        while (busy.elapsed < const Duration(milliseconds: 300)) {}
      });
      expect(stall, greaterThanOrEqualTo(const Duration(milliseconds: 250)));
    });

    test('while createBackup snapshots, inspects, compresses and verifies a '
        'multi-MB profile', () async {
      final caseRoot = Directory(p.join(temp.path, 'create'));
      final store = await proof.openStore(caseRoot);
      await proof.seedBeforeBackup(store);
      await addSyntheticBulk(store, _bulkBytes);
      final out = await Directory(p.join(temp.path, 'create-out')).create();
      late BackupReceipt receipt;
      final stall = await _longestStall(() async {
        receipt = await createBackup(store, out);
      });
      await store.close();
      expect(receipt.verified.databaseBytes.length, greaterThan(_bulkBytes));
      expect(stall, lessThan(_responsive));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('while verifyBackupFile reads, inflates, hashes and inspects a '
        'multi-MB backup', () async {
      final (_, store, receipt) = await bulkProfile('verify');
      await store.close();
      late VerifiedBackup verified;
      final stall = await _longestStall(() async {
        verified = await verifyBackupFile(File(receipt.path));
      });
      expect(verified.databaseBytes, receipt.verified.databaseBytes);
      expect(stall, lessThan(_responsive));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('while a first-start restore verifies, stages and selects a '
        'multi-MB backup', () async {
      final (_, store, receipt) = await bulkProfile('fresh');
      await store.close();
      final target = await Directory(p.join(temp.path, 'target')).create();
      final root = proof.supportRootOf(target);
      late RestoreOutcome outcome;
      final stall = await _longestStall(() async {
        outcome = await RestoreService(root).restore(File(receipt.path));
      });
      expect(outcome.mode, RestoreMode.fresh);
      expect(stall, lessThan(_responsive));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('while a replace restore stages, reconciles and fences a multi-MB '
        'profile', () async {
      final (caseRoot, store, receipt) = await bulkProfile('replace');
      await proof.postBackupWork(store);
      await store.close();
      // From the staged bytes on: opening the previous generation
      // (LocalStore.open's preflight) comes before and is not this work.
      final probe = _Probe();
      late final RestoreOutcome outcome;
      try {
        outcome = await RestoreService(
          proof.supportRootOf(caseRoot),
          checkpoint: (phase) async {
            if (phase == 'restore-staged-bytes') probe.start();
          },
        ).restore(File(receipt.path));
      } finally {
        probe.stop();
      }
      final stall = probe.longest;
      expect(probe.started, isTrue);
      expect(outcome.mode, RestoreMode.replace);
      expect(outcome.reconciliation['newer_work'], 'retained_for_review');
      expect(stall, lessThan(_responsive));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('while an interrupted multi-MB restore is completed, and while '
        'another is abandoned with keep current', () async {
      final (caseRoot, store, receipt) = await bulkProfile('pending');
      await store.close();
      final root = proof.supportRootOf(caseRoot);
      final directory = await proof.profileDirectoryOf(caseRoot);
      Future<String> interrupted(String boundary) async {
        await expectLater(
          RestoreService(
            root,
            checkpoint: (phase) async {
              if (phase == boundary) throw StateError('interrupted');
            },
          ).restore(File(receipt.path)),
          throwsStateError,
        );
        return pendingRestoreIds(directory).single;
      }

      final completed = await interrupted('restore-intent');
      final completing = await _longestStall(
        () => RestoreService(root).complete(completed),
      );
      expect(selectedRestoreId(directory), completed);
      expect(completing, lessThan(_responsive));

      final kept = await interrupted('restore-fenced');
      final keeping = await _longestStall(
        () => RestoreService(root).abandon(kept),
      );
      expect(pendingRestoreIds(directory), isEmpty);
      expect(selectedRestoreId(directory), completed);
      expect(keeping, lessThan(_responsive));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('worker refusals reach the caller', () {
    late Directory caseRoot;
    late BackupReceipt receipt;
    late Uint8List container;
    setUp(() async {
      caseRoot = Directory(p.join(temp.path, 'source'));
      final store = await proof.openStore(caseRoot);
      await proof.seedBeforeBackup(store);
      final out = await Directory(p.join(temp.path, 'out')).create();
      receipt = await createBackup(store, out);
      await store.close();
      container = await File(receipt.path).readAsBytes();
    });

    Future<File> write(String name, List<int> bytes) =>
        File(p.join(temp.path, name)).writeAsBytes(bytes, flush: true);

    test('a worker error that cannot be sent back, or a worker that ends '
        'without a result, arrives as recovery_worker_failed', () async {
      // Isolate.run reports both as a RemoteError, an Error that
      // abandonUnrestorable's `on Exception` would miss.
      for (final failing in <void Function()>[
        _throwUnsendable,
        _endWithoutResult,
      ]) {
        await expectLater(
          runOffUiIsolate(failing),
          _category(recoveryWorkerFailed),
        );
        await expectLater(runOffUiIsolate(failing), throwsA(isA<Exception>()));
      }
      // A sendable error still arrives as itself.
      await expectLater(
        runOffUiIsolate<void>(
          () => throw const StoreException('backup_corrupt'),
        ),
        _category('backup_corrupt'),
      );
    });

    test('verification refusals keep their StoreException category, and a '
        'file system failure its type', () async {
      // A manifest whose snapshot digest is wrong: the worker inflates and
      // hashes the snapshot, then refuses it.
      final headerEnd = container.indexOf(10);
      final manifestEnd = container.indexOf(10, headerEnd + 1);
      final manifest = String.fromCharCodes(
        container.sublist(headerEnd + 1, manifestEnd),
      );
      final digest = receipt.verified.manifest['database'] as Map;
      final wrongDigest = manifest.replaceFirst(
        digest['sha256'] as String,
        '0' * 64,
      );
      final mismatched = await write('digest.alkionbackup', [
        ...container.sublist(0, headerEnd + 1),
        ...wrongDigest.codeUnits,
        ...container.sublist(manifestEnd),
      ]);
      await expectLater(
        verifyBackupFile(mismatched),
        _category('backup_digest_mismatch'),
      );
      // The injected bound still applies inside the worker.
      final original = File(receipt.path);
      await expectLater(
        verifyBackupFile(original, maxBytes: container.length - 1),
        _category('backup_resource_limit'),
      );
      await expectLater(
        verifyBackupBytes(container, maxBytes: container.length - 1),
        _category('backup_resource_limit'),
      );
      // An inspection copy into a missing directory fails in the worker as
      // the same exception type.
      await expectLater(
        verifyBackupFile(
          original,
          workDirectory: Directory(p.join(temp.path, 'absent', 'work')),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect((await verifyBackupFile(original)).profileId, isNotEmpty);
    });

    test('RestoreService.maxBytes still bounds verification, and nothing '
        'is staged', () async {
      final own = proof.supportRootOf(caseRoot);
      final directory = await proof.profileDirectoryOf(caseRoot);
      final before = await File(
        p.join(directory, generationDatabaseName),
      ).readAsBytes();
      await expectLater(
        RestoreService(
          own,
          maxBytes: container.length - 1,
        ).restore(File(receipt.path)),
        _category('backup_resource_limit'),
      );
      expect(
        Directory(p.join(directory, generationsDirectoryName)).existsSync(),
        isFalse,
      );
      expect(
        await File(p.join(directory, generationDatabaseName)).readAsBytes(),
        before,
      );
    });

    test('a createBackup refusal in its worker publishes nothing', () async {
      final store = await proof.openStore(caseRoot);
      // A table outside the schema: the worker's inspection refuses it.
      await store.writeTransaction(
        (tx) => tx.execute('CREATE TABLE synthetic_extra(id TEXT)'),
      );
      final out = await Directory(p.join(temp.path, 'refused')).create();
      await expectLater(
        createBackup(store, out),
        _category('backup_unknown_schema'),
      );
      await store.close();
      expect(out.listSync(), isEmpty);
    });

    test('a staged snapshot changed before the staging worker reads it is '
        'refused as restore_staging_mismatch', () async {
      final target = await Directory(p.join(temp.path, 'target')).create();
      final root = proof.supportRootOf(target);
      final profileDirectory = p.join(
        root.path,
        'profiles',
        receipt.verified.profileId,
      );
      await expectLater(
        RestoreService(
          root,
          checkpoint: (phase) async {
            if (phase != 'restore-staged-bytes') return;
            final generations = Directory(
              p.join(profileDirectory, generationsDirectoryName),
            );
            final staged = sqlite.sqlite3.open(
              p.join(
                generations.listSync().single.path,
                generationDatabaseName,
              ),
            );
            try {
              staged.execute(
                "UPDATE local_state SET payload_bytes=X'7b7d' WHERE state_kind='draft'",
              );
            } finally {
              staged.close();
            }
          },
        ).restore(File(receipt.path)),
        _category('restore_staging_mismatch'),
      );
      expect(File(p.join(root.path, 'local-profile.json')).existsSync(), false);
      expect(
        File(p.join(profileDirectory, selectionFileName)).existsSync(),
        isFalse,
      );
    });

    test('a previous generation changed before the fence worker runs is '
        'refused as restore_source_changed', () async {
      final directory = await proof.profileDirectoryOf(caseRoot);
      final previous = p.join(directory, generationDatabaseName);
      await expectLater(
        RestoreService(
          proof.supportRootOf(caseRoot),
          checkpoint: (phase) async {
            if (phase != 'restore-intent') return;
            final db = sqlite.sqlite3.open(previous);
            try {
              db.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
                receipt.verified.profileId,
                'synthetic-late',
                'late-pin',
                'late-digest',
                'synthetic',
                localBytes({'late': true}),
                localBytes({}),
                '2026-12-05T00:00:00Z',
              ]);
            } finally {
              db.close();
            }
          },
        ).restore(File(receipt.path)),
        _category('restore_source_changed'),
      );
      expect(selectedRestoreId(directory), isNull);
      final id = pendingRestoreIds(directory);
      expect(id, isEmpty, reason: 'the refused selection is marked abandoned');
    });
  });
}
