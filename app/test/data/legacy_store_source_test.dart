import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // The app no longer reads the pre-catalog `reps-compat/1` model: no
  // `reps_compat1_*` view and no `legacy_local_*` column may appear in lib/.
  //
  // One file is exempt. lib/store/schema.dart holds the digest-pinned
  // migration chain: migration 3 must keep creating those views byte for
  // byte (its digest is recorded in every existing store), and the later
  // migration that drops them has to name them. Schema text there is not a
  // reader.
  const exempt = 'lib/store/schema.dart';

  test('no lib file names a reps-compat/1 view or legacy_local_ column', () {
    final pattern = RegExp(r'reps_compat1_|legacy_local_');
    final hits = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.replaceAll(r'\', '/') != exempt)
        .toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      final source = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
      for (final m in pattern.allMatches(source)) {
        final line = '\n'.allMatches(source.substring(0, m.start)).length + 1;
        hits.add('${file.path}:$line');
      }
    }
    expect(hits, isEmpty);
  });

  test('the exempt schema file is the migration chain that names them', () {
    // Keeps the exemption honest: it covers one existing file, which holds
    // the schema text and no other reader.
    final source = File(exempt).readAsStringSync();
    expect(source, contains('CREATE VIEW reps_compat1_legacy_local'));
  });
}
