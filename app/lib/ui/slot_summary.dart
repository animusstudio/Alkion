import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../catalog/catalog_artwork.dart';
import '../catalog_ui/catalog_artwork_edition.dart';
import '../catalog_ui/catalog_media_widgets.dart';
import '../catalog_ui/catalog_runtime_state.dart';
import '../catalog_ui/catalog_scope.dart';
import '../data/day_template_repository.dart';
import '../data/models.dart';
import '../domain/catalog_execution.dart';
import '../domain/evidence.dart';
import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../util/prescription_format.dart';
import '../widgets/fit_label.dart';

/// The [Slot] an editor draft would save, for summaries. A raw imported field
/// the editor has changed is dropped, so the draft value is what resolves.
Slot slotFromDraft(SlotDraft draft, {int position = 0}) => Slot(
  id: draft.itemId,
  exerciseId: draft.exerciseId,
  position: position,
  workSets: draft.workSets,
  warmupSets: draft.warmupSets,
  repLow: draft.repLow,
  repHigh: draft.repHigh,
  rirLow: draft.rirLow,
  rirHigh: draft.rirHigh,
  rirPolicy: draft.rirPolicy,
  localRevision: draft.localRevision,
  rawFields: {
    for (final e in draft.rawFields.entries)
      if (!(draft.changedFields?.contains(e.key) ?? false)) e.key: e.value,
  },
  catalog: draft.catalog,
  catalogTargets: draft.catalogTargets,
  supersetId: draft.supersetId,
  targetDrops: draft.targetDrops,
);

/// What one slot will build, resolved the way the workout resolves it. Pure:
/// the labels are localized by [labels].
class SlotSummary {
  const SlotSummary({
    required this.workSets,
    required this.warmupSets,
    this.reps,
    this.repsUnavailable = false,
    this.rir,
    this.rirUnavailable = false,
    this.loadKg,
    this.drops,
  });

  final int workSets;
  final int warmupSets;

  /// The qualified rep pair (`low == high` when fixed). Null with
  /// [repsUnavailable] false means the slot has no reps at all.
  final RepPair? reps;

  /// Rep evidence exists but does not qualify.
  final bool repsUnavailable;

  /// The resolved RIR target, only when one resolves.
  final RepPair? rir;

  /// RIR evidence exists but does not qualify.
  final bool rirUnavailable;

  /// A valid fixed load target in kg (lb evidence converted exactly).
  final ExactDecimal? loadKg;

  /// How many drops follow the last working set; null for none.
  final int? drops;

  bool get hasReps => reps != null || repsUnavailable;

  /// One text per chip, in order: sets × reps (or the set count when the slot
  /// has no reps), RIR, warm-ups, fixed load, drops.
  List<String> labels(AppLocalizations l, UnitService units) {
    final load = loadKg?.displayDouble;
    return [
      hasReps
          ? formatSetsReps(
              workSets: workSets,
              reps: reps,
              unavailable: l.trainingUnavailable,
            )
          : l.slotSetCount(workSets),
      if (rir case final rir?)
        formatRirTarget(rir.low, rir.high)
      else if (rirUnavailable)
        l.trainingRirUnavailable,
      if (warmupSets > 0) l.plainWorkoutWarmupCount(warmupSets),
      if (load != null && load.isFinite) '${units.fmtWt(load)}${units.uLabel}',
      if (drops case final drops?) l.slotDropCount(drops),
    ];
  }
}

/// Summarizes [slot] for [exercise]. Sets, warm-ups and RIR come from
/// [resolveSlot], as the workout builds them.
///
/// Reps: a slot whose profile has no `repetitions` metric has no reps;
/// otherwise a valid `repetitions` target (fixed N), then the slot columns,
/// then the exercise defaults, else none. A present but invalid target or
/// unqualified pair is unavailable, never a guess. Every slot carries a
/// selection: no profile the app opens holds one without it (catalog send
/// follow-ups D3), and one without it has no reps here.
SlotSummary slotSummary(Slot slot, Exercise exercise) {
  final resolved = resolveSlot(slot, exercise);
  final reps = _summaryReps(slot, exercise);
  return SlotSummary(
    workSets: resolved.workSets,
    warmupSets: resolved.warmupSets,
    reps: reps?.reps,
    repsUnavailable: reps != null && reps.reps == null,
    rir: resolved.hasRirTarget
        ? (low: resolved.rirLow!, high: resolved.rirHigh!)
        : null,
    rirUnavailable: resolved.rirUnavailable,
    loadKg: slot.catalog == null
        ? null
        : slot.catalogTargets['reported_load']?.loadKg,
    drops: slot.plannedDrops,
  );
}

({RepPair? reps})? _summaryReps(Slot slot, Exercise exercise) {
  final selection = slot.catalog;
  if (selection == null || !selection.profile.metrics.contains('repetitions')) {
    return null;
  }
  final target = slot.catalogTargets['repetitions'];
  switch (target?.state) {
    case ValueState.valid:
      final raw = target!.raw;
      final n = raw is String ? int.tryParse(raw) : null;
      return (reps: n != null && n >= 1 && n <= 99 ? (low: n, high: n) : null);
    case ValueState.invalid:
      return (reps: null);
    default:
      return authoredRepPair(slot, exercise);
  }
}

/// The summary as small value chips that wrap when narrow. Not focusable on
/// their own: the caller's row speaks the exercise name with these labels.
class SlotSummaryChips extends StatelessWidget {
  const SlotSummaryChips({super.key, required this.summary});

  final SlotSummary summary;

  static const _gap = 6.0;
  static const _padding = EdgeInsets.symmetric(horizontal: 8, vertical: 4);
  static TextStyle _style(BuildContext context) =>
      WorkoutType.mono(size: 12, color: context.tokens.text);

  /// The height the chips of [labels] take in [width], or a little more.
  static double heightOf(
    BuildContext context,
    List<String> labels, {
    required double width,
  }) {
    final style = _style(context);
    // The mono face is .612 em a character.
    final em = MediaQuery.textScalerOf(context).scale(12) * .62;
    double height = 0, line = 0, used = 0;
    for (final label in labels) {
      final chip = math.min(width, em * label.length + _padding.horizontal);
      if (used > 0 && used + _gap + chip > width) {
        height += line + _gap;
        line = used = 0;
      }
      used += (used > 0 ? _gap : 0) + chip;
      line = math.max(
        line,
        _padding.vertical +
            labelHeight(
              context,
              label,
              style,
              lines: 2,
              space: width - _padding.horizontal,
            ),
      );
    }
    return height + line;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final units = Provider.of<UnitService?>(context) ?? UnitService();
    return Wrap(
      spacing: _gap,
      runSpacing: _gap,
      children: [
        for (final label in summary.labels(l, units))
          DecoratedBox(
            decoration: BoxDecoration(
              color: t.surface2,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: Padding(
              padding: _padding,
              child: FitLabel(label, maxLines: 2, style: _style(context)),
            ),
          ),
      ],
    );
  }
}

/// The recognition art for a slot: the variant of its persisted selection,
/// in [edition]. Null for a custom exercise, a selection the bundle does not
/// resolve, no selection, or without a catalog scope.
CatalogExerciseArtwork? slotArtwork(
  CatalogRuntimeState? scope, {
  CatalogSelectionEvidence? selection,
  CatalogArtworkEdition edition = CatalogArtworkEdition.male,
}) {
  if (scope == null || selection == null) return null;
  final variantId = scope.choiceForSelection(selection).variantId;
  if (variantId == null) return null;
  return catalogArtworkForVariant(
    scope.bundle.variants[variantId],
    edition: edition,
  );
}

/// A decorative thumbnail, 52 × 56 unless sized: the slot's art in the
/// edition the body style setting chooses, or a neutral glyph tile of the
/// same size so a missing artwork never leaves a hole.
class SlotThumbnail extends StatelessWidget {
  const SlotThumbnail({
    super.key,
    this.selection,
    this.width = defaultWidth,
    this.height = defaultHeight,
  });

  final CatalogSelectionEvidence? selection;
  final double width;
  final double height;

  static const defaultWidth = 52.0;
  static const defaultHeight = 56.0;

  @override
  Widget build(BuildContext context) {
    final artwork = slotArtwork(
      CatalogScope.maybeOf(context),
      selection: selection,
      edition: watchArtworkEdition(context),
    );
    if (artwork != null) {
      return CatalogArtworkThumbnail(
        artwork: artwork,
        width: width,
        height: height,
      );
    }
    final t = context.tokens;
    return ExcludeSemantics(
      child: SizedBox(
        key: const Key('slot-thumbnail-neutral'),
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: t.surface2,
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          child: Center(
            child: AlkionIcon(AlkionGlyph.workout, size: 24, color: t.dim),
          ),
        ),
      ),
    );
  }
}
