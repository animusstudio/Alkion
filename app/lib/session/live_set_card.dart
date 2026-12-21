import 'package:flutter/material.dart';

import '../theme/alkion_icon.dart';
import '../data/models.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/press_feedback.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../util/dates.dart';
import '../widgets/rir_picker.dart';
import '../widgets/fit_label.dart';
import '../widgets/tag.dart';
import 'active_session_controller.dart';

/// The open set of the workout is flat (plan 2026-12-18 D10): no box, no
/// fill and no outline. It is an inset section of its exercise: a title row
/// ([LiveSetTitle]) over its editor ([LiveSetCard]), both on the page like
/// the rows around them, marked by the accent rail on their leading edge
/// ([LiveSetRail]). The exercise block puts the three together and folds the
/// editor open and closed.
///
/// The text keeps this inset from the rail; the rulers run the section's
/// full width, their ruled edge fading into its sides.
const double liveSetInset = 16;

/// The mark of the set the log bar acts on: a thin accent rail down the
/// leading edge of that set, over its title row and editor while it is open
/// and over its row while it is closed. It is that set's one accent mark, in
/// `accentText`, which reads at 3:1 or more against the page in both themes.
///
/// It fills the box it is given and takes no pointer, so its render object
/// is also what the screen scrolls into view after a log.
class LiveSetRail extends StatelessWidget {
  const LiveSetRail({super.key});

  /// The rail's width.
  static const double width = 2;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: SizedBox(
        width: width,
        height: double.infinity,
        child: ColoredBox(
          key: const Key('live-set-rail'),
          color: context.tokens.accentText,
        ),
      ),
    ),
  );
}

/// The title row of the open set: its label (`SET 2`, `WARM-UP`, or
/// `SET 1 · LOGGED` for a logged set being corrected), the rep range as a
/// small tag beside it, and a chevron. A tap on the row closes the set
/// ([onClose]); the row is at least 48dp tall and is one button for a screen
/// reader, announced as expanded, which tells the open set from the rows.
class LiveSetTitle extends StatelessWidget {
  const LiveSetTitle({
    super.key,
    required this.set,
    required this.workIndex,
    this.repRange,
    this.onClose,
  });

  final SetState set;

  /// 1-based working-set index; -1 for warm-ups.
  final int workIndex;

  /// The authored rep range, shown as a tag beside the label only when it is
  /// a true range (low < high); a fixed or absent range shows nothing.
  final ({int low, int high})? repRange;

  /// Closes the set (it folds into a row). Null where a set cannot be
  /// closed: the row is then plain text with no chevron.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final base = set.isWarmup
        ? l.sessionLiveWarmup
        : l.sessionLiveSet(workIndex);
    final label = set.done ? l.sessionLiveLogged(base) : base;
    final range = repRange;
    final rangeText = range == null || range.low >= range.high
        ? null
        : '${range.low}–${range.high}';
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: liveSetInset),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Flexible(
                      child: FitLabel(
                        label,
                        maxLines: 2,
                        style: WorkoutType.body(
                          size: 14,
                          weight: FontWeight.w500,
                          color: tokens.text,
                        ),
                      ),
                    ),
                    if (rangeText != null) ...[
                      const SizedBox(width: 8),
                      Semantics(
                        container: true,
                        label: '${l.trainingRepRange} $rangeText',
                        excludeSemantics: true,
                        child: Tag(
                          key: const Key('live-rep-range'),
                          label: rangeText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (onClose != null) ...[
              const SizedBox(width: 10),
              // Under the rows' status marks.
              SizedBox(
                width: 22,
                child: Center(
                  child: AlkionIcon(
                    AlkionGlyph.chevronUp,
                    size: 20,
                    color: tokens.dim,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    if (onClose == null) return row;
    return Semantics(
      container: true,
      button: true,
      expanded: true,
      child: GestureDetector(
        key: const Key('live-set-title'),
        behavior: HitTestBehavior.opaque,
        onTap: onClose,
        child: row,
      ),
    );
  }
}

/// The editor of the open set, under its [LiveSetTitle]: its values editor
/// ([valuesEditor], the catalog metric rulers), its RIR, the last-session
/// reference as one dim line (or, where the exercise has no earlier session
/// in that setup, the first-time line), and at its foot the set's actions:
/// "Mark as not done" for a logged set and "Delete set". Logging itself is
/// the log bar's job.
///
/// It draws no container (see [liveSetInset]). The name is kept from the
/// boxed card it replaced.
class LiveSetCard extends StatelessWidget {
  const LiveSetCard({
    super.key,
    required this.set,
    required this.exercise,
    required this.lastTop,
    this.lastTopUnavailable = false,
    required this.now,
    required this.unit,
    required this.onChanged,
    required this.onMarkNotDone,
    required this.valuesEditor,
    this.onDelete,
    this.reference,
    this.firstTime = false,
    this.selectionLabel,
    this.showRir = true,
  });

  final bool showRir;
  final SetState set;
  final Exercise exercise;
  final ({double weight, int reps, String date})? lastTop;
  final bool lastTopUnavailable;

  /// The current time, which the last-session reference counts days from.
  final DateTime now;
  final UnitService unit;

  /// Called after the card mutates [set] in place (its RIR).
  final VoidCallback onChanged;
  final VoidCallback onMarkNotDone;

  /// "Delete set" at the foot. The owner confirms a logged set first and
  /// offers Undo. Null hides the action.
  final VoidCallback? onDelete;

  /// The set's values: the catalog values editor of its evidence. Every
  /// live set carries catalog evidence (catalog send follow-ups D3).
  final Widget valuesEditor;
  final Widget? reference;

  /// Whether the exercise has no earlier session in this set's setup. The
  /// first-time line shows only where there is no last-session reference:
  /// no [reference], no [lastTop] and no unavailable one.
  final bool firstTime;
  final String? selectionLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final last = lastTop;
    final referenceText = lastTopUnavailable
        ? l.alkionBaselineUnavailable
        : last == null
        ? null
        : l.sessionLastRef(
            '${unit.fmtWt(last.weight)}${unit.uLabel}',
            last.reps,
            localizedDaysAgo(l, last.date, now: now),
          );
    final showFirstTime =
        firstTime && reference == null && referenceText == null;

    TextStyle caption() => WorkoutType.body(size: 12, color: tokens.dim);
    Widget inset(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: liveSetInset),
      child: child,
    );
    // A text action of the foot: a 48dp target whose label starts at the
    // section's inset.
    Widget action(Key key, String label, Color color, VoidCallback onTap) =>
        TextButton(
          key: key,
          onPressed: onTap,
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            foregroundColor: color,
          ).copyWith(overlayColor: pressOverlay(tokens)),
          child: FitLabel(
            label,
            maxLines: 2,
            style: WorkoutType.body(
              size: 14,
              weight: FontWeight.w500,
              color: color,
            ),
          ),
        );
    final actions = [
      if (set.done)
        action(
          const Key('live-mark-not-done'),
          l.sessionMarkNotDone,
          tokens.dim,
          onMarkNotDone,
        ),
      if (onDelete case final delete?)
        action(
          const Key('live-delete-set'),
          l.sessionDeleteSet,
          tokens.danger,
          delete,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (selectionLabel != null && selectionLabel!.isNotEmpty)
          inset(FitLabel(selectionLabel!, maxLines: 3, style: caption())),
        const SizedBox(height: 4),
        valuesEditor,
        if (showRir && !set.isWarmup) ...[
          const SizedBox(height: 12),
          if (set.rir != null && (set.rir! < rirMin || set.rir! > rirMax))
            inset(
              FitLabel(l.sessionRir(set.rir!), maxLines: 2, style: caption()),
            ),
          // When the chips wrap to two rows, the caption stays level with
          // the first.
          inset(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RirCaption(style: caption()),
                const SizedBox(width: 12),
                Expanded(
                  // Tapping the selected chip clears the RIR.
                  child: RirPicker(
                    value: set.rir,
                    onChanged: (v) {
                      set.rir = v;
                      onChanged();
                    },
                    onClear: () {
                      set.rir = null;
                      onChanged();
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
        if (reference != null || referenceText != null || showFirstTime) ...[
          const SizedBox(height: 10),
          reference ??
              inset(
                FitLabel(
                  key: showFirstTime ? const Key('live-first-time') : null,
                  referenceText ?? l.sessionFirstTime,
                  maxLines: 2,
                  style: caption(),
                ),
              ),
        ],
        if (actions.isNotEmpty)
          // The buttons' own 12dp padding brings their labels to the inset.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: liveSetInset - 12),
            child: Wrap(children: actions),
          )
        else
          const SizedBox(height: 8),
      ],
    );
  }
}
