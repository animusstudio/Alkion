import 'package:flutter/material.dart';

import '../catalog/catalog.dart';
import '../data/progress_exercise_history.dart';
import '../domain/catalog_execution.dart';
import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';

/// One catalog setup as Progress's exercise picker lists it: its family,
/// variant and setup, each with a display label, and whether it has logged
/// working sets.
///
/// Built only from catalog evidence ([ProgressSetupHistory]); a row without
/// one cannot exist. Two variants of one family are two [variantKey]s, never
/// one entry.
final class ProgressPickerEntry {
  const ProgressPickerEntry({
    required this.setup,
    required this.familyKey,
    required this.familyLabel,
    required this.variantKey,
    required this.variantLabel,
    required this.variantSubtitle,
    required this.setupLabel,
    required this.defaultSetup,
  });

  final ProgressSetupHistory setup;
  final String familyKey, familyLabel;
  final String variantKey, variantLabel;

  /// The variant's primary regions, or its equipment; never empty.
  final String variantSubtitle;

  /// [progressSetupLabel]: the nickname, "Standard setup" or "Setup N";
  /// never empty.
  final String setupLabel;

  /// Whether this is the variant's default setup without a nickname, so its
  /// label adds nothing to the variant's.
  final bool defaultSetup;

  CatalogSelectionEvidence get selection => setup.selection;
  String get contextId => setup.contextId;
  bool get hasData => setup.hasData;

  /// The selector row's subtitle: the variant subtitle, plus the setup when it
  /// is not the plain default one.
  String get subtitle =>
      defaultSetup ? variantSubtitle : '$variantSubtitle · $setupLabel';
}

/// Progress's one setup label rule, shared by the Exercise picker and the
/// Overview's PR rows: the setup's nickname; else "Standard setup" for the
/// variant's default setup; else "Setup N", with [number] from
/// [progressSetupNumbers] (creation order, so it is stable when a setup is
/// added). An added setup whose number is not known (its context is no
/// longer listed, or the list has not loaded) reads "Added setup".
String progressSetupLabel(
  AppLocalizations l,
  CatalogSelectionEvidence selection, {
  required bool isDefault,
  int? number,
}) {
  final nickname = selection.contextLabel.trim();
  if (nickname.isNotEmpty) return nickname;
  if (isDefault) return l.progressExerciseDefaultSetup;
  return number == null
      ? l.progressOverviewAddedSetup
      : l.progressExerciseSetupNumber(number);
}

/// Labels every setup in [setups] for the picker and the selector row.
///
/// Catalog variants read their family and variant names from [index] (the
/// interface locale, personal aliases included) or the [bundle]; the subtitle
/// names the variant's reviewed primary regions, or its equipment. A custom
/// exercise is its own family. [isDefaultContext] tells a variant's default
/// setup from an added one.
List<ProgressPickerEntry> progressPickerEntries(
  List<ProgressSetupHistory> setups, {
  required AppLocalizations l,
  required String locale,
  required bool Function(CatalogSelectionEvidence) isDefaultContext,
  CatalogBundle? bundle,
  CatalogIndex? index,
}) {
  final labels = CatalogLabels(locale);
  String entityName(CatalogEntity entity) =>
      entity.names[locale] ?? entity.names['en'] ?? entity.key;
  String familyName(String id, CatalogEntity entity) {
    try {
      return index?.labelFor('family', id) ?? entityName(entity);
    } on ArgumentError {
      return entityName(entity);
    }
  }

  String variantName(CatalogVariant variant) {
    try {
      return index?.variantLabel(variant.id) ?? entityName(variant);
    } on ArgumentError {
      return entityName(variant);
    }
  }

  String regionsOrEquipment(CatalogVariant variant) {
    final browse = bundle?.browse;
    final membership = browse?.variants[variant.id];
    if (browse != null && membership?.status == 'reviewed') {
      final regions = [
        for (final key in membership!.targetGroups)
          if (browse.groups[key] case final group?)
            group.names[locale] ?? group.names['en'] ?? key,
      ]..sort();
      if (regions.isNotEmpty) return regions.join(' · ');
    }
    return labels.equipment(variant.equipmentKind);
  }

  final numbers = progressSetupNumbers(
    setups,
    isDefaultContext: isDefaultContext,
  );

  return [
    for (final setup in setups)
      () {
        final selection = setup.selection;
        final variant = bundle?.variants[selection.variantId];
        final family = variant == null
            ? bundle?.families[selection.familyId]
            : bundle?.families[variant.familyId];
        final nickname = selection.contextLabel.trim();
        final isDefault = isDefaultContext(selection);
        final setupLabel = progressSetupLabel(
          l,
          selection,
          isDefault: isDefault,
          number: numbers[selection.contextId],
        );
        final familyKey = family != null
            ? 'family:${family.id}'
            : 'exercise:${selection.exerciseId}';
        return ProgressPickerEntry(
          setup: setup,
          familyKey: familyKey,
          familyLabel: family != null
              ? familyName(family.id, family)
              : selection.displayLabel,
          variantKey: variant != null
              ? 'variant:${variant.id}'
              : 'exercise:${selection.exerciseId}',
          variantLabel: variant != null
              ? variantName(variant)
              : selection.displayLabel,
          variantSubtitle: variant != null
              ? regionsOrEquipment(variant)
              : selection.variantId == null
              ? l.catalogCustomExercise
              : l.progressExerciseDetailsUnavailable,
          setupLabel: setupLabel,
          defaultSetup: isDefault && nickname.isEmpty,
        );
      }(),
  ];
}

/// Shows Progress's exercise picker over [entries] and returns the chosen
/// setup, or null when closed without a choice.
///
/// The list starts at families. A family with several variants opens its
/// variants, a variant with several setups opens its setups, and a single
/// child is chosen directly. Search matches family names first, then variant
/// names, then setup labels. Entries with logged working sets are marked, and
/// [currentContextId] (what Progress shows) is marked as current.
Future<ProgressPickerEntry?> showProgressExercisePicker(
  BuildContext context, {
  required List<ProgressPickerEntry> entries,
  String? currentContextId,
}) => showModalBottomSheet<ProgressPickerEntry>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  barrierColor: context.tokens.overlay,
  useSafeArea: true,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: (_) => ProgressExercisePicker(
    entries: entries,
    currentContextId: currentContextId,
  ),
);

/// The body of [showProgressExercisePicker]; pops the chosen entry.
class ProgressExercisePicker extends StatefulWidget {
  const ProgressExercisePicker({
    super.key,
    required this.entries,
    this.currentContextId,
  });

  final List<ProgressPickerEntry> entries;
  final String? currentContextId;

  @override
  State<ProgressExercisePicker> createState() => _ProgressExercisePickerState();
}

int _byLabel(String a, String b) {
  final order = catalogNormalize(a).compareTo(catalogNormalize(b));
  return order != 0 ? order : a.compareTo(b);
}

class _ProgressExercisePickerState extends State<ProgressExercisePicker> {
  final _search = TextEditingController();
  String _query = '';
  String? _family, _variant;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ProgressPickerEntry> _inFamily(String key) => [
    for (final e in widget.entries)
      if (e.familyKey == key) e,
  ];

  List<ProgressPickerEntry> _inVariant(String key) => [
    for (final e in widget.entries)
      if (e.variantKey == key) e,
  ];

  /// One representative entry per distinct [key], sorted by [label].
  List<ProgressPickerEntry> _distinct(
    Iterable<ProgressPickerEntry> entries,
    String Function(ProgressPickerEntry) key,
    String Function(ProgressPickerEntry) label,
  ) {
    final seen = <String>{};
    return [
      for (final e in entries)
        if (seen.add(key(e))) e,
    ]..sort((a, b) => _byLabel(label(a), label(b)));
  }

  List<ProgressPickerEntry> _sortedSetups(List<ProgressPickerEntry> setups) =>
      [...setups]..sort((a, b) {
        if (a.defaultSetup != b.defaultSetup) return a.defaultSetup ? -1 : 1;
        return _byLabel(a.setupLabel, b.setupLabel);
      });

  void _openFamily(String key) {
    final variants = _distinct(
      _inFamily(key),
      (e) => e.variantKey,
      (e) => e.variantLabel,
    );
    if (variants.length == 1) {
      _openVariant(variants.single.variantKey, family: key);
      return;
    }
    setState(() {
      _family = key;
      _variant = null;
      _clearQuery();
    });
  }

  void _openVariant(String key, {String? family}) {
    final setups = _inVariant(key);
    if (setups.length == 1) {
      Navigator.of(context).pop(setups.single);
      return;
    }
    setState(() {
      _family = family ?? setups.first.familyKey;
      _variant = key;
      _clearQuery();
    });
  }

  void _clearQuery() {
    _search.clear();
    _query = '';
  }

  void _back() => setState(() {
    if (_variant != null &&
        _distinct(
              _inFamily(_family!),
              (e) => e.variantKey,
              (e) => e.variantLabel,
            ).length >
            1) {
      _variant = null;
    } else {
      _variant = null;
      _family = null;
    }
  });

  bool _familyCurrent(String key) =>
      _inFamily(key).any((e) => e.contextId == widget.currentContextId);
  bool _variantCurrent(String key) =>
      _inVariant(key).any((e) => e.contextId == widget.currentContextId);

  Widget _familyRow(ProgressPickerEntry e) {
    final l = AppLocalizations.of(context);
    final members = _inFamily(e.familyKey);
    final variants = members.map((m) => m.variantKey).toSet().length;
    final single = variants == 1 && members.length == 1;
    return _PickerRow(
      key: ValueKey('progress-picker-family:${e.familyKey}'),
      label: e.familyLabel,
      subtitle: single
          ? e.subtitle
          : variants == 1
          ? l.progressExerciseSetupCount(members.length)
          : l.progressExerciseVariantCount(variants),
      hasData: members.any((m) => m.hasData),
      current: _familyCurrent(e.familyKey),
      opens: !single,
      onTap: () => _openFamily(e.familyKey),
    );
  }

  Widget _variantRow(ProgressPickerEntry e, {bool withFamily = false}) {
    final l = AppLocalizations.of(context);
    final members = _inVariant(e.variantKey);
    final single = members.length == 1;
    final detail = single
        ? e.subtitle
        : '${e.variantSubtitle} · '
              '${l.progressExerciseSetupCount(members.length)}';
    return _PickerRow(
      key: ValueKey('progress-picker-variant:${e.variantKey}'),
      label: e.variantLabel,
      subtitle: withFamily ? '${e.familyLabel} · $detail' : detail,
      hasData: members.any((m) => m.hasData),
      current: _variantCurrent(e.variantKey),
      opens: !single,
      onTap: () => _openVariant(e.variantKey),
    );
  }

  Widget _setupRow(ProgressPickerEntry e, {bool withVariant = false}) =>
      _PickerRow(
        key: ValueKey('progress-picker-setup:${e.contextId}'),
        label: e.setupLabel,
        subtitle: withVariant
            ? '${e.variantLabel} · ${e.variantSubtitle}'
            : e.variantSubtitle,
        hasData: e.hasData,
        current: e.contextId == widget.currentContextId,
        opens: false,
        onTap: () => Navigator.of(context).pop(e),
      );

  List<Widget> _rows() {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final rows = <Widget>[];
    void section(String label, List<Widget> children) {
      if (children.isEmpty) return;
      rows
        ..add(_SectionLabel(label: label, tokens: tokens))
        ..addAll(children.expand((c) => [c, const SizedBox(height: 6)]))
        ..add(const SizedBox(height: 10));
    }

    if (_variant case final variant?) {
      for (final e in _sortedSetups(_inVariant(variant))) {
        rows.addAll([_setupRow(e), const SizedBox(height: 6)]);
      }
      return rows;
    }
    if (_family case final family?) {
      for (final e in _distinct(
        _inFamily(family),
        (e) => e.variantKey,
        (e) => e.variantLabel,
      )) {
        rows.addAll([_variantRow(e), const SizedBox(height: 6)]);
      }
      return rows;
    }
    final query = catalogNormalize(_query.trim());
    final families = _distinct(
      widget.entries,
      (e) => e.familyKey,
      (e) => e.familyLabel,
    );
    if (query.isEmpty) {
      for (final e in families) {
        rows.addAll([_familyRow(e), const SizedBox(height: 6)]);
      }
      return rows;
    }
    bool matches(String label) => catalogNormalize(label).contains(query);
    final familyHits = {
      for (final e in families)
        if (matches(e.familyLabel)) e.familyKey,
    };
    final variantHits = _distinct(
      widget.entries.where(
        (e) => !familyHits.contains(e.familyKey) && matches(e.variantLabel),
      ),
      (e) => e.variantKey,
      (e) => e.variantLabel,
    );
    final variantKeys = {for (final e in variantHits) e.variantKey};
    final setupHits = [
      for (final e in widget.entries)
        if (!familyHits.contains(e.familyKey) &&
            !variantKeys.contains(e.variantKey) &&
            matches(e.setupLabel))
          e,
    ]..sort((a, b) => _byLabel(a.setupLabel, b.setupLabel));
    section(l.progressExerciseFamilies, [
      for (final e in families)
        if (familyHits.contains(e.familyKey)) _familyRow(e),
    ]);
    section(l.progressExerciseVariants, [
      for (final e in variantHits) _variantRow(e, withFamily: true),
    ]);
    section(l.progressExerciseSetups, [
      for (final e in setupHits) _setupRow(e, withVariant: true),
    ]);
    if (rows.isEmpty) {
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Center(
            child: Text(
              l.progressExerciseNoMatch(_query.trim()),
              key: const Key('progress-picker-no-match'),
              textAlign: TextAlign.center,
              style: WorkoutType.body(size: 13, color: tokens.faint),
            ),
          ),
        ),
      );
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final nested = _family != null;
    final title = _variant != null
        ? _inVariant(_variant!).first.variantLabel
        : _family != null
        ? _inFamily(_family!).first.familyLabel
        : l.progressChooseExercise;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.84,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (context, scrollController) => Container(
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppRadius.sheet),
            ),
            border: Border(top: BorderSide(color: tokens.lineStrong, width: 1)),
          ),
          clipBehavior: Clip.hardEdge,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 38,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: tokens.lineStrong,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                    ),
                    Row(
                      children: [
                        if (nested)
                          IconButton(
                            key: const Key('progress-picker-back'),
                            onPressed: _back,
                            tooltip: l.commonBack,
                            icon: AlkionIcon(
                              AlkionGlyph.back,
                              color: tokens.text,
                            ),
                          ),
                        Expanded(
                          child: FitLabel(
                            title,
                            maxLines: 3,
                            style: WorkoutType.display(
                              size: 22,
                              color: tokens.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: FitLabel(
                            l.commonDone,
                            style: WorkoutType.body(
                              size: 14,
                              weight: FontWeight.w500,
                              color: tokens.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (!nested) ...[
                      const SizedBox(height: 12),
                      _SearchField(
                        controller: _search,
                        query: _query,
                        onChanged: (v) => setState(() => _query = v),
                        onClear: () => setState(_clearQuery),
                      ),
                    ],
                    const SizedBox(height: 6),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  controller: scrollController,
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    16 + MediaQuery.viewPaddingOf(context).bottom,
                  ),
                  children: _rows(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(
        color: tokens.surface3,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Row(
        children: [
          const SizedBox(width: 12),
          AlkionIcon(AlkionGlyph.search, size: 18, color: tokens.faint),
          const SizedBox(width: 9),
          Expanded(
            child: TextField(
              key: const Key('progress-picker-search'),
              controller: controller,
              style: WorkoutType.body(size: 15, color: tokens.text),
              decoration: InputDecoration(
                hintText: l.progressExerciseSearchHint,
                hintMaxLines: 2,
                hintStyle: WorkoutType.body(size: 15, color: tokens.faint),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onChanged: onChanged,
            ),
          ),
          if (query.isNotEmpty)
            IconButton(
              onPressed: onClear,
              tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
              icon: AlkionIcon(AlkionGlyph.close, size: 20, color: tokens.dim),
            )
          else
            const SizedBox(width: 12),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label, required this.tokens});

  final String label;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 2, 2, 8),
    child: FitLabel(
      label.toUpperCase(),
      maxLines: 2,
      style: WorkoutType.body(
        size: 12,
        weight: FontWeight.w500,
        color: tokens.faint,
        letterSpacing: 0.06 * 12,
      ),
    ),
  );
}

/// A family, variant or setup row: label, subtitle, the logged mark, and a
/// trailing check (current) or chevron (opens a deeper list).
class _PickerRow extends StatelessWidget {
  const _PickerRow({
    super.key,
    required this.label,
    required this.subtitle,
    required this.hasData,
    required this.current,
    required this.opens,
    required this.onTap,
  });

  final String label, subtitle;
  final bool hasData, current, opens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    return Semantics(
      button: true,
      selected: current,
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.panel),
          side: BorderSide(
            color: current ? tokens.lineStrong : tokens.line,
            width: current ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          focusColor: tokens.focus.withValues(alpha: .16),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FitLabel(
                        label,
                        maxLines: 3,
                        style: WorkoutType.body(
                          size: 14.5,
                          weight: FontWeight.w500,
                          color: tokens.text,
                        ),
                      ),
                      const SizedBox(height: 1),
                      FitLabel(
                        subtitle,
                        maxLines: 3,
                        style: WorkoutType.body(size: 12, color: tokens.faint),
                      ),
                      if (hasData) ...[
                        const SizedBox(height: 4),
                        FitLabel(
                          l.progressExerciseLogged,
                          key: const Key('progress-picker-logged'),
                          maxLines: 2,
                          style: WorkoutType.mono(
                            size: 11,
                            color: tokens.accentText,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (current) ...[
                  const SizedBox(width: 8),
                  AlkionIcon(AlkionGlyph.check, size: 16, color: tokens.text),
                ] else if (opens) ...[
                  const SizedBox(width: 8),
                  AlkionIcon(
                    AlkionGlyph.chevronRight,
                    size: 18,
                    color: tokens.dim,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
