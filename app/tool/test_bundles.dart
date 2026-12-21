// Writes the bundled test entry files and guards that every test runs once.
//
// `flutter test` compiles each test file on its own. A bundle imports many test
// files and runs each one's `main` inside a `group` named after the file, so one
// compile covers them all. Tests in one bundle run one after another, so the
// suite is cut into more bundles than a runner has cores, and `flutter test`
// runs the bundles side by side.
//
// Run from app/ (the Makefile does):
//   dart run tool/test_bundles.dart [--bundles N] [--shards S]
//       write N bundles split over S CI jobs, then guard them
//   dart run tool/test_bundles.dart --check
//       guard the written bundles only
//
// Output in .dart_tool/test_bundles/: bundle_<i>_test.dart, shard_<s>.txt (the
// files one CI job runs: its bundles, plus the isolated files in shard 1) and
// all.txt (every bundle and isolated file, for one local run).
//
// Files are balanced by their recorded run time (tool/test_bundles_times.txt;
// a file not in it counts as the median), the longest first into the lightest
// bundle, and the bundles the same way over the shards; ties break on the path,
// so the same tree always gives the same bundles. Refresh the times from a
// bundled run's JSON report:
//   dart run tool/test_bundles.dart --record <report.json>
//
// The guard fails when a test file under test/ is in no bundle and not
// isolated, is in more than one place, or an isolation entry names a missing
// file. A file whose `main` is not a plain `void main()` cannot share a bundle
// (a group body must be synchronous); it fails the guard until it is fixed or
// isolated.
//
// Run alone, a file that declares no widget test never starts the flutter_test
// binding, so its HttpClient is real. In a bundle another file has started it,
// and the binding answers every request with a mock 400. The bundle gives such
// files the real HttpClient back while they run (`_withoutTestHttp`).
import 'dart:convert';
import 'dart:io';

const outputDir = '.dart_tool/test_bundles';
const isolationList = 'tool/test_bundles_isolated.txt';
const timesFile = 'tool/test_bundles_times.txt';
const defaultBundles = 24;
const defaultShards = 3;

final _plainMain = RegExp(r'^void main\(\)', multiLine: true);
final _usesBinding = RegExp(
  'testWidgets|WidgetTester|pumpWidget|ensureInitialized|'
  'TestWidgetsFlutterBinding',
);
final _bundleName = RegExp(r'^bundle_(\d+)_test\.dart$');
final _import = RegExp(r"^import '\.\./\.\./(test/[^']+)' as (f\d+);$");
final _group = RegExp(
  r"^  group\('([^']+)', (?:\(\) => _withoutTestHttp\()?(f\d+)\.main\)?\);$",
);
const _withoutTestHttp = '''
// The real HttpClient for a file that never starts the flutter_test binding.
void _withoutTestHttp(void Function() body) {
  HttpOverrides? binding;
  setUpAll(() {
    binding = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() => HttpOverrides.global = binding);
  body();
}''';

void main(List<String> args) {
  var bundles = defaultBundles;
  var shards = defaultShards;
  var checkOnly = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--check':
        checkOnly = true;
      case '--bundles' when i + 1 < args.length:
        bundles = int.tryParse(args[++i]) ?? 0;
      case '--shards' when i + 1 < args.length:
        shards = int.tryParse(args[++i]) ?? 0;
      case '--record' when i + 1 < args.length:
        _record(args[++i]);
        return;
      default:
        _usage('unknown argument ${args[i]}');
    }
  }
  if (shards < 1 || bundles < shards) {
    _usage('--shards must be positive and --bundles at least --shards');
  }
  if (!File('pubspec.yaml').existsSync() || !Directory('test').existsSync()) {
    _usage('run from the app directory');
  }

  final problems = <String>[];
  final isolated = _readIsolation(problems);
  final tests = _discover();
  if (!checkOnly) _write(tests, isolated, bundles, shards);
  problems.addAll(_guard(tests, isolated));
  if (problems.isNotEmpty) {
    stderr.writeln('test bundles: ${problems.length} problem(s)');
    for (final problem in problems) {
      stderr.writeln('  $problem');
    }
    exit(1);
  }
}

Never _usage(String message) {
  stderr.writeln('test_bundles: $message');
  stderr.writeln(
    'usage: dart run tool/test_bundles.dart '
    '[--bundles N] [--shards S] [--check] [--record <report.json>]',
  );
  exit(2);
}

/// Every `*_test.dart` under test/, as a sorted `test/...` path.
List<String> _discover() {
  final tests = [
    for (final entity in Directory('test').listSync(recursive: true))
      if (entity is File && entity.path.endsWith('_test.dart'))
        entity.path.replaceAll(r'\', '/'),
  ]..sort();
  return tests;
}

/// Isolation entries: `test/path_test.dart — reason`, `#` starts a comment.
Map<String, String> _readIsolation(List<String> problems) {
  final file = File(isolationList);
  final entries = <String, String>{};
  if (!file.existsSync()) {
    problems.add('$isolationList is missing');
    return entries;
  }
  final lines = file.readAsLinesSync();
  for (var n = 0; n < lines.length; n++) {
    final line = lines[n].trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final where = '$isolationList:${n + 1}';
    final parts = line.split(' — ');
    final path = parts.first.trim();
    final reason = parts.length > 1 ? parts.skip(1).join(' — ').trim() : '';
    if (reason.isEmpty) {
      problems.add('$where: write `$path — <reason>`');
    }
    if (!path.startsWith('test/') || !path.endsWith('_test.dart')) {
      problems.add('$where: $path is not a test/**/*_test.dart path');
    } else if (!File(path).existsSync()) {
      problems.add('$where: $path does not exist');
    }
    if (entries.containsKey(path)) {
      problems.add('$where: $path is listed twice');
    }
    entries[path] = reason;
  }
  return entries;
}

/// Recorded milliseconds per test file.
Map<String, int> _readTimes() {
  final file = File(timesFile);
  if (!file.existsSync()) return {};
  return {
    for (final line in file.readAsLinesSync())
      if (line.split(' ') case [
        final path,
        final seconds,
      ] when path.startsWith('test/'))
        path: ((double.tryParse(seconds) ?? 0) * 1000).round(),
  };
}

/// Writes the run time of each bundled file from a `--reporter json` log.
void _record(String report) {
  final names = <int, String>{};
  final started = <int, int>{};
  final times = <String, int>{};
  for (final line in File(report).readAsLinesSync()) {
    if (!line.startsWith('{')) continue;
    final event = jsonDecode(line) as Map<String, Object?>;
    switch (event['type']) {
      case 'testStart':
        final test = event['test'] as Map<String, Object?>;
        names[test['id'] as int] = test['name'] as String;
        started[test['id'] as int] = event['time'] as int;
      case 'testDone':
        final id = event['testID'] as int;
        final file = names[id]!.split(' ').first;
        if (!file.endsWith('_test.dart')) continue;
        final path = 'test/$file';
        times[path] =
            (times[path] ?? 0) + (event['time'] as int) - started[id]!;
    }
  }
  if (times.isEmpty) {
    stderr.writeln('test_bundles: $report holds no bundled test times');
    exit(1);
  }
  final paths = times.keys.toList()..sort();
  File(timesFile).writeAsStringSync(
    [
      '# Seconds each test file took in a bundled run; written by',
      '# `dart run tool/test_bundles.dart --record <report.json>`. Only balances',
      '# the bundles: a missing or stale entry never fails a run.',
      for (final path in paths)
        '$path ${(times[path]! / 1000).toStringAsFixed(1)}',
    ].join('\n'),
  );
  stdout.writeln('test_bundles: recorded ${paths.length} files in $timesFile');
}

int _lightest(List<int> weights) {
  var lightest = 0;
  for (var i = 1; i < weights.length; i++) {
    if (weights[i] < weights[lightest]) lightest = i;
  }
  return lightest;
}

bool _bundleable(String path) =>
    _plainMain.hasMatch(File(path).readAsStringSync());

void _write(
  List<String> tests,
  Map<String, String> isolated,
  int bundles,
  int shards,
) {
  final times = _readTimes();
  final recorded = times.values.toList()..sort();
  final median = recorded.isEmpty ? 1 : recorded[recorded.length ~/ 2];
  final candidates = [
    for (final path in tests)
      if (!isolated.containsKey(path) && _bundleable(path))
        (path: path, size: times[path] ?? median),
  ];
  candidates.sort(
    (a, b) =>
        a.size != b.size ? b.size.compareTo(a.size) : a.path.compareTo(b.path),
  );
  final members = List.generate(bundles, (_) => <String>[]);
  final weight = List.filled(bundles, 0);
  for (final test in candidates) {
    final i = _lightest(weight);
    members[i].add(test.path);
    weight[i] += test.size;
  }
  // The heaviest bundles first, each into the lightest shard.
  final byWeight = List.generate(bundles, (i) => i)
    ..sort((a, b) => weight[b].compareTo(weight[a]));
  final shardOf = List.filled(bundles, 0);
  final shardWeight = List.filled(shards, 0);
  for (final b in byWeight) {
    final s = _lightest(shardWeight);
    shardOf[b] = s;
    shardWeight[s] += weight[b];
  }

  final dir = Directory(outputDir);
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  final bundlePaths = <String>[];
  for (var i = 0; i < bundles; i++) {
    final paths = members[i]..sort();
    final name = 'bundle_${i + 1}_test.dart';
    final out = StringBuffer()
      ..writeln('// Generated by tool/test_bundles.dart; do not edit.')
      ..writeln("import 'dart:io';")
      ..writeln()
      ..writeln("import 'package:flutter_test/flutter_test.dart';")
      ..writeln();
    for (var k = 0; k < paths.length; k++) {
      out.writeln("import '../../${paths[k]}' as f$k;");
    }
    out
      ..writeln()
      ..writeln('void main() {');
    for (var k = 0; k < paths.length; k++) {
      final name = paths[k].substring(5);
      final plain = !_usesBinding.hasMatch(File(paths[k]).readAsStringSync());
      out.writeln(
        plain
            ? "  group('$name', () => _withoutTestHttp(f$k.main));"
            : "  group('$name', f$k.main);",
      );
    }
    out
      ..writeln('}')
      ..writeln()
      ..writeln(_withoutTestHttp);
    File('$outputDir/$name').writeAsStringSync(out.toString());
    bundlePaths.add('$outputDir/$name');
  }
  final isolatedPaths = isolated.keys.toList()..sort();
  for (var s = 0; s < shards; s++) {
    File('$outputDir/shard_${s + 1}.txt').writeAsStringSync(
      [
        // Longest first, so a long bundle does not start last.
        for (final b in byWeight)
          if (shardOf[b] == s) bundlePaths[b],
        if (s == 0) ...isolatedPaths,
      ].join('\n'),
    );
  }
  File('$outputDir/all.txt').writeAsStringSync(
    [for (final b in byWeight) bundlePaths[b], ...isolatedPaths].join('\n'),
  );
}

/// Checks the written bundles and shard lists against the tree.
List<String> _guard(List<String> tests, Map<String, String> isolated) {
  final problems = <String>[];
  final places = {for (final path in tests) path: <String>[]};
  void place(String path, String where) {
    if (places[path] case final list?) {
      list.add(where);
    } else {
      problems.add('$where runs $path, which is not a test file under test/');
    }
  }

  // A missing isolated file is already reported with its line.
  for (final path in isolated.keys) {
    if (File(path).existsSync()) place(path, isolationList);
  }

  final dir = Directory(outputDir);
  final bundles = <String>[];
  if (dir.existsSync()) {
    for (final entity in dir.listSync()) {
      final name = entity.uri.pathSegments.last;
      if (_bundleName.hasMatch(name)) bundles.add('$outputDir/$name');
    }
  }
  bundles.sort();
  if (bundles.isEmpty) problems.add('no bundles in $outputDir');
  for (final bundle in bundles) {
    final imports = <String, String>{};
    final grouped = <String>{};
    for (final line in File(bundle).readAsLinesSync()) {
      if (_import.firstMatch(line) case final m?) {
        imports[m[2]!] = m[1]!;
      } else if (_group.firstMatch(line) case final m?) {
        final path = imports[m[2]!];
        if (path == null || m[1] != path.substring(5) || !grouped.add(m[2]!)) {
          problems.add('$bundle: malformed group `${line.trim()}`');
        }
      }
    }
    for (final MapEntry(key: prefix, value: path) in imports.entries) {
      if (!grouped.contains(prefix)) {
        problems.add('$bundle imports $path but never runs it');
      }
      place(path, bundle);
    }
  }

  // Every bundle and isolated file is in exactly one shard.
  final shards = <String, int>{};
  for (var i = 1; File('$outputDir/shard_$i.txt').existsSync(); i++) {
    for (final line in File('$outputDir/shard_$i.txt').readAsLinesSync()) {
      if (line.isNotEmpty) shards[line] = (shards[line] ?? 0) + 1;
    }
  }
  for (final entry in [...bundles, ...isolated.keys]) {
    final count = shards[entry] ?? 0;
    if (count != 1) problems.add('$entry is in $count shards, not 1');
  }

  for (final MapEntry(key: path, value: where) in places.entries) {
    if (where.length > 1) {
      problems.add('$path runs more than once: ${where.join(', ')}');
    } else if (where.isEmpty) {
      problems.add(
        _bundleable(path)
            ? '$path is in no bundle and not isolated; regenerate the bundles'
            : '$path is in no bundle: its main is not a plain `void main()`; '
                  'make it one or add it to $isolationList',
      );
    }
  }
  return problems;
}
