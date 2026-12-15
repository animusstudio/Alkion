// One catalog load hashes each file once and JSON-decodes each JSON file
// once, and computes the catalog execution hash once (spec
// 2026-12-14-startup-draft-saving, S5 and A12), counted through the loader's
// test counter. The reader is what the startup loader runs in its worker.
import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_fingerprint.dart';
import 'public_catalog_bundle_fixture.dart';
import 'public_catalog_fixture.dart';

Map<String, List<int>> _committedFiles() {
  final root = Directory('assets/catalog');
  return {
    for (final file in root.listSync(recursive: true).whereType<File>())
      file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): file
          .readAsBytesSync(),
  };
}

/// Reads [files] with a counter installed and checks that every file was
/// hashed exactly once, every JSON file decoded exactly once, nothing else
/// hashed or decoded, and the execution hash computed once.
void _expectOnePass(
  Map<String, List<int>> files,
  PublicCatalogApproval approval,
) {
  final counter = CatalogLoadCounter();
  final read = counter.run(
    () => readPublicCatalogBundle(files, expectedApproval: approval),
  );
  expect(read.approval, approval);
  final json = files.keys.where((p) => p.endsWith('.json')).toSet();
  expect(json, containsAll(['catalog.json', 'muscles.json', 'browse.json']));
  for (final MapEntry(key: path, value: bytes) in files.entries) {
    expect(counter.hashes[bytes], 1, reason: 'hashes of $path');
    expect(
      counter.decodes[bytes],
      json.contains(path) ? 1 : isNull,
      reason: 'decodes of $path',
    );
  }
  expect(counter.hashes, hasLength(files.length));
  expect(counter.decodes, hasLength(json.length));
  expect(counter.executionHashes, 1);
}

void main() {
  test('the bundled export: one hash and one decode per file', () {
    final files = _committedFiles();
    expect(files, hasLength(13));
    _expectOnePass(files, approvedPublicCatalog);
  });

  test('a synthetic bundle with notices and schema copies: the same', () {
    final files = publicBundleFiles(
      PublicCatalogFixture(),
      extra: {...publicBundleNotices(), ...publicBundleSchemaCopies()},
    );
    _expectOnePass(files, publicBundleApproval(files));
  });

  test('the bytes entry point also reads each file once', () {
    final f = PublicCatalogFixture();
    final catalog = f.catalogBytes, muscles = f.muscleBytes;
    final scopes = f.scopeBytes, browse = f.browseBytes;
    final counter = CatalogLoadCounter();
    final bundle = counter.run(
      () => CatalogBundle.fromBytes(
        catalog,
        muscleBundleBytes: muscles,
        trustedScopeRegistryBytes: scopes,
        browseBytes: browse,
        browseSha256: sha256.convert(browse).toString(),
        browseRevision: PublicCatalogFixture.browseRevision,
        sourceSha256: PublicCatalogFixture.browseSourceSha256,
      ),
    );
    expect(bundle.browse, isNotNull);
    expect(counter.hashes[catalog], 1);
    expect(counter.hashes[muscles], 1);
    expect(counter.hashes[browse], 1);
    expect(counter.hashes[scopes], isNull);
    for (final bytes in [catalog, muscles, scopes, browse]) {
      expect(counter.decodes[bytes], 1);
    }
    expect(counter.executionHashes, 1);
  });

  test('no counter is installed outside its zone', () {
    final counter = CatalogLoadCounter();
    final files = publicBundleFiles(PublicCatalogFixture());
    readPublicCatalogBundle(files);
    expect(counter.hashes, isEmpty);
    expect(counter.decodes, isEmpty);
    expect(counter.executionHashes, 0);
  });

  test('the decoded values are only read: frozen inputs build the same '
      'catalog', () {
    final files = _committedFiles();
    Map<String, dynamic> frozen(String path) =>
        catalogFrozen(jsonDecode(utf8.decode(files[path]!)))
            as Map<String, dynamic>;
    String digest(String path) => sha256.convert(files[path]!).toString();
    final manifest = frozen('manifest.json');
    final catalog = frozen('catalog.json');
    // Any write into a frozen value throws UnsupportedError, which the
    // builders would report as a malformed catalog.
    final bundle = CatalogBundle.fromDecoded(
      (value: catalog, sha256: digest('catalog.json')),
      expectedSha256: digest('catalog.json'),
      muscleBundle: (
        value: frozen('muscles.json'),
        sha256: digest('muscles.json'),
      ),
      trustedScopeRegistry: frozen('muscle-scopes.json'),
      browse: (value: frozen('browse.json'), sha256: digest('browse.json')),
      browseSha256: digest('browse.json'),
      browseRevision: manifest['browse_classification_revision'] as String,
      sourceSha256: manifest['source_artifacts']['catalog_sha256'] as String,
    );
    expect(
      catalogFingerprint(bundle),
      catalogFingerprint(
        readPublicCatalogBundle(
          files,
          expectedApproval: approvedPublicCatalog,
        ).bundle,
      ),
    );
  });
}
