import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  Iterable<File> dartFiles(String root) => Directory(root)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'));

  test('the sync core is Flutter-free', () {
    final imports = RegExp(
      r'''^(?:import|export|part)\s+'([^']+)'(?:\s|;)''',
      multiLine: true,
    );
    for (final file in dartFiles('lib/sync/core')) {
      for (final match in imports.allMatches(file.readAsStringSync())) {
        final target = match.group(1)!;
        expect(
          target.startsWith('dart:') && target != 'dart:ui' ||
              target.startsWith('package:crypto/') ||
              target == '../../animus/strict_json.dart' ||
              !target.contains('/') && !target.contains(':'),
          isTrue,
          reason: '${file.path}: $target',
        );
      }
    }
  });

  test('the sync engine is Flutter-free and holds no store or SQLite type', () {
    final imports = RegExp(
      r'''^(?:import|export|part)\s+'([^']+)'(?:\s|;)''',
      multiLine: true,
    );
    final engine = dartFiles('lib/sync/engine').toList();
    expect(engine, isNotEmpty);
    for (final file in engine) {
      for (final match in imports.allMatches(file.readAsStringSync())) {
        final target = match.group(1)!;
        expect(
          target.startsWith('dart:') && target != 'dart:ui' ||
              target.startsWith('package:crypto/') ||
              !target.contains(':') && !target.startsWith('../'),
          isTrue,
          reason: '${file.path}: $target',
        );
      }
    }
  });

  test('C1: the flag is read in one place', () {
    final readers = [
      for (final file in dartFiles('lib'))
        if (file.readAsStringSync().contains("'ALKION_SYNC'")) file.path,
    ];
    expect(readers, ['lib/sync/flag.dart']);
  });

  test('C1: only main.dart and the sync screens reach the connection', () {
    // Imports, re-exports and parts all pull a file in.
    final import = RegExp(
      r'''^(?:import|export|part)\s+['"]([^'"]+)['"]''',
      multiLine: true,
    );
    for (final file in dartFiles('lib')) {
      if (file.path.startsWith('lib/sync/')) continue;
      final allowed =
          file.path == 'lib/main.dart' || file.path.startsWith('lib/ui/sync/');
      for (final match in import.allMatches(file.readAsStringSync())) {
        final target = match.group(1)!;
        final resolved = target.startsWith('package:alkion/')
            ? 'lib/${target.substring('package:alkion/'.length)}'
            : target.contains(':')
            ? null
            : Uri.parse('${file.parent.path}/').resolve(target).path;
        if (resolved == null) continue;
        expect(
          allowed || !resolved.startsWith('lib/sync/'),
          isTrue,
          reason: '${file.path} imports $target',
        );
      }
    }
  });

  test('C1: only main.dart turns the connection on', () {
    final readers = [
      for (final file in dartFiles('lib'))
        if (!file.path.startsWith('lib/sync/') &&
            file.readAsStringSync().contains('alkionSyncEnabled'))
          file.path,
    ];
    expect(readers, ['lib/main.dart']);
  });
}
