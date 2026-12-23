import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/progress_year.dart';
import 'package:flutter_test/flutter_test.dart';

ProgressYearWorkout _workout(String day, int sets, {String? id}) =>
    ProgressYearWorkout(
      id: id ?? 'w-$day',
      day: day,
      name: 'Push',
      workingSets: sets,
    );

void main() {
  // Thursday: the newest week starts on Monday 7 December 2026.
  final window = ProgressWindow.ending(
    DateTime(2026, 12, 10),
    weeks: progressYearWeeks,
  );
  ProgressYearDays days(
    List<ProgressYearWorkout> workouts, {
    String today = '2026-12-10',
  }) => ProgressYearDays.upTo(
    ProgressYear(window: window, workouts: workouts),
    today,
  );

  test('days run from the first Monday to today; later ones are left out', () {
    final year = days([
      _workout('2025-12-08', 5),
      _workout('2026-12-10', 5),
      _workout('2026-12-11', 50),
    ]);
    expect(year.dayOf(0), '2025-12-08');
    expect(year.dayCount, 52 * 7 + 4);
    expect(year.dayOf(year.dayCount - 1), '2026-12-10');
    expect(year.trainingDays, [0, year.dayCount - 1]);
    expect(year.indexOf('2026-12-11'), isNull);
    expect(year.indexOf('2025-12-07'), isNull);
    // The future workout is not the busiest day either.
    expect(year.stepOf(0), ProgressYearDays.steps);
    // Its day comes with the next day, from the same read.
    final next = days([_workout('2026-12-11', 50)], today: '2026-12-11');
    expect(next.trainingDays, [next.dayCount - 1]);
  });

  test('steps are quarters of the busiest day; a day sums its workouts and '
      'one without working sets is the lowest', () {
    final year = days([
      _workout('2026-11-02', 20),
      _workout('2026-11-03', 15),
      _workout('2026-11-04', 16),
      _workout('2026-11-05', 10),
      _workout('2026-11-06', 5),
      _workout('2026-11-07', 1),
      _workout('2026-11-08', 0),
      _workout('2026-11-09', 6, id: 'morning'),
      _workout('2026-11-09', 6, id: 'evening'),
    ]);
    int step(String day) => year.stepOf(year.indexOf(day)!);
    expect(step('2026-11-01'), 0);
    expect(step('2026-11-02'), 4);
    expect(step('2026-11-03'), 3);
    expect(step('2026-11-04'), 4);
    expect(step('2026-11-05'), 2);
    expect(step('2026-11-06'), 1);
    expect(step('2026-11-07'), 1);
    expect(step('2026-11-08'), 1);
    expect(step('2026-11-09'), 3);
    expect(year.trainingDays, hasLength(8));
    expect(year.workoutsOn(year.indexOf('2026-11-09')!).map((w) => w.id), [
      'morning',
      'evening',
    ]);
  });

  test('a year of workouts without working sets has the lowest step', () {
    final year = days([_workout('2026-11-02', 0)]);
    expect(year.stepOf(year.trainingDays.single), 1);
  });

  test('the name is the split label without its focus', () {
    expect(ProgressYearWorkout.nameOf('Push · Chest'), 'Push');
    expect(ProgressYearWorkout.nameOf('Push'), 'Push');
    expect(ProgressYearWorkout.nameOf(null), '');
  });
}
