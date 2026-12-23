import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../support/backup_proof.dart' as proof;
import '../../support/bulk_store.dart';

// Start after a large save (docs/plans/2026-12-23-start-after-large-save.md,
// A1 to A10): what SQLite leaves in the log without committing it opens at the
// last commit, and damage to a committed save is refused. SQLite writes every
// log here; a test that damages or cuts one says so.

const _suffixes = ['', '-wal', '-shm'];
const _refused = 'corrupt_wal_preserved';

/// The store's rows this file writes: pin and payload, in order.
const _rowsSql =
    'SELECT pin_id,hex(raw_bytes) AS payload FROM catalog_pins ORDER BY pin_id';

typedef _Rows = Map<String, String>;

_Rows _rowsOf(Iterable<Map<String, Object?>> rows) => {
  for (final row in rows) row['pin_id'] as String: row['payload'] as String,
};

/// Copies the source files at the preflight's last point, so a test can
/// compare them with what they were before a store that then opens.
void _keepSource(String source, String inspection, PreflightPoint point) {
  if (point != PreflightPoint.beforeFinalCheckpoint) {
    return;
  }
  for (final suffix in _suffixes) {
    if (File('$source$suffix').existsSync()) {
      File('$source$suffix').copySync('$source.checked$suffix');
    }
  }
}

// ── The log ─────────────────────────────────────────────────────────────

/// The whole frames of a log's current cycle, read the way SQLite does.
final class _Log {
  _Log(this.bytes) : data = ByteData.sublistView(bytes) {
    page = data.getUint32(8);
    var sums = _sums((0, 0), 0, 24);
    expect(sums, (data.getUint32(24), data.getUint32(28)));
    for (
      var at = 32;
      at + frame <= bytes.length &&
          data.getUint64(at + 8) == data.getUint64(16);
      at += frame
    ) {
      frames++;
      if (firstWrong == null) {
        sums = _sums(_sums(sums, at, 8), at + 24, page);
        if (sums != (data.getUint32(at + 16), data.getUint32(at + 20))) {
          firstWrong = frames - 1;
        }
      }
      if (data.getUint32(at + 4) != 0) {
        commits.add(frames - 1);
      }
    }
  }

  final Uint8List bytes;
  final ByteData data;
  late final int page;
  late final int frame = page + 24;

  /// Frames of the current cycle, the index of the first one with a wrong
  /// checksum, and the indexes of those marked as a commit.
  int frames = 0;
  int? firstWrong;
  final commits = <int>[];

  int offset(int index) => 32 + index * frame;
  int get wholeFrames => (bytes.length - 32) ~/ frame;
  int get rest => (bytes.length - 32) % frame;

  (int, int) _sums((int, int) from, int offset, int length) {
    final endian = data.getUint32(0) == 0x377f0682 ? Endian.little : Endian.big;
    var (first, second) = from;
    for (var i = offset; i < offset + length; i += 8) {
      first = (first + data.getUint32(i, endian) + second) & 0xffffffff;
      second = (second + data.getUint32(i + 4, endian) + first) & 0xffffffff;
    }
    return (first, second);
  }

  /// The log with the frame at [index] naming page 0 under a right checksum.
  Uint8List withPageZero(int index) {
    final at = offset(index), changed = _Log(Uint8List.fromList(bytes));
    final before = index == 0 ? 24 : offset(index - 1) + 16;
    changed.data.setUint32(at, 0);
    final (first, second) = changed._sums(
      changed._sums(
        (data.getUint32(before), data.getUint32(before + 4)),
        at,
        8,
      ),
      at + 24,
      page,
    );
    changed.data
      ..setUint32(at + 16, first)
      ..setUint32(at + 20, second);
    expect(_Log(changed.bytes).firstWrong, isNull);
    return changed.bytes;
  }
}

Uint8List _flipped(Uint8List bytes, int offset) =>
    Uint8List.fromList(bytes)..[offset] ^= 0xff;

/// [bytes] and the first part of one more frame of the same cycle.
Uint8List _withRest(Uint8List bytes) =>
    Uint8List.fromList([...bytes, ...bytes.sublist(32, 32 + 1000)]);

// ── The store ───────────────────────────────────────────────────────────

/// The store files as a stopped process leaves them, and the rows of the
/// last commit in them.
typedef _Stopped = ({Map<String, Uint8List> files, _Rows rows});

void _pin(sqlite.Database db, String id, int bytes, {int seed = 1}) =>
    db.execute(
      'INSERT OR REPLACE INTO catalog_pins '
      'SELECT profile_id,?,?,?,?,?,?,? FROM profile_state',
      [
        'synthetic-wal',
        id,
        'digest-$id',
        'synthetic',
        syntheticJson(Random(seed), bytes),
        Uint8List.fromList('{}'.codeUnits),
        '2026-12-23T00:00:00Z',
      ],
    );

void main() {
  late Directory temp;
  late Directory template;
  late String storeFile;
  var cases = 0;

  Directory fresh() => Directory(p.join(temp.path, 'case-${cases++}'));

  /// Runs [produce] with SQLite on a copy of the closed store and copies the
  /// files while that connection is open. [produce] returns the rows of the
  /// last commit, or null for those the connection reads at the end.
  Future<_Stopped> stopped(
    _Rows? Function(sqlite.Database db, _Rows Function() rows) produce,
  ) async {
    final root = fresh();
    await proof.copyTree(template, root);
    final path = p.join(root.path, storeFile);
    final producer = sqlite.sqlite3.open(path);
    try {
      producer
        ..execute('PRAGMA journal_mode=WAL')
        ..execute('PRAGMA synchronous=FULL')
        ..execute('PRAGMA wal_autocheckpoint=0');
      _Rows rows() => _rowsOf(producer.select(_rowsSql));
      final committed = produce(producer, rows) ?? rows();
      return (
        files: {
          for (final suffix in _suffixes)
            suffix: File('$path$suffix').readAsBytesSync(),
        },
        rows: committed,
      );
    } finally {
      producer.close();
    }
  }

  /// A case directory with [from]'s files, its log replaced by [wal].
  Future<(Directory, String)> place(_Stopped from, {Uint8List? wal}) async {
    final root = fresh();
    await proof.copyTree(template, root);
    final path = p.join(root.path, storeFile);
    for (final MapEntry(key: suffix, value: bytes) in from.files.entries) {
      File(
        '$path$suffix',
      ).writeAsBytesSync(suffix == '-wal' ? wal ?? bytes : bytes, flush: true);
    }
    return (root, path);
  }

  Future<LocalStore> open(Directory root) async {
    final profile = await AlkionProfile.open(
      supportRoot: proof.supportRootOf(root),
    );
    return LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
      schema: remoteRecoverySchemaRegistry(),
      preflightHook: _keepSource,
    );
  }

  Future<_Rows> rowsIn(LocalStore store) async =>
      _rowsOf(await store.getAll(_rowsSql));

  /// Opens [from], with its log replaced by [wal], and expects its last
  /// commit; the check left every file as it was (A4). [then] gets the open
  /// store.
  Future<void> expectOpens(
    _Stopped from, {
    Uint8List? wal,
    Future<void> Function(LocalStore store, String path)? then,
  }) async {
    final (root, path) = await place(from, wal: wal);
    final store = await open(root);
    try {
      expect(await rowsIn(store), from.rows);
      for (final suffix in _suffixes) {
        expect(
          File('$path.checked$suffix').readAsBytesSync(),
          suffix == '-wal' ? wal ?? from.files[suffix] : from.files[suffix],
          reason: 'the check changed "$suffix"',
        );
      }
      await then?.call(store, path);
    } finally {
      await store.close();
    }
  }

  /// Expects a refusal that leaves every file as it was (A4).
  Future<void> expectRefused(
    _Stopped from,
    Uint8List wal,
    String reason,
  ) async {
    final (root, path) = await place(from, wal: wal);
    Object outcome = 'opened';
    try {
      await (await open(root)).close();
    } catch (error) {
      outcome = error;
    }
    expect(
      outcome,
      isA<StoreException>().having((e) => e.category, 'category', _refused),
      reason: reason,
    );
    for (final suffix in _suffixes) {
      expect(
        File('$path$suffix').readAsBytesSync(),
        suffix == '-wal' ? wal : from.files[suffix],
        reason: '$reason changed "$suffix"',
      );
    }
  }

  late _Stopped cut;
  late _Stopped rolledBack;
  late _Stopped inside;
  late _Stopped committed;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('alkion-wal-leftovers-');
    template = Directory(p.join(temp.path, 'template'));
    final store = await proof.openStore(template);
    storeFile = p.relative(store.path, from: template.path);
    await store.close();

    // A save larger than the size limit, a checkpoint, then a small save in
    // the restarted log. The app's limit is 6 MiB; the rule is the same.
    cut = await stopped((db, rows) {
      db
        ..execute('PRAGMA journal_size_limit=65536')
        ..execute('BEGIN');
      for (var i = 0; i < 20; i++) {
        _pin(db, 'large-$i', 8 * 1024);
      }
      db
        ..execute('COMMIT')
        ..execute('PRAGMA wal_checkpoint(RESTART)');
      _pin(db, 'small', 10);
      return null;
    });

    // A save that spilled from the small cache, rolled back, then a smaller
    // one that overwrites the start of its frames.
    rolledBack = await stopped((db, rows) {
      _pin(db, 'before', 10);
      db
        ..execute('PRAGMA cache_size=8')
        ..execute('BEGIN');
      for (var i = 0; i < 20; i++) {
        _pin(db, 'rolled-back-$i', 8 * 1024);
      }
      db.execute('ROLLBACK');
      _pin(db, 'after', 10);
      return null;
    });

    // Copied inside an open save that wrote its own spilled pages again.
    inside = await stopped((db, rows) {
      _pin(db, 'before', 10);
      final last = rows();
      db
        ..execute('PRAGMA cache_size=8')
        ..execute('BEGIN');
      for (var round = 0; round < 2; round++) {
        for (var i = 0; i < 20; i++) {
          _pin(db, 'open-$i', 8 * 1024, seed: round);
        }
      }
      return last;
    });

    // Three saves; the last one is several frames.
    committed = await stopped((db, rows) {
      _pin(db, 'first', 10);
      _pin(db, 'second', 10);
      final last = rows();
      _pin(db, 'third', 12 * 1024);
      return last;
    });
  });
  tearDownAll(() => temp.delete(recursive: true));

  /// Saves on in the opened [store], first over what the log held and then
  /// past a checkpoint; a copy of the files taken after each step, while the
  /// store is open, opens with every row (A8).
  Future<void> expectGoesOn(LocalStore store, String path) async {
    Future<void> save(String id) => store.writeTransaction(
      (tx) => tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
        tx.profileId,
        'synthetic-wal',
        id,
        'digest-$id',
        'synthetic',
        syntheticJson(Random(2), 10),
        Uint8List.fromList('{}'.codeUnits),
        '2026-12-23T00:00:00Z',
      ]),
    );
    Future<void> expectCopyOpens() async => expectOpens((
      files: {
        for (final suffix in _suffixes)
          suffix: File('$path$suffix').readAsBytesSync(),
      },
      rows: await rowsIn(store),
    ));
    int salts() => _Log(File('$path-wal').readAsBytesSync()).data.getUint64(16);

    await save('next-1');
    await expectCopyOpens();
    final cycle = salts();
    // 1000 pages start a checkpoint; the save after it starts a new cycle.
    await addSyntheticBulk(store, 5 * 1024 * 1024);
    await save('next-2');
    expect(salts(), isNot(cycle), reason: 'a new cycle');
    await expectCopyOpens();
  }

  group('opens with every committed row', () {
    test('when the size limit cut the log inside an older frame (A1), and '
        'goes on from there (A8)', () async {
      final log = _Log(cut.files['-wal']!);
      expect(log.bytes.length, 65536);
      expect(log.rest, isNot(0), reason: 'not a whole number of frames');
      expect(log.firstWrong, isNull);
      expect(log.frames, lessThan(log.wholeFrames), reason: 'an older cycle');
      expect(log.commits.last, log.frames - 1);
      expect(cut.rows, hasLength(21));
      await expectOpens(cut, then: expectGoesOn);
    });

    test('when the last frame is incomplete, wherever it ends (A2)', () async {
      final log = _Log(committed.files['-wal']!);
      expect(log.rest, 0);
      expect(log.commits, hasLength(3));
      expect(log.commits.last, log.wholeFrames - 1);
      expect(log.commits.last - log.commits[1], greaterThan(2));
      final last = log.offset(log.wholeFrames - 1);
      for (final kept in [
        1, 4, 8, 16, 23, 24, 25, log.page ~/ 2, log.frame - 1, //
      ]) {
        await expectOpens(committed, wal: log.bytes.sublist(0, last + kept));
      }
    });

    test('when a rolled-back save left frames behind a smaller one (A5), and '
        'goes on from there (A8)', () async {
      final log = _Log(rolledBack.files['-wal']!);
      expect(log.commits, hasLength(2));
      expect(log.firstWrong, log.commits.last + 1);
      expect(log.frames, greaterThan(log.firstWrong! + 1));
      expect(rolledBack.rows.keys, ['after', 'before']);
      await expectOpens(rolledBack, then: expectGoesOn);
    });

    test('when such a log also ends in an incomplete frame (A7)', () async {
      final log = _Log(rolledBack.files['-wal']!);
      final last = log.offset(log.wholeFrames - 1);
      expect(log.firstWrong, lessThan(log.wholeFrames - 1));
      await expectOpens(rolledBack, wal: _withRest(log.bytes));
      await expectOpens(rolledBack, wal: log.bytes.sublist(0, last + 1000));
    });

    for (final (name, limit) in [('', -1), (' and cut', 128 * 1024)]) {
      test('when the frames of a rolled-back save are followed by those of an '
          'older cycle$name (A10)', () async {
        final both = await stopped((db, rows) {
          db.execute('PRAGMA journal_size_limit=$limit');
          for (var i = 0; i < 20; i++) {
            _pin(db, 'older-$i', 8 * 1024);
          }
          db
            ..execute('PRAGMA wal_checkpoint(RESTART)')
            ..execute('PRAGMA cache_size=8')
            ..execute('BEGIN');
          for (var i = 0; i < 6; i++) {
            _pin(db, 'rolled-back-$i', 8 * 1024);
          }
          db.execute('ROLLBACK');
          _pin(db, 'after', 10);
          return null;
        });
        final log = _Log(both.files['-wal']!);
        expect(log.commits, hasLength(1));
        expect(log.firstWrong, log.commits.last + 1);
        final olderCommits = [
          for (var i = log.frames; i < log.wholeFrames; i++)
            if (log.data.getUint64(log.offset(i) + 8) !=
                    log.data.getUint64(16) &&
                log.data.getUint32(log.offset(i) + 4) != 0)
              i,
        ];
        expect(olderCommits, isNotEmpty);
        expect(log.rest, limit < 0 ? 0 : isNot(0));
        expect(both.rows, hasLength(21));
        await expectOpens(both, then: expectGoesOn);
      });
    }

    test('when the app stopped inside a save that had written its pages again '
        '(A6)', () async {
      final log = _Log(inside.files['-wal']!);
      expect(log.commits, hasLength(1));
      expect(log.firstWrong, greaterThan(log.commits.last));
      expect(log.frames, greaterThan(log.firstWrong! + 1));
      expect(inside.rows.keys, ['before']);
      await expectOpens(inside);
    });
  });

  group('refuses and keeps', () {
    for (final (name, rest) in [
      ('', (Uint8List wal) => wal),
      (' and an incomplete rest', _withRest),
    ]) {
      test('a committed save with a damaged frame$name (A3)', () async {
        final log = _Log(committed.files['-wal']!);
        final first = log.commits[1] + 1, last = log.commits.last;
        for (final index in [first, (first + last) ~/ 2, last]) {
          for (final (part, at) in [
            ('page number', 3),
            ('checksum', 16),
            ('page', 24 + log.page ~/ 2),
            ('last byte', log.frame - 1),
          ]) {
            await expectRefused(
              committed,
              rest(_flipped(log.bytes, log.offset(index) + at)),
              '$part of frame $index',
            );
          }
        }
      });

      test('page number 0$name (A3)', () async {
        final log = _Log(committed.files['-wal']!);
        for (final index in [log.commits[1] + 1, log.commits.last]) {
          final zero = Uint8List.fromList(log.bytes)
            ..fillRange(log.offset(index), log.offset(index) + 4, 0);
          await expectRefused(committed, rest(zero), 'page 0 in frame $index');
        }
        await expectRefused(
          committed,
          rest(log.withPageZero(log.commits.last)),
          'page 0 with a right checksum',
        );
      });

      test('a damaged header$name (A3)', () async {
        final wal = committed.files['-wal']!;
        for (final (part, at) in [
          ('magic', 0),
          ('version', 7),
          ('page size', 10),
          ('sequence', 15),
          ('salt', 16),
          ('checksum', 24),
        ]) {
          await expectRefused(committed, rest(_flipped(wal, at)), part);
        }
      });
    }

    test('a header that is short (A3)', () async {
      final wal = committed.files['-wal']!;
      for (final length in [1, 31]) {
        await expectRefused(committed, wal.sublist(0, length), '$length bytes');
      }
    });

    test('a damaged save with a later commit behind it (A9)', () async {
      final log = _Log(committed.files['-wal']!);
      for (final index in [0, log.commits.first, log.commits[1]]) {
        await expectRefused(
          committed,
          _flipped(log.bytes, log.offset(index) + 24),
          'frame $index',
        );
      }
    });

    test('a lost block that also wipes the salts of the next frame, with '
        'later commits behind it (A10)', () async {
      const block = 4096;
      final several = await stopped((db, rows) {
        for (var i = 0; i < 4; i++) {
          _pin(db, 'save-$i', 12 * 1024);
        }
        return null;
      });
      final log = _Log(several.files['-wal']!);
      expect(log.commits, hasLength(4));
      expect(log.firstWrong, isNull);
      var wiped = 0;
      for (
        var start = 0;
        start + block <= log.offset(log.commits.last);
        start += block
      ) {
        final lost = Uint8List.fromList(log.bytes)
          ..fillRange(start, start + block, 0);
        final frame = (start - 32) ~/ log.frame;
        if (start > 0 && _Log(lost).firstWrong == null) {
          // A known limit: this frame ended in zeros, so the block left it
          // intact and only wiped the next header, which ends the log (R2).
          expect(
            log.bytes.sublist(start, log.offset(frame + 1)),
            everyElement(0),
          );
          continue;
        }
        // The gap: the damaged frame keeps its salts and has no commit mark,
        // the next one has lost its salts, and a commit is still behind both.
        if (start > 0 &&
            start >= log.offset(frame) + 24 &&
            !log.commits.contains(frame) &&
            start + block >= log.offset(frame + 1) + 16) {
          final read = _Log(lost);
          expect(read.firstWrong, frame);
          expect(read.frames, frame + 1, reason: 'other salts follow');
          expect(read.commits.where((commit) => commit >= frame), isEmpty);
          expect(
            read.data.getUint64(log.offset(log.commits.last) + 8),
            read.data.getUint64(16),
          );
          expect(
            read.data.getUint32(log.offset(log.commits.last) + 4),
            isNot(0),
          );
          wiped++;
        }
        await expectRefused(several, lost, 'block at $start');
      }
      expect(wiped, greaterThan(3));
    });

    test('a commit behind the frames of an unfinished save (A9)', () async {
      final log = _Log(rolledBack.files['-wal']!);
      // By hand: SQLite leaves no commit there.
      for (final index in [log.firstWrong!, log.frames - 1]) {
        final marked = Uint8List.fromList(log.bytes);
        ByteData.sublistView(marked).setUint32(log.offset(index) + 4, 99);
        await expectRefused(rolledBack, marked, 'commit mark in frame $index');
        await expectRefused(
          rolledBack,
          _withRest(marked),
          'commit mark in frame $index and a rest',
        );
      }
    });
  });
}
