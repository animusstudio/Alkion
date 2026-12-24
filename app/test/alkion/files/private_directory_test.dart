import 'dart:io';

import 'package:alkion/files/document_access.dart';
import 'package:alkion/files/private_directory.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/link_free_temp.dart';

void main() {
  late Directory root;
  setUp(() async => root = await linkFreeTemp('alkion-private-directory-'));
  tearDown(() => root.delete(recursive: true));

  Matcher refusal(String code) => throwsA(
    isA<DocumentException>().having(
      (error) => error.category,
      'category',
      code,
    ),
  );

  test('a claimed directory is new and only its owner may enter it', () {
    final claimed = claimPrivateDirectory('${root.path}/dati-è');
    expect(claimed.statSync().type, FileSystemEntityType.directory);
    expect(claimed.statSync().mode & 0x1ff, 0x1c0); // 0700.
  });

  test('an existing name is refused and kept as it is', () async {
    final outside = await Directory('${root.path}/outside').create();
    final file = await File('${root.path}/file').writeAsBytes([7, 255]);
    final link = await Link('${root.path}/link').create(outside.path);
    for (final path in [outside.path, file.path]) {
      expect(
        () => claimPrivateDirectory(path),
        refusal('document_output_requires_fresh_directory'),
      );
    }
    for (final path in [link.path, '${link.path}/child']) {
      expect(
        () => claimPrivateDirectory(path),
        refusal('document_symlink_refused'),
      );
    }
    expect(await file.readAsBytes(), [7, 255]);
    expect(await link.target(), outside.path);
    expect(await outside.list().isEmpty, isTrue);
  });
}
