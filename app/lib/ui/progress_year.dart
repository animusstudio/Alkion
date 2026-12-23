import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../data/progress_sets.dart';
import '../data/progress_year.dart';
import '../data/stats_repository.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../util/dates.dart';
import '../widgets/fit_label.dart';
import '../widgets/stat_band.dart';

/// Where the year of training comes from. Create it once (it holds the
/// stream) and keep it while its week is the current one.
final class ProgressYearSource {
  /// An explicit stream, re-listenable as [StatsRepository.watchYear] is.
  const ProgressYearSource({required this.window, required this.year});

  /// The local store's year ending in [now]'s week.
  factory ProgressYearSource.local(LocalDatabase db, {required DateTime now}) {
    final window = ProgressWindow.ending(now, weeks: progressYearWeeks);
    return ProgressYearSource(
      window: window,
      year: StatsRepository.local(db).watchYear(window),
    );
  }

  final ProgressWindow window;
  final Stream<ProgressYear> year;
}

/// The last year of training: one square per day, a column per week, shaded
/// by the day's working sets, with the picked day's workouts under it.
///
/// A tap picks the nearest day; the newest training day is picked at first.
/// Assistive technology gets one adjustable node that steps through the
/// training days. Nothing shows while the year loads or when it has no
/// workout: the section ends its page, so nothing below it moves.
///
/// [today] is the last day drawn, in local time; without it the clock is
/// read at each build. [rule] draws the hairline above, for a page whose
/// content above does not end on one.
class ProgressYearSection extends StatefulWidget {
  const ProgressYearSection({
    super.key,
    required this.source,
    this.today,
    this.rule = true,
  });

  final ProgressYearSource source;
  final DateTime? today;
  final bool rule;

  @override
  State<ProgressYearSection> createState() => _ProgressYearSectionState();
}

class _ProgressYearSectionState extends State<ProgressYearSection> {
  final _scroll = ScrollController();

  /// The picked day, `yyyy-MM-dd`; null is the newest training day.
  String? _picked;

  // The days of the last read, kept while the read and today are the same.
  ProgressYear? _daysOf;
  String? _daysTo;
  ProgressYearDays? _days;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  ProgressYearDays _daysFor(ProgressYear year, String today) {
    if (!identical(year, _daysOf) || today != _daysTo) {
      _daysOf = year;
      _daysTo = today;
      _days = ProgressYearDays.upTo(year, today);
    }
    return _days!;
  }

  void _pick(ProgressYearDays days, int index) {
    final day = days.dayOf(index);
    if (day != _picked) setState(() => _picked = day);
  }

  /// A step of assistive technology: the day may be out of view, so the grid
  /// brings its week in.
  void _step(ProgressYearDays days, int index) {
    _pick(days, index);
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    // The scroll view is reversed: its offset grows towards the oldest week.
    final cell = ProgressYearGrid.cellRect(index);
    final toEnd =
        ProgressYearGrid.sizeFor(days.window.weekCount).width - cell.center.dx;
    if (toEnd >= position.pixels &&
        toEnd <= position.pixels + position.viewportDimension) {
      return;
    }
    final to = (toEnd - position.viewportDimension / 2).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final duration = Motion.of(context, Motion.base);
    if (duration == Duration.zero) {
      _scroll.jumpTo(to);
    } else {
      _scroll.animateTo(to, duration: duration, curve: Motion.curve);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<ProgressYear>(
      stream: widget.source.year,
      builder: (context, snap) {
        if (snap.hasError) {
          return _page(context, null, [
            FitLabel(
              AppLocalizations.of(context).progressYearUnavailable,
              key: const Key('progress-year-unavailable'),
              maxLines: 6,
              style: WorkoutType.body(size: 13, color: context.tokens.dim),
            ),
          ]);
        }
        final year = snap.data;
        if (year == null) return const SizedBox.shrink();
        final today = widget.today ?? DateTime.now();
        final days = _daysFor(year, isoDate(today));
        if (days.trainingDays.isEmpty) return const SizedBox.shrink();
        return _year(context, days, today);
      },
    );
  }

  /// The hairline, the heading with [count] beside or under it, then
  /// [children].
  Widget _page(BuildContext context, String? count, List<Widget> children) {
    final l = AppLocalizations.of(context), t = context.tokens;
    return Column(
      key: const Key('progress-year'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.rule) ...[
          const SizedBox(height: 16),
          SizedBox(height: 1, child: ColoredBox(color: t.line)),
        ],
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 12,
          runSpacing: 4,
          children: [
            FitLabel(
              l.progressYearTitle.toUpperCase(),
              maxLines: 2,
              style: StatBand.labelStyle(t),
            ),
            if (count != null)
              FitLabel(
                count,
                key: const Key('progress-year-days'),
                style: WorkoutType.mono(size: 12, color: t.dim),
              ),
          ],
        ),
        const SizedBox(height: 10),
        ...children,
      ],
    );
  }

  Widget _year(BuildContext context, ProgressYearDays days, DateTime today) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final training = days.trainingDays;
    final picked =
        (_picked == null ? null : days.indexOf(_picked!)) ?? training.last;
    final previous = training.lastIndexWhere((day) => day < picked);
    final next = training.indexWhere((day) => day > picked);
    // A count never breaks from its noun.
    String sets(ProgressYearWorkout workout) => l
        .progressOverviewWorkingSets(workout.workingSets)
        .replaceFirst(' ', '\u00A0');
    String dateOf(int day) => fmtDateInYear(
      days.dayOf(day),
      l.localeName,
      today: today,
      weekday: true,
    );
    String spoken(int day) {
      final workouts = days.workoutsOn(day);
      final parts = [
        for (final workout in workouts) ...[
          if (workout.name.isNotEmpty) workout.name,
          sets(workout),
        ],
      ];
      return '${dateOf(day)}: '
          '${parts.isEmpty ? l.progressOverviewNoWorkouts : parts.join(', ')}';
    }

    final count = l.progressYearDays(training.length);
    final workouts = days.workoutsOn(picked);
    return Semantics(
      container: true,
      label: '${l.progressYearTitle}, $count',
      value: spoken(picked),
      increasedValue: next < 0 ? null : spoken(training[next]),
      decreasedValue: previous < 0 ? null : spoken(training[previous]),
      onIncrease: next < 0 ? null : () => _step(days, training[next]),
      onDecrease: previous < 0 ? null : () => _step(days, training[previous]),
      child: ExcludeSemantics(
        child: _page(context, count.replaceFirst(' ', '\u00A0'), [
          // Reversed: it starts on the newest week and keeps that edge when
          // the width changes. Time runs left to right in every language.
          Directionality(
            textDirection: TextDirection.ltr,
            child: SingleChildScrollView(
              key: const Key('progress-year-scroll'),
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MonthLabels(days: days, locale: l.localeName),
                  const SizedBox(height: 4),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) => _pick(
                      days,
                      ProgressYearGrid.dayAt(d.localPosition, days.dayCount),
                    ),
                    child: RepaintBoundary(
                      child: CustomPaint(
                        key: const Key('progress-year-grid'),
                        size: ProgressYearGrid.sizeFor(days.window.weekCount),
                        painter: ProgressYearGrid(
                          days: days,
                          picked: picked,
                          colors: ProgressYearGrid.colorsFor(t),
                          outline: t.text,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Column(
            key: const Key('progress-year-picked'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FitLabel(
                dateOf(picked),
                maxLines: 2,
                style: WorkoutType.body(
                  size: 15,
                  weight: FontWeight.w500,
                  color: t.text,
                ),
              ),
              if (workouts.isEmpty) ...[
                const SizedBox(height: 2),
                FitLabel(
                  l.progressOverviewNoWorkouts,
                  maxLines: 2,
                  style: WorkoutType.mono(size: 12.5, color: t.dim),
                ),
              ],
              for (final workout in workouts) ...[
                const SizedBox(height: 4),
                // The sets go under a name that leaves them no room.
                Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FitLabel(
                      workout.name.isEmpty ? '—' : workout.name,
                      maxLines: 2,
                      ellipsisLines: 2,
                      style: WorkoutType.body(size: 14, color: t.text),
                    ),
                    FitLabel(
                      sets(workout),
                      style: WorkoutType.mono(size: 12.5, color: t.dim),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ]),
      ),
    );
  }
}

/// The short month names above the weeks their first day is in. The month
/// the grid opens in is named at its first week when the next name leaves it
/// room, and one at the newest week moves left by at most a week to fit.
class _MonthLabels extends StatelessWidget {
  const _MonthLabels({required this.days, required this.locale});

  final ProgressYearDays days;
  final String locale;

  static const double _gap = 6;

  @override
  Widget build(BuildContext context) {
    final style = WorkoutType.mono(size: 12, color: context.tokens.dim);
    final month = DateFormat.MMM(locale);
    final width = ProgressYearGrid.sizeFor(days.window.weekCount).width;
    final labels = <(double, String)>[];
    var height = 0.0;
    // Newest first: of two that would touch, the older one goes.
    var limit = width;
    for (var day = days.dayCount - 1; day >= 0; day--) {
      final iso = days.dayOf(day);
      if (day > 0 && !iso.endsWith('-01')) continue;
      final text = month.format(DateTime.parse(iso));
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final size = painter.size;
      painter.dispose();
      height = math.max(height, size.height);
      var left = ProgressYearGrid.cellRect(day).left;
      final over = left + size.width - width;
      if (over > ProgressYearGrid.pitch) continue;
      if (over > 0) left -= over;
      if (left + size.width > limit) continue;
      labels.add((left, text));
      limit = left - _gap;
    }
    return SizedBox(
      key: const Key('progress-year-months'),
      width: width,
      height: height.ceilToDouble(),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final (left, text) in labels)
            Positioned(
              left: left,
              top: 0,
              child: Text(text, maxLines: 1, softWrap: false, style: style),
            ),
        ],
      ),
    );
  }
}

/// Paints the year's squares, one path a step, and the outline of the picked
/// day. Public for tests of its layout, steps and repaint rule.
class ProgressYearGrid extends CustomPainter {
  const ProgressYearGrid({
    required this.days,
    required this.picked,
    required this.colors,
    required this.outline,
  });

  final ProgressYearDays days;
  final int picked;

  /// A colour per step, no workout first.
  final List<Color> colors;
  final Color outline;

  static const double cell = 14;
  static const double pitch = 17;

  /// Room around the squares for the outline of one at the edge.
  static const double inset = 2;
  static const double _radius = 3;
  static const double _outlineWidth = 1.5;

  static Size sizeFor(int weeks) => Size(
    weeks * pitch - (pitch - cell) + 2 * inset,
    7 * pitch - (pitch - cell) + 2 * inset,
  );

  /// The square of day [index]: weeks run right, Monday to Sunday down.
  static Rect cellRect(int index) => Rect.fromLTWH(
    inset + index ~/ 7 * pitch,
    inset + index % 7 * pitch,
    cell,
    cell,
  );

  /// The day of [count] whose square is nearest to [point].
  static int dayAt(Offset point, int count) {
    const half = (pitch - cell) / 2;
    int slot(double at) => ((at - inset + half) / pitch).floor();
    final lastWeek = (count - 1) ~/ 7;
    final week = slot(point.dx).clamp(0, lastWeek);
    final weekday = slot(point.dy).clamp(0, 6);
    final day = week * 7 + weekday;
    if (day < count) return day;
    // A day still to come: today above it, or the same weekday a week before.
    final before = day - 7;
    if (before < 0) return count - 1;
    double away(int day) => (cellRect(day).center - point).distanceSquared;
    return away(count - 1) <= away(before) ? count - 1 : before;
  }

  /// A faint empty day, then four even steps to the theme's accent as it is
  /// drawn thin ([WorkoutTokens.accentText]), which stands out from the page
  /// in both themes; the plain accent is too light on the light one.
  static List<Color> colorsFor(WorkoutTokens t) => [
    t.surface3,
    for (final strength in const [.34, .56, .78, 1.0])
      Color.lerp(t.surface3, t.accentText, strength)!,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final steps = [for (final _ in colors) Path()];
    for (var day = 0; day < days.dayCount; day++) {
      steps[days.stepOf(day)].addRRect(
        RRect.fromRectAndRadius(cellRect(day), const Radius.circular(_radius)),
      );
    }
    for (final (i, path) in steps.indexed) {
      canvas.drawPath(path, Paint()..color = colors[i]);
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        cellRect(picked).inflate(inset - _outlineWidth / 2),
        const Radius.circular(_radius + inset - _outlineWidth / 2),
      ),
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = _outlineWidth,
    );
  }

  @override
  bool shouldRepaint(ProgressYearGrid old) =>
      !identical(old.days, days) ||
      old.picked != picked ||
      old.outline != outline ||
      !listEquals(old.colors, colors);
}
