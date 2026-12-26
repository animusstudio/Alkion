import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_artwork.dart';
import 'package:alkion/catalog_ui/catalog_media_widgets.dart';
import 'package:alkion/catalog_ui/catalog_equipment_icon.dart';
import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import '../support/memory_catalog_state.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/exercise_look.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/widgets/glyph_loading.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_fixture.dart';
import '../support/app_fonts.dart';
import '../support/icon_finders.dart';
import '../support/layout_expect.dart';
import 'catalog_discovery_picker_test.dart'
    show choice, discoveryApp, discoveryState, fixtureId, openChoice;

const _benchName = 'Synthetic bench recognition';
final _benchId = fixtureId(501);

/// An in-memory state whose runtime can be retired while a sheet is open.
class _RetirableState extends MemoryCatalogState {
  _RetirableState(super.bundle);

  bool live = true;

  @override
  bool get active => live;
}

CatalogRuntimeState _mediaState([
  CatalogRuntimeState Function(CatalogBundle bundle) make =
      MemoryCatalogState.new,
]) {
  final source = syntheticCatalog();
  (source['facet_vocabulary']['support'] as List).add('flat_bench');
  (source['families'] as List).add({
    'id': fixtureId(500),
    'key': 'synthetic_media_family',
    'names': {'en': 'Synthetic media family'},
  });
  (source['variants'] as List).add({
    'id': _benchId,
    'key': 'barbell_bench_press',
    'family_id': fixtureId(500),
    'revision': 1,
    'names': {
      for (final locale in ['en', 'it', 'de', 'es']) locale: _benchName,
    },
    'equipment_kind': 'barbell',
    'facets': {'angle': 'flat', 'support': 'flat_bench'},
    'measurement_profile': 'load_reps',
  });
  (source['muscle_profiles'] as List).add({
    'id': 'synthetic-media-profile',
    'variant_id': _benchId,
    'variant_revision': 1,
    'coverage': 'unknown',
    'relationships': <Map<String, String>>[],
  });
  return make(CatalogBundle.fromJsonString(jsonEncode(source)));
}

Widget _app(
  Widget child, {
  GlobalKey? captureKey,
  String locale = 'en',
  Brightness brightness = Brightness.dark,
  double scale = 1,
}) => RepaintBoundary(
  key: captureKey,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildTheme(brightness, accents[0]),
    locale: Locale(locale),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(body: child),
  ),
);

Finder _row([CatalogChoice? choice]) =>
    find.byKey(ValueKey((choice ?? CatalogChoice.variant(_benchId)).key));

Future<void> _query(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('catalog-search')), _benchName);
  await tester.pumpAndSettle();
  // Large text can place the lazy result sliver beyond the initial viewport.
  await tester.scrollUntilVisible(
    _row(),
    160,
    scrollable: find
        .descendant(
          of: find.byType(CatalogPicker),
          matching: find.byType(Scrollable),
        )
        .first,
    maxScrolls: 30,
  );
  await tester.pumpAndSettle();
}

Future<void> _details(WidgetTester tester, AppLocalizations l) async {
  await tester.tap(
    find.descendant(of: _row(), matching: find.byTooltip(l.catalogDetails)),
  );
  await tester.pumpAndSettle();
}

ExercisePicture _picture(WidgetTester tester, Finder within) =>
    tester.widget<ExercisePicture>(
      find.descendant(
        of: within,
        matching: find.byType(ExercisePicture, skipOffstage: false),
      ),
    );

/// Decodes the picture [within] as the app asked for it and shows it.
Future<void> _decode(WidgetTester tester, Finder within) async {
  final image = tester.widget<Image>(
    find.descendant(of: within, matching: find.byType(Image)),
  );
  await tester.runAsync(
    () => precacheImage(image.image, tester.element(within)),
  );
  // A loading sign that already shows stays its shortest time first.
  await tester.pump();
  await tester.pump(Motion.skeletonMinimum);
  await tester.pumpAndSettle();
}

void _expectFaithfulArtwork(WidgetTester tester, Finder within, int width) {
  final image = tester.widget<Image>(
    find.descendant(of: within, matching: find.byType(Image)),
  );
  expect(image.excludeFromSemantics, isTrue);
  final provider = image.image as ResizeImage;
  expect(provider.width, width);
  expect(provider.height, width);
  expect(provider.policy, ResizeImagePolicy.fit);
  final backgrounds = tester.widgetList<ColoredBox>(
    find.descendant(of: within, matching: find.byType(ColoredBox)),
  );
  expect(backgrounds.any((box) => box.color == Colors.black), isTrue);
}

/// The colours of the brighter pixels of the widget [key], each with its
/// strongest channel at 1.
Future<List<List<double>>> _hues(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  late ByteData data;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    data = (await image.toByteData())!;
    image.dispose();
  });
  final hues = <List<double>>[];
  for (var at = 0; at < data.lengthInBytes; at += 4) {
    final channels = [for (var c = 0; c < 3; c++) data.getUint8(at + c)];
    final top = channels.reduce(math.max);
    if (top > 60) hues.add([for (final c in channels) c / top]);
  }
  return hues;
}

/// Where the worked muscle lies in [image], in shares of its [part]: the
/// middle of its points and their mean distance from it. Red stands out over
/// blue there, in the files as in the coral accent.
Future<(Offset, double)> _muscle(
  WidgetTester tester,
  ui.Image image, [
  Rect part = const Rect.fromLTWH(0, 0, 1, 1),
]) async {
  final data = (await tester.runAsync(image.toByteData))!;
  final points = <Offset>[
    for (var y = 0; y < image.height; y++)
      for (var x = 0; x < image.width; x++)
        if (data.getUint8((y * image.width + x) * 4) -
                data.getUint8((y * image.width + x) * 4 + 2) >
            40)
          Offset(
            ((x + .5) / image.width - part.left) / part.width,
            ((y + .5) / image.height - part.top) / part.height,
          ),
  ];
  final middle = points.reduce((a, b) => a + b) / points.length.toDouble();
  final distance = points.fold(0.0, (sum, p) => sum + (p - middle).distance);
  return (middle, distance / points.length);
}

/// Whether [hue] is the colour [of], up to [white] of the way to white.
bool _isHue(List<double> hue, Color of, {double white = 0}) {
  final top = [of.r, of.g, of.b].reduce(math.max);
  for (var glow = 0.0; glow <= white; glow += .01) {
    final wanted = [
      for (final c in [of.r, of.g, of.b])
        (c + (1 - c) * glow) / (top + (1 - top) * glow),
    ];
    if ([
      for (var c = 0; c < 3; c++) (hue[c] - wanted[c]).abs(),
    ].every((off) => off < .03)) {
      return true;
    }
  }
  return false;
}

const _ink = Color.from(
  alpha: 1,
  red: .9411765,
  green: .9411765,
  blue: .9607843,
);

/// Opt-in host rendering evidence, never an Android or golden qualification.
/// Run with `ALKION_MEDIA_CAPTURE_DIR=/tmp/<fresh-directory>`. No owner store.
Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final output = Platform.environment['ALKION_MEDIA_CAPTURE_DIR'];
  if (output == null) return;
  if (!output.startsWith('/tmp/') || output.contains('..')) {
    throw StateError('Host media captures require an explicit /tmp directory');
  }
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await Directory(output).create(recursive: true);
    await File(
      '$output/host-$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
  });
}

class _BrokenMediaBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) => key.endsWith('.webp')
      ? Future.error(StateError('Synthetic missing image'))
      : rootBundle.load(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preloadAppFonts);

  testWidgets('family rows preview stable art without registering a variant', (
    tester,
  ) async {
    final source = syntheticCatalog();
    final family = (source['families'] as List).first as Map;
    family['key'] = 'biceps_curl';
    family['names'] = {'en': 'Synthetic curl family'};
    final state = MemoryCatalogState(
      CatalogBundle.fromJsonString(jsonEncode(source)),
    );
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(CatalogPicker(state: state, multiple: false)));
    await tester.pumpAndSettle();
    final row = find.byKey(
      ValueKey('catalog-navigation-family-${fixtureId(1)}'),
    );
    await tester.scrollUntilVisible(
      row,
      120,
      scrollable: find
          .descendant(
            of: find.byType(CatalogPicker),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final artwork = find.descendant(
      of: row,
      matching: find.byType(CatalogArtworkThumbnail),
    );
    expect(artwork, findsOneWidget);
    expect(
      tester.widget<CatalogArtworkThumbnail>(artwork).artwork.still,
      endsWith('/standing_dumbbell_curl.webp'),
    );
    // A family preview does not claim one equipment kind for all its children.
    expect(
      find.descendant(of: row, matching: find.byType(CatalogEquipmentIcon)),
      findsNothing,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(CatalogArtworkThumbnail), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('a list picture holds the whole person, never smaller than the uncut '
      'still would', () {
    final manifest =
        jsonDecode(
              File('assets/exercise_media/manifest.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    final entries = (manifest['entries'] as List).cast<Map<String, dynamic>>();
    expect(entries, hasLength(453));
    var cut = 0;
    for (final entry in entries) {
      final place = [
        for (final share in entry['person'] as List) (share as num).toDouble(),
      ];
      final artwork = CatalogExerciseArtwork(
        entry['variant_key'] as String,
        place[0],
        place[1],
        place[2],
        place[3],
      );
      for (final size in const [
        Size(52, 56),
        Size(44, 48),
        Size(76, 82),
        Size(40, 44),
      ]) {
        final part = artworkPart(artwork, size);
        final reason = '${artwork.key} at $size shows $part';
        const slip = 1e-9;
        expect(part.left, lessThanOrEqualTo(place[0] + slip), reason: reason);
        expect(part.top, lessThanOrEqualTo(place[1] + slip), reason: reason);
        expect(
          part.right,
          greaterThanOrEqualTo(place[2] - slip),
          reason: reason,
        );
        expect(
          part.bottom,
          greaterThanOrEqualTo(place[3] - slip),
          reason: reason,
        );
        // The uncut still is fitted to the width of these upright frames.
        expect(part.width, lessThanOrEqualTo(1 + slip), reason: reason);
        expect(part.width / part.height, closeTo(size.aspectRatio, slip));
        if (part.width < 1) cut++;
      }
    }
    expect(cut, greaterThan(453), reason: 'most pictures are cut');
  });

  testWidgets('a picture decodes at the pixels it shows, at most the 960 of '
      'the file', (tester) async {
    expect(artworkDecodeWidth(52, 1, 3), 156);
    expect(artworkDecodeWidth(52, .5, 3), 312);
    expect(artworkDecodeWidth(76, .3, 2.625), 665);
    expect(artworkDecodeWidth(76, .3, 4), 960);
    tester.view.physicalSize = const Size(1280, 3600);
    tester.view.devicePixelRatio = 4;
    addTearDown(tester.view.reset);
    final state = _mediaState();
    addTearDown(state.dispose);
    final artwork = catalogArtworkForVariant(state.bundle.variants[_benchId])!;
    await tester.pumpWidget(
      _app(
        Column(
          children: [
            CatalogArtworkThumbnail(artwork: artwork),
            CatalogArtworkDetails(artwork: artwork, maxHeight: 200),
          ],
        ),
      ),
    );
    final part = artworkPart(artwork, const Size(52, 56));
    for (final (type, width) in [
      (CatalogArtworkThumbnail, (52 * 4 / part.width).ceil()),
      (CatalogArtworkDetails, 800),
    ]) {
      final within = find.byType(type);
      _expectFaithfulArtwork(tester, within, width);
      await _decode(tester, within);
      final pixels = _picture(tester, within).image!;
      expect((pixels.width, pixels.height), (width, width));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  group('the look', () {
    const artwork = CatalogExerciseArtwork('back_squat', .2, 0, .8, 1);
    final key = GlobalKey();
    Widget page(Color accent, {Brightness brightness = Brightness.dark}) =>
        MaterialApp(
          theme: buildTheme(brightness, accent),
          themeAnimationDuration: Duration.zero,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Center(
            child: RepaintBoundary(
              key: key,
              child: const CatalogArtworkThumbnail(
                artwork: artwork,
                width: 280,
                height: 280,
              ),
            ),
          ),
        );
    Future<void> show(WidgetTester tester, Widget app) async {
      await tester.pumpWidget(app);
      await _decode(tester, find.byType(CatalogArtworkThumbnail));
    }

    testWidgets('the worked muscle takes the accent, at once when it '
        'changes, and the rest is the ink', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(ExerciseLook.debugUninstall);
      await tester.runAsync(ExerciseLook.install);
      await show(tester, page(accents[0]));
      for (final (accent, brightness) in [
        (accents[0], Brightness.dark),
        (accents[3], Brightness.dark),
        (accents[3], Brightness.light),
      ]) {
        await tester.pumpWidget(page(accent, brightness: brightness));
        final hues = await _hues(tester, key);
        final muscle = hues.where((hue) => _isHue(hue, accent, white: .14));
        final rest = hues.where((hue) => _isHue(hue, _ink));
        expect(muscle.length, greaterThan(300));
        expect(rest.length, greaterThan(2000));
        expect(muscle.length + rest.length, hues.length);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('without the shader the colours are the same', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await show(tester, page(accents[0]));
      for (final accent in [accents[0], accents[3]]) {
        await tester.pumpWidget(page(accent));
        final hues = await _hues(tester, key);
        // Without the pattern a muscle's edge fades into the rest.
        expect(
          hues.where((hue) => _isHue(hue, accent, white: .14)).length,
          greaterThan(300),
        );
        expect(
          hues.where((hue) => _isHue(hue, _ink)).length,
          greaterThan(2000),
        );
      }
      await tester.pumpWidget(const SizedBox());
    });

    // The muscle's place and size in the picture tell which part of the file
    // was drawn.
    for (final look in ['with', 'without']) {
      testWidgets('a list picture shows the cut part, $look the shader', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        if (look == 'with') {
          addTearDown(ExerciseLook.debugUninstall);
          await tester.runAsync(ExerciseLook.install);
        }
        const cable = CatalogExerciseArtwork(
          'wide_grip_pulldown',
          .274,
          .297,
          .737,
          .894,
        );
        const size = Size(208, 224);
        await show(
          tester,
          MaterialApp(
            theme: buildTheme(Brightness.dark, accents[0]),
            home: Center(
              child: RepaintBoundary(
                key: key,
                child: CatalogArtworkThumbnail(
                  artwork: cable,
                  width: size.width,
                  height: size.height,
                ),
              ),
            ),
          ),
        );
        final part = artworkPart(cable, size);
        expect(part.width, lessThan(.7), reason: 'a real cut');
        final (drawn, file) = (await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final bytes = await rootBundle.load(cable.still);
          final codec = await ui.instantiateImageCodec(
            Uint8List.sublistView(bytes),
          );
          return (await boundary.toImage(), (await codec.getNextFrame()).image);
        }))!;
        final (middle, spread) = await _muscle(tester, drawn);
        final (wantedMiddle, wantedSpread) = await _muscle(tester, file, part);
        expect((middle - wantedMiddle).distance, lessThan(.02));
        expect(spread, closeTo(wantedSpread, .02));
        drawn.dispose();
        file.dispose();
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a picture waits for the shader, so its colours never change', (
      tester,
    ) async {
      addTearDown(ExerciseLook.debugUninstall);
      await show(tester, page(accents[0]));
      await tester.pumpWidget(const SizedBox());
      // The file is decoded; only the shader is missing.
      unawaited(ExerciseLook.install());
      expect(ExerciseLook.loading.value, isTrue);
      await tester.pumpWidget(page(accents[0]));
      expect(find.byKey(GlyphReveal.overlayKey), findsOneWidget);
      while (ExerciseLook.loading.value) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        await tester.idle();
      }
      await tester.pump();
      expect(find.byKey(GlyphReveal.overlayKey), findsNothing);
      expect(find.byType(ExercisePicture), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a scrolling list paints no picture again', (tester) async {
      addTearDown(ExerciseLook.debugUninstall);
      await tester.runAsync(ExerciseLook.install);
      await tester.pumpWidget(
        _app(
          ListView(
            children: const [
              CatalogArtworkThumbnail(artwork: artwork),
              SizedBox(height: 2000),
            ],
          ),
        ),
      );
      await _decode(tester, find.byType(CatalogArtworkThumbnail));
      final painted = ExerciseLook.debugPaints;
      expect(painted, greaterThan(0));
      final scroll = await tester.startGesture(const Offset(200, 400));
      for (var i = 0; i < 6; i++) {
        await scroll.moveBy(const Offset(0, -8));
        await tester.pump(const Duration(milliseconds: 8));
      }
      await scroll.up();
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels,
        greaterThan(0),
      );
      expect(ExerciseLook.debugPaints, painted);
      await tester.pumpWidget(const SizedBox());
    });
  });

  for (final (screen, side) in const [
    // As wide as the sheet.
    (Size(412, 915), 412.0),
    // 60 % of the sheet, which is 86 % of the screen high.
    (Size(1000, 700), 700 * .86 * .6),
  ]) {
    testWidgets('the page shows the still ${side.round()} dp wide on '
        '${screen.width.round()} x ${screen.height.round()}', (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = _mediaState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        _app(CatalogPicker(state: state, immediateSelection: true)),
      );
      await _query(tester);
      await _details(
        tester,
        AppLocalizations.of(tester.element(find.byType(CatalogPicker))),
      );
      final sheet = tester.getRect(
        find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Material),
            )
            .first,
      );
      final page = find.byType(CatalogArtworkDetails);
      final image = tester.getRect(
        find.descendant(of: page, matching: find.byType(Image)),
      );
      expect(image.width, closeTo(side, .01));
      expect(image.height, closeTo(side, .01));
      expect(_picture(tester, page).part, const Rect.fromLTWH(0, 0, 1, 1));
      expect(image.center.dx, closeTo(sheet.center.dx, .01));
      // The black band reaches both edges; the words stand in from them.
      final band = tester.getRect(
        find.descendant(of: page, matching: find.byType(ColoredBox)).first,
      );
      expect((band.left, band.right), (sheet.left, sheet.right));
      expect(band.height, image.height);
      expect(
        tester.getTopLeft(find.text('Equipment').first).dx,
        sheet.left + 16,
      );
      expect(
        find.descendant(of: page, matching: find.byType(ClipRRect)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('decoding artwork holds its cover through the grace, then a '
      'static glyph box, then dissolves in', (tester) async {
    final state = _mediaState();
    addTearDown(state.dispose);
    final artwork = catalogArtworkForVariant(state.bundle.variants[_benchId])!;
    // An earlier test may have decoded this asset; a cached frame shows at once.
    imageCache
      ..clear()
      ..clearLiveImages();
    await tester.pumpWidget(
      _app(CatalogArtworkDetails(artwork: artwork, maxHeight: 400)),
    );
    final loading = find.byKey(const Key('catalog-artwork-loading'));
    final frame = find.descendant(
      of: find.byType(CatalogArtworkDetails),
      matching: find.byType(Image),
    );
    // A decode within the grace shows no glyph box.
    expect(loading, findsNothing);
    expect(find.byKey(GlyphReveal.overlayKey), findsOneWidget);
    await tester.pump(Motion.grace + Motion.tick);
    expect(loading, findsOneWidget);
    // Same rectangle as the artwork, and no sweep loop for a short decode.
    expect(tester.getRect(loading), tester.getRect(frame));
    expect(GlyphSkeleton.debugSweepRunning, isFalse);
    final image = tester.widget<Image>(frame);
    await tester.runAsync(
      () => precacheImage(image.image, tester.element(frame)),
    );
    await tester.pump();
    // The box stays its minimum display, then the image dissolves in.
    await tester.pump(Motion.skeletonMinimum);
    await tester.pumpAndSettle();
    expect(loading, findsNothing);
    expect(find.byKey(GlyphReveal.overlayKey), findsNothing);
    expect(_picture(tester, frame).image, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('matched media keeps first-tap immediate selection', (
    tester,
  ) async {
    final state = _mediaState();
    addTearDown(state.dispose);
    List<CatalogChoice>? picked;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              picked = await showCatalogPicker(
                context,
                state: state,
                multiple: true,
                immediateSelection: true,
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _query(tester);
    expect(find.byType(CatalogArtworkThumbnail), findsOneWidget);
    await tester.tap(_row());
    await tester.pumpAndSettle();
    expect(picked?.single.key, CatalogChoice.variant(_benchId).key);
    expect(find.byType(CatalogPicker), findsNothing);
    expect(state.exercises, isEmpty);
  });

  testWidgets('known context has media; custom and unmatched choices do not', (
    tester,
  ) async {
    final state = _mediaState();
    addTearDown(state.dispose);
    final contextChoice = state.newSetup(
      CatalogChoice.variant(_benchId),
      'Rack 4',
    );
    state.remember(contextChoice);
    state.remember(CatalogChoice.custom(_benchName, 'load_reps'));
    await tester.pumpWidget(
      _app(CatalogPicker(state: state, immediateSelection: true)),
    );
    await tester.ensureVisible(_row(contextChoice));
    expect(
      find.descendant(
        of: _row(contextChoice),
        matching: find.byType(CatalogArtworkThumbnail),
      ),
      findsOneWidget,
    );
    await _query(tester);
    final customRows = tester
        .widgetList<CatalogPickerRow>(find.byType(CatalogPickerRow))
        .where((row) => row.subtitle.contains('Custom exercise'));
    expect(customRows, isNotEmpty);
    expect(customRows.every((row) => row.artwork == null), isTrue);
    await tester.enterText(
      find.byKey(const Key('catalog-search')),
      'Neutral dumbbell curl',
    );
    await tester.pumpAndSettle();
    expect(find.byType(CatalogArtworkThumbnail), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('details preserve basket actions plus query', (tester) async {
    final state = _mediaState();
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(CatalogPicker(state: state, multiple: true)));
    await _query(tester);
    final l = AppLocalizations.of(tester.element(_row()));
    await tester.tap(_row());
    await tester.pumpAndSettle();
    await _details(tester, l);
    expect(find.byType(CatalogArtworkDetails), findsOneWidget);
    expect(find.textContaining('Workout Guide'), findsNothing);
    // Favourite and muscle evidence act from the sheet; they are not rows.
    for (final label in [l.catalogFavorite, l.catalogMuscleEvidence]) {
      expect(find.widgetWithText(TextButton, label), findsNothing);
    }
    await tester.ensureVisible(find.text(l.catalogAddAgain));
    await tester.tap(find.text(l.catalogAddAgain));
    await tester.pumpAndSettle();
    expect(find.text('${l.catalogAddSelected} · 2'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('catalog-search')))
          .controller!
          .text,
      _benchName,
    );
    await tester.ensureVisible(_row());
    await _details(tester, l);
    await tester.ensureVisible(find.text(l.commonRemove));
    await tester.tap(find.text(l.commonRemove));
    await tester.pumpAndSettle();
    expect(find.text('${l.catalogAddSelected} · 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('header star toggles in place and the list follows', (
    tester,
  ) async {
    final state = _mediaState();
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(CatalogPicker(state: state, multiple: true)));
    await _query(tester);
    final l = AppLocalizations.of(tester.element(_row()));
    final tokens = tester.element(_row()).tokens;
    await _details(tester, l);
    final star = find.byKey(const Key('catalog-details-favorite'));
    final close = find.byTooltip(l.commonDone);
    // Top right: the star sits directly left of the close button.
    expect(tester.getCenter(star).dy, closeTo(tester.getCenter(close).dy, 1));
    expect(
      tester.getTopRight(star).dx,
      lessThanOrEqualTo(tester.getTopLeft(close).dx),
    );
    expect(find.byTooltip(l.catalogFavorite), findsOneWidget);
    expect(tester.widget<IconButton>(star).isSelected, isFalse);
    expect(
      find.descendant(of: star, matching: findGlyph(AlkionGlyph.favorite)),
      findsOneWidget,
    );
    await tester.tap(star);
    await tester.pumpAndSettle();
    expect(state.favorites, contains(CatalogChoice.variant(_benchId).key));
    expect(find.byType(CatalogArtworkDetails), findsOneWidget);
    expect(tester.widget<IconButton>(star).isSelected, isTrue);
    final filled = find.descendant(
      of: star,
      matching: findGlyph(AlkionGlyph.favoriteFilled),
    );
    expect(filled, findsOneWidget);
    expect(tester.widget<AlkionIcon>(filled).color, tokens.accentText);
    // The row beneath the open sheet already shows the filled accent star.
    expect(tester.widget<CatalogPickerRow>(_row()).favorite, isTrue);
    final rowStar = find.descendant(
      of: _row(),
      matching: findGlyph(AlkionGlyph.favoriteFilled),
    );
    expect(rowStar, findsOneWidget);
    expect(tester.widget<AlkionIcon>(rowStar).color, tokens.accentText);
    final semantics = tester.ensureSemantics();
    final node = tester.getSemantics(star).getSemanticsData();
    expect(node.flagsCollection.isSelected, ui.Tristate.isTrue);
    expect(node.tooltip, l.catalogFavorite);
    semantics.dispose();
    await tester.tap(star);
    await tester.pumpAndSettle();
    expect(state.favorites, isEmpty);
    expect(tester.widget<IconButton>(star).isSelected, isFalse);
    expect(tester.widget<CatalogPickerRow>(_row()).favorite, isFalse);
    expect(find.byType(CatalogArtworkDetails), findsOneWidget);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.byType(CatalogArtworkDetails), findsNothing);
    expect(state.exercises, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the star does nothing once the catalog runtime is retired', (
    tester,
  ) async {
    final state = _mediaState(_RetirableState.new) as _RetirableState;
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(CatalogPicker(state: state, multiple: true)));
    await _query(tester);
    final l = AppLocalizations.of(tester.element(_row()));
    await _details(tester, l);
    state.live = false;
    await tester.tap(find.byKey(const Key('catalog-details-favorite')));
    await tester.pumpAndSettle();
    expect(state.favorites, isEmpty);
    expect(state.choices, isEmpty);
    expect(tester.takeException(), isNull);
    expect(find.byType(CatalogArtworkDetails), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the star does nothing after its picker is unmounted', (
    tester,
  ) async {
    final state = _mediaState();
    addTearDown(state.dispose);
    final showPicker = ValueNotifier(true);
    addTearDown(showPicker.dispose);
    await tester.pumpWidget(
      _app(
        ValueListenableBuilder<bool>(
          valueListenable: showPicker,
          builder: (context, show, _) => show
              ? CatalogPicker(state: state, multiple: true)
              : const SizedBox(),
        ),
      ),
    );
    await _query(tester);
    final l = AppLocalizations.of(tester.element(_row()));
    await _details(tester, l);
    // The details sheet is its own route; it outlives the picker beneath it.
    showPicker.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(CatalogPicker), findsNothing);
    await tester.tap(find.byKey(const Key('catalog-details-favorite')));
    await tester.pumpAndSettle();
    expect(state.favorites, isEmpty);
    expect(tester.takeException(), isNull);
    expect(find.byType(CatalogArtworkDetails), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('muscle info opens evidence over the open details sheet', (
    tester,
  ) async {
    final state = _mediaState();
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(CatalogPicker(state: state, multiple: true)));
    await _query(tester);
    final l = AppLocalizations.of(tester.element(_row()));
    await _details(tester, l);
    final labels = CatalogLabels('en');
    // The synthetic bench has no reviewed target line, so the button stands
    // under its own muscle evidence heading.
    expect(find.text(l.catalogTargetMatches), findsNothing);
    final info = find.byKey(const Key('catalog-details-muscle-info'));
    expect(tester.getSize(info).shortestSide, greaterThanOrEqualTo(48));
    expect(
      tester.getCenter(info).dy,
      closeTo(tester.getCenter(find.text(l.catalogMuscleEvidence)).dy, 1),
    );
    await tester.ensureVisible(info);
    await tester.pumpAndSettle();
    await tester.tap(info);
    await tester.pumpAndSettle();
    expect(find.textContaining(labels.unknownMuscles), findsOneWidget);
    expect(find.textContaining(labels.targetExplanation), findsNothing);
    expect(find.byType(CatalogArtworkDetails), findsOneWidget);
    await tester.tap(find.text(l.commonOk));
    await tester.pumpAndSettle();
    expect(find.byType(CatalogArtworkDetails), findsOneWidget);
    expect(state.favorites, isEmpty);
    expect(find.text('${l.catalogAddSelected} · 1'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('muscle info sits directly right of the reviewed target line', (
    tester,
  ) async {
    final state = discoveryState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      discoveryApp(CatalogPicker(state: state, multiple: true)),
    );
    await openChoice(tester, state, fixtureId(10));
    await tester.tap(
      find.descendant(
        of: choice(fixtureId(10)),
        matching: find.byTooltip('Details'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Target muscles'), findsOneWidget);
    final info = find.byKey(const Key('catalog-details-muscle-info'));
    final line = find.descendant(
      of: find.ancestor(of: info, matching: find.byType(Row)).first,
      matching: find.byType(Text),
    );
    expect(line, findsOneWidget);
    expect(tester.getCenter(info).dy, closeTo(tester.getCenter(line).dy, 1));
    expect(tester.getTopLeft(info).dx, closeTo(tester.getTopRight(line).dx, 1));
    await tester.tap(info);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(CatalogLabels('en').targetExplanation),
      findsOneWidget,
    );
    expect(
      find.textContaining('Detailed muscle evidence may be incomplete'),
      findsNothing,
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Target muscles'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('broken artwork leaves row selection and details usable', (
    tester,
  ) async {
    final state = _mediaState();
    addTearDown(state.dispose);
    final artwork = catalogArtworkForVariant(state.bundle.variants[_benchId])!;
    var selected = false;
    await tester.pumpWidget(
      _app(
        DefaultAssetBundle(
          bundle: _BrokenMediaBundle(),
          child: SingleChildScrollView(
            child: Column(
              children: [
                CatalogPickerRow(
                  label: _benchName,
                  subtitle: '',
                  artwork: artwork,
                  onTap: () => selected = true,
                ),
                CatalogArtworkDetails(artwork: artwork, maxHeight: 400),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l = AppLocalizations.of(
      tester.element(find.byType(CatalogArtworkDetails)),
    );
    expect(find.text(l.catalogMediaUnavailable), findsOneWidget);
    await tester.tap(find.text(_benchName));
    expect(selected, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'selected media row retains words equipment and actions at 320dp 2x',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = _mediaState();
      addTearDown(state.dispose);
      final artwork = catalogArtworkForVariant(
        state.bundle.variants[_benchId],
      )!;
      var selections = 0, repeats = 0, details = 0;
      final captureKey = GlobalKey();
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: CatalogPickerRow(
              label: 'Synthetic barbell bench press with controlled setup',
              subtitle: 'Flat bench · barbell',
              equipment: 'barbell',
              equipmentLabel: 'Barbell',
              artwork: artwork,
              selected: true,
              favorite: true,
              count: 2,
              onTap: () => selections++,
              onRepeat: () => repeats++,
              onMenu: () => details++,
              menuLabel: 'Details',
            ),
          ),
          captureKey: captureKey,
          scale: 2,
        ),
      );
      await _decode(tester, find.byType(CatalogArtworkThumbnail));
      expect(find.byType(CatalogArtworkThumbnail), findsOneWidget);
      expect(find.byType(CatalogEquipmentIcon), findsOneWidget);
      expectNoSplitWords(tester, within: find.byType(CatalogPickerRow));
      final text = find.text(
        'Synthetic barbell bench press with controlled setup',
      );
      await tester.tap(text);
      final l = AppLocalizations.of(
        tester.element(find.byType(CatalogPickerRow)),
      );
      await tester.tap(find.byTooltip(l.catalogAddAgain));
      await tester.tap(find.byTooltip('Details'));
      expect([selections, repeats, details], [1, 1, 1]);
      for (final button in tester.widgetList<IconButton>(
        find.byType(IconButton),
      )) {
        expect(
          tester.getSize(find.byWidget(button)).shortestSide,
          greaterThanOrEqualTo(48),
        );
      }
      expect(tester.takeException(), isNull);
      await _capture(tester, captureKey, 'selected-media-row-320-2x');
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final brightness in Brightness.values) {
    for (final locale in ['en', 'it', 'de', 'es']) {
      for (final scale in locale == 'en' ? [1.0, 2.0] : [2.0]) {
        final width = scale == 1 ? 412.0 : 320.0;
        testWidgets(
          'host $brightness $locale ${width.toInt()}dp ${scale}x details header and artwork',
          (tester) async {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final state = _mediaState();
            addTearDown(state.dispose);
            final artwork = catalogArtworkForVariant(
              state.bundle.variants[_benchId],
            )!;
            state.toggleFavorite(CatalogChoice.variant(_benchId));
            final captureKey = GlobalKey();
            final semantics = tester.ensureSemantics();
            await tester.pumpWidget(
              _app(
                CatalogPicker(state: state, immediateSelection: true),
                captureKey: captureKey,
                brightness: brightness,
                locale: locale,
                scale: scale,
              ),
            );
            await _query(tester);
            final rowContext = tester.element(_row());
            final l = AppLocalizations.of(rowContext);
            // Asset decoding and platform bundle I/O need real async progress in
            // widget tests; ensure the captures contain the actual offline art.
            await _decode(tester, find.byType(CatalogArtworkThumbnail));
            expect(find.byType(CatalogArtworkThumbnail), findsOneWidget);
            _expectFaithfulArtwork(
              tester,
              find.byType(CatalogArtworkThumbnail),
              artworkDecodeWidth(
                52,
                artworkPart(artwork, const Size(52, 56)).width,
                1,
              ),
            );
            expect(
              tester
                  .getSemantics(
                    find
                        .descendant(
                          of: _row(),
                          matching: find.byType(Semantics),
                        )
                        .first,
                  )
                  .getSemanticsData()
                  .hasAction(ui.SemanticsAction.tap),
              isTrue,
            );
            expect(_picture(tester, _row()).image, isNotNull);
            expectNoSplitWords(tester, within: _row());
            await _capture(
              tester,
              captureKey,
              '${brightness.name}-$locale-row-${width.toInt()}-${scale}x',
            );
            await _details(tester, l);
            _expectFaithfulArtwork(
              tester,
              find.byType(CatalogArtworkDetails),
              width.toInt(),
            );
            await _decode(tester, find.byType(CatalogArtworkDetails));
            final detailScroll = find
                .ancestor(
                  of: find.byType(CatalogArtworkDetails),
                  matching: find.byType(Scrollable),
                )
                .first;
            expect(
              tester.state<ScrollableState>(detailScroll).position.pixels,
              0,
              reason: 'A selected Favorite must not scroll past the artwork',
            );
            expect(
              _picture(tester, find.byType(CatalogArtworkDetails)).image,
              isNotNull,
            );
            await _capture(
              tester,
              captureKey,
              '${brightness.name}-$locale-detail-${width.toInt()}-${scale}x',
            );
            // The movement frames and the bottom prose are gone; the star
            // and the evidence button are full-size targets in the header row
            // and beside the muscle line.
            expect(
              find.byKey(const Key('catalog-movement-frames-toggle')),
              findsNothing,
            );
            final star = find.byKey(const Key('catalog-details-favorite'));
            final info = find.byKey(const Key('catalog-details-muscle-info'));
            expect(tester.widget<IconButton>(star).isSelected, isTrue);
            for (final button in [star, info]) {
              expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
              expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
            }
            expectNoSplitWords(
              tester,
              within: find.ancestor(
                of: find.byType(CatalogArtworkDetails),
                matching: find.byType(SingleChildScrollView),
              ),
            );
            expect(tester.takeException(), isNull);
            semantics.dispose();
            await tester.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }
}
