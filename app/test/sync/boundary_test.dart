import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  Iterable<File> dartFiles(String root) => Directory(root)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'));

  test('the sync core is Flutter-free', () {
    final imports = RegExp(r'''^import\s+'([^']+)';''', multiLine: true);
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

  test('C1: the flag is read in one place', () {
    final readers = [
      for (final file in dartFiles('lib'))
        if (file.readAsStringSync().contains("'ALKION_SYNC'")) file.path,
    ];
    expect(readers, ['lib/sync/flag.dart']);
  });

  test('C1: nothing outside lib/sync reaches the new connection yet', () {
    for (final file in dartFiles('lib')) {
      if (file.path.startsWith('lib/sync/')) continue;
      expect(
        file.readAsStringSync(),
        isNot(
          matches(RegExp(r'''import\s+['"][^'"]*sync/(core|adapters|flag)''')),
        ),
        reason: file.path,
      );
    }
  });
}
