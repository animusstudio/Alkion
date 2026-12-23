import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../widgets/fit_label.dart';
import 'active_session_controller.dart';
import 'keep_built.dart';
import 'log_set_bar.dart' show liveSetValues;

/// "Next · …" for the header rest row, classic and catalog alike: the next
/// set ("Set 3" or "Warm-up") and its values, or finishing. The exercise
/// leads only when the next set's block has no logged set yet, i.e. when the
/// next set moves to another exercise. The values are [liveSetValues], the
/// ones the log bar names when the set's editor is not on screen, seeded and
/// carried values included: a catalog set shows none when it has no valid
/// value; a classic set whose stored values are unavailable says so.
///
/// With [drop] it is that drop of the set ("Drop 1"). [inSuperset] always
/// names the exercise, because the next part mostly belongs to another one.
String restNextLabel(
  AppLocalizations l,
  UnitService unit,
  LiveSet? live, {
  DropState? drop,
  bool inSuperset = false,
}) {
  if (live == null) {
    return l.sessionRestNext(l.sessionFinishWorkout);
  }
  final block = live.block;
  final s = live.set;
  final evidence = s.catalog;
  var values = liveSetValues(l, unit, s, drop: drop);
  if (values.isEmpty && evidence == null) values = l.alkionValuesUnavailable;
  return l.sessionRestNext(
    [
      if (inSuperset || !block.allSets.any((set) => set.done))
        evidence?.selection.displayLabel ?? block.exercise.name,
      drop != null
          ? l.sessionDrop(s.drops.indexOf(drop) + 1)
          : s.isWarmup
          ? l.sessionNextWarmup
          : l.sessionNextSet(block.workingSets.indexOf(s) + 1),
      values,
    ].where((part) => part.isNotEmpty).join(' · '),
  );
}

/// The live workout's sticky header: minimize, title and set count, the ⋯
/// menu and elapsed time; under it a calibrated remaining-time scale while
/// resting, with a rest row (countdown, what is
/// next, +30s / Skip). The rest row appears with the first logged set and then
/// stays, switching between the countdown and a "rested" count-up of the same
/// height so the list below never moves on its own. While something of a
/// round is still to do ([roundWaiting]) it says "No rest" and offers "Rest
/// now", again at that height (supersets and drop sets S8). Replaces the old
/// floating rest card, so nothing ever covers the exercise list.
///
/// Where the set count and the time, or the clock and the chips, do not fit
/// side by side (a narrow phone with large text), they stack. Past
/// [largeText] the header takes at most [largeTextShare] of the screen and
/// scrolls in it, so the list keeps its room on a short screen.
class SessionHeader extends StatelessWidget {
  const SessionHeader({
    super.key,
    required this.draft,
    required this.doneWork,
    required this.totalWork,
    required this.prCount,
    required this.restStart,
    required this.restTotal,
    required this.showRestRow,
    this.restEndedAt,
    required this.nextLabel,
    required this.onMinimize,
    required this.onMenu,
    required this.onAdd30s,
    required this.onSkip,
    this.restExtensionAvailable = true,
    this.roundWaiting = false,
    this.onRestNow,
    required this.ticks,
    required this.now,
  });

  final SessionDraft draft;
  final int doneWork;
  final int totalWork;
  final int prCount;
  final DateTime? restStart;
  final int restTotal;

  /// Keep the rest row even when not resting (a set has been logged).
  final bool showRestRow;

  /// When the last rest ended, for the rested count-up; null when unknown.
  final DateTime? restEndedAt;

  /// The Next line's text; a change rebuilds that line alone.
  final ValueListenable<String> nextLabel;
  final VoidCallback onMinimize;
  final VoidCallback onMenu;
  final VoidCallback onAdd30s;
  final VoidCallback onSkip;

  /// False while the workout waits for a save (a Finish not yet committed,
  /// or a notification's rest action being saved): +30s and Skip are shown
  /// as unavailable, do nothing, and the line under the row says why.
  final bool restExtensionAvailable;

  /// A round waits: no rest runs because something of it is still open.
  final bool roundWaiting;

  /// "Rest now": starts the round's rest early. Null while a Finish awaits
  /// its retry; the action is then shown as unavailable.
  final VoidCallback? onRestNow;

  /// Fires once a second: the elapsed time, the rest countdown or rested
  /// count-up and the remaining line follow it without rebuilding the rest
  /// of the header.
  final Listenable ticks;

  /// The wall clock the time readouts are computed from.
  final DateTime Function() now;

  /// The text scale past which the header's height is bounded and its longer
  /// lines may wrap further; up to it, it keeps its one layout.
  static const double largeText = 1.3;
  static const double largeTextShare = 0.5;

  /// The rested count-up stops here.
  static const _restedCap = 99 * 60 + 59;

  /// Seconds left in the rest at [at], 0 when none runs.
  int _remainingAt(DateTime at) {
    final start = restStart;
    return start == null
        ? 0
        : (restTotal - at.difference(start).inSeconds).clamp(0, restTotal);
  }

  /// Seconds rested at [at], or null when the rest's end is unknown.
  int? _restedAt(DateTime at, {required bool resting}) {
    final start = restStart;
    // Rested since the end the controller recorded; in the second before the
    // screen ticker stops a finished countdown, since that countdown's end.
    final restedFrom =
        restEndedAt ??
        (start != null && !resting
            ? start.add(Duration(seconds: restTotal))
            : null);
    return restedFrom == null
        ? null
        : at.difference(restedFrom).inSeconds.clamp(0, _restedCap);
  }

  static String _clock(int s) =>
      '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    // Whether a rest runs is the one time-dependent input that changes the
    // header's layout, so only its change rebuilds the whole header.
    return _TimeSelect<bool>(
      ticks: ticks,
      select: () => restStart != null && _remainingAt(now()) > 0,
      builder: (context, resting) => _build(context, resting),
    );
  }

  Widget _build(BuildContext context, bool resting) {
    final tokens = context.tokens;
    final large =
        MediaQuery.textScalerOf(context).scale(14) > 14 * largeText + 0.01;
    final l = AppLocalizations.of(context);
    final prText = prCount > 0 ? l.sessionPrCount(prCount) : '';
    final setsText = '${l.sessionSetsProgress(doneWork, totalWork)}$prText';

    final start = restStart;
    final showRow = resting || showRestRow;
    final progress = totalWork > 0 ? doneWork / totalWork : 0.0;
    double barFractionAt(DateTime at) => resting
        ? (restTotal > 0 ? _remainingAt(at) / restTotal : 0.0)
        : progress.clamp(0.0, 1.0);
    final barFraction = barFractionAt(now());

    Widget circleButton({
      required Key key,
      required String label,
      required VoidCallback onTap,
      required Widget icon,
    }) => Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: IconButton(
        key: key,
        onPressed: onTap,
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          fixedSize: const Size(48, 48),
          foregroundColor: tokens.dim,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          focusColor: tokens.focus.withValues(alpha: 0.25),
        ),
        icon: icon,
      ),
    );

    final hairline = Container(height: 1, color: tokens.lineSection);
    // No fill, here or on the buttons: the screen's background shows behind
    // the header. The list below it is a sibling that clips at the hairline,
    // so no exercise scrolls behind these texts.
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: MediaQuery.of(context).padding.top + 4),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Column(
            children: [
              // Rebuilt only when what it shows changes: the parent rebuilds
              // on every set logged and rest started.
              KeepBuilt(
                inputs: [
                  tokens,
                  l,
                  draft.name,
                  draft.focus,
                  large,
                  onMinimize,
                  onMenu,
                ],
                builder: (context) => Row(
                  children: [
                    circleButton(
                      key: const Key('session-minimize'),
                      label: l.sessionMinimize,
                      onTap: onMinimize,
                      icon: AlkionIcon(
                        AlkionGlyph.chevronDown,
                        size: 18,
                        color: tokens.dim,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FitLabel.rich(
                        key: const Key('session-title'),
                        TextSpan(
                          style: WorkoutType.display(
                            size: 22,
                            weight: FontWeight.w500,
                            color: tokens.text,
                          ),
                          children: [
                            TextSpan(text: draft.name),
                            if (draft.focus.isNotEmpty)
                              TextSpan(
                                text: ' · ${draft.focus}',
                                style: WorkoutType.body(
                                  size: 16,
                                  color: tokens.dim,
                                ),
                              ),
                          ],
                        ),
                        maxLines: 2,
                        // The one text that may be cut, on its second line:
                        // a day's name has any length.
                        minScale: large ? 0.55 : 0.8,
                        ellipsisLines: large ? 2 : 1,
                      ),
                    ),
                    const SizedBox(width: 12),
                    circleButton(
                      key: const Key('session-menu'),
                      label: l.sessionWorkoutOptions,
                      onTap: onMenu,
                      icon: AlkionIcon(
                        AlkionGlyph.more,
                        size: 18,
                        color: tokens.dim,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _HeaderTime(
                progress: setsText,
                elapsed: _TimeSelect<int>(
                  ticks: ticks,
                  select: () => now().difference(draft.startedAt).inSeconds,
                  builder: (context, seconds) => Text(
                    '${seconds ~/ 60}:'
                    '${(seconds % 60).toString().padLeft(2, '0')}',
                    style: _HeaderTime.clockStyle(tokens),
                  ),
                ),
                minutes: now().difference(draft.startedAt).inMinutes,
              ),
            ],
          ),
        ),
        Fold(
          open: showRow,
          child: showRow
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LayoutBuilder(
                        builder: (context, row) {
                          // The label and clock scale down to fit when the
                          // room runs out.
                          final waiting = roundWaiting && !resting;
                          Widget clock = FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  waiting
                                      ? l.sessionNoRest
                                      : resting
                                      ? l.restLabel
                                      : l.restRestedLabel,
                                  key: waiting ? const Key('rest-none') : null,
                                  style: WorkoutType.body(
                                    size: waiting ? 20 : 12,
                                    color: waiting ? tokens.text : tokens.dim,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                // Keep the visible readout neutral. The rest
                                // scale owns its combined remaining/total
                                // accessibility value while counting down.
                                ExcludeSemantics(
                                  excluding: resting,
                                  child: _TimeSelect<String>(
                                    ticks: ticks,
                                    select: () {
                                      final at = now();
                                      final rested = _restedAt(
                                        at,
                                        resting: resting,
                                      );
                                      // Empty, the clock keeps its height.
                                      return waiting
                                          ? ''
                                          : resting
                                          ? _clock(_remainingAt(at))
                                          : rested == null
                                          ? ''
                                          : _clock(rested);
                                    },
                                    builder: (context, text) => Text(
                                      text,
                                      key: const Key('rest-clock'),
                                      style: WorkoutType.mono(
                                        size: 24,
                                        color: resting
                                            ? tokens.text
                                            : tokens.dim,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                          // Words that had to shrink keep the clock's height.
                          if (waiting) {
                            clock = ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: labelHeight(
                                  context,
                                  '0',
                                  WorkoutType.mono(size: 24),
                                  space: double.infinity,
                                ),
                              ),
                              child: clock,
                            );
                          }
                          // After rest the chips are gone but keep their
                          // space, so the row does not change height.
                          final chips = KeepBuilt(
                            inputs: [
                              tokens,
                              l,
                              resting,
                              restExtensionAvailable,
                              onAdd30s,
                              onSkip,
                              waiting,
                              onRestNow,
                            ],
                            builder: (context) => Visibility(
                              visible: resting || waiting,
                              maintainSize: true,
                              maintainAnimation: true,
                              maintainState: true,
                              child: waiting
                                  ? _RestChip(
                                      key: const Key('rest-now'),
                                      label: l.sessionRestNow,
                                      accentPlus: false,
                                      tokens: tokens,
                                      onTap: onRestNow,
                                      unavailableLabel:
                                          l.restUnavailableUntilSaved,
                                    )
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _RestChip(
                                          key: const Key('rest-add'),
                                          label: l.restAdd30s,
                                          accentPlus: true,
                                          tokens: tokens,
                                          onTap: restExtensionAvailable
                                              ? onAdd30s
                                              : null,
                                          unavailableLabel:
                                              l.restUnavailableUntilSaved,
                                        ),
                                        const SizedBox(width: _RestChip.gap),
                                        Flexible(
                                          child: _RestChip(
                                            key: const Key('rest-skip'),
                                            label: l.commonSkip,
                                            accentPlus: false,
                                            tokens: tokens,
                                            onTap: restExtensionAvailable
                                                ? onSkip
                                                : null,
                                            unavailableLabel:
                                                l.restUnavailableUntilSaved,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          );
                          // The chip pair sits flush right at natural width,
                          // capped at 60% of the row so the label and clock
                          // always keep room, unless Skip would be cut there
                          // (narrow screens, large text, long translations):
                          // it then takes a row of its own. The label beside
                          // the clock changes with the rest, so it has no say
                          // here: resting and rested keep one height.
                          final cap = row.maxWidth * 0.6;
                          if (!_RestChip.pairFits(
                            context,
                            l.restAdd30s,
                            l.commonSkip,
                            cap,
                          )) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                clock,
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: chips,
                                ),
                              ],
                            );
                          }
                          return Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(child: clock),
                              ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: cap),
                                child: chips,
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 4),
                      if (resting && !restExtensionAvailable)
                        FitLabel(
                          l.restChangesWaitForSave,
                          maxLines: large ? 4 : 2,
                          style: WorkoutType.body(size: 12, color: tokens.dim),
                        )
                      else
                        ValueListenableBuilder<String>(
                          valueListenable: nextLabel,
                          builder: (context, label, _) => FitLabel(
                            label,
                            maxLines: large ? 4 : 2,
                            // A long name leaves room for the values.
                            breakHyphens: true,
                            style: WorkoutType.body(
                              size: 12,
                              color: tokens.dim,
                            ),
                          ),
                        ),
                    ],
                  ),
                )
              : null,
        ),
        // Remaining seconds and the calibrated endpoints share one inset.
        // Outside a rest, retain workout-set progress as the fallback.
        Padding(
          padding: EdgeInsets.symmetric(horizontal: showRow ? 16 : 0),
          child: Column(
            children: [
              if (resting)
                // Rebuilt each second: the value, the stepped fraction, and
                // the line's re-anchoring on the wall clock.
                ListenableBuilder(
                  listenable: ticks,
                  builder: (context, _) {
                    final at = now();
                    return Semantics(
                      label: l.restLabel,
                      key: const Key('rest-remaining-value'),
                      value:
                          '${_clock(_remainingAt(at))} / ${_clock(restTotal)}',
                      child: _RestRemainingLine(
                        start: start!,
                        total: restTotal,
                        stepped: barFractionAt(at),
                        track: tokens.surface3,
                        fill: tokens.accentText,
                        now: now,
                      ),
                    );
                  },
                )
              else
                _RemainingLine(
                  fraction: barFraction,
                  track: tokens.surface3,
                  fill: tokens.accentText,
                ),
              // The scale under a rest, its height kept after one (no new
              // rest is implied); it opens with the rest row.
              Fold(
                open: showRow,
                child: showRow
                    ? Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: resting
                            ? KeepBuilt(
                                inputs: [tokens, restTotal],
                                builder: (context) => Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      key: const Key('rest-scale'),
                                      height: 8,
                                      width: double.infinity,
                                      child: CustomPaint(
                                        painter: _RestScalePainter(
                                          total: restTotal,
                                          color: tokens.lineStrong,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    ExcludeSemantics(
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            '0:00',
                                            style: WorkoutType.mono(
                                              size: 12,
                                              color: tokens.dim,
                                            ),
                                          ),
                                          Text(
                                            _clock(restTotal),
                                            key: const Key('rest-total'),
                                            style: WorkoutType.mono(
                                              size: 12,
                                              color: tokens.dim,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : Column(
                                children: [
                                  const SizedBox(height: 12),
                                  Opacity(
                                    opacity: 0,
                                    child: ExcludeSemantics(
                                      child: Text(
                                        ' ',
                                        style: WorkoutType.mono(size: 12),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                      )
                    : null,
              ),
            ],
          ),
        ),
        if (!large) hairline,
      ],
    );
    if (!large) return content;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * largeTextShare,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(primary: false, child: content),
          ),
          hairline,
        ],
      ),
    );
  }
}

/// The set count, the elapsed clock and its label on one row, under the
/// title. Where one of the texts would be cut, the clock and its label take a
/// row of their own, from edge to edge.
class _HeaderTime extends StatelessWidget {
  const _HeaderTime({
    required this.progress,
    required this.elapsed,
    required this.minutes,
  });

  final String progress;
  final Widget elapsed;

  /// The minutes [elapsed] shows, for its width.
  final int minutes;

  static const double _gap = 12;
  static const double _labelGap = 8;

  static TextStyle clockStyle(WorkoutTokens tokens) =>
      WorkoutType.mono(size: 18, weight: FontWeight.w500, color: tokens.dim);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final style = WorkoutType.body(size: 12, color: tokens.dim);
    // Aligned with the title, past the minimize button and its gap.
    const inset = EdgeInsets.only(left: 60);
    final count = FitLabel(
      key: const Key('session-progress'),
      progress,
      maxLines: 2,
      style: style,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // At least two digits of minutes, so the rows do not part while the
        // workout runs.
        final clock = _textWidth(
          context,
          '${math.max(88, minutes)}:88',
          clockStyle(tokens),
        );
        final slot =
            (constraints.maxWidth - inset.left - _gap - clock - _labelGap) / 2;
        bool whole(String text) => FitLabel.fits(
          context,
          text,
          style: style,
          maxLines: 2,
          maxWidth: slot,
        );
        if (whole(progress) && whole(l.sessionElapsed)) {
          return Padding(
            padding: inset,
            child: Row(
              children: [
                Expanded(child: count),
                const SizedBox(width: _gap),
                elapsed,
                const SizedBox(width: _labelGap),
                Flexible(
                  child: FitLabel(l.sessionElapsed, maxLines: 2, style: style),
                ),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: inset, child: count),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                elapsed,
                const SizedBox(width: _labelGap),
                Flexible(
                  child: FitLabel(
                    l.sessionElapsed,
                    minScale: 0.6,
                    style: style,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

double _textWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

class _RestChip extends StatelessWidget {
  const _RestChip({
    super.key,
    required this.label,
    required this.accentPlus,
    required this.tokens,
    required this.onTap,
    this.unavailableLabel,
  });

  final String label;
  final bool accentPlus;
  final WorkoutTokens tokens;

  /// Null: unavailable, drawn faint and announced with [unavailableLabel].
  final VoidCallback? onTap;
  final String? unavailableLabel;

  static const double _minWidth = 56;
  static const double _padding = 12;

  /// Between the two chips.
  static const double gap = 6;

  static TextStyle _style(Color color) =>
      WorkoutType.body(size: 14, weight: FontWeight.w500, color: color);

  /// Whether [skip] shows whole beside [add] at its full width, the two
  /// within [maxWidth].
  static bool pairFits(
    BuildContext context,
    String add,
    String skip,
    double maxWidth,
  ) {
    final style = _style(context.tokens.text);
    final first = math.max(
      _minWidth,
      _textWidth(context, add, style) + 2 * _padding,
    );
    return FitLabel.fits(
      context,
      skip,
      style: style,
      maxLines: 2,
      maxWidth: maxWidth - first - gap - 2 * _padding,
    );
  }

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      enabled: enabled,
      hint: enabled ? null : unavailableLabel,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          minimumSize: const Size(_minWidth, 48),
          padding: const EdgeInsets.symmetric(
            horizontal: _padding,
            vertical: 12,
          ),
          foregroundColor: tokens.text,
          disabledForegroundColor: tokens.faint,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
        ),
        child: FitLabel.rich(
          TextSpan(
            children: [
              if (accentPlus && label.startsWith('+')) ...[
                TextSpan(
                  text: '+',
                  style: _style(enabled ? tokens.accentText : tokens.faint),
                ),
                TextSpan(text: label.substring(1)),
              ] else
                TextSpan(text: label),
            ],
          ),
          maxLines: 2,
          textAlign: TextAlign.center,
          style: _style(enabled ? tokens.text : tokens.faint),
        ),
      ),
    );
  }
}

/// The rest's remaining-time line. With animations on, a ticker moves the
/// fill every frame from the rest's real start and end (`start + total`), read
/// against the wall clock, so +30s and Skip retarget it at once and no fixed
/// animation duration is involved. The countdown text and the semantics
/// value still change once per second in the header. Under reduced motion,
/// outside [TickerMode] (a covered route) or once the rest has run out, no
/// ticker runs and the line shows the header's per-second [stepped] fraction.
class _RestRemainingLine extends StatefulWidget {
  const _RestRemainingLine({
    required this.start,
    required this.total,
    required this.stepped,
    required this.track,
    required this.fill,
    required this.now,
  });

  final DateTime start;
  final int total;

  /// The wall clock the line is anchored on.
  final DateTime Function() now;

  /// The header's per-second fraction, shown whenever the ticker is off.
  final double stepped;
  final Color track;
  final Color fill;

  @override
  State<_RestRemainingLine> createState() => _RestRemainingLineState();
}

class _RestRemainingLineState extends State<_RestRemainingLine>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final ValueNotifier<double> _fraction;

  // The ticker's frame clock interpolates between wall-clock anchors. The
  // line is rebuilt every second, which re-anchors on the wall clock, so a
  // clock that stalled while the phone slept cannot drift the line.
  late DateTime _anchorWall = widget.now();
  Duration _anchorElapsed = Duration.zero;
  Duration _lastElapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _fraction = ValueNotifier<double>(widget.stepped);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_RestRemainingLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    _anchor();
    _sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _fraction.dispose();
    super.dispose();
  }

  void _anchor() {
    _anchorWall = widget.now();
    _anchorElapsed = _lastElapsed;
  }

  /// The continuous remaining fraction at [now].
  double _fractionAt(DateTime now) {
    if (widget.total <= 0) return 0;
    final totalMs = widget.total * 1000;
    final remainingMs = totalMs - now.difference(widget.start).inMilliseconds;
    return (remainingMs / totalMs).clamp(0.0, 1.0);
  }

  /// Starts or stops the ticker for the current rest, motion setting and
  /// ticker mode, and sets the fraction shown now.
  void _sync() {
    final fluid =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    final now = widget.now();
    final fraction = fluid ? _fractionAt(now) : widget.stepped;
    final run = fluid && fraction > 0;
    if (run && !_ticker.isActive) {
      _anchorWall = now;
      _anchorElapsed = _lastElapsed = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
    _fraction.value = fraction;
  }

  void _onTick(Duration elapsed) {
    _lastElapsed = elapsed;
    var now = _anchorWall.add(elapsed - _anchorElapsed);
    // A frame clock that stood still while the phone slept or was locked
    // falls behind the wall clock; catch up at once rather than at the next
    // header rebuild. One-sided: a clock running ahead is left to that.
    final wall = widget.now();
    if (wall.difference(now) > const Duration(seconds: 1)) {
      _anchorWall = now = wall;
      _anchorElapsed = elapsed;
    }
    final fraction = _fractionAt(now);
    _fraction.value = fraction;
    if (fraction <= 0) _ticker.stop();
  }

  // Each tick repaints only the line: no rebuild and no layout.
  @override
  Widget build(BuildContext context) => _RemainingLine.listenable(
    fraction: _fraction,
    track: widget.track,
    fill: widget.fill,
  );
}

/// A flat two-pixel instrument line. No interpolated animation changes what
/// the timer's current second reports. It is painted, inside its own repaint
/// boundary, so a moving fraction repaints the line alone.
class _RemainingLine extends StatelessWidget {
  _RemainingLine({
    required double fraction,
    required this.track,
    required this.fill,
  }) : fraction = _FixedFraction(fraction);

  const _RemainingLine.listenable({
    required this.fraction,
    required this.track,
    required this.fill,
  });

  final ValueListenable<double> fraction;
  final Color track;
  final Color fill;
  @override
  Widget build(BuildContext context) => SizedBox(
    key: const Key('rest-remaining-track'),
    height: 2,
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: RemainingLinePainter(
          fraction: fraction,
          track: track,
          fill: fill,
        ),
      ),
    ),
  );
}

/// Rebuilds [builder] when the value [select] reads changes: on each of
/// [ticks], and whenever the parent rebuilds.
class _TimeSelect<T> extends StatefulWidget {
  const _TimeSelect({
    super.key,
    required this.ticks,
    required this.select,
    required this.builder,
  });

  final Listenable ticks;
  final T Function() select;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<_TimeSelect<T>> createState() => _TimeSelectState<T>();
}

class _TimeSelectState<T> extends State<_TimeSelect<T>> {
  late T _value;

  @override
  void initState() {
    super.initState();
    widget.ticks.addListener(_onTick);
  }

  @override
  void didUpdateWidget(_TimeSelect<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.ticks, widget.ticks)) {
      oldWidget.ticks.removeListener(_onTick);
      widget.ticks.addListener(_onTick);
    }
  }

  @override
  void dispose() {
    widget.ticks.removeListener(_onTick);
    super.dispose();
  }

  void _onTick() {
    if (widget.select() != _value) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _value = widget.select();
    return widget.builder(context, _value);
  }
}

/// A fraction that never changes, for the line outside a fluid rest.
class _FixedFraction implements ValueListenable<double> {
  const _FixedFraction(this.value);
  @override
  final double value;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
  @override
  bool operator ==(Object other) =>
      other is _FixedFraction && other.value == value;
  @override
  int get hashCode => value.hashCode;
}

/// Paints the remaining line's track and its fill, left-anchored, from
/// [fraction]; repaints whenever [fraction] notifies.
@visibleForTesting
class RemainingLinePainter extends CustomPainter {
  RemainingLinePainter({
    required this.fraction,
    required this.track,
    required this.fill,
  }) : super(repaint: fraction);

  final ValueListenable<double> fraction;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = track);
    final width = size.width * fraction.value.clamp(0.0, 1.0);
    if (width > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, width, size.height),
        Paint()..color = fill,
      );
    }
  }

  @override
  bool shouldRepaint(RemainingLinePainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.track != track ||
      oldDelegate.fill != fill;
}

class _RestScalePainter extends CustomPainter {
  const _RestScalePainter({required this.total, required this.color});
  final int total;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (total <= 0 || size.width < 1) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    // Keep 15-second calibration for ordinary rests; long custom rests use
    // whole multiples of 15 so the marks remain individually readable.
    final step =
        15 *
        (total / 15 / (size.width / 8).clamp(1, double.infinity))
            .ceil()
            .clamp(1, total)
            .toInt();
    void tick(int seconds) {
      final x = (seconds / total * size.width).clamp(0.5, size.width - 0.5);
      final height = seconds == 0 || seconds == total || seconds % 60 == 0
          ? 7.0
          : 4.0;
      canvas.drawLine(Offset(x, 0), Offset(x, height), paint);
    }

    for (var second = 0; second < total; second += step) {
      tick(second);
    }
    tick(total);
  }

  @override
  bool shouldRepaint(_RestScalePainter oldDelegate) =>
      oldDelegate.total != total || oldDelegate.color != color;
}
