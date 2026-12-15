import 'dart:io';

import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/backup_proof.dart' as proof;

// Startup and draft saving spec, A8: comparing a store near the 512 MiB
// inspection limit with its capture does not allocate the file size. This
// file holds only this test, so the process's peak resident size before the
// open is close to its current size and a peak during the open shows.

/// A main file just under the inspection limit.
const _size = 500 * 1024 * 1024;

/// Records, beside the store, that the preflight reached a checkpoint.
void _recordCheckpoints(
  String source,
  String inspection,
  PreflightPoint point,
) {
  if (point == PreflightPoint.captureComplete ||
      point == PreflightPoint.beforeFinalCheckpoint) {
    File(
      '$source.points',
    ).writeAsStringSync('${point.name}\n', mode: FileMode.append, flush: true);
  }
}

void main() {
  test('opening a store near the size limit compares it with its capture '
      'without holding a file in memory', () async {
    final temp = await Directory.systemTemp.createTemp(
      'alkion-preflight-memory-',
    );
    try {
      final caseRoot = Directory(p.join(temp.path, 'near-limit'));
      final seeded = await proof.openStore(caseRoot);
      final profile = seeded.profile, path = seeded.path;
      await seeded.close();
      // Sparse padding past the pages the header counts: SQLite reads only
      // those pages, the preflight copies and compares every byte.
      final main = File(path).openSync(mode: FileMode.append);
      try {
        main.truncateSync(_size);
      } finally {
        main.closeSync();
      }
      expect(File('$path-wal').existsSync(), isFalse);
      expect(File('$path-shm').existsSync(), isFalse);

      final before = ProcessInfo.currentRss;
      expect(
        ProcessInfo.maxRss - before,
        lessThan(_size ~/ 4),
        reason: 'an earlier peak would hide a peak during the open',
      );
      final store = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: remoteRecoverySchemaRegistry(),
        preflightHook: _recordCheckpoints,
      );
      final peak = ProcessInfo.maxRss;
      await store.close();
      expect(File('$path.points').readAsLinesSync(), [
        'captureComplete',
        'beforeFinalCheckpoint',
      ]);
      expect(peak - before, lessThan(_size ~/ 4));
    } finally {
      await temp.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
