// The decoded entry points keep the second safeguards of the bytes entry
// points (spec 2026-12-14-startup-draft-saving S5): the reader checks each
// digest and reference first, so these checks are reached only by a direct
// caller. A wrong digest or reference is refused with the message the bytes
// path gives for the same mismatch.
import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _file(String path) => File('assets/catalog/$path').readAsBytesSync();

Map<String, dynamic> _json(List<int> bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

String _refusal(Object? Function() read) {
  try {
    read();
    return 'accepted';
  } on CatalogFormatException catch (e) {
    return e.message;
  } on Object catch (e) {
    return 'error ${e.runtimeType}';
  }
}

void main() {
  final catalogBytes = _file('catalog.json'),
      muscleBytes = _file('muscles.json'),
      scopeBytes = _file('muscle-scopes.json'),
      browseBytes = _file('browse.json');
  final catalog = _json(catalogBytes),
      muscles = _json(muscleBytes),
      scopes = _json(scopeBytes),
      browse = _json(browseBytes);
  final catalogSha = _sha(catalogBytes),
      muscleSha = _sha(muscleBytes),
      browseSha = _sha(browseBytes);
  final wrong = '0' * 64;
  final changedMuscles = [...muscleBytes]..[muscleBytes.length - 1] ^= 1;

  test('the inputs are the accepted bundled export', () {
    final files = {
      for (final file in Directory(
        'assets/catalog',
      ).listSync(recursive: true).whereType<File>())
        file.path.substring('assets/catalog/'.length): file.readAsBytesSync(),
    };
    final bundle = readPublicCatalogBundle(
      files,
      expectedApproval: approvedPublicCatalog,
    ).bundle;
    expect(bundle.digest, catalogSha);
    expect(bundle.browse?.digest, browseSha);
  });

  test('a catalog digest other than the expected one', () {
    final bytes = _refusal(
      () => CatalogBundle.fromBytes(catalogBytes, expectedSha256: wrong),
    );
    final decoded = _refusal(
      () => CatalogBundle.fromDecoded((
        value: catalog,
        sha256: catalogSha,
      ), expectedSha256: wrong),
    );
    expect(bytes, 'Catalog digest mismatch');
    expect(decoded, bytes);
  });

  test('a browse digest other than the expected one', () {
    CatalogBrowse fromBytes() => CatalogBrowse.fromBytes(
      browseBytes,
      catalogDigest: catalogSha,
      catalogRevision: '',
      catalogVariants: const {},
      sourceSha256: '',
      expectedSha256: wrong,
      expectedRevision: '',
    );
    CatalogBrowse fromDecoded() => CatalogBrowse.fromDecoded(
      browse,
      digest: browseSha,
      catalogDigest: catalogSha,
      catalogRevision: '',
      catalogVariants: const {},
      sourceSha256: '',
      expectedSha256: wrong,
      expectedRevision: '',
    );
    expect(_refusal(fromBytes), 'Browse digest mismatch');
    expect(_refusal(fromDecoded), _refusal(fromBytes));
  });

  group('a muscle file the catalog does not reference', () {
    final ref = catalog['muscle_bundle_ref'] as Map<String, dynamic>;
    final cases = <String, (Map<String, dynamic>, List<int>, String)>{
      'another digest in the reference': (
        {
          ...catalog,
          'muscle_bundle_ref': {...ref, 'sha256': wrong},
        },
        muscleBytes,
        muscleSha,
      ),
      'another namespace in the reference': (
        {
          ...catalog,
          'muscle_bundle_ref': {...ref, 'namespace': 'other'},
        },
        muscleBytes,
        muscleSha,
      ),
      'a changed muscle file': (catalog, changedMuscles, _sha(changedMuscles)),
    };
    for (final MapEntry(key: name, value: (root, bytes, digest))
        in cases.entries) {
      test(name, () {
        final fromBytes = _refusal(
          () => CatalogMuscleBundle.fromBytes(
            bytes,
            root,
            scopeBytes,
            catalogSha,
          ),
        );
        final fromDecoded = _refusal(
          () => CatalogMuscleBundle.fromDecoded(
            muscles,
            digest: digest,
            catalog: root,
            trustedScopeRegistry: scopes,
            catalogDigest: catalogSha,
          ),
        );
        expect(fromBytes, 'Muscle bundle reference mismatch');
        expect(fromDecoded, fromBytes);
      });
    }
  });
}
