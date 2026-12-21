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

  test('C2: the engine holds no network, file or timer code; its requests '
      'go through the one adapter over the transport (E15)', () {
    for (final file in dartFiles('lib/sync/engine')) {
      final source = file.readAsStringSync();
      for (final word in const [
        "'dart:io'",
        'HttpClient',
        'Socket',
        'Timer',
        'Future.delayed',
        'sleep(',
      ]) {
        expect(source.contains(word), isFalse, reason: '${file.path}: $word');
      }
    }
    final adapters = [
      for (final file in dartFiles('lib'))
        if (file.readAsStringSync().contains('implements SyncApi')) file.path,
    ];
    expect(adapters, ['lib/sync/adapters/http_sync_api.dart']);
    // The adapter has no HTTP client of its own.
    final adapter = File(adapters.single).readAsStringSync();
    expect(adapter.contains("'dart:io'"), isFalse);
    expect(adapter.contains('HttpClient'), isFalse);
    expect(adapter.contains("'../core/transport.dart'"), isTrue);
  });

  test('C2: the engine is built in one place, behind the flag and a '
      'signed-in connection', () {
    final builders = [
      for (final file in dartFiles('lib'))
        if (RegExp(
          r'\bSyncEngine(<[^>]*>)?\(',
        ).hasMatch(file.readAsStringSync()))
          file.path,
    ]..sort();
    expect(builders, [
      'lib/sync/engine/sync_engine.dart',
      'lib/sync/engine_binding.dart',
    ]);
    final binding = File('lib/sync/engine_binding.dart').readAsStringSync();
    expect(
      binding.contains(
        'if (!enabled || connection == null || !connection.signedIn) '
        'return null;',
      ),
      isTrue,
    );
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
