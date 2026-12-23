import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../catalog_ui/catalog_measurement_form.dart';
import '../catalog_ui/catalog_picker.dart' show catalogMetricLabel;
import '../data/catalog_load_history.dart' show CatalogLoadReference;
import '../data/models.dart';
import '../domain/catalog_execution.dart';
import '../l10n/app_localizations.dart';
import '../settings/settings_service.dart' show RirControls;
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/press_feedback.dart';
import '../theme/typography.dart';
import '../units/unit_format.dart';
import '../units/unit_service.dart';
import '../util/prescription_format.dart';
import '../widgets/fit_label.dart';
import '../widgets/pending_input.dart';
import '../widgets/plan_form.dart';
import '../widgets/prescription_controls.dart';
import '../widgets/rir_picker.dart';
import '../widgets/section_label.dart';
import '../widgets/stepper.dart';
import '../widgets/superset_bracket.dart';
import 'slot_modes.dart';
import 'slot_summary.dart';

/// Metrics with their own row here, so the measurement form skips them.
const _ownRows = {'repetitions', 'reported_load'};

/// The Fixed load stepper's step and limit in display units (P7's limits).
double _loadStep(Unit unit) => unit == Unit.lb ? 5 : 2.5;
double _loadMax(Unit unit) => unit == Unit.lb ? 1100 : 500;

/// The page margin, which the content keeps while the row runs edge to edge.
const _margin = 16.0;

/// Below this width, or above [_largeText], the header chips drop under the
/// name row (the `RepControls` rule).
const _narrow = 350.0;
const _largeText = 1.3;

bool _isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > _largeText;

bool _isNarrow(BuildContext context, double width) =>
    width < _narrow || _isLargeText(context);

int _nameLines(bool narrow) => narrow ? 4 : 2;

TextStyle _nameStyle(BuildContext context) => WorkoutType.body(
  size: 15,
  weight: FontWeight.w500,
  color: context.tokens.text,
);

/// One exercise of a training day, for any slot: catalog, owned or legacy.
///
/// Collapsed, the header shows the thumbnail, the name, the summary chips, a
/// drag handle and a remove control. Expanded (the handle hides) it edits, in
/// order: working sets, reps and other metrics, the Superset row, then a More
/// row that opens warm-ups, drops, load and RIR. The header chips keep showing
/// the warm-ups, RIR, fixed load and drops while More is closed, so no saved
/// value is hidden.
///
/// It is a row on the page, edge to edge, with no surface of its own; the list
/// draws the hairlines between rows. In a superset ([superset]) it stands
/// under a [DaySupersetHeading] and draws its piece of the bracket.
///
/// The row edits [draft] in place, only through `slot_modes.dart` and the
/// set-count and metric writers below, and then calls [onChanged]. The host
/// owns which row is open ([expanded], [onToggle]) and the removal.
class DaySlotRow extends StatefulWidget {
  const DaySlotRow({
    super.key,
    required this.instanceKey,
    required this.draft,
    required this.exercise,
    required this.reorderIndex,
    required this.unit,
    required this.rirControls,
    required this.expanded,
    required this.onToggle,
    required this.onRemove,
    required this.onChanged,
    required this.onSuperset,
    this.partners = const [],
    this.superset = false,
    this.first = false,
    this.last = false,
    this.minHeight = 0,
    this.displayName,
    this.loadReference,
    this.enabled = true,
  });

  /// The slot's stable key in the day, for widget keys.
  final String instanceKey;
  final SlotDraft draft;
  final Exercise exercise;

  /// The name shown and spoken; defaults to the exercise name.
  final String? displayName;

  /// This row's index in the enclosing reorderable list.
  final int reorderIndex;

  /// The display unit; the Fixed load stepper holds values in it.
  final Unit unit;

  /// Training preferences: whether RIR controls show without RIR evidence.
  final RirControls rirControls;

  /// The last logged load in this slot's context, which seeds a switch from
  /// Last to Fixed. Null seeds 20 kg or 45 lb.
  final CatalogLoadReference? loadReference;

  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onRemove;

  /// Called after every edit of [draft].
  final VoidCallback onChanged;

  /// Opens the superset sheet for this exercise.
  final VoidCallback onSuperset;

  /// The names of the exercises done in turns with this one.
  final List<String> partners;

  /// Whether the exercise is in a superset, and then whether it is the first
  /// or the last one.
  final bool superset;
  final bool first;
  final bool last;

  /// The least height of the closed row; see [closedHeight].
  final double minHeight;

  /// False while the host's controls are locked: nothing edits or reorders.
  final bool enabled;

  /// The height a closed row of [name] and the chips [labels] takes in
  /// [width]. The list keeps every row at two thirds of the tallest with it:
  /// Flutter's list cannot move a row up past one of less than half its
  /// height, and at just half it leaves no room to drop it.
  static double closedHeight(
    BuildContext context, {
    required String name,
    required List<String> labels,
    required double width,
  }) {
    final narrow = _isNarrow(context, width);
    final style = _nameStyle(context);
    // Beside the artwork, the gaps, the handle and the bin.
    final beside = width - _margin - SlotThumbnail.defaultWidth - 12 - 104;
    final nameHeight = FitLabel.measure(
      context,
      name,
      style: style,
      maxLines: _nameLines(narrow),
      maxWidth: beside,
    ).height;
    if (narrow) {
      return math.max(SlotThumbnail.defaultHeight, nameHeight) +
          24 +
          _chipsBelow(context, labels, width);
    }
    final chips = SlotSummaryChips.heightOf(
      context,
      labels,
      inherited: style,
      width: beside,
    );
    return math.max(SlotThumbnail.defaultHeight, nameHeight + 6 + chips) + 24;
  }

  /// The height of the chips under a narrow row's name, and of their space.
  static double _chipsBelow(
    BuildContext context,
    List<String> labels,
    double width,
  ) =>
      SlotSummaryChips.heightOf(
        context,
        labels,
        // What a [Material] gives its content.
        inherited: Theme.of(context).textTheme.bodyMedium!,
        width: width - _margin - 16,
      ) +
      12;

  @override
  State<DaySlotRow> createState() => _DaySlotRowState();
}

class _DaySlotRowState extends State<DaySlotRow> {
  /// The RIR row stays visible while this row is open once it has shown, so
  /// clearing RIR under `RirControls.off` does not take the row away.
  bool _rirLatched = false;

  /// Whether the More row is open. Presentation only: each open of the row
  /// starts with it closed.
  bool _more = false;

  /// The header toggle's focus. A toggle activated from the keyboard keeps
  /// it; only another focused field is committed and unfocused.
  final _toggleFocus = FocusNode(debugLabel: 'day-slot-toggle');

  @override
  void dispose() {
    _toggleFocus.dispose();
    super.dispose();
  }

  void _toggle() {
    if (!_toggleFocus.hasPrimaryFocus) commitPendingInput();
    widget.onToggle();
  }

  SlotDraft get _draft => widget.draft;
  String get _name => widget.displayName ?? widget.exercise.name;

  bool get _hasReps => hasRepsRow(_draft);

  /// The draft's [slotSummary].
  SlotSummary get _summary =>
      slotSummary(slotFromDraft(_draft), widget.exercise);

  @override
  void didUpdateWidget(DaySlotRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.expanded) {
      _rirLatched = false;
      _more = false;
    }
  }

  void _edit(void Function() write) {
    if (!widget.enabled) return;
    setState(write);
    widget.onChanged();
  }

  // Set counts and other metrics have no mode, so they are written here.
  void _writeWorkSets(double v) => _edit(() {
    _draft.workSets = v.round().clamp(1, 99);
    _draft.changedFields?.add('target_working_sets');
  });

  void _writeWarmups(double v) => _edit(() {
    _draft.warmupSets = v.round().clamp(0, 99);
    _draft.changedFields?.add('target_warmup_sets');
  });

  void _writeDrops(double v) => _edit(() => applyDrops(_draft, v.round()));

  /// Keeps the exact text as evidence: no parse, no rounding.
  void _writeMetric(String metric, String text) {
    if (!widget.enabled) return;
    _draft.catalogTargets = Map.unmodifiable({
      ..._draft.catalogTargets,
      metric: CatalogMetricEvidence.fromInput(
        text,
        metric: metric,
        unit:
            _draft.catalogTargets[metric]?.unit ??
            CatalogMetricEvidence.defaultUnit(metric),
      ),
    });
    _draft.changedFields?.add('catalogTargets');
  }

  void _setLoadMode(LoadMode mode) => _edit(() {
    if (mode == LoadMode.last) return applyLoadLast(_draft);
    final unit = widget.unit;
    final seed = fixedLoadSeed(
      widget.loadReference ?? const CatalogLoadReference(),
      unit,
    );
    applyLoadFixed(_draft, seed.clamp(0, _loadMax(unit)).toDouble(), unit);
  });

  @override
  Widget build(BuildContext context) {
    final row = Material(
      type: MaterialType.transparency,
      clipBehavior: Clip.hardEdge,
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = _isNarrow(context, box.maxWidth);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context, narrow, box.maxWidth),
              // The body stays mounted while it folds away, so a collapse
              // shrinks the body itself rather than an empty space.
              Fold(
                open: widget.expanded,
                child: Padding(
                  key: const ValueKey('day-slot-body'),
                  padding: const EdgeInsets.fromLTRB(_margin, 4, _margin, 12),
                  child: _body(context, narrow),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (!widget.superset) return row;
    // In the margin, so the artwork keeps its column.
    return SupersetBracket(
      start: 6,
      first: widget.first,
      last: widget.last,
      child: row,
    );
  }

  // ── Header ────────────────────────────────────────────────────────────────

  Widget _header(BuildContext context, bool narrow, double width) {
    final l = AppLocalizations.of(context), t = context.tokens;
    // As [SlotSummaryChips] reads it, so the spoken chips match the shown.
    final units = Provider.of<UnitService?>(context) ?? UnitService();
    final summary = _summary;
    final chips = SlotSummaryChips(summary: summary);
    final labels = summary.labels(l, units);
    final spoken = [_name, ...labels].join('\n');
    // The toggle fills what [DaySlotRow.minHeight] adds, so all of the row
    // answers a tap.
    final filled = narrow && widget.minHeight > 0
        ? widget.minHeight - DaySlotRow._chipsBelow(context, labels, width)
        : widget.minHeight;

    final name = FitLabel(
      _name,
      maxLines: _nameLines(narrow),
      style: _nameStyle(context),
    );
    final toggle = TextButton(
      key: ValueKey('day-slot-expand-${widget.instanceKey}'),
      focusNode: _toggleFocus,
      onPressed: _toggle,
      style: TextButton.styleFrom(
        minimumSize: Size(48, math.max(48, filled)),
        textStyle: _nameStyle(context),
        // Square and to the edge, for the press highlight.
        padding: const EdgeInsets.fromLTRB(_margin, 12, 0, 12),
        shape: const RoundedRectangleBorder(),
        alignment: Alignment.centerLeft,
        foregroundColor: t.text,
      ).copyWith(overlayColor: pressOverlay(t)),
      // One node speaks the name, the chips and the expanded state.
      child: Semantics(
        expanded: widget.expanded,
        label: spoken,
        excludeSemantics: true,
        child: Row(
          children: [
            SlotThumbnail(selection: _draft.catalog),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  name,
                  if (!narrow) ...[const SizedBox(height: 6), chips],
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final handle = _DragHandle(
      key: ValueKey('day-slot-reorder-${widget.instanceKey}'),
      name: _name,
      index: widget.reorderIndex,
      enabled: widget.enabled,
    );

    final remove = Semantics(
      container: true,
      button: true,
      label: l.dayEditorRemoveExercise(_name),
      excludeSemantics: true,
      onTap: widget.enabled ? widget.onRemove : null,
      child: InkResponse(
        key: ValueKey('day-slot-remove-${widget.instanceKey}'),
        onTap: widget.enabled
            ? () {
                commitPendingInput();
                widget.onRemove();
              }
            : null,
        radius: 24,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: AlkionIcon(AlkionGlyph.delete, size: 18, color: t.dim),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: toggle),
              const SizedBox(width: 4),
              // A reordering list needs rows of similar height, so the
              // handle shows only while collapsed.
              if (!widget.expanded) handle,
              remove,
            ],
          ),
          if (narrow)
            // Spoken by the toggle above; a tap here toggles too.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: _toggle,
              child: ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(_margin, 0, 12, 12),
                  child: chips,
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── Expanded body ─────────────────────────────────────────────────────────

  Widget _body(BuildContext context, bool narrow) {
    final l = AppLocalizations.of(context);
    final rir = _more ? _rirRow(context) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _workSets(context),
        if (_hasReps) _reps(context),
        ?_otherMetrics(),
        _supersetRow(context, narrow),
        TrainingDisclosure(
          key: ValueKey('day-slot-more-${widget.instanceKey}'),
          label: _more ? l.plainWorkoutLess : l.plainWorkoutMore,
          expanded: _more,
          onTap: widget.enabled ? () => setState(() => _more = !_more) : null,
        ),
        Fold(
          open: _more,
          child: _more
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _warmups(context),
                    if (hasDropsRow(_draft)) _drops(context),
                    if (hasLoadRow(_draft)) _load(context),
                    ?rir,
                  ],
                )
              : null,
        ),
      ],
    );
  }

  Widget _countStepper({
    required Key key,
    required String label,
    required int value,
    required int min,
    required ValueChanged<double> onChanged,
    int max = 99,
  }) => Field(
    label: label,
    child: WStepper(
      key: key,
      value: value.toDouble(),
      step: 1,
      format: (v) => v.round().toString(),
      onChanged: onChanged,
      editable: widget.enabled,
      allowDecimal: false,
      min: min.toDouble(),
      max: max.toDouble(),
      semanticLabel: label,
    ),
  );

  // Null set counts show what the workout will build, and stay null until
  // touched, so an untouched save is unchanged.
  Widget _workSets(BuildContext context) => _countStepper(
    key: const Key('day-slot-working-sets'),
    label: AppLocalizations.of(context).dayEditorWorkingSets,
    value: _summary.workSets,
    min: 1,
    onChanged: _writeWorkSets,
  );

  Widget _warmups(BuildContext context) => _countStepper(
    key: const Key('day-slot-warmups'),
    label: AppLocalizations.of(context).dayEditorWarmups,
    value: _summary.warmupSets,
    min: 0,
    onChanged: _writeWarmups,
  );

  Widget _drops(BuildContext context) => _countStepper(
    key: const Key('day-slot-drops'),
    label: AppLocalizations.of(context).dayEditorDrops,
    value: dropsOf(_draft),
    min: 0,
    max: maxPlannedDrops,
    onChanged: _writeDrops,
  );

  /// The partners beside the label, or under it when [narrow].
  Widget _supersetRow(BuildContext context, bool narrow) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final partners = widget.partners.isEmpty
        ? l.supersetNone
        : widget.partners.join(', ');
    final label = FitLabel(
      l.superset,
      style: WorkoutType.body(size: 15, weight: FontWeight.w500, color: t.text),
    );
    final value = FitLabel(
      partners,
      // Names wrap in full: a long one takes up to six lines.
      maxLines: 6 * (widget.partners.length + 1),
      textAlign: narrow ? null : TextAlign.end,
      style: WorkoutType.body(size: 14, color: t.dim),
    );
    return Semantics(
      container: true,
      button: true,
      enabled: widget.enabled,
      label: '${l.superset}, $partners',
      onTap: widget.enabled ? widget.onSuperset : null,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('day-slot-superset-${widget.instanceKey}'),
        onTap: widget.enabled
            ? () {
                commitPendingInput();
                widget.onSuperset();
              }
            : null,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.symmetric(horizontal: BorderSide(color: t.line)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: narrow
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [label, value],
                        )
                      : Row(
                          children: [
                            label,
                            const SizedBox(width: 12),
                            Expanded(child: value),
                          ],
                        ),
                ),
                SizedBox(
                  width: 48,
                  height: 48,
                  child: AlkionIcon(
                    AlkionGlyph.chevronRight,
                    size: 20,
                    color: t.dim,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _reps(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final reps = slotReps(_draft, widget.exercise);
    if (reps == null) {
      // Rep evidence that does not qualify is kept until replaced.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.trainingUnavailable, style: WorkoutType.body(color: t.dim)),
          TrainingAction(
            l.trainingRepairReps,
            onTap: widget.enabled
                ? () => _edit(() => applyRepsFixed(_draft, 8))
                : null,
          ),
        ],
      );
    }
    return RepControls(
      low: reps.low,
      high: reps.high,
      enabled: widget.enabled,
      currentValues: () => slotReps(_draft, widget.exercise) ?? reps,
      onChanged: (low, high) => _edit(() => applyReps(_draft, low, high)),
    );
  }

  Widget _load(BuildContext context) {
    final l = AppLocalizations.of(context);
    final unit = widget.unit;
    final mode = loadMode(_draft);
    final label = catalogMetricLabel(l, 'reported_load', unit: unit.name);
    final uLabel = unit == Unit.lb ? 'lb' : 'kg';
    return Field(
      label: label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ChipSelect<LoadMode>(
            key: const Key('day-slot-load-mode'),
            enabled: widget.enabled,
            items: LoadMode.values,
            selected: mode,
            labelOf: (m) => switch (m) {
              LoadMode.last => l.dayEditorLoadLast,
              LoadMode.fixed => l.dayEditorLoadFixed,
            },
            onSelect: (m) {
              commitPendingInput();
              if (m != loadMode(_draft)) _setLoadMode(m);
            },
          ),
          if (loadDisplay(_draft, unit) case final display?) ...[
            const SizedBox(height: 12),
            // Display units, like the exercise editor's start weight: no
            // parseDisplay. Re-read after each write, since the stored text
            // is the rounded [fmtLoad] form.
            WStepper(
              key: const Key('day-slot-load'),
              value: display,
              step: _loadStep(unit),
              min: 0,
              max: _loadMax(unit),
              format: (v) => '${fmtLoad(v, unit)}$uLabel',
              formatForEdit: (v) => fmtLoad(v, unit),
              editable: widget.enabled,
              semanticLabel: label,
              onChanged: (v) => _edit(() => applyLoadFixed(_draft, v, unit)),
            ),
          ],
        ],
      ),
    );
  }

  Widget? _otherMetrics() {
    final selection = _draft.catalog;
    if (selection == null) return null;
    final profile = selection.profile;
    if (profile.metrics.every(_ownRows.contains)) return null;
    final targets = _draft.catalogTargets;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: CatalogMeasurementForm(
        key: ValueKey('routine-${widget.instanceKey}'),
        profile: profile.toCatalogMeasurementProfile(),
        exclude: _ownRows,
        // The exact stored text, never a parsed number.
        values: {
          for (final entry in targets.entries)
            if (entry.value.raw case final String raw) entry.key: raw,
        },
        units: {
          for (final entry in targets.entries) entry.key: entry.value.unit,
        },
        enabled: widget.enabled,
        onMetricChanged: _writeMetric,
        onChanged: () {
          if (!widget.enabled) return;
          setState(() {});
          widget.onChanged();
        },
      ),
    );
  }

  Widget? _rirRow(BuildContext context) {
    _rirLatched =
        _rirLatched || showRirRow(_draft, widget.exercise, widget.rirControls);
    if (!_rirLatched) return null;
    final l = AppLocalizations.of(context), t = context.tokens;
    final rir = rirOf(_draft, widget.exercise);
    final note = switch (rir) {
      SlotRir(range: final range?) => formatRirTarget(range.low, range.high),
      SlotRir(unavailable: true) => l.trainingRirUnavailable,
      _ => null,
    };
    return Field(
      label: l.trainingRirTarget,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (note != null) ...[
            FitLabel(
              note,
              key: const Key('day-slot-rir-note'),
              maxLines: 2,
              style: WorkoutType.mono(size: 13, color: t.text),
            ),
            const SizedBox(height: 8),
          ],
          IgnorePointer(
            ignoring: !widget.enabled,
            child: RirPicker(
              value: rir.value,
              onChanged: (n) => _edit(() => applyRir(_draft, n)),
              onClear: () => _edit(() => applyRir(_draft, null)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Drags the item at [index] of the nearest reorderable list, spoken as
/// moving [name].
class _DragHandle extends StatelessWidget {
  const _DragHandle({
    super.key,
    required this.name,
    required this.index,
    required this.enabled,
  });

  final String name;
  final int index;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: AppLocalizations.of(context).a11yReorderExercise(name),
    child: ReorderableDragStartListener(
      index: index,
      enabled: enabled,
      child: SizedBox(
        width: 48,
        height: 48,
        child: AlkionIcon(
          AlkionGlyph.reorder,
          size: 20,
          color: context.tokens.dim,
        ),
      ),
    ),
  );
}

/// The heading row over the [DaySlotRow]s of a superset. Its handle moves all
/// of them.
class DaySupersetHeading extends StatelessWidget {
  const DaySupersetHeading({
    super.key,
    required this.names,
    required this.reorderIndex,
    required this.expanded,
    required this.enabled,
  }) : floating = false;

  /// The row while it is dragged: it names the exercises, because their rows
  /// stay behind.
  const DaySupersetHeading.floating({super.key, required this.names})
    : reorderIndex = 0,
      expanded = false,
      enabled = false,
      floating = true;

  final List<String> names;

  /// This row's index in the list of the day.
  final int reorderIndex;

  /// Whether one of its exercises is open; the handle then hides, as an open
  /// exercise's does.
  final bool expanded;
  final bool enabled;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final name = names.join(', ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(_margin, 0, 4, 0),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                container: true,
                label: '${l.superset}: $name',
                excludeSemantics: true,
                child: floating
                    ? FitLabel(
                        name,
                        style: WorkoutType.body(
                          size: 15,
                          weight: FontWeight.w500,
                          color: t.text,
                        ),
                      )
                    : SectionLabel(label: l.superset),
              ),
            ),
            if (!expanded)
              _DragHandle(
                key: floating ? null : const Key('day-superset-reorder'),
                name: name,
                index: reorderIndex,
                enabled: enabled,
              ),
          ],
        ),
      ),
    );
  }
}
