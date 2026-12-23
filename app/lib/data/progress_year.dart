import 'dart:math' as math;

import 'progress_sets.dart';

// The last year of training, one entry per day: pure derivations over one
// grouped read (`StatsRepository.watchYear`). No database access here.

/// The week columns of the year: 52 whole weeks and the current one, so the
/// same week of last year is always in it.
const progressYearWeeks = 53;

/// One workout of the year, as the grouped read gives it.
final class ProgressYearWorkout {
  const ProgressYearWorkout({
    required this.id,
    required this.day,
    required this.name,
    required this.workingSets,
  });

  final String id;

  /// The workout's qualified calendar day, `yyyy-MM-dd`.
  final String day;

  /// The workout's name as History heads its row, without the focus after
  /// it; empty when it has none.
  final String name;

  /// Working sets; zero is a workout with warm-ups only, or no set at all.
  final int workingSets;

  /// The name in a stored split label, which is "name · focus".
  static String nameOf(String? splitLabel) {
    final label = splitLabel ?? '';
    final end = label.indexOf(' · ');
    return (end < 0 ? label : label.substring(0, end)).trim();
  }
}

/// The workouts of [window] ([progressYearWeeks] weeks), oldest first.
final class ProgressYear {
  ProgressYear({
    required this.window,
    required List<ProgressYearWorkout> workouts,
  }) : workouts = List.unmodifiable(workouts);

  final ProgressWindow window;
  final List<ProgressYearWorkout> workouts;
}

/// [ProgressYear] as the grid shows it on one day: a day per index, from the
/// window's first Monday (0) to that day. A workout dated after it is left
/// out: its square is not drawn yet.
final class ProgressYearDays {
  ProgressYearDays._(this.window, this.dayCount, this._workouts, this._busiest);

  factory ProgressYearDays.upTo(ProgressYear year, String today) {
    final window = year.window;
    final days = (progressDaysBetween(window.firstWeek, today) + 1).clamp(
      0,
      window.weekCount * 7,
    );
    final workouts = <int, List<ProgressYearWorkout>>{};
    for (final workout in year.workouts) {
      final day = progressDaysBetween(window.firstWeek, workout.day);
      if (day < 0 || day >= days) continue;
      (workouts[day] ??= []).add(workout);
    }
    final busiest = workouts.values.fold(
      0,
      (m, day) => math.max(m, _sets(day)),
    );
    return ProgressYearDays._(window, days, workouts, busiest);
  }

  /// The filled steps above "no workout".
  static const steps = 4;

  final ProgressWindow window;

  /// Days drawn, today last.
  final int dayCount;
  final Map<int, List<ProgressYearWorkout>> _workouts;
  final int _busiest;

  static int _sets(List<ProgressYearWorkout> workouts) =>
      workouts.fold(0, (n, workout) => n + workout.workingSets);

  /// The days with a workout, oldest first.
  late final List<int> trainingDays = List.unmodifiable(
    _workouts.keys.toList()..sort(),
  );

  /// The calendar day at [index], `yyyy-MM-dd`.
  String dayOf(int index) => progressAddDays(window.firstWeek, index);

  /// The index of [day], or null when it is not drawn.
  int? indexOf(String day) {
    final index = progressDaysBetween(window.firstWeek, day);
    return index < 0 || index >= dayCount ? null : index;
  }

  List<ProgressYearWorkout> workoutsOn(int index) =>
      _workouts[index] ?? const [];

  /// 0 without a workout, else 1 to [steps] by the day's working sets in
  /// quarters of the busiest day's. A workout without working sets is 1.
  int stepOf(int index) {
    final workouts = _workouts[index];
    if (workouts == null) return 0;
    if (_busiest == 0) return 1;
    return (_sets(workouts) * steps / _busiest).ceil().clamp(1, steps);
  }
}
