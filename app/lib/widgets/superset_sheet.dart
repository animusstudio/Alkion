import 'package:flutter/material.dart';

import '../domain/catalog_execution.dart';
import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/typography.dart';
import '../ui/slot_summary.dart' show SlotThumbnail;
import 'fit_label.dart';
import 'section_label.dart';
import 'w_sheet.dart';

/// Another exercise of the same day or workout, as a row of the sheet.
class SupersetSheetExercise {
  const SupersetSheetExercise({
    required this.name,
    required this.detail,
    required this.onTap,
    this.selection,
    this.member = false,
    this.inAnother = false,
  });

  final String name;

  /// What tells it apart, such as its targets or the sets done.
  final String detail;

  /// Its artwork; without one the row shows the neutral tile.
  final CatalogSelectionEvidence? selection;

  /// In the superset of the exercise the sheet is for.
  final bool member;

  /// In a superset of other exercises, which it leaves when added.
  final bool inAnother;

  /// Adds the exercise, or takes a [member] out.
  final VoidCallback onTap;
}

/// The one place to make, change and undo a superset (supersets and drop
/// sets S11): the exercise named [exercise], the [others] in their order,
/// one more from the catalog, and the ways out.
///
/// Every row closes the sheet and then runs its callback, so a callback may
/// open another sheet. The caller checks that it is still mounted.
/// "Take this exercise out" shows with three or more; with two it would be
/// the split.
Future<void> showSupersetSheet(
  BuildContext context, {
  required String exercise,
  required List<SupersetSheetExercise> others,
  required VoidCallback onAnotherExercise,
  required VoidCallback onSplit,
  required VoidCallback onTakeOut,
}) async {
  final chosen = await showWSheet<VoidCallback>(
    context,
    tall: others.length > 3,
    builder: (_) => _SupersetSheet(
      exercise: exercise,
      others: others,
      onAnotherExercise: onAnotherExercise,
      onSplit: onSplit,
      onTakeOut: onTakeOut,
    ),
  );
  chosen?.call();
}

class _SupersetSheet extends StatelessWidget {
  const _SupersetSheet({
    required this.exercise,
    required this.others,
    required this.onAnotherExercise,
    required this.onSplit,
    required this.onTakeOut,
  });

  final String exercise;
  final List<SupersetSheetExercise> others;
  final VoidCallback onAnotherExercise;
  final VoidCallback onSplit;
  final VoidCallback onTakeOut;

  static const _artwork = Size(40, 44);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final members = others.where((other) => other.member).length;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(0, 16, 0, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Semantics(
                  header: true,
                  child: SectionLabel(label: l.superset),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
                child: Text(
                  l.supersetSheetIntro(exercise),
                  style: WorkoutType.body(size: 14, color: t.dim),
                ),
              ),
              for (final (i, other) in others.indexed)
                _row(
                  context,
                  key: ValueKey('superset-exercise-$i'),
                  leading: SlotThumbnail(
                    selection: other.selection,
                    width: _artwork.width,
                    height: _artwork.height,
                  ),
                  label: other.name,
                  detail: other.inAnother
                      ? '${other.detail} · ${l.supersetInAnother}'
                      : other.detail,
                  selected: other.member,
                  onTap: other.onTap,
                ),
              _action(
                context,
                key: const Key('superset-another-exercise'),
                icon: AlkionGlyph.add,
                label: l.supersetAnotherExercise,
                onTap: onAnotherExercise,
              ),
              if (members > 1)
                _action(
                  context,
                  key: const Key('superset-take-out'),
                  icon: AlkionGlyph.minus,
                  label: l.supersetTakeOut,
                  onTap: onTakeOut,
                ),
              if (members > 0)
                _action(
                  context,
                  key: const Key('superset-split'),
                  icon: AlkionGlyph.close,
                  label: l.supersetSplit,
                  onTap: onSplit,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(
    BuildContext context, {
    required Key key,
    required AlkionGlyph icon,
    required String label,
    required VoidCallback onTap,
  }) => _row(
    context,
    key: key,
    leading: SizedBox(
      width: _artwork.width,
      child: Center(
        child: AlkionIcon(icon, size: 20, color: context.tokens.text),
      ),
    ),
    label: label,
    onTap: onTap,
  );

  /// [selected] is null for a row that is no choice.
  Widget _row(
    BuildContext context, {
    required Key key,
    required Widget leading,
    required String label,
    required VoidCallback onTap,
    String? detail,
    bool? selected,
  }) {
    final t = context.tokens;
    void choose() => Navigator.of(context).pop(onTap);
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: [label, ?detail].join('\n'),
      onTap: choose,
      excludeSemantics: true,
      child: InkWell(
        key: key,
        onTap: choose,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FitLabel(
                        label,
                        maxLines: 6,
                        style: WorkoutType.body(
                          size: 15,
                          weight: FontWeight.w500,
                          color: t.text,
                        ),
                      ),
                      if (detail != null)
                        FitLabel(
                          detail,
                          maxLines: 6,
                          style: WorkoutType.body(size: 13, color: t.dim),
                        ),
                    ],
                  ),
                ),
                if (selected ?? false) ...[
                  const SizedBox(width: 14),
                  AlkionIcon(AlkionGlyph.check, size: 20, color: t.accentText),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
