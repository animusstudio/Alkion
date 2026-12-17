import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_media_widgets.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/catalog/catalog_artwork.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/slot_summary.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../catalog/muscle_fixture.dart';
import '../support/catalog_rows.dart';
import '../support/l10n_harness.dart';
import '../support/memory_catalog_state.dart';
import '../support/synthetic_catalog.dart';

const bench = Exercise(
  id: 'bench',
  name: 'Bench',
  slug: 'bench',
  compound: false,
  isTemplate: false,
);

final en = lookupAppLocalizations(const Locale('en'));
final kg = UnitService();
final lb = UnitService()..setUnit(Unit.lb);

List<String> labels(Slot slot, [Exercise exercise = bench]) =>
    slotSummary(slot, exercise).labels(en, kg);

CatalogMetricEvidence metric(String text, String name, {String? unit}) =>
    CatalogMetricEvidence.fromInput(
      text,
      metric: name,
      unit: unit ?? CatalogMetricEvidence.defaultUnit(name),
    );

/// A memory catalog holding one variant with reviewed owner artwork.
MemoryCatalogState artState() => MemoryCatalogState.synthetic(artwork: true);

/// A selection of [state]'s artwork variant, pinned to its bundle, so it
/// resolves to that variant; pinned to another [bundleDigest], the bundle
/// does not resolve it.
CatalogSelectionEvidence artSelection(
  CatalogRuntimeState state, {
  String? bundleDigest,
}) {
  final variant = state.bundle.variants[syntheticArtworkVariantId]!;
  return CatalogSelectionEvidence(
    exerciseId: 'owned-bench',
    contextId: 'owned-bench-context',
    contextRevision: 1,
    profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
    displayLabel: 'Bench',
    bindingId: 'owned-bench-binding',
    bindingRevision: 1,
    familyId: variant.familyId,
    variantId: variant.id,
    variantRevision: variant.revision,
    bundleDigest: bundleDigest ?? state.bundle.digest,
  );
}

/// A slot of [exerciseId]'s synthetic custom selection, as every slot
/// carries one (catalog send follow-ups D3).
Slot customSlot({
  int? workSets,
  int? warmupSets,
  int? repLow,
  int? repHigh,
  int? rirLow,
  int? rirHigh,
  String? rirPolicy,
}) => Slot(
  exerciseId: 'bench',
  position: 0,
  workSets: workSets,
  warmupSets: warmupSets,
  repLow: repLow,
  repHigh: repHigh,
  rirLow: rirLow,
  rirHigh: rirHigh,
  rirPolicy: rirPolicy,
  catalog: syntheticSelection('bench'),
);

/// Settings whose body style changes without a store.
class _BodyStyleSettings extends SettingsService {
  String _style = 'male';
  @override
  String get bodyStyle => _style;
  @override
  Future<void> setBodyStyle(String value) async {
    _style = value;
    notifyListeners();
  }

  /// Any other setting changing.
  void touchOther() => notifyListeners();
}

void main() {
  group('slotSummary on custom slots', () {
    test('a blank slot resolves as the workout builds it', () {
      final summary = slotSummary(customSlot(), bench);
      expect(summary.workSets, 3);
      expect(summary.warmupSets, 0);
      // No rep evidence: no reps chip rather than an invented 8.
      expect(summary.reps, isNull);
      expect(summary.repsUnavailable, isFalse);
      expect(summary.rir, isNull);
      expect(summary.loadKg, isNull);
      expect(summary.labels(en, kg), [en.slotSetCount(3)]);
    });

    test('fixed reps, RIR target and warm-ups each get a chip', () {
      expect(
        labels(
          customSlot(
            workSets: 4,
            warmupSets: 2,
            repLow: 10,
            repHigh: 10,
            rirLow: 1,
            rirHigh: 2,
            rirPolicy: RirPolicy.target,
          ),
        ),
        ['4×10', 'RIR 1–2', '2 warm-ups'],
      );
    });

    test('a range uses the formatPrescription text', () {
      expect(labels(customSlot(workSets: 3, repLow: 8, repHigh: 12)), [
        '3×8–12',
      ]);
    });

    test('RIR off shows no RIR chip', () {
      expect(
        labels(
          customSlot(
            repLow: 8,
            repHigh: 8,
            rirLow: 1,
            rirHigh: 1,
            rirPolicy: RirPolicy.off,
          ),
        ),
        ['3×8'],
      );
    });

    test('unavailable evidence reads unavailable, never a guess', () {
      final summary = slotSummary(
        customSlot(repLow: 12, repHigh: 8, rirPolicy: 'imported-unknown'),
        bench,
      );
      expect(summary.reps, isNull);
      expect(summary.repsUnavailable, isTrue);
      expect(summary.rirUnavailable, isTrue);
      expect(summary.labels(en, kg), [
        '3×${en.trainingUnavailable}',
        en.trainingRirUnavailable,
      ]);
    });
  });

  test('slotFromDraft drops raw evidence only for changed fields', () {
    final draft = SlotDraft(
      itemId: 'item',
      exerciseId: 'bench',
      repLow: 6,
      repHigh: 6,
      rawFields: const {'target_rep_low': '6', 'target_rep_high': 6},
      changedFields: {'target_rep_low'},
      catalog: syntheticSelection('bench'),
    );
    final slot = slotFromDraft(draft, position: 2);
    expect(slot.id, 'item');
    expect(slot.position, 2);
    expect(slot.rawFields, {'target_rep_high': 6});
    expect(slotSummary(slot, bench).reps, (low: 6, high: 6));
    // Untouched string evidence stays unavailable.
    draft.changedFields!.clear();
    expect(slotSummary(slotFromDraft(draft), bench).repsUnavailable, isTrue);
  });

  group('slotSummary on catalog slots', () {
    late Directory root;
    late LocalStore db;
    late CatalogSelectionEvidence selection;
    late CatalogBundle bundle;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('alkion-summary-synthetic-');
      final identity = await AlkionProfile.open(
        supportRoot: Directory(
          '${root.path}/synthetic/dev.animusstudio.alkion.dev',
        ),
      );
      db = await LocalStore.open(
        profile: identity,
        expectedProfileId: identity.profileId,
      );
      final repo = CatalogExecutionRepository.local(db);
      bundle = SyntheticMuscleCatalog().load();
      selection = (await repo.commitPrepared(
        await repo.prepareSelection(
          bundle: bundle,
          variantId: SyntheticMuscleCatalog.variantId,
          displayLabel: 'Synthetic curl',
        ),
      )).selection;
    });
    tearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });

    Slot catalogSlot({
      Map<String, CatalogMetricEvidence> targets = const {},
      int? repLow,
      int? repHigh,
    }) => Slot(
      exerciseId: 'bench',
      position: 0,
      workSets: 3,
      repLow: repLow,
      repHigh: repHigh,
      catalog: selection,
      catalogTargets: targets,
    );

    test('a valid repetitions target is fixed and wins over columns', () {
      expect(selection.profile.metrics, contains('repetitions'));
      final summary = slotSummary(
        catalogSlot(
          targets: {'repetitions': metric('10', 'repetitions')},
          repLow: 8,
          repHigh: 12,
        ),
        bench,
      );
      expect(summary.reps, (low: 10, high: 10));
      expect(summary.labels(en, kg), ['3×10']);
    });

    test('columns, then exercise defaults, then no reps chip', () {
      expect(slotSummary(catalogSlot(repLow: 8, repHigh: 12), bench).reps, (
        low: 8,
        high: 12,
      ));
      const withDefaults = Exercise(
        id: 'bench',
        name: 'Bench',
        slug: 'bench',
        compound: false,
        isTemplate: false,
        defaultRepLow: 5,
        defaultRepHigh: 7,
      );
      expect(slotSummary(catalogSlot(), withDefaults).reps, (low: 5, high: 7));
      // An empty target is no evidence: it falls through, and with nothing
      // left the slot has no reps chip rather than an invented 8.
      final none = slotSummary(
        catalogSlot(targets: {'repetitions': metric('', 'repetitions')}),
        bench,
      );
      expect(none.hasReps, isFalse);
      expect(none.labels(en, kg), [en.slotSetCount(3)]);
      expect(en.slotSetCount(3), '3 sets');
    });

    test('an invalid target or pair is unavailable', () {
      for (final slot in [
        catalogSlot(targets: {'repetitions': metric('8.5', 'repetitions')}),
        catalogSlot(targets: {'repetitions': metric('100', 'repetitions')}),
        catalogSlot(repLow: 12, repHigh: 8),
      ]) {
        final summary = slotSummary(slot, bench);
        expect(summary.reps, isNull);
        expect(summary.repsUnavailable, isTrue);
        expect(summary.labels(en, kg).first, '3×${en.trainingUnavailable}');
      }
    });

    test('a fixed load shows in the display unit; invalid shows none', () {
      final kgSlot = catalogSlot(
        targets: {'reported_load': metric('60', 'reported_load')},
      );
      expect(slotSummary(kgSlot, bench).labels(en, kg), [
        en.slotSetCount(3),
        '60kg',
      ]);
      expect(slotSummary(kgSlot, bench).labels(en, lb), [
        en.slotSetCount(3),
        '132lb',
      ]);
      final lbSlot = catalogSlot(
        targets: {'reported_load': metric('135', 'reported_load', unit: 'lb')},
      );
      expect(slotSummary(lbSlot, bench).labels(en, lb), [
        en.slotSetCount(3),
        '135lb',
      ]);
      expect(slotSummary(lbSlot, bench).labels(en, kg), [
        en.slotSetCount(3),
        '61.23kg',
      ]);
      final invalid = catalogSlot(
        targets: {'reported_load': metric('-1', 'reported_load')},
      );
      expect(slotSummary(invalid, bench).loadKg, isNull);
    });

    test('the persisted selection picks the variant; no art is null', () {
      final scope = CatalogRuntimeState(bundle, db);
      expect(
        scope.choiceForSelection(selection).variantId,
        SyntheticMuscleCatalog.variantId,
      );
      expect(slotArtwork(scope, selection: selection), isNull);
      expect(slotArtwork(null, selection: selection), isNull);
      expect(slotArtwork(scope), isNull);
      scope.dispose();
    });
  });

  testWidgets('chips localize and follow the display unit', (tester) async {
    final units = UnitService()..setUnit(Unit.lb);
    const summary = SlotSummary(
      workSets: 3,
      warmupSets: 1,
      reps: (low: 8, high: 12),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<UnitService>.value(
        value: units,
        child: wrapL10n(
          const SlotSummaryChips(summary: summary),
          locale: const Locale('de'),
        ),
      ),
    );
    expect(find.text('3×8–12'), findsOneWidget);
    expect(find.text('1 Aufwärmsatz'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chips render without a unit provider', (tester) async {
    await tester.pumpWidget(
      wrapL10n(
        SlotSummaryChips(
          summary: slotSummary(customSlot(repLow: 8, repHigh: 8), bench),
        ),
      ),
    );
    expect(find.text('3×8'), findsOneWidget);
  });

  testWidgets('thumbnail shows the selection\'s variant art, else a neutral '
      'tile', (tester) async {
    final state = artState();
    final art = artSelection(state);
    Future<void> show(
      CatalogSelectionEvidence? selection, {
      bool scoped = true,
    }) => tester.pumpWidget(
      wrapL10n(
        Center(
          child: scoped
              ? CatalogScope(
                  state: state,
                  child: SlotThumbnail(selection: selection),
                )
              : SlotThumbnail(selection: selection),
        ),
      ),
    );

    await show(art);
    expect(find.byType(CatalogArtworkThumbnail), findsOneWidget);
    expect(
      tester.getSize(find.byType(CatalogArtworkThumbnail)),
      const Size(SlotThumbnail.defaultWidth, SlotThumbnail.defaultHeight),
    );

    final stale = artSelection(state, bundleDigest: 'stale-bundle-digest');
    expect(stale.bundleDigest, isNot(state.bundle.digest));
    for (final (selection, scoped) in [
      // A custom selection, a variant selection pinned to a bundle digest
      // this bundle does not resolve, no selection, and no catalog scope.
      (syntheticSelection('owned-custom'), true),
      (stale, true),
      (null, true),
      (art, false),
    ]) {
      await show(selection, scoped: scoped);
      expect(find.byType(CatalogArtworkThumbnail), findsNothing);
      final tile = find.byKey(const Key('slot-thumbnail-neutral'));
      expect(tile, findsOneWidget);
      expect(
        tester.getSize(tile),
        const Size(SlotThumbnail.defaultWidth, SlotThumbnail.defaultHeight),
      );
    }
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  test('slot art follows the requested edition', () {
    final state = artState();
    final art = artSelection(state);
    expect(
      slotArtwork(state, selection: art)!.asset,
      'assets/exercise_artwork/images/barbell_bench_press.webp',
    );
    expect(
      slotArtwork(
        state,
        selection: art,
        edition: CatalogArtworkEdition.female,
      )!.asset,
      'assets/exercise_artwork/female/barbell_bench_press.webp',
    );
    state.dispose();
  });

  testWidgets('thumbnail follows the body style setting and takes a size', (
    tester,
  ) async {
    final settings = _BodyStyleSettings();
    addTearDown(settings.dispose);
    final state = artState();
    final art = artSelection(state);
    Future<void> show(
      CatalogSelectionEvidence? selection, {
      Size? size,
      bool withSettings = true,
    }) {
      final thumbnail = size == null
          ? SlotThumbnail(selection: selection)
          : SlotThumbnail(
              selection: selection,
              width: size.width,
              height: size.height,
            );
      final scoped = CatalogScope(state: state, child: thumbnail);
      return tester.pumpWidget(
        wrapL10n(
          Center(
            child: withSettings
                // Provided as the app does: a non-nullable notifier.
                ? ChangeNotifierProvider<SettingsService>.value(
                    value: settings,
                    child: scoped,
                  )
                : scoped,
          ),
        ),
      );
    }

    String asset() => tester
        .widget<CatalogArtworkThumbnail>(find.byType(CatalogArtworkThumbnail))
        .artwork
        .asset;

    await show(art);
    expect(asset(), 'assets/exercise_artwork/images/barbell_bench_press.webp');
    await settings.setBodyStyle('female');
    await tester.pump();
    expect(asset(), 'assets/exercise_artwork/female/barbell_bench_press.webp');
    await settings.setBodyStyle('male');
    await tester.pump();
    expect(asset(), 'assets/exercise_artwork/images/barbell_bench_press.webp');
    // Without settings the default edition shows.
    await show(art, withSettings: false);
    expect(asset(), 'assets/exercise_artwork/images/barbell_bench_press.webp');

    const small = Size(44, 48);
    await settings.setBodyStyle('female');
    await show(art, size: small);
    expect(asset(), 'assets/exercise_artwork/female/barbell_bench_press.webp');
    expect(tester.getSize(find.byType(CatalogArtworkThumbnail)), small);
    await show(null, size: small);
    expect(
      tester.getSize(find.byKey(const Key('slot-thumbnail-neutral'))),
      small,
    );
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets('only a body style change rebuilds a thumbnail', (tester) async {
    final settings = _BodyStyleSettings();
    addTearDown(settings.dispose);
    final state = artState();
    final selection = artSelection(state);
    await tester.pumpWidget(
      wrapL10n(
        Center(
          child: ChangeNotifierProvider<SettingsService>.value(
            value: settings,
            child: CatalogScope(
              state: state,
              child: SlotThumbnail(selection: selection),
            ),
          ),
        ),
      ),
    );
    final art = find.byType(CatalogArtworkThumbnail);
    final before = tester.widget<CatalogArtworkThumbnail>(art);
    settings.touchOther();
    await tester.pump();
    // A rebuild would create a new thumbnail widget.
    expect(tester.widget<CatalogArtworkThumbnail>(art), same(before));
    await settings.setBodyStyle('female');
    await tester.pump();
    final after = tester.widget<CatalogArtworkThumbnail>(art);
    expect(after, isNot(same(before)));
    expect(after.artwork.asset, contains('/female/'));
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  test('thumbnail decode width follows size and pixel ratio, capped', () {
    // The default list thumbnail keeps its 192 px cap.
    expect(artworkThumbnailCacheWidth(52, 2), 104);
    expect(artworkThumbnailCacheWidth(52, 3), 156);
    expect(artworkThumbnailCacheWidth(52, 4), 192);
    expect(artworkThumbnailCacheWidth(44, 3), 132);
    // A larger thumbnail (the Exercise header) is not upscaled.
    expect(artworkThumbnailCacheWidth(76, 3), 228);
    expect(artworkThumbnailCacheWidth(76, 3.5), 266);
    expect(artworkThumbnailCacheWidth(76, 4), 304);
    expect(artworkThumbnailCacheWidth(76, 6), 384);
  });

  testWidgets('a large thumbnail decodes at its physical width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3.5;
    addTearDown(tester.view.reset);
    final state = artState();
    final art = artSelection(state);
    int decodeWidth() =>
        (tester.widget<Image>(find.byType(Image)).image as ResizeImage).width!;
    for (final (size, expected) in const [
      (Size(52, 56), 182),
      (Size(76, 82), 266),
    ]) {
      await tester.pumpWidget(
        wrapL10n(
          Center(
            child: CatalogScope(
              state: state,
              child: SlotThumbnail(
                selection: art,
                width: size.width,
                height: size.height,
              ),
            ),
          ),
        ),
      );
      expect(decodeWidth(), expected, reason: '$size');
    }
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });
}
