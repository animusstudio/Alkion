import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:alkion/store/local_store.dart';

// Synthetic bulk for backup/restore timing and responsiveness tests: rows
// shaped like a training year's largest tables (catalog pins, operation
// inputs, record revisions), filled with deterministic pseudo-JSON that
// compresses about as well as real store content. Synthetic data only.

/// Deterministic pseudo-JSON of about [length] bytes.
Uint8List syntheticJson(Random random, int length) {
  final out = StringBuffer('{"items":[');
  var first = true;
  while (out.length < length - 2) {
    if (!first) out.write(',');
    first = false;
    out
      ..write('{"id":"')
      ..write(random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'))
      ..write('","load":"')
      ..write((random.nextInt(4000) / 20).toStringAsFixed(2))
      ..write('","reps":')
      ..write(random.nextInt(20))
      ..write(',"metric":"')
      ..write(random.nextBool() ? 'reported_load' : 'repetitions')
      ..write('"}');
  }
  out.write(']}');
  return Uint8List.fromList(utf8.encode(out.toString()));
}

/// Adds about [bytes] of synthetic rows to [store]: half as catalog pins,
/// the rest as bodyweight operation inputs, plus three small revisions per
/// operation, in a few write transactions.
Future<void> addSyntheticBulk(
  LocalStore store,
  int bytes, {
  int seed = 7,
}) async {
  final random = Random(seed);
  const pinBytes = 40 * 1024;
  const inputBytes = 12 * 1024;
  final pins = (bytes ~/ 2) ~/ pinBytes;
  final operations = (bytes - pins * pinBytes) ~/ inputBytes;
  const batch = 200;
  for (var start = 0; start < pins; start += batch) {
    await store.writeTransaction((tx) async {
      for (var i = start; i < min(start + batch, pins); i++) {
        await tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
          tx.profileId,
          'synthetic-bulk',
          'pin-$i',
          'digest-$i',
          'synthetic',
          syntheticJson(random, pinBytes),
          utf8.encode('{}'),
          '2026-12-05T00:00:00Z',
        ]);
      }
    });
  }
  for (var start = 0; start < operations; start += batch) {
    await store.writeTransaction((tx) async {
      for (var i = start; i < min(start + batch, operations); i++) {
        await tx
            .execute('INSERT INTO operations VALUES(?,?,?,?,?,?,?,?,?,?,?,?)', [
              tx.profileId,
              'bodyweight',
              'bulk-op-$i',
              'bodyweight',
              'bulk-bw-$i',
              'bodyweightRecord',
              1,
              0,
              'localOnly',
              syntheticJson(random, inputBytes),
              'bulk-hash-$i',
              utf8.encode('{"revision":1}'),
            ]);
        for (var revision = 1; revision <= 3; revision++) {
          await tx.execute(
            'INSERT INTO record_revisions VALUES(?,?,?,?,?,?,?,?,?,?,?)',
            [
              tx.profileId,
              'bodyweight',
              'bulk-bw-$i',
              revision,
              0,
              'authored',
              syntheticJson(random, 300),
              'bodyweight',
              'bulk-op-$i',
              null,
              '2026-12-05T00:00:00Z',
            ],
          );
        }
      }
    });
  }
}
