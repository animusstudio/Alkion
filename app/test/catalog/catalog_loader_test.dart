// The startup catalog loader: the bundled public export, pinned by the
// approved pair. A refused bundle is unavailable, never a launch failure.
import 'dart:io';

import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:flutter_test/flutter_test.dart';

import 'public_catalog_bundle_fixture.dart';
import 'public_catalog_fixture.dart';

List<int> _flipped(List<int> bytes) {
  final copy = [...bytes];
  copy[copy.length ~/ 2] ^= 0x01;
  return copy;
}

/// The committed bundle as read from disk, keyed like the asset read.
Map<String, List<int>> _committedFiles() {
  final root = Directory('assets/catalog');
  return {
    for (final file in root.listSync(recursive: true).whereType<File>())
      file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): file
          .readAsBytesSync(),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('synthetic bundle', () {
    final files = publicBundleFiles(
      PublicCatalogFixture(),
      extra: {...publicBundleNotices(), ...publicBundleSchemaCopies()},
    );
    final approval = publicBundleApproval(files);
    Future<CatalogInput> load(
      Map<String, List<int>> files, {
      PublicCatalogApproval? pair,
    }) => loadBundledCatalog(
      approval: pair ?? approval,
      readFiles: () async => files,
    );

    test('loads with its approval pair', () async {
      final input = await load(files);
      expect(input.unavailable, isFalse);
      expect(input.bundle!.isPublic, isTrue);
      expect(input.bundle!.browse, isNotNull);
    });

    test('another approval pair is unavailable', () async {
      for (final pair in [
        approvedPublicCatalog,
        PublicCatalogApproval(
          exportDigest: approval.exportDigest,
          manifestSha256: approvedPublicCatalog.manifestSha256,
        ),
        PublicCatalogApproval(
          exportDigest: approvedPublicCatalog.exportDigest,
          manifestSha256: approval.manifestSha256,
        ),
      ]) {
        final input = await load(files, pair: pair);
        expect(input.unavailable, isTrue);
        expect(input.bundle, isNull);
      }
    });

    test(
      'a one-byte change, an extra or a missing file is unavailable',
      () async {
        final cases = <String, Map<String, List<int>>>{
          for (final path in files.keys)
            'changed $path': {...files, path: _flipped(files[path]!)},
          'extra file': {...files, 'review.json': files['catalog.json']!},
          'extra schema': {
            ...files,
            'schemas/review.schema.json': files['schemas/catalog.schema.json']!,
          },
          for (final path in files.keys)
            'missing $path': {...files}..remove(path),
        };
        for (final MapEntry(key: name, value: bundle) in cases.entries) {
          final input = await load(bundle);
          expect(input.unavailable, isTrue, reason: name);
          expect(input.bundle, isNull, reason: name);
        }
      },
    );

    test('a failed asset read is unavailable', () async {
      final input = await loadBundledCatalog(
        approval: approval,
        readFiles: () async => throw const FileSystemException('synthetic'),
      );
      expect(input.unavailable, isTrue);
    });
  });

  group('bundled export', () {
    test('loads from the assets with the approved pair and no flag', () async {
      final input = await loadBundledCatalog(approval: approvedPublicCatalog);
      expect(input.unavailable, isFalse);
      expect(input.bundle!.isPublic, isTrue);
      expect(input.bundle!.browse, isNotNull);
    });

    test('the assets hold exactly the committed bundle', () async {
      final committed = _committedFiles();
      expect(committed, hasLength(13));
      final input = await loadBundledCatalog(
        approval: approvedPublicCatalog,
        readFiles: () async => committed,
      );
      expect(input.bundle, isNotNull);
    });

    test('a one-byte change to any bundled file is unavailable', () async {
      final committed = _committedFiles();
      for (final path in committed.keys) {
        final input = await loadBundledCatalog(
          approval: approvedPublicCatalog,
          readFiles: () async => {
            ...committed,
            path: _flipped(committed[path]!),
          },
        );
        expect(input.unavailable, isTrue, reason: path);
      }
    });

    test('the approval pair agrees with the Makefile and importer tests', () {
      String only(String text, String pattern) {
        final matches = RegExp(
          pattern,
          multiLine: true,
        ).allMatches(text).toList();
        expect(matches, hasLength(1), reason: pattern);
        return matches.single.group(1)!;
      }

      final makefile = File('Makefile').readAsStringSync();
      final importerTest = File(
        'tool/test_import_public_catalog.py',
      ).readAsStringSync();
      expect(
        only(
          makefile,
          r'^override CATALOG_APPROVED_EXPORT_DIGEST := ([0-9a-f]{64})$',
        ),
        approvedPublicCatalog.exportDigest,
      );
      expect(
        only(
          makefile,
          r'^override CATALOG_APPROVED_MANIFEST_SHA256 := ([0-9a-f]{64})$',
        ),
        approvedPublicCatalog.manifestSha256,
      );
      expect(
        only(importerTest, r"^APPROVED_EXPORT_DIGEST = '([0-9a-f]{64})'$"),
        approvedPublicCatalog.exportDigest,
      );
      expect(
        only(importerTest, r"^APPROVED_MANIFEST_SHA256 = '([0-9a-f]{64})'$"),
        approvedPublicCatalog.manifestSha256,
      );
    });
  });
}
