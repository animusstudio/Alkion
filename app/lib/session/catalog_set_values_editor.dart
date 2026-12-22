import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../catalog_ui/catalog_picker.dart' show catalogMetricLabel;
import '../domain/catalog_execution.dart';
import '../domain/evidence.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../widgets/fit_label.dart';
import '../widgets/number_entry_sheet.dart';
import '../widgets/pending_input.dart';
import '../widgets/ruler_picker.dart';
import 'set_values_editor.dart';

/// Rulers are display projections only. Only a deliberate ruler movement or a
/// changed modal submission authors a quantity; mounting, unit changes and
/// opening/closing the modal never normalize retained raw evidence.
class CatalogSetValuesEditor extends StatefulWidget {
  const CatalogSetValuesEditor({
    super.key,
    required this.evidence,
    required this.unit,
    required this.onMetricChanged,
    this.last,
    this.enabled = true,
  });

  final CatalogSetEvidence evidence;
  final UnitService unit;
  final void Function(String metric, String text, String unit) onMetricChanged;

  /// The metrics the set's "last" line names, which each value is compared
  /// with. Null: no last time, a warm-up, or a set that shows no such line.
  final Map<String, CatalogMetricEvidence>? last;
  final bool enabled;

  @override
  State<CatalogSetValuesEditor> createState() => _CatalogSetValuesEditorState();
}

class _CatalogSetValuesEditorState extends State<CatalogSetValuesEditor> {
  bool _expanded = false;
  CatalogSetEvidence get evidence => widget.evidence;
  UnitService get unit => widget.unit;
  bool get enabled => widget.enabled;
  void onMetricChanged(String metric, String text, String unit) =>
      widget.onMetricChanged(metric, text, unit);

  bool _hasStoredValue(String metric) {
    final quantity = evidence.metrics[metric];
    return quantity != null &&
        ((quantity.raw != null && quantity.raw != '') ||
            !{
              ValueState.empty,
              ValueState.missing,
              ValueState.nullValue,
            }.contains(quantity.state));
  }

  void _toggleMeasurements() {
    if (!enabled) return;
    commitPendingInput();
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final profile = evidence.selection.profile;
    bool primary(String metric) =>
        metric == 'repetitions' || metric == 'reported_load';
    final immediate = [
      ...profile.requiredMetrics,
      ...profile.optionalMetrics.where(primary),
      ...profile.optionalMetrics.where(
        (metric) => !primary(metric) && _hasStoredValue(metric),
      ),
    ];
    final more = profile.optionalMetrics
        .where((metric) => !primary(metric) && !_hasStoredValue(metric))
        .toList();
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final metric in immediate) _metric(context, l, metric),
        if (more.isNotEmpty) ...[
          Semantics(
            key: const Key('catalog-more-measurements'),
            container: true,
            button: true,
            enabled: enabled,
            expanded: _expanded,
            label: l.catalogMoreMeasurements,
            excludeSemantics: true,
            onTap: enabled ? _toggleMeasurements : null,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                alignment: AlignmentDirectional.centerStart,
              ),
              onPressed: enabled ? _toggleMeasurements : null,
              icon: AlkionIcon(
                _expanded ? AlkionGlyph.chevronUp : AlkionGlyph.chevronDown,
                size: 20,
              ),
              label: FitLabel(
                l.catalogMoreMeasurements,
                maxLines: 2,
                style: WorkoutType.body(color: context.tokens.dim),
              ),
            ),
          ),
          if (_expanded)
            for (final metric in more) _metric(context, l, metric),
        ],
      ],
    );
  }

  /// [raw] of [metric], stored in [from], in the displayed unit; null when it
  /// is no number or that unit does not convert.
  double? _displayed(String metric, String? raw, String from, String shown) {
    final value = raw == null ? null : double.tryParse(raw);
    if (value == null || from == shown) return value;
    if (metric != 'reported_load') return null;
    return switch ((from, shown)) {
      ('lb', 'kg') => UnitService.toKg(value, Unit.lb),
      ('kg', 'lb') => UnitService.fromKg(value, Unit.lb),
      _ => null,
    };
  }

  /// The last time's [metric] in the displayed unit; null when there is none
  /// or it does not compare.
  double? _before(String metric, String shownUnit) {
    final last = widget.last?[metric];
    if (last == null || last.state != ValueState.valid) return null;
    final before = _displayed(metric, last.raw as String, last.unit, shownUnit);
    return before == null || !before.isFinite || before > 1e9 ? null : before;
  }

  /// The change from [before] to [display], between the numbers the user
  /// reads: both are rounded as [format] shows them first.
  SetValueChange? _change(
    double before,
    double display,
    String Function(double) format,
  ) {
    final now = double.tryParse(format(display));
    final then = double.tryParse(format(before));
    if (now == null || then == null) return null;
    final amount = format((now - then).abs());
    if (amount == '0') return (amount: '', higher: false);
    return (amount: '${now > then ? '+' : '−'}$amount', higher: now > then);
  }

  Widget _metric(BuildContext context, AppLocalizations l, String metric) {
    final quantity = evidence.metrics[metric];
    final load = metric == 'reported_load';
    final quantityUnit = load
        ? unit.uLabel
        : CatalogMetricEvidence.defaultUnit(metric);
    final optional = evidence.selection.profile.optionalMetrics.contains(
      metric,
    );
    final valid = quantity?.state == ValueState.valid;
    final raw = valid ? quantity!.raw as String : '';
    // Convert only a display projection. An explicit load edit is authored in
    // the displayed unit, never converted back into the original evidence.
    final display = quantity == null
        ? null
        : _displayed(metric, raw, quantity.unit, quantityUnit);
    // Keep enormous/unsupported display magnitudes editable through the modal
    // without handing an overflowing scale to the finite ruler implementation.
    final representable =
        display != null &&
        display.isFinite &&
        display <= 1e9 &&
        !(display == 0 && quantity?.exact?.coefficient != BigInt.zero);
    // Duration steps 5 s and distance 10 m, with no fine zoom: a ruler is a
    // quick coarse pick; an exact value is typed in the modal.
    final coarse = switch (metric) {
      'duration' => 5.0,
      'distance' => 10.0,
      _ => null,
    };
    final anchor = representable
        ? display
        : metric == 'repetitions'
        ? 1.0
        : load
        ? 0.0
        : coarse ?? .25;
    String number(double value) => value == value.roundToDouble()
        ? value.toInt().toString()
        : value.toString();
    // The tape is a quick display, not the exact edit seed. A long retained
    // decimal must remain readable at large text; its full spelling stays in
    // evidence and in the modal below.
    String metricDisplay(double value) => value > 0 && value < .01
        ? value.toStringAsPrecision(2)
        : value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    String format(double value) {
      if (value == anchor && !valid) return '—';
      if (value == anchor && valid && !representable) return raw;
      if (load) return UnitService.fmtDisplay(value, unit.unit);
      return metricDisplay(value);
    }

    final before = _before(metric, quantityUnit);
    final inputUnit = valid && !representable ? quantity!.unit : quantityUnit;
    final label = catalogMetricLabel(l, metric, unit: inputUnit);
    // The ruler shows the unit under the value, so the caption's name drops
    // the label's trailing "(kg)" or "(seconds)". The modal title keeps it.
    final name = label.replaceFirst(RegExp(r'\s*\([^()]*\)\s*$'), '');
    final seed = !valid
        ? ''
        : !load || quantity!.unit == inputUnit
        ? raw
        : representable
        ? UnitService.fmtDisplay(display, unit.unit)
        : '';
    Future<void> type() async {
      commitPendingInput();
      final text = await showExactNumberEntrySheet(
        context,
        title: label,
        initialText: seed,
        allowDecimal: metric != 'repetitions',
        parse: (input) {
          final exact = input.replaceAll(',', '.');
          final value = CatalogMetricEvidence.fromInput(
            exact,
            metric: metric,
            unit: inputUnit,
          );
          return value.state == ValueState.valid ? exact : null;
        },
      );
      if (text != null && context.mounted) {
        onMetricChanged(metric, text, inputUnit);
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SetFieldGuide(
              label: '$name${optional ? ' · ${l.catalogOptional}' : ''}',
              keepRoom: before != null,
              change: representable && before != null
                  ? _change(
                      before,
                      display,
                      load
                          ? (value) => UnitService.fmtDisplay(value, unit.unit)
                          : metricDisplay,
                    )
                  : null,
            ),
          ),
          if (valid && !representable)
            TextButton(
              key: ValueKey('catalog-type-$metric'),
              onPressed: enabled ? type : null,
              style: TextButton.styleFrom(minimumSize: const Size(48, 80)),
              child: FitLabel(
                '${valid ? raw : '—'} $inputUnit',
                maxLines: 3,
                style: WorkoutType.mono(size: 20, color: context.tokens.text),
              ),
            )
          else
            AbsorbPointer(
              absorbing: !enabled,
              child: ExcludeSemantics(
                excluding: !enabled,
                child: RulerPicker(
                  key: ValueKey('catalog-ruler-$metric'),
                  value: anchor,
                  min: load
                      ? 0
                      : metric == 'repetitions'
                      ? 1
                      : coarse ?? .25,
                  max: math.max(anchor, switch (metric) {
                    'reported_load' => unit.unit == Unit.lb ? 1100.0 : 500.0,
                    'repetitions' => 100.0,
                    'duration' => 3600.0,
                    _ => 10000.0,
                  }),
                  step: load && unit.unit == Unit.lb ? 5 : coarse ?? 1,
                  fineStep: metric == 'repetitions' || coarse != null
                      ? null
                      : load && unit.unit == Unit.lb
                      ? 1
                      : .25,
                  unitLabel: quantityUnit == 'count'
                      ? l.sessionRepsUnit
                      : quantityUnit,
                  semanticLabel: label,
                  format: format,
                  onChanged: (value) {
                    if (!enabled) return;
                    final text = metric == 'repetitions'
                        ? value.toInt().toString()
                        : number(value);
                    onMetricChanged(metric, text, quantityUnit);
                  },
                  onTapValue: type,
                ),
              ),
            ),
          if (optional &&
              quantity != null &&
              quantity.state != ValueState.empty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: ValueKey('catalog-clear-$metric'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: enabled
                    ? () {
                        commitPendingInput();
                        onMetricChanged(metric, '', quantity.unit);
                      }
                    : null,
                child: FitLabel(
                  l.commonRemove,
                  maxLines: 2,
                  style: WorkoutType.body(color: context.tokens.dim),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
