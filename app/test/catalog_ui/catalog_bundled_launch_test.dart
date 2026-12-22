// Launch with the bundled public catalog (plan 2026-11-23-public-catalog-bundle,
// B-T4): with no injection the real loader reads `assets/catalog/` and the
// catalog browser opens; a bundle the loader refuses shows the not-included
// state. A build without the catalog exists only through such injection.
import 'dart:io';

import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog_ui/catalog_loading.dart';
import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/main.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../alkion/acceptance/acceptance_support.dart'
    show act, mountReal, realSettle;
import '../support/app_fonts.dart';
import '../support/backup_proof.dart' as proof;

/// The committed bundle as read from disk, keyed like the asset read.
Map<String, List<int>> _committedFiles() {
  final root = Directory('assets/catalog');
  return {
    for (final file in root.listSync(recursive: true).whereType<File>())
      file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): file
          .readAsBytesSync(),
  };
}

const _notIncluded =
    "The exercise catalog isn't available, so you can't add exercises here.";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preloadAppFonts);

  /// Opens an existing synthetic profile through [launchAlkion], so startup
  /// shows the catalog loading screen and then the app, and returns the
  /// runtime after opening Plan → Exercises.
  Future<AlkionRuntime> launchToExercises(
    WidgetTester tester,
    Directory temp, {
    Future<CatalogInput> Function()? catalogLoader,
  }) async {
    final presented = <Widget>[];
    await tester.runAsync(() async {
      final store = await proof.openStore(temp);
      await store.close();
      await launchAlkion(
        proof.supportRootOf(temp),
        present: presented.add,
        catalogLoader: catalogLoader,
      );
    });
    expect(presented, [isA<CatalogLoadingApp>(), isA<AlkionApp>()]);
    final runtime = (presented.last as AlkionApp).runtime;
    await mountReal(tester, presented.last);
    expect(find.byType(AppShell), findsOneWidget);
    await act(tester, () => tester.tap(find.text('Plan').last));
    await realSettle(tester);
    await act(tester, () => tester.tap(find.text('Exercises')));
    await realSettle(tester);
    return runtime;
  }

  Future<void> close(
    WidgetTester tester,
    Directory temp,
    AlkionRuntime? runtime,
  ) async {
    await mountReal(tester, const SizedBox());
    await tester.runAsync(() async {
      await runtime?.close();
      await temp.delete(recursive: true);
    });
  }

  testWidgets(
    'with no injection the bundled catalog loads and the catalog browser finds its exercises',
    (tester) async {
      final temp = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('alkion-bundled-launch-'),
      ))!;
      AlkionRuntime? runtime;
      try {
        runtime = await launchToExercises(tester, temp);
        final catalog = runtime.catalog!;
        expect(catalog.bundle.isPublic, isTrue);
        expect(
          catalog.bundle.digest,
          sha256
              .convert(File('assets/catalog/catalog.json').readAsBytesSync())
              .toString(),
        );
        expect(find.byType(CatalogBrowser), findsOneWidget);
        expect(find.text(_notIncluded), findsNothing);
        expect(
          find.byKey(const Key('catalog-browse-unavailable')),
          findsNothing,
        );
        await act(
          tester,
          () => tester.enterText(
            find.byKey(const Key('catalog-search')),
            // An earlier name of the exercise.
            'Incline dumbbell bench press',
          ),
        );
        await realSettle(tester);
        expect(
          find.byKey(const Key('catalog-empty')),
          findsNothing,
          reason: 'the real catalog answers the search',
        );
        // A result row, with its picture, not just the typed query.
        final rows = tester
            .widgetList<CatalogPickerRow>(find.byType(CatalogPickerRow))
            .where((row) => row.label == 'Incline dumbbell press')
            .toList();
        expect(rows, isNotEmpty);
        expect(
          rows.first.artwork?.asset,
          endsWith('/incline_dumbbell_press.webp'),
        );
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, temp, runtime);
      }
    },
  );

  testWidgets(
    'a bundle the loader refuses shows the not-included state and keeps the app usable',
    (tester) async {
      final temp = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('alkion-refused-launch-'),
      ))!;
      AlkionRuntime? runtime;
      try {
        final committed = _committedFiles();
        final changed = [...committed['catalog.json']!];
        changed[changed.length ~/ 2] ^= 0x01;
        runtime = await launchToExercises(
          tester,
          temp,
          // The real loader and approval pair over one changed byte.
          catalogLoader: () => loadBundledCatalog(
            approval: approvedPublicCatalog,
            readFiles: () async => {...committed, 'catalog.json': changed},
          ),
        );
        expect(runtime.catalog, isNull);
        expect(find.byType(CatalogBrowser), findsNothing);
        expect(find.text(_notIncluded), findsOneWidget);
        expect(find.text('New exercise'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, temp, runtime);
      }
    },
  );
}
