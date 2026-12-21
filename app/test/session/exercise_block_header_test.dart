import 'dart:ui' show Tristate;

import 'package:alkion/catalog_ui/catalog_media_widgets.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/exercise_block.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../support/catalog_rows.dart';
import '../support/layout_expect.dart';
import '../support/memory_catalog_state.dart';
import '../support/synthetic_catalog.dart';

// The live exercise header (plan 2026-12-18 D4, A6): the artwork the day
// view and History show, or the neutral tile; the set count at the start of
// the line under the name; an accent check in its place once every set is
// done. One semantics node, its tap and long press including the artwork.

/// A selection of the synthetic artwork variant, as an owned exercise holds
/// it.
CatalogSelectionEvidence _artSelection(
  CatalogRuntimeState state, {
  String contextLabel = '',
}) {
  final variant = state.bundle.variants[syntheticArtworkVariantId]!;
  return CatalogSelectionEvidence(
    exerciseId: 'e1',
    contextId: 'e1-context',
    contextRevision: 1,
    profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
    displayLabel: 'Bench Press',
    contextLabel: contextLabel,
    bindingId: 'e1-binding',
    bindingRevision: 1,
    familyId: variant.familyId,
    variantId: variant.id,
    variantRevision: variant.revision,
    bundleDigest: state.bundle.digest,
  );
}

/// Settings whose body style changes without a store.
class _BodyStyleSettings extends SettingsService {
  _BodyStyleSettings(this._style);
  String _style;
  @override
  String get bodyStyle => _style;
  @override
  Future<void> setBodyStyle(String value) async {
    _style = value;
    notifyListeners();
  }
}

const _exercise = Exercise(
  id: 'e1',
  name: 'Bench Press',
  slug: 'bench',
  compound: true,
  isTemplate: false,
);

/// Two working sets in [selection]'s context, [done] of them logged, after
/// a warm-up still to do: the header counts working sets only, so a count
/// over all sets would read 1/3 and never reach the check.
BlockState _block(
  CatalogSelectionEvidence selection, {
  int done = 1,
  bool expanded = true,
}) => BlockState(
  exercise: _exercise,
  resolved: const ResolvedSlot(
    exercise: _exercise,
    workSets: 2,
    warmupSets: 1,
    repLow: 8,
    repHigh: 10,
    rirLow: 1,
    rirHigh: 2,
  ),
  warmupSets: [
    syntheticLiveSet('w', selection, load: '20', reps: '8', warmup: true),
  ],
  workingSets: [
    for (var i = 0; i < 2; i++)
      syntheticLiveSet('s$i', selection, load: '60', reps: '8', done: i < done),
  ],
  expanded: expanded,
)..catalogSelection = selection;

void main() {
  setUpAll(preloadAppFonts);

  late MemoryCatalogState catalog;
  setUp(() => catalog = MemoryCatalogState.synthetic(artwork: true));
  tearDown(() => catalog.dispose());

  var longPresses = 0;
  setUp(() => longPresses = 0);

  Widget host(
    BlockState block, {
    Brightness brightness = Brightness.dark,
    SettingsService? settings,
    bool scoped = true,
    double width = 412,
    double textScale = 1,
  }) {
    Widget child = ExerciseBlock(
      block: block,
      unit: UnitService(),
      now: DateTime.now(),
      liveSetId: null,
      rirPromptSetId: null,
      onFocusSet: (_, __) {},
      onSetChanged: (_, __) {},
      onRir: (_, __, ___) {},
      onMarkNotDone: (_, __) {},
      onMenu: (_) {},
      onLongPressHeader: () => longPresses++,
      // No live set: the values editor is never built.
      valuesEditorBuilder: (_) => const SizedBox.shrink(),
    );
    if (scoped) child = CatalogScope(state: catalog, child: child);
    if (settings != null) {
      child = ChangeNotifierProvider<SettingsService>.value(
        value: settings,
        child: child,
      );
    }
    return MediaQuery(
      data: MediaQueryData(
        size: Size(width, 900),
        textScaler: TextScaler.linear(textScale),
      ),
      child: MaterialApp(
        theme: buildTheme(brightness, accents[0]),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(child: child),
            ),
          ),
        ),
      ),
    );
  }

  final progress = find.byKey(const ValueKey('block-progress-e1'));
  final title = find.byKey(const ValueKey('block-title-e1'));
  final thumbnail = find.byKey(const ValueKey('block-thumbnail-e1'));

  for (final (style, folder) in [
    ('male', '/images/'),
    ('female', '/female/'),
  ]) {
    testWidgets('the header shows the $style artwork, the count at the start '
        'of the line under the name', (tester) async {
      final settings = _BodyStyleSettings(style);
      addTearDown(settings.dispose);
      await tester.pumpWidget(
        host(_block(_artSelection(catalog)), settings: settings),
      );
      final art = tester.widget<CatalogArtworkThumbnail>(
        find.descendant(
          of: thumbnail,
          matching: find.byType(CatalogArtworkThumbnail),
        ),
      );
      expect(art.artwork.asset, contains(folder));
      expect(tester.getSize(thumbnail), const Size(44, 48));
      expect(find.byKey(const Key('slot-thumbnail-neutral')), findsNothing);

      final count = find.descendant(of: progress, matching: find.text('1/2'));
      expect(count, findsOneWidget);
      final name = tester.getRect(title);
      final at = tester.getRect(count);
      expect(at.top, greaterThanOrEqualTo(name.bottom), reason: 'under');
      expect(at.left, moreOrLessEquals(name.left), reason: 'at its start');
      expect(
        tester.getRect(thumbnail).right,
        lessThan(name.left),
        reason: 'the artwork leads the header',
      );
      expect(find.byKey(const ValueKey('block-badge-e1')), findsNothing);
    });
  }

  testWidgets('without artwork the header shows the neutral tile', (
    tester,
  ) async {
    // A custom exercise's selection, and an artwork selection with no
    // catalog to resolve it.
    for (final (selection, scoped) in [
      (syntheticSelection('e1', label: 'Bench Press'), true),
      (_artSelection(catalog), false),
    ]) {
      await tester.pumpWidget(host(_block(selection), scoped: scoped));
      expect(find.byType(CatalogArtworkThumbnail), findsNothing);
      final tile = find.descendant(
        of: thumbnail,
        matching: find.byKey(const Key('slot-thumbnail-neutral')),
      );
      expect(tile, findsOneWidget);
      expect(tester.getSize(tile), const Size(44, 48));
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('an accent check replaces the count when every set is done '
        'in ${brightness.name}', (tester) async {
      final tokens = brightness == Brightness.dark
          ? WorkoutTokens.dark(accents[0])
          : WorkoutTokens.light(accents[0]);
      final selection = _artSelection(catalog);
      await tester.pumpWidget(host(_block(selection), brightness: brightness));
      expect(
        tester
            .widget<Text>(
              find.descendant(of: progress, matching: find.text('1/2')),
            )
            .style
            ?.color,
        tokens.dim,
        reason: 'the running count stays neutral',
      );
      expect(
        find.descendant(of: progress, matching: find.byType(AlkionIcon)),
        findsNothing,
      );

      await tester.pumpWidget(
        host(_block(selection, done: 2), brightness: brightness),
      );
      expect(find.text('2/2'), findsNothing);
      final check = tester.widget<AlkionIcon>(
        find.descendant(of: progress, matching: find.byType(AlkionIcon)),
      );
      expect(check.glyph, AlkionGlyph.check);
      expect(check.color, tokens.accentText);
      final name = tester.getRect(title);
      final at = tester.getRect(progress);
      expect(at.top, greaterThanOrEqualTo(name.bottom));
      expect(at.left, moreOrLessEquals(name.left));
    });

    test('the check reads at 3:1 on the page for every accent in '
        '${brightness.name}', () {
      expect(accents, hasLength(7));
      for (final accent in accents) {
        final t = brightness == Brightness.dark
            ? WorkoutTokens.dark(accent)
            : WorkoutTokens.light(accent);
        expect(
          contrastRatio(t.accentText, t.bg),
          greaterThanOrEqualTo(3),
          reason: '${t.accentText} on ${t.bg}',
        );
      }
    });
  }

  testWidgets('the header is one node: name, context, count or all done, '
      'expanded state and tap', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final l = lookupAppLocalizations(const Locale('en'));
      final selection = _artSelection(catalog, contextLabel: 'Hotel pulley');
      final block = _block(selection);
      await tester.pumpWidget(host(block));
      SemanticsNode node() => tester.getSemantics(title);
      expect(node().label, contains('Bench Press'));
      expect(node().label, contains('Hotel pulley'));
      expect(node().label, contains(l.sessionSetsProgress(1, 2)));
      expect(node().flagsCollection.isExpanded, Tristate.isTrue);
      expect(node().getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(
        tester.getSemantics(progress),
        same(node()),
        reason: 'the count is part of the header node',
      );
      expect(
        tester.getSemantics(thumbnail),
        same(node()),
        reason: 'the artwork adds no node of its own',
      );
      node().owner!.performAction(node().id, SemanticsAction.tap);
      await tester.pump();
      expect(block.expanded, isFalse);
      expect(node().flagsCollection.isExpanded, Tristate.isFalse);

      await tester.pumpWidget(host(_block(selection, done: 2)));
      expect(node().label, contains(l.sessionSetsProgress(2, 2)));
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('the artwork takes the header tap and long press', (
    tester,
  ) async {
    final block = _block(_artSelection(catalog));
    await tester.pumpWidget(host(block));
    await tester.tap(thumbnail);
    expect(block.expanded, isFalse);
    await tester.longPress(thumbnail);
    expect(longPresses, 1);
  });

  for (final width in [320.0, 412.0]) {
    testWidgets('the header holds at ${width.round()}dp and 2.0x: one-line '
        'count, 48dp targets', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        host(_block(_artSelection(catalog)), width: width, textScale: 2),
      );
      expect(tester.takeException(), isNull);
      final count = find.descendant(
        of: find.descendant(of: progress, matching: find.text('1/2')),
        matching: find.byType(RichText),
      );
      final p = tester.renderObject<RenderParagraph>(count);
      expect(
        p.size.width,
        greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity) - 0.01),
        reason: 'the count is clipped',
      );
      expectOneLine(tester, count);
      expect(
        tester.getSize(find.byKey(const ValueKey('block-menu-e1'))).height,
        greaterThanOrEqualTo(48),
      );
      final header = find
          .ancestor(of: title, matching: find.byType(GestureDetector))
          .last;
      expect(tester.getSize(header).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(header).width, width);
    });
  }
}
