import 'package:flutter/material.dart';

import '../catalog_ui/catalog_set_format.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../widgets/pending_input.dart';
import '../widgets/fit_label.dart';
import 'active_session_controller.dart';

/// The values of [set] as the log bar and the rest row's Next line name
/// them, the one source of that text: a catalog set's evidence in the
/// compact form (`40 kg × 8`), seeded and carried values included; a set
/// without catalog data (old data, read-only) in the displayed unit. Empty
/// when the set holds no valid value. With [drop] the values are that drop's.
String liveSetValues(
  AppLocalizations l,
  UnitService unit,
  SetState set, {
  DropState? drop,
}) {
  final evidence = drop == null
      ? set.catalog
      : set.catalog?.withMetrics(drop.metrics);
  if (evidence != null) return catalogSetCompact(evidence, l);
  return set.weightAvailable && set.repsAvailable
      ? '${unit.fmtWt(set.weightKg)}${unit.uLabel} × ${set.reps}'
      : '';
}

/// The live workout's one primary action, pinned above the system inset.
/// Its label names exactly what a tap does (see [labelFor]); it renders
/// nothing when there is neither a live set nor a finishable workout.
class LogSetBar extends StatelessWidget {
  const LogSetBar({
    super.key,
    required this.live,
    this.drop,
    required this.canFinish,
    required this.unit,
    required this.onLog,
    required this.onFinish,
    this.valuesShown = true,
    this.busy = false,
  });

  final LiveSet? live;

  /// The drop of [live]'s set the bar acts on; null for the set itself.
  final DropState? drop;

  /// Whether [live]'s values are on screen: its editor is open in an open
  /// exercise ([ActiveSessionController.liveSetShown]). When false the label
  /// names them.
  final bool valuesShown;
  final bool canFinish;
  final UnitService unit;

  /// A Finish is saving: the bar is disabled, says so (a live region for
  /// screen readers) and shows a small progress ring, which reduced motion
  /// leaves out.
  final bool busy;

  /// Logs (or confirms the correction of) [live].
  final VoidCallback onLog;

  /// Finishes the workout; used when nothing is live.
  final VoidCallback onFinish;

  /// The bar's label, or null when the bar is hidden: "Log set N",
  /// "Log drop N", "Log warm-up", an "Update …" label for a logged one, or
  /// Finish. With
  /// the set's editor open the values are on screen and the label stops
  /// there; with the set closed or its exercise collapsed ([valuesShown]
  /// false) it carries them, "Log set 2 · 40 kg × 8" ([liveSetValues], each
  /// value joined by no-break spaces), so a tap logs what the bar says (plan
  /// 2026-12-18 D9).
  static String? labelFor(
    AppLocalizations l,
    UnitService unit,
    LiveSet? live,
    bool canFinish, {
    bool valuesShown = true,
    DropState? drop,
  }) {
    if (live == null) return canFinish ? l.sessionFinishWorkout : null;
    final s = live.set;
    final index = drop == null
        ? live.block.workingSets.indexOf(s) + 1
        : s.drops.indexOf(drop) + 1;
    final action = drop != null
        ? (drop.done ? l.sessionUpdateDrop(index) : l.sessionLogDrop(index))
        : s.done
        ? (s.isWarmup ? l.sessionUpdateWarmup : l.sessionUpdateSet(index))
        : (s.isWarmup ? l.sessionLogWarmup : l.sessionLogSet(index));
    final values = valuesShown ? '' : liveSetValues(l, unit, s, drop: drop);
    if (values.isEmpty) return action;
    // A value keeps its unit and its count on its line: the label wraps
    // only between the action and the values, or between two values.
    final joined = values
        .split(' · ')
        .map((value) => value.replaceAll(' ', '\u00a0'))
        .join(' · ');
    return '$action · $joined';
  }

  void _tap() {
    if (busy) return;
    // A typed value commits on focus loss only, a flung ruler keeps gliding,
    // and on Android a tap on a non-text widget stops neither. Settle both
    // first, or the bar would log — or the glide would later overwrite — a
    // value other than the one shown.
    commitPendingInput();
    if (live != null) {
      onLog();
    } else {
      onFinish();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final label = busy
        ? l.sessionFinishSaving
        : labelFor(
            l,
            unit,
            live,
            canFinish,
            valuesShown: valuesShown,
            drop: drop,
          );
    if (label == null) return const SizedBox.shrink();
    final text = FitLabel(
      label,
      maxLines: 3,
      textAlign: TextAlign.center,
      style: WorkoutType.body(
        size: 16,
        weight: FontWeight.w500,
        color: tokens.onAction,
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: tokens.bg,
        border: Border(top: BorderSide(color: tokens.line)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Semantics(
            button: true,
            enabled: !busy,
            liveRegion: busy,
            label: label,
            excludeSemantics: true,
            onTap: busy ? null : _tap,
            child: FilledButton(
              key: const Key('log-set-bar'),
              onPressed: busy ? null : _tap,
              style: FilledButton.styleFrom(
                minimumSize: const Size(double.infinity, 56),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                backgroundColor: tokens.action,
                foregroundColor: tokens.onAction,
                // Busy, not unavailable: the bar keeps its colours.
                disabledBackgroundColor: tokens.action,
                disabledForegroundColor: tokens.onAction,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
              ),
              child: busy && !MediaQuery.disableAnimationsOf(context)
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(
                            key: const Key('log-set-bar-progress'),
                            strokeWidth: 2,
                            color: tokens.onAction,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(child: text),
                      ],
                    )
                  : text,
            ),
          ),
        ),
      ),
    );
  }
}
