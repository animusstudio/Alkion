import 'package:flutter/material.dart';

import '../catalog/catalog.dart';
import '../data/progress_exercise_history.dart';
import '../domain/catalog_execution.dart';
import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../util/dates.dart';
import '../widgets/fit_label.dart';
import '../widgets/section_label.dart';
import 'slot_summary.dart' show SlotThumbnail;

/// One catalog setup (a variation on one machine) as Progress's Exercise
/// section and its pickers show it: its exercise, variation and machine, each
/// with a display label, and its logged workouts.
///
/// Built only from catalog evidence ([ProgressSetupHistory]); a row without
/// one cannot exist. Two variations of one exercise are two [variationKey]s,
/// and two machines of one variation two entries, never one.
final class ProgressPickerEntry {
  const ProgressPickerEntry({
    required this.setup,
    required this.exerciseKey,
    required this.exerciseLabel,
    required this.variationKey,
    required this.variationLabel,
    required this.muscles,
    required this.machineLabel,
    required this.plainMachine,
  });

  final ProgressSetupHistory setup;

  /// The exercise: the catalog family, or a custom exercise on its own.
  final String exerciseKey, exerciseLabel;
  final String variationKey, variationLabel;

  /// The variation's reviewed primary regions, else its equipment, else the
  /// custom-exercise wording; never empty.
  final String muscles;

  /// [progressMachineLabel]: the nickname, "Standard" or "Machine N"; never
  /// empty.
  final String machineLabel;

  /// Whether this is the variation's default machine without a nickname, so
  /// its label adds nothing to the variation's.
  final bool plainMachine;

  CatalogSelectionEvidence get selection => setup.selection;
  String get contextId => setup.contextId;
  bool get hasData => setup.hasData;
}

/// Progress's one machine label rule: the setup's nickname; else "Standard"
/// for the variation's default machine; else "Machine N", with [number] from
/// [progressSetupNumbers] (creation order, so it is stable when a machine is
/// added). An added machine whose number is not known reads "Added machine".
String progressMachineLabel(
  AppLocalizations l,
  CatalogSelectionEvidence selection, {
  required bool isDefault,
  int? number,
}) {
  final nickname = selection.contextLabel.trim();
  if (nickname.isNotEmpty) return nickname;
  if (isDefault) return l.progressMachineStandard;
  return number == null
      ? l.progressMachineAdded
      : l.progressMachineNumber(number);
}

/// Labels every setup in [setups] for the Exercise section and its pickers.
///
/// Catalog variations read their exercise (family) and variation names from
/// [index] (the interface locale, personal aliases included) or the
/// [bundle]; [ProgressPickerEntry.muscles] names the variation's reviewed
/// primary regions, or its equipment. A custom exercise is its own exercise
/// and its own variation. [isDefaultContext] tells a variation's default
/// machine from an added one.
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
        return ProgressPickerEntry(
          setup: setup,
          exerciseKey: family != null
              ? 'family:${family.id}'
              : 'exercise:${selection.exerciseId}',
          exerciseLabel: family != null
              ? familyName(family.id, family)
              : selection.displayLabel,
          variationKey: variant != null
              ? 'variant:${variant.id}'
              : 'exercise:${selection.exerciseId}',
          variationLabel: variant != null
              ? variantName(variant)
              : selection.displayLabel,
          muscles: variant != null
              ? regionsOrEquipment(variant)
              : selection.variantId == null
              ? l.catalogCustomExercise
              : l.progressExerciseDetailsUnavailable,
          machineLabel: progressMachineLabel(
            l,
            selection,
            isDefault: isDefault,
            number: numbers[selection.contextId],
          ),
          plainMachine: isDefault && nickname.isEmpty,
        );
      }(),
  ];
}

int _byLabel(String a, String b) {
  final order = catalogNormalize(a).compareTo(catalogNormalize(b));
  return order != 0 ? order : a.compareTo(b);
}

/// Whether [a] was trained more recently than [b] (see
/// [ProgressSetupHistory.trainedAfter]).
bool _after(ProgressPickerEntry a, ProgressPickerEntry b) =>
    a.setup.trainedAfter(b.setup);

/// The variation picker's order of logged setups: the most recently trained
/// first, then (a tie, such as two variations logged in one workout) by
/// variation name, the default machine before an added one, then machine
/// name. The Exercise section's defaults follow this one order.
int compareLoggedSetups(ProgressPickerEntry a, ProgressPickerEntry b) {
  if (_after(a, b)) return -1;
  if (_after(b, a)) return 1;
  final label = _byLabel(a.variationLabel, b.variationLabel);
  if (label != 0) return label;
  if (a.plainMachine != b.plainMachine) return a.plainMachine ? -1 : 1;
  return _byLabel(a.machineLabel, b.machineLabel);
}

/// The setup the Exercise section opens on.
///
/// With no [exerciseId]: the first row of the exercise picker (the first of
/// [groups]) and, within it, the first row of the variation picker; null
/// when nothing is logged. With an [exerciseId]: that exact exercise's most
/// recently trained setup, ties in [compareLoggedSetups] order, else (it has
/// nothing logged) its first entry; null when it has no setup, so the caller
/// falls back to the default.
ProgressPickerEntry? progressDefaultEntry(
  List<ProgressPickerEntry> entries,
  List<ProgressExerciseGroup> groups, {
  String? exerciseId,
}) {
  if (exerciseId != null) {
    final own = [
      for (final e in entries)
        if (e.selection.exerciseId == exerciseId) e,
    ];
    if (own.isNotEmpty) {
      final logged = [
        for (final e in own)
          if (e.hasData) e,
      ]..sort(compareLoggedSetups);
      return logged.isNotEmpty ? logged.first : own.first;
    }
  }
  if (groups.isEmpty || !groups.first.hasData) return null;
  return groups.first.latest;
}

/// One exercise as the Exercise section and its pickers show it: every setup
/// of it, the logged ones in the variation picker's order, and its workouts
/// counted across all of them.
final class ProgressExerciseGroup {
  ProgressExerciseGroup._({
    required this.key,
    required this.label,
    required this.entries,
    required this.logged,
    required this.workouts,
    required this.lastDate,
  });

  /// Groups [entries] by exercise. Logged exercises come first, most
  /// recently trained first; exercises with no logged working set follow, by
  /// name.
  static List<ProgressExerciseGroup> from(List<ProgressPickerEntry> entries) {
    final byKey = <String, List<ProgressPickerEntry>>{};
    for (final entry in entries) {
      (byKey[entry.exerciseKey] ??= []).add(entry);
    }
    final groups = [
      for (final MapEntry(key: key, value: members) in byKey.entries)
        () {
          final logged = progressLoggedWorkouts([
            for (final e in members) e.setup,
          ]);
          return ProgressExerciseGroup._(
            key: key,
            label: members.first.exerciseLabel,
            entries: members,
            logged: _loggedOrder(members),
            workouts: logged.workouts,
            lastDate: logged.lastDate,
          );
        }(),
    ];
    groups.sort((a, b) {
      if (a.hasData != b.hasData) return a.hasData ? -1 : 1;
      if (a.hasData) {
        if (_after(a.latest, b.latest)) return -1;
        if (_after(b.latest, a.latest)) return 1;
      }
      return _byLabel(a.label, b.label);
    });
    return groups;
  }

  /// Logged setups: variations by their most recent day, machines within a
  /// variation by their most recent day.
  static List<ProgressPickerEntry> _loggedOrder(
    List<ProgressPickerEntry> members,
  ) {
    final byVariation = <String, List<ProgressPickerEntry>>{};
    for (final e in members) {
      if (e.hasData) (byVariation[e.variationKey] ??= []).add(e);
    }
    final variations = [
      for (final machines in byVariation.values)
        machines..sort(compareLoggedSetups),
    ]..sort((a, b) => compareLoggedSetups(a.first, b.first));
    return [for (final machines in variations) ...machines];
  }

  final String key, label;

  /// Every setup of the exercise, logged or not.
  final List<ProgressPickerEntry> entries;

  /// The logged setups, most recently trained first (see [_loggedOrder]).
  final List<ProgressPickerEntry> logged;

  /// Logged workouts across every variation and machine: a workout in which
  /// two of them were trained counts once.
  final int workouts;
  final String? lastDate;

  bool get hasData => logged.isNotEmpty;

  /// The setup the exercise opens on: the most recently trained one, else
  /// (nothing logged) the first by variation name, default machine first.
  ProgressPickerEntry get latest {
    if (logged.isNotEmpty) return logged.first;
    return ([...entries]..sort((a, b) {
          final label = _byLabel(a.variationLabel, b.variationLabel);
          if (label != 0) return label;
          if (a.plainMachine != b.plainMachine) {
            return a.plainMachine ? -1 : 1;
          }
          return _byLabel(a.machineLabel, b.machineLabel);
        }))
        .first;
  }

  /// Distinct logged variations.
  int get loggedVariations => {for (final e in logged) e.variationKey}.length;

  /// The setups the variation selector offers while [shown] is shown: the
  /// logged ones, and [shown] itself when it has nothing logged.
  List<ProgressPickerEntry> optionsWith(ProgressPickerEntry shown) => [
    ...logged,
    if (!logged.any((e) => e.contextId == shown.contextId)) shown,
  ];
}

/// [date] as the header, the selector and the pickers show it: with its
/// year when it is not in [today]'s year, never split across lines.
String progressPickerDate(
  AppLocalizations l,
  String date, {
  required DateTime today,
}) => fmtDateInYear(date, l.localeName, today: today).replaceAll(' ', '\u00A0');

/// "{machine} · {n} workouts · last {date}" for a logged setup; the machine
/// alone for one with nothing logged.
String progressMachineLine(
  AppLocalizations l,
  ProgressPickerEntry e, {
  required DateTime today,
}) {
  final last = e.setup.lastDate;
  if (!e.hasData || last == null) return e.machineLabel;
  final date = progressPickerDate(l, last, today: today);
  return '${e.machineLabel} · '
      '${l.progressExerciseWorkoutsLast(e.setup.workoutCount, date)}';
}

/// A 1 dp `line` rule inset 16 dp, as every flat list draws it.
class ProgressHairline extends StatelessWidget {
  const ProgressHairline({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: SizedBox(height: 1, child: ColoredBox(color: context.tokens.line)),
  );
}

/// Shows the exercise picker over [entries] and returns the setup to show,
/// or null when closed without a choice. [current]'s exercise is marked.
Future<ProgressPickerEntry?> showProgressExercisePicker(
  BuildContext context, {
  required List<ProgressPickerEntry> entries,
  required DateTime today,
  ProgressPickerEntry? current,
}) => _showSheet(
  context,
  ProgressExercisePicker(entries: entries, today: today, current: current),
);

/// Shows the variation picker over [group]'s [options] and returns the
/// chosen setup, or null when closed without a choice.
Future<ProgressPickerEntry?> showProgressVariationPicker(
  BuildContext context, {
  required ProgressExerciseGroup group,
  required List<ProgressPickerEntry> options,
  required DateTime today,
  String? currentContextId,
}) => _showSheet(
  context,
  ProgressVariationPicker(
    group: group,
    options: options,
    today: today,
    currentContextId: currentContextId,
  ),
);

Future<ProgressPickerEntry?> _showSheet(BuildContext context, Widget body) =>
    showModalBottomSheet<ProgressPickerEntry>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: context.tokens.overlay,
      useSafeArea: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => body,
    );

/// The exercise picker: a search field, then one row per exercise with its
/// artwork, name and what was logged. Logged exercises come first, most
/// recently trained first; the rest follow under "Not logged yet", by name.
///
/// Search matches the exercise's and its variations' names, and a machine's
/// own name (its nickname), never a generated one such as "Standard". A row
/// found by a variation or machine name names that one and, chosen, shows
/// it; otherwise the shown exercise's row keeps [current], and any other row
/// shows its exercise's most recently trained variation and machine. Pops
/// the setup to show.
class ProgressExercisePicker extends StatefulWidget {
  const ProgressExercisePicker({
    super.key,
    required this.entries,
    required this.today,
    this.current,
  });

  final List<ProgressPickerEntry> entries;

  /// The day "last {date}" is read against (see [progressPickerDate]).
  final DateTime today;

  /// The setup shown now; its exercise's row is marked.
  final ProgressPickerEntry? current;

  /// The key of [group]'s row.
  static Key rowKey(String group) =>
      ValueKey('progress-picker-exercise:$group');

  @override
  State<ProgressExercisePicker> createState() => _ProgressExercisePickerState();
}

class _ProgressExercisePickerState extends State<ProgressExercisePicker> {
  final _search = TextEditingController();
  String _query = '';
  late final List<ProgressExerciseGroup> _groups = ProgressExerciseGroup.from(
    widget.entries,
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// [group]'s row under the current query: null when it does not match;
  /// `matched` is the setup a variation or machine name matched when the
  /// exercise's own name did not, and whether its machine matched.
  ({ProgressPickerEntry? matched, bool machine})? _match(
    ProgressExerciseGroup group,
    String query,
  ) {
    bool hit(String label) => catalogNormalize(label).contains(query);
    if (query.isEmpty || hit(group.label)) {
      return (matched: null, machine: false);
    }
    final order = [
      ...group.logged,
      for (final e in group.entries)
        if (!e.hasData) e,
    ];
    for (final e in order) {
      if (hit(e.variationLabel)) return (matched: e, machine: false);
    }
    for (final e in order) {
      final name = e.selection.contextLabel.trim();
      if (name.isNotEmpty && hit(name)) return (matched: e, machine: true);
    }
    return null;
  }

  String? _subtitle(
    AppLocalizations l,
    ProgressExerciseGroup group,
    ({ProgressPickerEntry? matched, bool machine}) match,
  ) {
    if (match.matched case final e?) {
      return match.machine || !e.plainMachine
          ? '${e.variationLabel} · ${e.machineLabel}'
          : e.variationLabel;
    }
    final last = group.lastDate;
    if (!group.hasData || last == null) return null;
    final date = progressPickerDate(l, last, today: widget.today);
    final variations = group.loggedVariations;
    if (variations > 1) {
      return l.progressExerciseVariationsLast(variations, date);
    }
    if (group.logged.length > 1) {
      return l.progressExerciseMachinesLast(group.logged.length, date);
    }
    return l.progressExerciseLast(date);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final query = catalogNormalize(_query.trim());
    final rows = <Widget>[];
    var notLoggedLabel = false;
    for (final group in _groups) {
      final match = _match(group, query);
      if (match == null) continue;
      if (!group.hasData && !notLoggedLabel) {
        notLoggedLabel = true;
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: SectionLabel(
              key: const Key('progress-picker-not-logged'),
              label: l.progressExerciseNotLogged,
            ),
          ),
        );
      }
      final current = widget.current;
      final isCurrent = group.key == current?.exerciseKey;
      final shows = match.matched ?? (isCurrent ? current! : group.latest);
      rows.add(
        ProgressPickerRow(
          key: ProgressExercisePicker.rowKey(group.key),
          selection: shows.selection,
          title: group.label,
          subtitle: _subtitle(l, group, match),
          selected: isCurrent,
          onTap: () => Navigator.of(context).pop(shows),
        ),
      );
    }
    if (rows.isEmpty) {
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
          child: Center(
            child: FitLabel(
              l.progressExerciseNoMatch(_query.trim()),
              key: const Key('progress-picker-no-match'),
              maxLines: 4,
              textAlign: TextAlign.center,
              style: WorkoutType.body(size: 13, color: tokens.faint),
            ),
          ),
        ),
      );
    }
    return _PickerSheet(
      draggable: true,
      title: l.progressSectionExercise,
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: _SearchField(
          controller: _search,
          query: _query,
          onChanged: (v) => setState(() => _query = v),
          onClear: () => setState(() {
            _search.clear();
            _query = '';
          }),
        ),
      ),
      rows: rows,
    );
  }
}

/// The variation picker: the exercise's name, a "Variation · machine" label
/// and one row per logged variation and machine, ordered as
/// [ProgressExerciseGroup.logged]. Pops the chosen setup.
class ProgressVariationPicker extends StatelessWidget {
  const ProgressVariationPicker({
    super.key,
    required this.group,
    required this.options,
    required this.today,
    this.currentContextId,
  });

  final ProgressExerciseGroup group;
  final List<ProgressPickerEntry> options;

  /// The day "last {date}" is read against (see [progressPickerDate]).
  final DateTime today;
  final String? currentContextId;

  /// The key of the row of the setup [contextId].
  static Key rowKey(String contextId) =>
      ValueKey('progress-picker-variation:$contextId');

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _PickerSheet(
      draggable: false,
      title: group.label,
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: SectionLabel(label: l.progressExerciseVariationMachine),
      ),
      rows: [
        for (final e in options)
          ProgressPickerRow(
            key: rowKey(e.contextId),
            selection: e.selection,
            title: e.variationLabel,
            subtitle: progressMachineLine(l, e, today: today),
            selected: e.contextId == currentContextId,
            onTap: () => Navigator.of(context).pop(e),
          ),
      ],
    );
  }
}

/// A picker sheet: handle, [title], [header], then [rows] reaching the
/// sheet's edges. A [draggable] sheet keeps its height while its rows change
/// (search); otherwise the sheet is as tall as its rows, up to most of the
/// screen.
class _PickerSheet extends StatelessWidget {
  const _PickerSheet({
    required this.draggable,
    required this.title,
    required this.header,
    required this.rows,
  });

  final bool draggable;
  final String title;
  final Widget header;
  final List<Widget> rows;

  Widget _body(BuildContext context, ScrollController? controller) {
    final tokens = context.tokens;
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
        border: Border(top: BorderSide(color: tokens.lineStrong, width: 1)),
      ),
      clipBehavior: Clip.hardEdge,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(top: 10, bottom: 16),
                decoration: BoxDecoration(
                  color: tokens.lineStrong,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Semantics(
                header: true,
                child: FitLabel(
                  title,
                  maxLines: 3,
                  style: WorkoutType.display(size: 22, color: tokens.text),
                ),
              ),
            ),
            header,
            Flexible(
              child: ListView(
                controller: controller,
                shrinkWrap: !draggable,
                padding: EdgeInsets.only(
                  top: 4,
                  bottom: 16 + MediaQuery.viewPaddingOf(context).bottom,
                ),
                children: rows,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (!draggable) {
      return Padding(
        padding: EdgeInsets.only(bottom: inset),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .88,
          ),
          child: _body(context, null),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: DraggableScrollableSheet(
        initialChildSize: 0.84,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (context, controller) => _body(context, controller),
      ),
    );
  }
}

/// One picker row: a 52 × 56 artwork (the neutral tile when there is none),
/// a title, an optional subtitle and, on the current row, the check mark. The
/// press highlight reaches the sheet's edges; content and the hairline under
/// the row are inset 16 dp. One button for assistive technology, at least
/// 48 dp tall.
class ProgressPickerRow extends StatelessWidget {
  const ProgressPickerRow({
    super.key,
    required this.selection,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final CatalogSelectionEvidence selection;
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final subtitle = this.subtitle;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Semantics(
            button: true,
            selected: selected,
            child: InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(
                    children: [
                      SlotThumbnail(
                        exerciseId: selection.exerciseId,
                        selection: selection,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FitLabel(
                              title,
                              maxLines: 3,
                              style: WorkoutType.body(
                                size: 15.5,
                                color: tokens.text,
                              ),
                            ),
                            if (subtitle != null) ...[
                              const SizedBox(height: 3),
                              FitLabel(
                                subtitle,
                                maxLines: 3,
                                style: WorkoutType.body(
                                  size: 13,
                                  color: tokens.dim,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (selected) ...[
                        const SizedBox(width: 12),
                        AlkionIcon(
                          AlkionGlyph.check,
                          size: 20,
                          color: tokens.accentText,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const ProgressHairline(),
      ],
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
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: Border.all(color: tokens.lineStrong),
      ),
      child: Row(
        children: [
          const SizedBox(width: 14),
          AlkionIcon(AlkionGlyph.search, size: 18, color: tokens.dim),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              key: const Key('progress-picker-search'),
              controller: controller,
              style: WorkoutType.body(size: 15, color: tokens.text),
              decoration: InputDecoration(
                hintText: l.progressExerciseSearchHint,
                hintMaxLines: 2,
                hintStyle: WorkoutType.body(size: 15, color: tokens.dim),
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
