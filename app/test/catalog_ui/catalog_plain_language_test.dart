import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import 'catalog_discovery_picker_test.dart'
    show
        choice,
        discoveryApp,
        discoveryState,
        fixtureId,
        revealTop,
        selectMuscle,
        tapVisible;

/// Words the plain-language workout plan keeps off the catalog picker and
/// detail (acceptance A1 and A3), with their translations.
const _banned = <String, List<String>>{
  'en': [
    'execution',
    'evidence',
    'unassessed',
    'editorial',
    'personal group',
    'measurement profile',
    'occurrence',
    'routine',
  ],
  'it': [
    'esecuzion',
    'evidenz',
    'non valutat',
    'editorial',
    'gruppi personali',
    'profilo di misura',
    'occorrenz',
    'routine',
  ],
  'de': [
    'ausführung',
    'evidenz',
    'nicht bewertet',
    'redaktionell',
    'persönliche gruppe',
    'messprofil',
    'vorkommen',
    'routine',
  ],
  'es': [
    'ejecución',
    'evidencia',
    'no evaluad',
    'editorial',
    'grupos personales',
    'perfil de medición',
    'ocurrencia',
    'rutina',
  ],
};

/// Every onstage text and tooltip a person can read.
List<String> _visibleText(WidgetTester tester) => [
  for (final text in tester.widgetList<RichText>(find.byType(RichText)))
    text.text.toPlainText(),
  for (final tip in tester.widgetList<Tooltip>(find.byType(Tooltip)))
    ?tip.message,
];

void _expectPlain(WidgetTester tester, String locale, String where) {
  final text = _visibleText(tester);
  expect(text, isNotEmpty, reason: where);
  for (final line in text) {
    for (final word in _banned[locale]!) {
      expect(
        line.toLowerCase().contains(word),
        isFalse,
        reason: '$where [$locale] shows "$word": $line',
      );
    }
  }
}

AppLocalizations _l(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(CatalogPicker)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preloadAppFonts);

  for (final locale in ['en', 'it']) {
    testWidgets('[$locale] one Clear filters appears with any filter and '
        'resets them all', (tester) async {
      final state = discoveryState();
      addTearDown(state.dispose);
      state.toggleFavorite(CatalogChoice.variant(fixtureId(10)));
      await tester.pumpWidget(
        discoveryApp(
          CatalogPicker(state: state, multiple: true),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
      final l = _l(tester);
      final clear = find.text(l.plainWorkoutClearFilters);
      final search = find.byKey(const Key('catalog-search'));
      final favorites = find.widgetWithText(ChoiceChip, l.catalogFavorites);
      final all = find.byKey(const Key('catalog-all'));
      String query() => tester.widget<TextField>(search).controller!.text;
      bool selected(Finder chip) => tester.widget<ChoiceChip>(chip).selected;

      void expectOne() {
        expect(clear, findsOneWidget);
        // The five separate clear actions are gone.
        for (final old in [
          l.catalogClearSearch,
          l.catalogClearGroup,
          l.catalogClearEquipment,
          l.catalogClearFamily,
          l.catalogClearFavorites,
        ]) {
          expect(find.text(old), findsNothing);
          expect(find.byTooltip(old), findsNothing);
        }
      }

      Future<void> clearAll() async {
        await revealTop(tester);
        await tester.tap(clear);
        await tester.pumpAndSettle();
        expect(clear, findsNothing);
        expect(query(), isEmpty);
        expect(selected(all), isTrue);
        for (final scope in [
          'catalog-group-scope',
          'catalog-equipment-scope',
          'catalog-family-scope',
        ]) {
          expect(find.byKey(Key(scope)), findsNothing);
        }
      }

      Future<void> equipment(String kind) async {
        await revealTop(tester);
        await tester.tap(find.byKey(const Key('catalog-filters')));
        await tester.pumpAndSettle();
        final chip = find.byKey(ValueKey('catalog-equipment-$kind'));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, l.commonDone));
        await tester.pumpAndSettle();
      }

      Future<void> muscle(String key) async {
        await revealTop(tester);
        await tester.tap(find.byKey(const Key('catalog-browse-muscles')));
        await tester.pumpAndSettle();
        await selectMuscle(tester, key);
        await tester.pumpAndSettle();
      }

      // No filter: no control.
      expect(clear, findsNothing);

      // Each filter alone shows exactly one control, which resets it.
      await tester.enterText(search, 'curl');
      await tester.pumpAndSettle();
      expectOne();
      await clearAll();

      await tester.tap(favorites);
      await tester.pumpAndSettle();
      expectOne();
      await clearAll();
      expect(selected(favorites), isFalse);

      await muscle('biceps');
      expect(find.byKey(const Key('catalog-group-scope')), findsOneWidget);
      expectOne();
      await clearAll();

      await equipment('cable');
      expect(find.byKey(const Key('catalog-equipment-scope')), findsOneWidget);
      expectOne();
      await clearAll();

      await tapVisible(
        tester,
        find.byKey(ValueKey('catalog-navigation-family-${fixtureId(1)}')),
      );
      expect(find.byKey(const Key('catalog-family-scope')), findsOneWidget);
      expectOne();
      await clearAll();

      await revealTop(tester);
      await tester.tap(find.byKey(const Key('catalog-filters')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('catalog-personal')));
      await tester.pumpAndSettle();
      await finishFiltersIn(tester, l);
      expectOne();
      await clearAll();

      // Secondary muscles alone: switched on under a muscle, which is then
      // removed by its own chip, so only the secondary filter stays on.
      final secondary = find.widgetWithText(
        InputChip,
        l.catalogIncludeSecondary,
      );
      Future<bool> secondarySwitch() async {
        await revealTop(tester);
        await tester.tap(find.byKey(const Key('catalog-filters')));
        await tester.pumpAndSettle();
        final value = tester
            .widget<SwitchListTile>(find.byKey(const Key('catalog-secondary')))
            .value;
        return value;
      }

      await muscle('biceps');
      expect(await secondarySwitch(), isFalse);
      await tester.tap(find.byKey(const Key('catalog-secondary')));
      await tester.pumpAndSettle();
      await finishFiltersIn(tester, l);
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('catalog-group-scope')),
          matching: find.byTooltip(l.commonRemove),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('catalog-group-scope')), findsNothing);
      expect(secondary, findsOneWidget);
      expectOne();
      await clearAll();
      expect(secondary, findsNothing);
      await muscle('biceps');
      expect(await secondarySwitch(), isFalse);
      await finishFiltersIn(tester, l);
      await clearAll();

      // A family opens only from the All A-Z list, so its parent list is All
      // A-Z; switching to Favorites inside it and clearing lands there too.
      await tapVisible(
        tester,
        find.byKey(ValueKey('catalog-navigation-family-${fixtureId(1)}')),
      );
      await revealTop(tester);
      await tester.tap(favorites);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('catalog-family-scope')), findsOneWidget);
      expect(selected(favorites), isTrue);
      expectOne();
      await clearAll();
      expect(selected(favorites), isFalse);

      // Every filter at once, down to an empty list: still one control,
      // and one tap resets them all.
      await tester.tap(favorites);
      await tester.pumpAndSettle();
      await muscle('biceps');
      await equipment('cable');
      await tester.enterText(search, 'zzzz');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('catalog-empty')), findsOneWidget);
      expectOne();
      await clearAll();
      expect(selected(favorites), isFalse);
      expect(state.favorites, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final locale in ['en', 'it', 'de', 'es']) {
    testWidgets('[$locale] picker and detail show only plain words', (
      tester,
    ) async {
      final state = discoveryState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        discoveryApp(
          CatalogPicker(state: state, multiple: true),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
      final l = _l(tester);
      _expectPlain(tester, locale, 'picker');

      await tester.tap(find.byKey(const Key('catalog-filters')));
      await tester.pumpAndSettle();
      _expectPlain(tester, locale, 'filters');
      await finishFiltersIn(tester, l);

      await tester.tap(find.byKey(const Key('catalog-browse-muscles')));
      await tester.pumpAndSettle();
      _expectPlain(tester, locale, 'muscle explorer');
      await selectMuscle(tester, 'biceps');
      await tester.pumpAndSettle();
      _expectPlain(tester, locale, 'muscle results');

      await tester.enterText(find.byKey(const Key('catalog-search')), 'curl');
      await tester.pumpAndSettle();
      _expectPlain(tester, locale, 'search results');
      final row = choice(fixtureId(10));
      if (row.evaluate().isEmpty) {
        await tapVisible(
          tester,
          find.byKey(ValueKey('catalog-navigation-family-${fixtureId(1)}')),
        );
      }
      await tapVisible(tester, row);
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip(l.catalogDetails)),
      );
      await tester.pumpAndSettle();
      _expectPlain(tester, locale, 'detail');
      expect(find.byTooltip(l.catalogMuscleEvidence), findsOneWidget);

      await tester.tap(find.byKey(const Key('catalog-details-muscle-info')));
      await tester.pumpAndSettle();
      _expectPlain(tester, locale, 'muscle info');
      expect(find.textContaining(l.catalogBrowseOnlyNotice), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

/// Closes the Filters sheet in the test's own language.
Future<void> finishFiltersIn(WidgetTester tester, AppLocalizations l) async {
  final button = find.widgetWithText(FilledButton, l.commonDone);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}
