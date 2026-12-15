import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/progress_exercise_history.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations_en.dart';
import 'package:alkion/ui/progress_change.dart';
import 'package:alkion/ui/progress_exercise.dart';
import 'package:alkion/units/unit_format.dart';
import 'package:alkion/units/unit_service.dart';

/// [values] as points one week apart, the first with [first] reps, the rest
/// with [last].
List<ProgressDeltaPoint> _weekly(
  List<double> values, {
  int first = 5,
  int last = 5,
}) => [
  for (var i = 0; i < values.length; i++)
    (
      date: '2026-01-${(1 + 7 * i).toString().padLeft(2, '0')}',
      value: values[i],
      reps: i == 0 ? first : last,
    ),
];

void main() {
  final l = AppLocalizationsEn();
  String f(double v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';

  test('weight change wins when the weight moved', () {
    final c = topSetChange(
      prevWeight: 100,
      prevReps: 6,
      curWeight: 102.5,
      curReps: 4,
    );
    expect(changeLabel(l, c, fmtVal: f), '+2.5');
  });
  test('equal weight reports the rep change', () {
    final c = topSetChange(
      prevWeight: 100,
      prevReps: 6,
      curWeight: 100,
      curReps: 7,
    );
    expect(changeLabel(l, c, fmtVal: f), '+1 rep');
    final d = topSetChange(
      prevWeight: 100,
      prevReps: 8,
      curWeight: 100,
      curReps: 6,
    );
    expect(changeLabel(l, d, fmtVal: f), '−2 reps');
  });
  test('nothing moved reads "same"', () {
    final c = topSetChange(
      prevWeight: 100,
      prevReps: 6,
      curWeight: 100,
      curReps: 6,
    );
    expect(changeLabel(l, c, fmtVal: f), 'same');
    final n = topSetChange(
      prevWeight: 100,
      prevReps: null,
      curWeight: 100,
      curReps: null,
    );
    expect(changeLabel(l, n, fmtVal: f), 'same');
  });
  test('negatives use the real minus sign', () {
    final c = topSetChange(
      prevWeight: 100,
      prevReps: 6,
      curWeight: 97.5,
      curReps: 6,
    );
    expect(changeLabel(l, c, fmtVal: f), '−2.5');
  });

  test('a weight change the formatter rounds away reads "same"', () {
    expect(
      changeLabel(
        l,
        const WeightChange(0.2),
        fmtVal: (v) => v.round().toString(),
      ),
      'same',
    );
  });

  group('trainedAfter', () {
    ProgressSetupHistory setup(String id, {String? date, String? at}) =>
        ProgressSetupHistory(
          selection: CatalogSelectionEvidence(
            exerciseId: 'ex-$id',
            contextId: id,
            contextRevision: 1,
            profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
            displayLabel: 'Synthetic $id',
          ),
          workouts: [if (date != null) (sessionId: 'session-$id', date: date)],
          lastDate: date,
          lastCreatedAt: at,
        );

    test('nothing logged is never the more recent', () {
      final a = setup('a', date: '2026-01-02', at: '2026-01-02T09:00:00Z');
      expect(setup('x').trainedAfter(setup('y')), isFalse);
      expect(setup('x').trainedAfter(a), isFalse);
      expect(a.trainedAfter(setup('x')), isTrue);
    });
    test('the later day wins, then the later session on that day', () {
      final a = setup('a', date: '2026-01-02', at: '2026-01-02T09:00:00Z');
      final b = setup('b', date: '2026-01-03', at: '2026-01-03T08:00:00Z');
      final c = setup('c', date: '2026-01-03', at: '2026-01-03T18:00:00Z');
      expect(b.trainedAfter(a), isTrue);
      expect(a.trainedAfter(b), isFalse);
      expect(c.trainedAfter(b), isTrue);
      expect(b.trainedAfter(c), isFalse);
      expect(b.trainedAfter(b), isFalse);
    });
  });

  test(
    'setup rows count workouts on qualified days only and skip bad bytes',
    () {
      final selection = CatalogSelectionEvidence(
        exerciseId: 'ex-a',
        contextId: 'a',
        contextRevision: 1,
        profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
        displayLabel: 'Synthetic a',
      );
      List<int> bytes(Object json) => utf8.encode(jsonEncode(json));
      final rows = parseProgressSetupRows([
        {
          'kind': 'c',
          'context_id': 'a',
          'execution_bytes': bytes(selection.toJson()),
        },
        {
          'kind': 'c',
          'context_id': 'b',
          'execution_bytes': bytes({'x': 1}),
        },
        {
          'kind': 'w',
          'session_id': 's1',
          'context_id': 'a',
          'date': '2026-01-02',
          'created_at': 't1',
        },
        {
          'kind': 'w',
          'session_id': 's2',
          'context_id': 'a',
          'date': '2026-02-30',
          'created_at': 't9',
        },
        {
          'kind': 'w',
          'session_id': 's3',
          'context_id': 'a',
          'date': 'unknown',
          'created_at': 't9',
        },
        {
          'kind': 'w',
          'session_id': 's4',
          'context_id': 'b',
          'date': '2026-01-05',
          'created_at': 't2',
        },
      ]);
      expect(rows, hasLength(1));
      expect(rows.single.contextId, 'a');
      expect(rows.single.workoutCount, 1);
      expect(rows.single.lastDate, '2026-01-02');
    },
  );

  group('e1RM display', () {
    test('kg keeps one decimal so a sub-kilogram gain shows', () {
      // 100 kg x5 -> 116.67; 100.5 kg x5 -> 117.25.
      final before = progressE1rmKg(100, 5), after = progressE1rmKg(100.5, 5);
      expect(fmtProgressE1rm(before, Unit.kg), '116.7');
      expect(fmtProgressE1rm(after, Unit.kg), '117.3');
      final delta =
          roundProgressE1rm(after, Unit.kg) -
          roundProgressE1rm(before, Unit.kg);
      expect(
        signedChange(delta, (v) => fmtProgressE1rm(v, Unit.kg), l),
        '+0.6',
      );
    });
    test('a whole value drops ".0"; lb reads whole pounds', () {
      expect(fmtProgressE1rm(120, Unit.kg), '120');
      expect(fmtProgressE1rm(119.96, Unit.kg), '120');
      expect(fmtProgressE1rm(257.2, Unit.lb), '257');
      expect(roundProgressE1rm(116.666, Unit.kg), 116.7);
    });
  });

  group('signedChange', () {
    test('a gain is signed with a plus', () {
      expect(signedChange(2.5, f, l), '+2.5');
    });
    test('a loss uses the real minus sign', () {
      expect(signedChange(-3, f, l), '−3');
    });
    test('zero reads "same"', () {
      expect(signedChange(0, f, l), 'same');
    });
    test('a delta the formatter rounds away reads "same"', () {
      expect(signedChange(0.3, (v) => v.round().toString(), l), 'same');
      expect(signedChange(-0.04, fmtBodyweight, l), 'same');
    });
    test('never appends a unit: the unit belongs in its own slot', () {
      expect(signedChange(1200, fmtCount, l), '+1,200');
    });
  });

  group('progressDeltaStat', () {
    ({String value, String? unit}) stat(
      List<double> series, {
      bool reps = false,
      int first = 5,
      int last = 5,
      String unit = 'kg',
    }) => progressDeltaStat(
      l,
      points: _weekly(series, first: first, last: last),
      reps: reps,
      unit: unit,
      fmtVal: f,
    );

    test('a weight change keeps the unit in its slot', () {
      expect(stat([100, 102.5], reps: true), (value: '+2.5', unit: 'kg'));
      expect(stat([100, 97.5]), (value: '−2.5', unit: 'kg'));
    });
    test('a rep change has no weight unit', () {
      expect(stat([100, 100], reps: true, first: 5, last: 6), (
        value: '+1 rep',
        unit: null,
      ));
    });
    test('"same" never carries a unit', () {
      expect(stat([100, 100], reps: true), (value: 'same', unit: null));
      expect(stat([100, 100]), (value: 'same', unit: null));
    });
    test('a weight change that formats as "same" carries no unit either', () {
      expect(
        progressDeltaStat(
          l,
          points: _weekly([100, 100.2]),
          reps: true,
          unit: 'lb',
          fmtVal: (v) => v.round().toString(),
        ),
        (value: 'same', unit: null),
      );
    });
    test('fewer than two points shows a dash with the unit', () {
      expect(stat([100]), (value: '—', unit: 'kg'));
      expect(stat([100], unit: ''), (value: '—', unit: null));
    });

    ({String value, String? unit}) dated(
      List<(String, double)> points, {
      bool reps = false,
    }) => progressDeltaStat(
      l,
      points: [for (final (d, v) in points) (date: d, value: v, reps: 5)],
      reps: reps,
      unit: 'kg',
      fmtVal: f,
    );

    test('the baseline is the earliest point within 84 days of the latest', () {
      // 2025-11-01 is 91 days before 2026-01-31: outside the window. The
      // first-ever point is not the baseline; 2025-11-08 (84 days) is.
      expect(
        dated([('2025-11-01', 50), ('2025-11-08', 90), ('2026-01-31', 100)]),
        (value: '+10', unit: 'kg'),
      );
      expect(
        dated([
          ('2025-11-01', 50),
          ('2025-11-07', 70),
          ('2025-11-20', 95),
          ('2026-01-31', 100),
        ]),
        (value: '+5', unit: 'kg'),
      );
    });

    test('no earlier point in the window shows a dash', () {
      expect(dated([('2025-10-01', 50), ('2026-01-31', 100)]), (
        value: '—',
        unit: 'kg',
      ));
      expect(dated([('2025-10-01', 50), ('2026-01-31', 100)], reps: true), (
        value: '—',
        unit: 'kg',
      ));
    });

    test('points without a qualified day are skipped', () {
      // The undated last point is not the latest; the window is measured
      // from 2026-01-31, and the invalid rollover day never counts.
      expect(
        dated([
          ('2026-01-10', 80),
          ('2026-02-30', 10),
          ('2026-01-31', 100),
          ('', 200),
        ]),
        (value: '+20', unit: 'kg'),
      );
      expect(dated([('2026-01-10', 80), ('', 100)]), (value: '—', unit: 'kg'));
    });

    test('the window follows the data, not the clock', () {
      // Years in the past: still compared within its own 84 days.
      expect(dated([('2019-03-01', 60), ('2019-04-01', 62.5)]), (
        value: '+2.5',
        unit: 'kg',
      ));
    });

    test('a same-day earlier session can be the baseline', () {
      expect(dated([('2026-01-31', 95), ('2026-01-31', 100)]), (
        value: '+5',
        unit: 'kg',
      ));
    });
  });

  // Progress rounds each value to what it shows before subtracting; these
  // pairs read differently from raw subtraction. Pure-function pins: the
  // Progress screen tests pin that the screen feeds them rounded values.
  group('deltas between displayed lb values', () {
    double shown(double kg) =>
        roundLoad(UnitService.fromKg(kg, Unit.lb), Unit.lb);
    String fmtLb(double v) => fmtLoad(v, Unit.lb);
    ({String value, String? unit}) stat(
      double fromKg,
      double toKg, {
      bool reps = false,
    }) => progressDeltaStat(
      l,
      points: _weekly([shown(fromKg), shown(toKg)]),
      reps: reps,
      unit: 'lb',
      fmtVal: fmtLb,
    );

    test('99.75 to 100 kg both show 220 lb and read "same"', () {
      expect((shown(99.75), shown(100)), (220.0, 220.0));
      expect(signedChange(shown(100) - shown(99.75), fmtLb, l), 'same');
      expect(stat(99.75, 100), (value: 'same', unit: null));
      expect(stat(99.75, 100, reps: true), (value: 'same', unit: null));
    });

    test('100 to 100.1 kg show 220 then 221 lb and read "+1"', () {
      expect((shown(100), shown(100.1)), (220.0, 221.0));
      expect(signedChange(shown(100.1) - shown(100), fmtLb, l), '+1');
      expect(stat(100, 100.1), (value: '+1', unit: 'lb'));
      expect(stat(100, 100.1, reps: true), (value: '+1', unit: 'lb'));
    });

    test('a top set from 99.75 kg x6 to 100 kg x8 reads the rep change', () {
      final c = topSetChange(
        prevWeight: shown(99.75),
        prevReps: 6,
        curWeight: shown(100),
        curReps: 8,
      );
      expect(changeLabel(l, c, fmtVal: fmtLb), '+2 reps');
    });
  });
}
