import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'catalog.dart';
import 'catalog_public_bundle.dart';

/// The owner-approved public catalog export (G2, plan
/// `2026-11-23-public-catalog-bundle`): the manifest's export digest and the
/// SHA-256 of the `manifest.json` bytes. [readPublicCatalogBundle] checks
/// structure, lineage and reachability only, so this pair alone pins the
/// content; a different export needs a new approval first. `app/Makefile` and
/// `tool/test_import_public_catalog.py` repeat it, and a test keeps all three
/// equal.
const approvedPublicCatalog = PublicCatalogApproval(
  exportDigest:
      'a8d847744b53799167da880939018c4f2ad2df300b54b536b540059c19f33e28',
  manifestSha256:
      '074a1e5117b03b12c34de834c543552e33f3e2e85cf62bd5a9a558e8df5479ed',
);

/// The bundled export's asset folder. `pubspec.yaml` declares it and its
/// `schemas/` folder, so every build ships the same 13 files.
const publicCatalogAssets = 'assets/catalog/';

/// The catalog startup received: the verified bundle, nothing (test
/// injection only) or [unavailable], which shows the "catalog not included"
/// state.
class CatalogInput {
  const CatalogInput({this.bundle, this.unavailable = false});
  final CatalogBundle? bundle;
  final bool unavailable;
}

/// Loads the bundled public catalog and verifies it as the export [approval]
/// names, off the UI isolate.
///
/// Every asset under [publicCatalogAssets] is read, so an extra file is
/// refused as well as a missing, changed or forbidden one. Any refusal yields
/// `CatalogInput(unavailable: true)`; a bad bundle never prevents local
/// startup. [readFiles] replaces the asset read in tests; it returns the files
/// keyed by their path inside the bundle folder.
Future<CatalogInput> loadBundledCatalog({
  required PublicCatalogApproval approval,
  @visibleForTesting Future<Map<String, List<int>>> Function()? readFiles,
}) async {
  try {
    final files = await (readFiles ?? _readBundledAssets)();
    // Hashing and validating the bundle off the UI thread keeps the startup
    // frames drawing.
    final bundle = await Isolate.run(
      () => readPublicCatalogBundle(files, expectedApproval: approval).bundle,
    );
    return CatalogInput(bundle: bundle);
  } on Object {
    return const CatalogInput(unavailable: true);
  }
}

Future<Map<String, List<int>>> _readBundledAssets() async {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  final files = <String, List<int>>{};
  for (final path in manifest.listAssets()) {
    if (!path.startsWith(publicCatalogAssets)) continue;
    final data = await rootBundle.load(path);
    files[path.substring(publicCatalogAssets.length)] = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
  }
  return files;
}
