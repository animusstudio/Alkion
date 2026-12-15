// Every bundle file is hashed through `catalogFileSha256` and decoded
// through `catalogFileJson` (spec 2026-12-14-startup-draft-saving S5, A12),
// so the load counter sees every pass over a file. A raw JSON decode, UTF-8
// decode or SHA-256 anywhere in lib/catalog fails here unless its line is in
// the allow-list below, each entry with the reason it is not a file pass.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Calls that decode or hash bytes without the counter seeing them.
const _raw = [
  'jsonDecode(',
  'json.decode(',
  'JsonDecoder(',
  'utf8.decode(',
  'utf8.decoder',
  'Utf8Decoder(',
  'String.fromCharCodes(',
  'sha256.',
  '_sha256(',
  'package:crypto/',
];

/// `<file>: <trimmed line>` → why that raw call is not a pass over a file.
const _allowed = {
  'catalog_bundle.dart: return sha256.convert(bytes).toString();':
      'catalogFileSha256 itself: the one hash of a bundle file, counted',
  'catalog_bundle.dart: return jsonDecode(utf8.decode(bytes));':
      'catalogFileJson itself: the one decode of a bundle file, counted',
  'catalog_bundle.dart: sha256.convert(utf8.encode(value)).toString();':
      'catalogHash hashes canonical JSON text built in memory, not file bytes',
  "catalog_bundle.dart: import 'package:crypto/crypto.dart';":
      'for the two hashes above',
  'catalog_public_bundle.dart: publicCanonicalBytes(jsonDecode(embedded)),':
      'parses the schema text compiled into the app; the bundled schema copy '
      'it is compared with goes through catalogFileJson',
  'catalog_public_bundle.dart: return _sha256(':
      'the export digest hashes the listing lines built from the digests, '
      'not a file',
  'catalog_public_bundle.dart: '
          'String _sha256(List<int> bytes) => sha256.convert(bytes).toString();':
      'the helper behind the export digest, called only there',
  "catalog_public_bundle.dart: import 'package:crypto/crypto.dart';":
      'for the export digest helper',
  'catalog_normalize.dart: '
          'String catalogLiteralKey(String text) => String.fromCharCodes(':
      'folds full-width letters of search text: runes of a string, not file '
      'bytes',
  'muscle_schema.dart: final root = jsonDecode(text);':
      'parses a JSON schema compiled into the app, not a bundle file',
};

void main() {
  test('lib/catalog decodes and hashes bundle files only through the shared '
      'helpers', () {
    final found = <String, int>{};
    final files =
        Directory('lib/catalog')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);
    for (final file in files) {
      final name = p.relative(file.path, from: 'lib/catalog');
      for (final line in file.readAsLinesSync()) {
        final code = line.trim();
        if (code.startsWith('//')) continue;
        if (!_raw.any(code.contains)) continue;
        final key = '$name: $code';
        found[key] = (found[key] ?? 0) + 1;
      }
    }
    expect(
      found.keys.where((key) => !_allowed.containsKey(key)).toList(),
      isEmpty,
      reason: 'a raw decode or hash outside catalogFileJson/catalogFileSha256',
    );
    expect(
      _allowed.keys.where((key) => !found.containsKey(key)).toList(),
      isEmpty,
      reason: 'an allow-list entry no longer matches the source',
    );
    expect(
      found.entries.where((e) => e.value != 1).map((e) => e.key).toList(),
      isEmpty,
      reason: 'each allowed line appears once',
    );
  });
}
