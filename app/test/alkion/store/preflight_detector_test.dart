import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../support/backup_proof.dart' as proof;
import '../../support/bulk_store.dart';

// Startup and draft saving spec, S1 to S3 (A1 to A7): the open preflight
// captures main, WAL and SHM by copy, validates the copied WAL and compares
// each store file with its capture, in bounded chunks, at two checkpoints.
// Every race is driven through the preflight hook on the worker isolate,
// never by timing: the hook runs the steps a test leaves beside the store
// and records each point it reached with the store files' state there.

const _chunk = preflightComparisonChunk;
const _changed = 'inspection_source_changed';
const _suffixes = ['', '-wal', '-shm'];

Matcher _category(String category) => throwsA(
  isA<StoreException>().having((e) => e.category, 'category', category),
);

String _fileName(String suffix) => switch (suffix) {
  '' => 'main file',
  '-wal' => 'WAL',
  _ => 'SHM',
};

// ── The hook ────────────────────────────────────────────────────────────

String _planPath(String source) => '$source.plan.json';
String _logPath(String source) => '$source.log.jsonl';

/// One change the hook makes when the preflight reaches [point]: [action]
/// on the store file with [suffix], on the source or on its capture.
Map<String, Object?> _step(
  PreflightPoint point,
  String action, {
  String suffix = '',
  bool capture = false,
  int offset = 0,
}) => {
  'point': point.name,
  'action': action,
  'suffix': suffix,
  'capture': capture,
  'offset': offset,
};

/// Runs the steps planned for [point], then records the point, the
/// inspection directory, its entries and the store files' state.
void _planHook(String source, String inspection, PreflightPoint point) {
  final plan = File(_planPath(source));
  if (!plan.existsSync()) {
    return;
  }
  for (final step
      in (jsonDecode(plan.readAsStringSync()) as List)
          .cast<Map<String, dynamic>>()) {
    if (step['point'] == point.name) {
      _apply(step, source, inspection);
    }
  }
  final entries = Directory(inspection).existsSync()
      ? [
          for (final entry in Directory(inspection).listSync())
            p.basename(entry.path),
        ]
      : <String>[];
  File(_logPath(source)).writeAsStringSync(
    '${jsonEncode({'point': point.name, 'inspection': inspection, 'entries': entries..sort(), 'left': _state(source)})}\n',
    mode: FileMode.append,
    flush: true,
  );
}

void _apply(Map<String, dynamic> step, String source, String inspection) {
  final suffix = step['suffix'] as String;
  final target = step['capture'] == true
      ? preflightCapturePath(inspection, suffix)
      : '$source$suffix';
  switch (step['action'] as String) {
    case 'flip':
      final file = File(target).openSync(mode: FileMode.append);
      try {
        final at = step['offset'] as int;
        final offset = at < 0 ? file.lengthSync() + at : at;
        file.setPositionSync(offset);
        final byte = file.readByteSync();
        file
          ..setPositionSync(offset)
          ..writeByteSync(byte ^ 0xff)
          ..flushSync();
      } finally {
        file.closeSync();
      }
    case 'grow':
      File(target).writeAsBytesSync([0x5a], mode: FileMode.append, flush: true);
    case 'shrink':
      final file = File(target).openSync(mode: FileMode.append);
      try {
        file.truncateSync(file.lengthSync() - 1);
      } finally {
        file.closeSync();
      }
    case 'delete':
      File(target).deleteSync();
    case 'create':
      File(target).writeAsBytesSync(List.filled(4096, 0x5a), flush: true);
    case 'replace':
      // A different file of the same length, renamed into place.
      final bytes = File(target).readAsBytesSync();
      File('$target.other')
        ..writeAsBytesSync([for (final b in bytes) b ^ 0x01], flush: true)
        ..renameSync(target);
    case 'symlink':
      // A link to a file with the same bytes: only the type tells it apart.
      final linked = File(target).copySync('$target.linked');
      File(target).deleteSync();
      Link(target).createSync(linked.path);
    case 'directory':
      File(target).deleteSync();
      Directory(target).createSync();
    case 'unreadable':
      Process.runSync('chmod', ['000', target]);
    case 'block':
      // The copy's destination is taken by a directory, so the copy fails.
      Directory(target).createSync();
    case 'removeInspection':
      Directory(inspection).deleteSync(recursive: true);
    case 'lockInspection':
      // An entry the cleanup cannot remove, in a directory that stays.
      final locked = Directory(p.join(inspection, _locked))..createSync();
      File(p.join(locked.path, 'held')).writeAsBytesSync([1], flush: true);
      Process.runSync('chmod', ['000', locked.path]);
    case 'newerVersion':
      // SQLite's user_version header field, a valid change of equal length.
      final file = File(target).openSync(mode: FileMode.append);
      try {
        file
          ..setPositionSync(60)
          ..writeFromSync(
            Uint8List(4)
              ..buffer.asByteData().setUint32(0, currentSchemaVersion + 1),
          )
          ..flushSync();
      } finally {
        file.closeSync();
      }
    default:
      throw StateError('unknown step ${step['action']}');
  }
}

/// The type and bytes of each store file at [source].
Map<String, String> _state(String source) => {
  for (final suffix in [..._suffixes, '-journal'])
    suffix: switch (FileSystemEntity.typeSync(
      '$source$suffix',
      followLinks: false,
    )) {
      FileSystemEntityType.notFound => 'absent',
      FileSystemEntityType.file => _fileState('$source$suffix'),
      FileSystemEntityType.link =>
        'link ${Link('$source$suffix').targetSync()}',
      final other => '$other',
    },
};

String _fileState(String path) {
  try {
    return 'file ${sha256.convert(File(path).readAsBytesSync())}';
  } on FileSystemException {
    return 'file unreadable';
  }
}

/// The entry `lockInspection` leaves in the inspection directory.
const _locked = 'locked';

void _remove(String path) {
  switch (FileSystemEntity.typeSync(path, followLinks: false)) {
    case FileSystemEntityType.notFound:
      return;
    case FileSystemEntityType.directory:
      Directory(path).deleteSync(recursive: true);
    case FileSystemEntityType.link:
      Link(path).deleteSync();
    default:
      File(path).deleteSync();
  }
}

// ── Fixtures ────────────────────────────────────────────────────────────

/// Rows committed only to the WAL of [_Fixture.build] with a WAL.
const _walRows = 24;

/// A closed synthetic profile whose files the tests change and restore.
final class _Fixture {
  _Fixture._(this.root, this.profile, this.path, this.pristine);
  final Directory root;
  final AlkionProfile profile;
  final String path;
  final Map<String, Uint8List> pristine;

  /// With [wal], the main file, the WAL and the SHM each span more than two
  /// comparison chunks and end in a tail shorter than one. The WAL holds
  /// [_walRows] committed rows that the main file does not, as an idle
  /// producer leaves them; the SHM is arbitrary bytes, which no real SHM
  /// is. Without [wal], only the main file exists.
  static Future<_Fixture> build(Directory root, {required bool wal}) async {
    final store = await proof.openStore(root);
    final profile = store.profile, path = store.path;
    try {
      await proof.seedBeforeBackup(store);
      await addSyntheticBulk(store, 4 * _chunk);
    } finally {
      await store.close();
    }
    if (wal) {
      final producer = sqlite.sqlite3.open(path);
      final Map<String, Uint8List> saved;
      try {
        producer
          ..execute('PRAGMA journal_mode=WAL')
          ..execute('PRAGMA wal_autocheckpoint=0')
          ..execute('BEGIN');
        final random = Random(3);
        for (var i = 0; i < _walRows; i++) {
          producer.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
            profile.profileId,
            'synthetic-wal',
            'wal-pin-$i',
            'wal-digest-$i',
            'synthetic',
            syntheticJson(random, 6 * 1024),
            localBytes({}),
            '2026-12-14T00:00:00Z',
          ]);
        }
        producer.execute('COMMIT');
        saved = {
          for (final suffix in ['', '-wal'])
            suffix: File('$path$suffix').readAsBytesSync(),
        };
      } finally {
        producer.close();
      }
      for (final entry in saved.entries) {
        File('$path${entry.key}').writeAsBytesSync(entry.value, flush: true);
      }
      final random = Random(5);
      File('$path-shm').writeAsBytesSync([
        for (var i = 0; i < 2 * _chunk + 777; i++) random.nextInt(256),
      ], flush: true);
    }
    final pristine = {
      for (final suffix in _suffixes)
        if (File('$path$suffix').existsSync())
          suffix: File('$path$suffix').readAsBytesSync(),
    };
    expect(pristine.keys, wal ? _suffixes : ['']);
    for (final entry in pristine.entries) {
      final length = entry.value.length;
      expect(length, greaterThan(2 * _chunk), reason: entry.key);
      expect(length % _chunk, isNot(0), reason: '${entry.key} has a tail');
    }
    return _Fixture._(root, profile, path, pristine);
  }

  /// A copy of this closed profile under [target], so each test has its own
  /// store path and nothing one test leaves can reach another.
  Future<_Fixture> copyTo(Directory target) async {
    for (final entity in root.listSync(recursive: true, followLinks: false)) {
      final copy = p.join(
        target.path,
        p.relative(entity.path, from: root.path),
      );
      if (entity is Directory) {
        Directory(copy).createSync(recursive: true);
      } else if (entity is File) {
        Directory(p.dirname(copy)).createSync(recursive: true);
        entity.copySync(copy);
      }
    }
    final copied = await AlkionProfile.open(
      supportRoot: proof.supportRootOf(target),
    );
    expect(copied.profileId, profile.profileId);
    final copiedPath = await copied.databasePath(
      expectedProfileId: copied.profileId,
    );
    for (final entry in pristine.entries) {
      expect(File('$copiedPath${entry.key}').readAsBytesSync(), entry.value);
    }
    return _Fixture._(target, copied, copiedPath, pristine);
  }

  int length(String suffix) => pristine[suffix]!.length;

  /// What [_state] reads for the untouched store files.
  Map<String, String> pristineState() => {
    for (final suffix in [..._suffixes, '-journal'])
      suffix: pristine.containsKey(suffix)
          ? 'file ${sha256.convert(pristine[suffix]!)}'
          : 'absent',
  };

  void plan(List<Map<String, Object?>> steps) =>
      File(_planPath(path)).writeAsStringSync(jsonEncode(steps), flush: true);

  List<Map<String, dynamic>> log() => [
    for (final line in File(_logPath(path)).readAsLinesSync())
      jsonDecode(line) as Map<String, dynamic>,
  ];

  List<String> points() => [for (final entry in log()) entry['point']];

  Future<LocalStore> open() => LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    schema: remoteRecoverySchemaRegistry(),
    preflightHook: _planHook,
  );

  /// Plans [steps], expects the open to refuse with [category] (or to throw
  /// what [matcher] matches) and checks A7: every store file is as the
  /// hook last left it, and no inspection directory remains. A store that
  /// opens instead is closed, so the profile stays free for the next test.
  Future<List<String>> expectRefused(
    List<Map<String, Object?>> steps,
    String category, {
    Matcher? matcher,
  }) async {
    plan(steps);
    Object outcome;
    try {
      await (await open()).close();
      outcome = 'opened';
    } catch (error) {
      outcome = error;
    }
    expect(
      outcome,
      matcher ??
          isA<StoreException>().having((e) => e.category, 'category', category),
    );
    final log = this.log();
    expect(_state(path), log.last['left'], reason: 'source left as it was');
    for (final entry in log) {
      expect(
        Directory(entry['inspection'] as String).existsSync(),
        isFalse,
        reason: 'inspection directory removed',
      );
    }
    return points();
  }
}

const _allPoints = [
  'beforeMainCopy',
  'beforeWalCopy',
  'beforeShmCopy',
  'captureComplete',
  'beforeFinalCheckpoint',
];

/// The two checkpoints: a change at capture complete lands before the first
/// one, a change before the final checkpoint lands between the two.
const _checkpoints = [
  PreflightPoint.captureComplete,
  PreflightPoint.beforeFinalCheckpoint,
];

/// Offsets A2 names, from a file's length.
final _positions = <(String, int Function(int length))>[
  ('the first byte', (length) => 0),
  ('the last byte of the first chunk', (length) => _chunk - 1),
  ('the first byte of the second chunk', (length) => _chunk),
  (
    'a byte in the tail shorter than a chunk',
    (length) => length - (length % _chunk) ~/ 2,
  ),
  ('the last byte', (length) => length - 1),
];

void main() {
  late Directory temp;
  late _Fixture fullTemplate;
  late _Fixture mainOnlyTemplate;
  late _Fixture full;
  late _Fixture mainOnly;
  var cases = 0;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('alkion-preflight-detector-');
    fullTemplate = await _Fixture.build(
      Directory(p.join(temp.path, 'full')),
      wal: true,
    );
    mainOnlyTemplate = await _Fixture.build(
      Directory(p.join(temp.path, 'main-only')),
      wal: false,
    );
  });
  setUp(() async {
    final root = p.join(temp.path, 'case-${cases++}');
    full = await fullTemplate.copyTo(Directory(p.join(root, 'full')));
    mainOnly = await mainOnlyTemplate.copyTo(
      Directory(p.join(root, 'main-only')),
    );
  });
  tearDownAll(() async {
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  group('a healthy store', () {
    test('opens through every hook point in order, with the WAL-only rows '
        '(A1)', () async {
      full.plan([]);
      final store = await full.open();
      try {
        expect(
          (await store.get(
            "SELECT COUNT(*) FROM catalog_pins WHERE namespace='synthetic-wal'",
          )).values.single,
          _walRows,
        );
      } finally {
        await store.close();
      }
      expect(full.points(), _allPoints);
      for (final entry in full.log()) {
        expect(Directory(entry['inspection'] as String).existsSync(), isFalse);
      }
    });

    test('with committed WAL frames and an SHM of arbitrary bytes opens: '
        'SQLite inspects the capture with its own SHM and never touches the '
        'copied one (A5)', () async {
      full.plan([]);
      final store = await full.open();
      try {
        expect(
          (await store.get(
            "SELECT COUNT(*) FROM catalog_pins WHERE namespace='synthetic-wal'",
          )).values.single,
          _walRows,
        );
      } finally {
        await store.close();
      }
      final atFinal = full.log().singleWhere(
        (entry) => entry['point'] == 'beforeFinalCheckpoint',
      );
      final inspection = atFinal['inspection'] as String;
      // The final checkpoint, which passed, compared the copied SHM with
      // the source byte for byte after SQLite closed its reader.
      expect(
        atFinal['entries'],
        [
          p.basename(preflightCapturePath(inspection, '')),
          p.basename(preflightCapturePath(inspection, '-wal')),
          'alkion.sqlite-shm',
          p.basename(preflightCapturePath(inspection, '-shm')),
        ]..sort(),
      );
      expect(
        p.basename(preflightCapturePath(inspection, '-shm')),
        isNot('alkion.sqlite-shm'),
      );
    });

    test('the preflight hashes no store file, and its comparison reads no '
        'file whole (A1)', () {
      // A scan of the source from _preflight to the D1 legacy queries: the
      // preflight itself, its cleanup and the checkpoint comparison. It does
      // not cover what the preflight calls from elsewhere: _validateWal
      // still reads the captured WAL whole, as it did before.
      final source = File('lib/store/local_store.dart').readAsStringSync();
      final start = source.indexOf('  static void _preflight(');
      final end = source.indexOf('  /// Spec D1, read-only.');
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final preflight = source.substring(start, end);
      for (final banned in ['sha256', 'readAsBytes', '.convert(']) {
        expect(preflight, isNot(contains(banned)), reason: banned);
      }
    });
  });

  group('a byte changed in the source refuses (A2)', () {
    for (final suffix in _suffixes) {
      for (final (position, offset) in _positions) {
        for (final point in _checkpoints) {
          test('${_fileName(suffix)}, $position, at ${point.name}', () async {
            final at = offset(full.length(suffix));
            final points = await full.expectRefused([
              _step(point, 'flip', suffix: suffix, offset: at),
            ], _changed);
            expect(points, _allPoints);
          });
        }
      }
    }

    // Undone before the final checkpoint, so only the first one can see it.
    for (final (suffix, capture) in [
      ('', false),
      ('-wal', false),
      ('-shm', false),
      ('', true),
    ]) {
      test('${_fileName(suffix)}${capture ? ' capture' : ''}: a change undone '
          'before the final checkpoint is refused by the first', () async {
        final points = await full.expectRefused([
          for (final point in _checkpoints)
            _step(point, 'flip', suffix: suffix, capture: capture, offset: 9),
        ], _changed);
        expect(points, _allPoints);
        expect(_state(full.path), full.pristineState());
      });
    }
  });

  group('a source file that changes length, appears, disappears or is '
      'replaced refuses (A3)', () {
    for (final suffix in _suffixes) {
      for (final action in [
        'grow',
        'shrink',
        'delete',
        'replace',
        'symlink',
        'directory',
      ]) {
        for (final point in _checkpoints) {
          test('${_fileName(suffix)}: $action at ${point.name}', () async {
            await full.expectRefused([
              _step(point, action, suffix: suffix),
            ], _changed);
          });
        }
      }
    }
    for (final suffix in ['-wal', '-shm']) {
      for (final point in _checkpoints) {
        test('${_fileName(suffix)} that was absent appears at '
            '${point.name}', () async {
          await mainOnly.expectRefused([
            _step(point, 'create', suffix: suffix),
          ], _changed);
        });
      }
    }
  });

  group('a captured copy changed, grown, truncated, deleted, unreadable or '
      'replaced by a link to identical bytes or a directory before a checkpoint '
      'refuses (A4)', () {
    for (final suffix in _suffixes) {
      for (final action in [
        'flip',
        'grow',
        'shrink',
        'delete',
        'unreadable',
        'symlink',
        'directory',
      ]) {
        for (final point in _checkpoints) {
          test(
            '${_fileName(suffix)} capture: $action at ${point.name}',
            () async {
              if (action == 'unreadable' && _canReadModeZero(temp)) {
                markTestSkipped('the test process can read a mode-000 file');
                return;
              }
              await full.expectRefused([
                _step(
                  point,
                  action,
                  suffix: suffix,
                  capture: true,
                  offset: _chunk,
                ),
              ], _changed);
            },
          );
        }
      }
    }
    for (final point in _checkpoints) {
      test('the whole inspection directory removed at ${point.name} '
          'refuses; its absence at cleanup is no error', () async {
        // The capture is gone, so the checkpoint refuses, and the cleanup
        // of a directory that no longer exists leaves that refusal.
        final points = await full.expectRefused([
          _step(point, 'removeInspection'),
        ], _changed);
        expect(points, _allPoints);
        // The store files were never touched and the profile was released.
        expect(_state(full.path), full.pristineState());
        File(_planPath(full.path)).deleteSync();
        await (await full.open()).close();
      });
    }

    test('a cleanup that fails on an inspection directory that still exists '
        'keeps its file system error form', () async {
      if (_canReadModeZero(temp)) {
        markTestSkipped('the test process can remove a mode-000 directory');
        return;
      }
      full.plan([
        _step(PreflightPoint.beforeFinalCheckpoint, 'lockInspection'),
      ]);
      Object outcome;
      try {
        await (await full.open()).close();
        outcome = 'opened';
      } catch (error) {
        outcome = error;
      } finally {
        final inspection = full.log().last['inspection'] as String;
        if (Directory(inspection).existsSync()) {
          Process.runSync('chmod', ['700', p.join(inspection, _locked)]);
          Directory(inspection).deleteSync(recursive: true);
        }
      }
      // The final checkpoint passed; removing the directory did not.
      expect(outcome, isA<PathAccessException>());
      expect(full.points(), _allPoints);
      expect(_state(full.path), full.pristineState());
      File(_planPath(full.path)).deleteSync();
      await (await full.open()).close();
    });
  });

  group('a source that cannot be read at a checkpoint keeps its file system '
      'error form (S1)', () {
    for (final point in _checkpoints) {
      test('main file made unreadable at ${point.name}: the open fails with '
          'the error reading it, the store untouched and released', () async {
        if (_canReadModeZero(temp)) {
          markTestSkipped('the test process can read a mode-000 file');
          return;
        }
        final mode = File(full.path).statSync().mode & 0x1ff;
        try {
          final points = await full.expectRefused(
            [_step(point, 'unreadable')],
            _changed,
            matcher: isA<PathAccessException>().having(
              (e) => e.path,
              'path',
              full.path,
            ),
          );
          expect(points, _allPoints);
        } finally {
          Process.runSync('chmod', [mode.toRadixString(8), full.path]);
        }
        expect(_state(full.path), full.pristineState());
        File(_planPath(full.path)).deleteSync();
        await (await full.open()).close();
      });
    }
  });

  group('SHM lengths around a word and a chunk: a byte flipped in the source '
      'or the capture refuses, an unchanged SHM opens', () {
    void writeShm(int length) {
      final random = Random(length);
      File('${full.path}-shm').writeAsBytesSync([
        for (var i = 0; i < length; i++) random.nextInt(256),
      ], flush: true);
    }

    for (final length in [0, 1, 7, 8, 9, _chunk - 1, _chunk, _chunk + 1]) {
      test('$length bytes, unchanged, opens', () async {
        writeShm(length);
        full.plan([]);
        await (await full.open()).close();
        expect(full.points(), _allPoints);
      });
      // An empty SHM has no byte to flip; one that grows stands in for it.
      final changes = length == 0
          ? [('grows', 'grow', 0)]
          : {
              for (final offset in {0, length - 1})
                ('byte $offset flipped', 'flip', offset),
            };
      for (final (change, action, offset) in changes) {
        for (final capture in [false, true]) {
          for (final point in _checkpoints) {
            test('$length bytes, ${capture ? 'capture' : 'source'} $change at '
                '${point.name}', () async {
              writeShm(length);
              final points = await full.expectRefused([
                _step(
                  point,
                  action,
                  suffix: '-shm',
                  capture: capture,
                  offset: offset,
                ),
              ], _changed);
              expect(points, _allPoints);
            });
          }
        }
      }
    }
  });

  group('a source change before or during the capture', () {
    for (final (suffix, point) in [
      ('', PreflightPoint.beforeMainCopy),
      ('-wal', PreflightPoint.beforeWalCopy),
      ('-shm', PreflightPoint.beforeShmCopy),
    ]) {
      for (final action in ['grow', 'shrink']) {
        test('${_fileName(suffix)}: $action before its copy leaves a copy '
            'of another length, refused at once', () async {
          final points = await full.expectRefused([
            _step(point, action, suffix: suffix),
          ], _changed);
          expect(
            points,
            _allPoints.sublist(0, _allPoints.indexOf(point.name) + 1),
          );
        });
      }
    }

    test('main file changed after its copy, before the WAL copy, is refused '
        'at the first checkpoint', () async {
      final points = await full.expectRefused([
        _step(PreflightPoint.beforeWalCopy, 'flip', offset: _chunk),
      ], _changed);
      expect(points, _allPoints);
    });

    test('WAL changed after its copy, before the SHM copy, is refused at '
        'the first checkpoint', () async {
      final points = await full.expectRefused([
        _step(PreflightPoint.beforeShmCopy, 'flip', suffix: '-wal', offset: -1),
      ], _changed);
      expect(points, _allPoints);
    });

    test('SHM changed with equal length before its copy is copied whole and '
        'opens', () async {
      full.plan([
        _step(PreflightPoint.beforeShmCopy, 'flip', suffix: '-shm', offset: 5),
      ]);
      final store = await full.open();
      await store.close();
      expect(full.points(), _allPoints);
    });

    test('main file changed with equal length before its copy is inspected '
        'as changed: refused as newer_schema_preserved', () async {
      // Main only: with a WAL, SQLite would read page 1 from the WAL.
      final points = await mainOnly.expectRefused([
        _step(PreflightPoint.beforeMainCopy, 'newerVersion'),
      ], 'newer_schema_preserved');
      expect(points, _allPoints);
    });

    test('WAL removed before its copy fails the copy: no capture, so no '
        'final checkpoint', () async {
      final points = await full.expectRefused([
        _step(PreflightPoint.beforeWalCopy, 'delete', suffix: '-wal'),
      ], 'corrupt_schema_preserved');
      expect(points, ['beforeMainCopy', 'beforeWalCopy']);
    });
  });

  group('refusal precedence (A6)', () {
    void malformWal() =>
        File('${full.path}-wal').writeAsBytesSync(List.filled(64, 0x5a));

    test('a malformed WAL is refused as corrupt_wal_preserved, and the final '
        'checkpoint still runs', () async {
      malformWal();
      final points = await full.expectRefused([], 'corrupt_wal_preserved');
      expect(points, _allPoints);
    });

    // Which WAL is validated: the first byte of the WAL's magic flipped
    // makes that file malformed, in the source or in its capture, at a point
    // before the validation. Undone before the final checkpoint, which would
    // otherwise refuse either way, so the code shows which file was read.
    for (final point in [
      PreflightPoint.beforeShmCopy,
      PreflightPoint.captureComplete,
    ]) {
      test('a source WAL malformed at ${point.name}, after its copy, beside a '
          'well-formed capture is refused by the first comparison, not as '
          'corrupt_wal_preserved', () async {
        final points = await full.expectRefused([
          _step(point, 'flip', suffix: '-wal'),
          _step(PreflightPoint.beforeFinalCheckpoint, 'flip', suffix: '-wal'),
        ], _changed);
        expect(points, _allPoints);
        expect(_state(full.path), full.pristineState());
      });

      test('a captured WAL malformed at ${point.name} beside a well-formed '
          'source is refused as corrupt_wal_preserved', () async {
        final points = await full.expectRefused([
          _step(point, 'flip', suffix: '-wal', capture: true),
          _step(
            PreflightPoint.beforeFinalCheckpoint,
            'flip',
            suffix: '-wal',
            capture: true,
          ),
        ], 'corrupt_wal_preserved');
        expect(points, _allPoints);
        expect(_state(full.path), full.pristineState());
      });

      test('a captured WAL malformed at ${point.name} and left so: the final '
          'checkpoint replaces corrupt_wal_preserved', () async {
        final points = await full.expectRefused([
          _step(point, 'flip', suffix: '-wal', capture: true),
        ], _changed);
        expect(points, _allPoints);
      });
    }

    test('a failure to copy comes before corrupt_wal_preserved, and without '
        'a capture no final checkpoint runs', () async {
      malformWal();
      final points = await full.expectRefused([
        _step(
          PreflightPoint.beforeWalCopy,
          'block',
          suffix: '-wal',
          capture: true,
        ),
      ], 'corrupt_schema_preserved');
      expect(points, ['beforeMainCopy', 'beforeWalCopy']);
    });

    test('a source change replaces corrupt_wal_preserved', () async {
      malformWal();
      await full.expectRefused([
        _step(PreflightPoint.captureComplete, 'flip', offset: -1),
      ], _changed);
    });

    test('the final checkpoint replaces newer_schema_preserved', () async {
      await mainOnly.expectRefused([
        _step(PreflightPoint.beforeMainCopy, 'newerVersion'),
        _step(PreflightPoint.beforeFinalCheckpoint, 'flip', offset: -1),
      ], _changed);
    });

    for (final (name, category, sql) in <(String, String, String)>[
      (
        'an altered schema shape',
        'unknown_schema_preserved',
        'CREATE TABLE synthetic_extra(id TEXT)',
      ),
      (
        'another installation',
        'foreign_profile',
        "UPDATE profile_state SET installation_id='foreign-installation'",
      ),
      (
        'a foreign-key violation',
        'corrupt_schema_preserved',
        "INSERT INTO sets(profile_id,id,kind,revision) SELECT profile_id,'orphan-set','workoutSet',1 FROM profile_state",
      ),
    ]) {
      test(
        '$name keeps $category, and the final checkpoint replaces it',
        () async {
          final native = sqlite.sqlite3.open(mainOnly.path);
          try {
            native
              ..execute('PRAGMA foreign_keys=OFF')
              ..execute(sql);
          } finally {
            native.close();
          }
          expect(File('${mainOnly.path}-wal').existsSync(), isFalse);
          await mainOnly.expectRefused([], category);
          _remove(_logPath(mainOnly.path));
          await mainOnly.expectRefused([
            _step(PreflightPoint.beforeFinalCheckpoint, 'flip', offset: -1),
          ], _changed);
        },
      );
    }
  });

  group('pool recovery runs the same detector (A7)', () {
    for (final (point, offset) in [
      (PreflightPoint.captureComplete, _chunk),
      (PreflightPoint.beforeFinalCheckpoint, -1),
    ]) {
      test('a main file byte changed at ${point.name} refuses; admission '
          'stays closed until an explicit recover', () async {
        final store = await mainOnly.open();
        try {
          final phases = <RecoveryPhase>[];
          final events = store.recoveryEvents.listen(phases.add);
          mainOnly.plan([_step(point, 'flip', offset: offset)]);
          // A statement error takes the preserved close/reopen route.
          await expectLater(
            store.writeTransaction(
              (tx) => tx.execute('INSERT INTO synthetic_missing VALUES(1)'),
            ),
            _category(_changed),
          );
          expect(store.admission, StoreAdmission.closed);
          expect(phases.last, RecoveryPhase.failed);
          final log = mainOnly.log();
          expect(log.last['point'], 'beforeFinalCheckpoint');
          expect(_state(mainOnly.path), log.last['left']);
          for (final entry in log) {
            expect(
              Directory(entry['inspection'] as String).existsSync(),
              isFalse,
            );
          }
          // Undo the change and let an explicit retry recover.
          _remove(_planPath(mainOnly.path));
          _apply(
            _step(point, 'flip', offset: offset),
            mainOnly.path,
            log.last['inspection'] as String,
          );
          await store.recover();
          expect(store.admission, StoreAdmission.open);
          expect(phases.last, RecoveryPhase.ready);
          await events.cancel();
        } finally {
          await store.close();
        }
      });
    }
  });
}

/// Whether this process reads a mode-000 file (as root does), which makes
/// an unreadable capture impossible to stage.
bool _canReadModeZero(Directory temp) {
  final probe = File(p.join(temp.path, 'mode-zero-probe'))
    ..writeAsBytesSync([1]);
  Process.runSync('chmod', ['000', probe.path]);
  try {
    probe.openSync().closeSync();
    return true;
  } on FileSystemException {
    return false;
  } finally {
    probe.deleteSync();
  }
}
