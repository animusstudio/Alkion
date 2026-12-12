// Synthetic dataset generator, not part of the test suite: it runs only when
// MOCK_DATASET_OUT names a fresh output directory.
//
// It writes one pseudorealistic year of training into a disposable profile by
// driving the app's own repositories (catalog selection, day templates, the
// workflow draft and the catalog workout finish, with the recovery snapshot a
// live workout's finish carries), then publishes a manual
// `.alkionbackup` with the app's own backup writer, verifies it as
// restorable, restores it into a second disposable profile and resolves every
// selection's muscle pin there. A JSON mirror of the generated plan is
// written beside it.
//
//   MOCK_DATASET_OUT=/abs/fresh/dir \
//   make -C app test TEST=tool/mock_training_dataset_test.dart
//
// The catalog is the bundled public catalog every build ships
// (`assets/catalog/`), loaded as startup loads it: `loadBundledCatalog` with
// the approved pair. Selections pin its digest and record
// `alkion-muscle-pin/3` pins, so the backup restores on any build that ships
// the same export. The output is synthetic test data; never commit it.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart'
    show catalogResistanceSource;
import 'package:alkion/data/bodyweight_repository.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/finished_session_store.dart' show FinishedSession;
import 'package:alkion/data/models.dart';
import 'package:alkion/data/muscle_target_repository.dart';
import 'package:alkion/data/muscles.dart';
import 'package:alkion/data/progress_exercise_history.dart';
import 'package:alkion/data/progress_repository.dart';
import 'package:alkion/data/session_repository.dart' show SessionRepository;
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/domain/local_action.dart' show OperationDependency;
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/session/active_session_controller.dart'
    show
        BlockState,
        SessionDraft,
        SetState,
        attachCatalogReference,
        authoredRepRangeFor;
import 'package:alkion/settings/settings_service.dart'
    show RepEntry, RirControls;
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/ui/slot_modes.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

const _format = 'alkion-mock-training-year/1';
const _seed = 20261205;
final _first = DateTime.utc(2025, 12, 8); // a Monday
final _last = DateTime.utc(2026, 12, 4); // a Friday

// ── Exercises ────────────────────────────────────────────────────────────────

/// One catalog exercise and the synthetic lifter's starting capacity on it.
/// [e1rm] is in effective kg (added load plus [bwFactor] × bodyweight), per
/// dumbbell for dumbbell work, as a lifter enters it.
class Lift {
  const Lift(
    this.key,
    this.e1rm,
    this.step, {
    this.gain = 0.12,
    this.bwFactor = 0,
    this.addLoad = true,
    this.barbell = false,
  });
  final String key;
  final double e1rm, step, gain, bwFactor;
  final bool addLoad, barbell;
}

// Every key is a variant of the bundled public catalog. It has no flat
// barbell or two-dumbbell bench press, barbell curl or plain dumbbell hammer
// curl, so the year benches on the Smith machine (machine chest press on a
// busy day), presses dumbbells from the floor in the hotel, and curls a cable
// straight bar and alternating hammer curls instead.
const _lifts = [
  Lift('back_squat', 118, 2.5, gain: 0.14, barbell: true),
  Lift('front_squat', 92, 2.5, gain: 0.12, barbell: true),
  Lift('incline_barbell_press', 80, 2.5, gain: 0.11, barbell: true),
  Lift('smith_flat_press', 94, 2.5, gain: 0.11),
  Lift('machine_flat_press', 92, 5, gain: 0.12),
  Lift('incline_dumbbell_press', 33, 2, gain: 0.12),
  Lift('dumbbell_floor_press', 35, 2, gain: 0.12),
  Lift('conventional_deadlift', 152, 2.5, gain: 0.13, barbell: true),
  Lift('barbell_rdl', 118, 2.5, gain: 0.13, barbell: true),
  Lift('dumbbell_rdl', 40, 2, gain: 0.1),
  Lift('barbell_row', 88, 2.5, gain: 0.12, barbell: true),
  Lift('chest_supported_dumbbell_row', 36, 2, gain: 0.12),
  Lift('dumbbell_row', 42, 2, gain: 0.12),
  Lift('seated_dumbbell_press', 28, 2, gain: 0.1),
  Lift('seated_barbell_press', 64, 2.5, gain: 0.1, barbell: true),
  Lift('machine_shoulder_press', 72, 5, gain: 0.12),
  Lift('wide_grip_pulldown', 80, 2.5, gain: 0.12),
  Lift('neutral_pulldown', 84, 2.5, gain: 0.12),
  Lift('machine_pulldown', 88, 5, gain: 0.12),
  Lift('cable_row_triangle', 82, 2.5, gain: 0.12),
  Lift('cable_row_wide', 70, 2.5, gain: 0.12),
  Lift('machine_supported_row', 86, 5, gain: 0.12),
  Lift('pull_up', 104, 2.5, gain: 0.1, bwFactor: 1),
  Lift('parallel_bar_dip', 118, 2.5, gain: 0.1, bwFactor: 1),
  Lift('sled_leg_press', 250, 10, gain: 0.15),
  Lift('hack_squat', 150, 5, gain: 0.14),
  Lift('walking_lunge', 26, 2, gain: 0.12),
  Lift('rear_foot_elevated_split_squat', 24, 2, gain: 0.14),
  Lift('goblet_squat', 40, 2, gain: 0.08),
  Lift('machine_leg_extension', 82, 5, gain: 0.15),
  Lift('seated_leg_curl', 70, 5, gain: 0.14),
  Lift('lying_leg_curl', 60, 5, gain: 0.14),
  Lift('barbell_hip_thrust', 140, 5, gain: 0.18, barbell: true),
  Lift('machine_hip_abduction', 82, 5, gain: 0.15),
  Lift('leg_press_calf_raise', 180, 10, gain: 0.1),
  Lift('seated_machine_calf_raise', 80, 5, gain: 0.1),
  Lift('smith_calf_raise', 140, 5, gain: 0.1),
  Lift('standing_dumbbell_lateral_raise', 14, 1, gain: 0.14),
  Lift('cable_lateral_raise_handle', 10, 1.25, gain: 0.15),
  Lift('machine_lateral_raise', 42, 2.5, gain: 0.15),
  Lift('machine_reverse_fly', 46, 2.5, gain: 0.14),
  Lift('cable_reverse_fly', 15, 1.25, gain: 0.14),
  Lift('cable_fly_mid', 26, 2.5, gain: 0.13),
  Lift('machine_shrug', 120, 5, gain: 0.1),
  Lift('rope_pushdown', 40, 2.5, gain: 0.14),
  Lift('v_bar_pushdown', 46, 2.5, gain: 0.14),
  Lift('ez_skull_crusher', 40, 2.5, gain: 0.12),
  Lift('ez_overhead_extension', 40, 2.5, gain: 0.13),
  Lift('ez_bar_curl', 46, 2.5, gain: 0.12),
  Lift('cable_straight_bar_curl', 46, 2.5, gain: 0.12),
  Lift('incline_dumbbell_curl', 16, 2, gain: 0.12),
  Lift('alternating_dumbbell_hammer_curl', 20, 2, gain: 0.12),
  Lift('standing_dumbbell_curl', 18, 2, gain: 0.12),
  Lift('bayesian_cable_curl', 14, 1.25, gain: 0.14),
  Lift('cable_crunch', 62, 2.5, gain: 0.12),
  Lift('hanging_knee_raise', 36, 2.5, bwFactor: 0.3, addLoad: false),
  Lift('hanging_leg_raise', 46, 2.5, bwFactor: 0.4, addLoad: false),
];
final _liftByKey = {for (final l in _lifts) l.key: l};

/// Occasional on-the-day swaps (equipment busy, joint niggle).
const _substitutes = {
  'smith_flat_press': 'machine_flat_press',
  'back_squat': 'hack_squat',
  'wide_grip_pulldown': 'machine_pulldown',
  'cable_row_triangle': 'machine_supported_row',
  'barbell_row': 'chest_supported_dumbbell_row',
  'incline_barbell_press': 'incline_dumbbell_press',
};

// ── Routines ─────────────────────────────────────────────────────────────────

class S {
  const S(this.key, this.sets, this.lo, this.hi, this.rir, {this.wu = 0});
  final String key;
  final int sets, lo, hi, rir, wu;
}

class Day {
  const Day(this.name, this.focus, this.weekday, this.slots);
  final String name, focus;
  final int weekday;
  final List<S> slots;
}

class Phase {
  const Phase(
    this.name,
    this.start,
    this.end,
    this.days,
    this.schedule, {
    required this.deloadWeeks,
    required this.gainMult,
    this.setups = const {},
  });
  final String name;
  final String start, end; // inclusive calendar days
  final List<Day> days;

  /// ISO weekday → day index, or -1 to rotate through [days].
  final Map<int, int> schedule;
  final Set<int> deloadWeeks; // 1-based weeks inside the phase
  final double gainMult;

  /// Exercise key → setup nickname used for this phase only.
  final Map<String, String> setups;
}

const _phases = [
  Phase(
    'Full body',
    '2025-12-08',
    '2026-02-01',
    [
      Day('Full body A', 'legs, chest, back', 1, [
        S('back_squat', 3, 5, 8, 2, wu: 2),
        S('smith_flat_press', 3, 6, 10, 2, wu: 2),
        S('barbell_row', 3, 8, 12, 2, wu: 1),
        S('standing_dumbbell_lateral_raise', 2, 12, 15, 1),
        S('rope_pushdown', 2, 10, 15, 1),
      ]),
      Day('Full body B', 'hinge, shoulders, lats', 3, [
        S('barbell_rdl', 3, 6, 10, 2, wu: 1),
        S('seated_dumbbell_press', 3, 8, 12, 2, wu: 1),
        S('wide_grip_pulldown', 3, 8, 12, 2),
        S('sled_leg_press', 2, 10, 15, 2, wu: 1),
        S('ez_bar_curl', 2, 10, 12, 1),
        S('hanging_knee_raise', 2, 10, 15, 2),
      ]),
    ],
    {1: -1, 3: -1, 5: -1},
    deloadWeeks: {},
    gainMult: 1.25,
    setups: {'sled_leg_press': 'Old gym'},
  ),
  Phase(
    'Upper / Lower',
    '2026-02-02',
    '2026-04-26',
    [
      Day('Upper A', 'chest, back, arms', 1, [
        S('smith_flat_press', 4, 5, 8, 2, wu: 2),
        S('barbell_row', 4, 6, 10, 2, wu: 1),
        S('seated_dumbbell_press', 3, 8, 12, 2),
        S('wide_grip_pulldown', 3, 8, 12, 2),
        S('standing_dumbbell_lateral_raise', 3, 12, 20, 1),
        S('ez_bar_curl', 3, 8, 12, 1),
        S('rope_pushdown', 3, 10, 15, 1),
      ]),
      Day('Lower A', 'quads, hamstrings, calves', 2, [
        S('back_squat', 4, 5, 8, 2, wu: 3),
        S('barbell_rdl', 3, 6, 10, 2, wu: 1),
        S('sled_leg_press', 3, 10, 15, 2),
        S('seated_leg_curl', 3, 10, 15, 1),
        S('leg_press_calf_raise', 4, 10, 15, 1),
        S('cable_crunch', 3, 10, 15, 1),
      ]),
      Day('Upper B', 'upper chest, lats, delts', 4, [
        S('incline_dumbbell_press', 4, 8, 12, 2, wu: 1),
        S('neutral_pulldown', 4, 8, 12, 2),
        S('cable_row_triangle', 3, 10, 12, 2),
        S('cable_fly_mid', 3, 12, 15, 1),
        S('cable_lateral_raise_handle', 3, 12, 15, 1),
        S('incline_dumbbell_curl', 3, 10, 12, 1),
        S('ez_skull_crusher', 3, 8, 12, 1),
      ]),
      Day('Lower B', 'posterior chain, quads', 5, [
        S('conventional_deadlift', 3, 3, 6, 2, wu: 3),
        S('hack_squat', 3, 8, 12, 2, wu: 1),
        S('walking_lunge', 2, 10, 12, 2),
        S('lying_leg_curl', 3, 10, 12, 1),
        S('seated_machine_calf_raise', 4, 12, 15, 1),
        S('hanging_leg_raise', 3, 8, 12, 2),
      ]),
    ],
    {1: 0, 2: 1, 4: 2, 5: 3},
    deloadWeeks: {6, 12},
    gainMult: 1.15,
  ),
  Phase(
    'Push / Pull / Legs',
    '2026-04-27',
    '2026-08-02',
    [
      Day('Push', 'chest, shoulders, triceps', 1, [
        S('smith_flat_press', 4, 6, 10, 2, wu: 2),
        S('incline_dumbbell_press', 3, 8, 12, 2),
        S('machine_shoulder_press', 3, 8, 12, 2),
        S('cable_fly_mid', 3, 12, 15, 1),
        S('cable_lateral_raise_handle', 4, 12, 20, 1),
        S('rope_pushdown', 3, 10, 15, 1),
        S('ez_overhead_extension', 2, 10, 15, 1),
      ]),
      Day('Pull', 'back, rear delts, biceps', 2, [
        S('pull_up', 4, 5, 10, 2),
        S('barbell_row', 3, 6, 10, 2, wu: 1),
        S('cable_row_wide', 3, 10, 12, 2),
        S('machine_reverse_fly', 3, 12, 20, 1),
        S('ez_bar_curl', 3, 8, 12, 1),
        S('alternating_dumbbell_hammer_curl', 3, 10, 12, 1),
        S('machine_shrug', 2, 10, 15, 1),
      ]),
      Day('Legs', 'quads, glutes, hamstrings', 3, [
        S('back_squat', 4, 6, 10, 2, wu: 3),
        S('barbell_rdl', 3, 8, 10, 2, wu: 1),
        S('barbell_hip_thrust', 3, 8, 12, 2, wu: 1),
        S('machine_leg_extension', 3, 12, 15, 1),
        S('seated_leg_curl', 3, 10, 15, 1),
        S('smith_calf_raise', 4, 10, 15, 1),
        S('cable_crunch', 3, 12, 15, 1),
      ]),
    ],
    {1: 0, 2: 1, 3: 2, 4: 0, 5: 1, 6: 2},
    deloadWeeks: {7, 14},
    gainMult: 0.35, // summer cut
  ),
  Phase(
    'Strength upper / lower',
    '2026-08-24',
    '2026-12-04',
    [
      Day('Lower heavy', 'squat focus', 1, [
        S('back_squat', 5, 3, 5, 2, wu: 4),
        S('barbell_rdl', 3, 5, 8, 2, wu: 1),
        S('sled_leg_press', 3, 8, 10, 2),
        S('seated_leg_curl', 3, 8, 12, 1),
        S('smith_calf_raise', 4, 8, 12, 1),
      ]),
      Day('Upper heavy', 'bench focus', 2, [
        S('smith_flat_press', 5, 3, 5, 2, wu: 3),
        S('pull_up', 4, 4, 6, 2),
        S('seated_barbell_press', 3, 5, 8, 2, wu: 1),
        S('chest_supported_dumbbell_row', 3, 8, 10, 2),
        S('parallel_bar_dip', 3, 6, 10, 2),
        S('cable_straight_bar_curl', 3, 6, 10, 1),
      ]),
      Day('Lower volume', 'deadlift focus', 4, [
        S('conventional_deadlift', 4, 3, 5, 2, wu: 4),
        S('front_squat', 3, 6, 8, 2, wu: 2),
        S('rear_foot_elevated_split_squat', 3, 8, 10, 2),
        S('lying_leg_curl', 3, 10, 12, 1),
        S('machine_hip_abduction', 3, 12, 15, 1),
        S('hanging_leg_raise', 3, 10, 15, 2),
      ]),
      Day('Upper volume', 'hypertrophy', 6, [
        S('incline_barbell_press', 4, 6, 10, 2, wu: 2),
        S('wide_grip_pulldown', 4, 8, 12, 2),
        S('cable_row_triangle', 3, 10, 12, 2),
        S('machine_lateral_raise', 4, 12, 20, 1),
        S('cable_reverse_fly', 3, 15, 20, 1),
        S('bayesian_cable_curl', 3, 10, 15, 1),
        S('v_bar_pushdown', 3, 10, 15, 1),
      ]),
    ],
    {1: 0, 2: 1, 4: 2, 6: 3},
    deloadWeeks: {6, 12},
    gainMult: 0.9,
  ),
];

/// Off-plan dumbbell sessions in a hotel gym during the summer holiday.
const _hotel = [
  S('dumbbell_floor_press', 3, 10, 15, 2),
  S('goblet_squat', 3, 12, 15, 2),
  S('dumbbell_row', 3, 10, 12, 2),
  S('dumbbell_rdl', 3, 10, 12, 2),
  S('neutral_pulldown', 3, 10, 12, 2),
  S('standing_dumbbell_lateral_raise', 3, 15, 20, 1),
  S('standing_dumbbell_curl', 2, 12, 15, 1),
];
const _hotelDates = {'2026-08-10', '2026-08-13', '2026-08-17'};
const _hotelSetup = {'neutral_pulldown': 'Hotel cable stack'};

/// Calendar ranges with no training (inclusive).
const _gaps = [
  ('2025-12-24', '2026-01-01', 'Christmas'),
  ('2026-04-03', '2026-04-06', 'Easter'),
  ('2026-08-03', '2026-08-23', 'Summer holiday'),
  ('2026-10-12', '2026-10-18', 'Flu'),
];

/// Bodyweight trend anchors (kg): lean bulk, cut, holiday, slow gain.
final _bwAnchors = <(DateTime, double)>[
  (DateTime.utc(2025, 12, 8), 80.2),
  (DateTime.utc(2026, 1, 2), 81.3),
  (DateTime.utc(2026, 4, 26), 83.6),
  (DateTime.utc(2026, 8, 2), 78.9),
  (DateTime.utc(2026, 8, 23), 79.9),
  (DateTime.utc(2026, 12, 4), 81.4),
];

const _targets = {
  'chest': 12,
  'back': 14,
  'shoulders': 12,
  'quads': 10,
  'hamstrings': 8,
  'glutes': 6,
  'biceps': 8,
  'triceps': 8,
  'calves': 6,
};

// ── Simulation helpers ───────────────────────────────────────────────────────

String isoDay(DateTime d) => d.toIso8601String().substring(0, 10);
DateTime parseDay(String s) => DateTime.parse('${s}T00:00:00Z');

/// Europe/Rome offset in minutes on [day] (DST 2026-03-29 … 2026-10-24).
int romeOffset(DateTime day) =>
    !day.isBefore(DateTime.utc(2026, 3, 29)) &&
        day.isBefore(DateTime.utc(2026, 10, 25))
    ? 120
    : 60;

String offsetInstant(DateTime localWall, int offsetMinutes) {
  final wall = localWall.toIso8601String().substring(0, 19);
  final h = (offsetMinutes ~/ 60).toString().padLeft(2, '0');
  final m = (offsetMinutes % 60).toString().padLeft(2, '0');
  return '$wall.000+$h:$m';
}

String loadText(double kg) {
  final r = (kg * 100).round() / 100;
  return r == r.roundToDouble()
      ? r.toStringAsFixed(0)
      : r.toString().replaceFirst(RegExp(r'0+$'), '');
}

class LiftState {
  LiftState(this.lift) : e1rm = lift.e1rm, peak = lift.e1rm;
  final Lift lift;
  double e1rm, peak;
  double? load;
  String? range;
  bool hitTop = false, missedLow = false;
  bool trainedThisWeek = false;
  int idleWeeks = 0;
}

class Sim {
  Sim() : rng = Random(_seed);
  final Random rng;
  final states = <String, LiftState>{};

  double gauss(double mean, double sd) {
    final u1 = rng.nextDouble().clamp(1e-12, 1.0), u2 = rng.nextDouble();
    return mean + sd * sqrt(-2 * log(u1)) * cos(2 * pi * u2);
  }

  LiftState state(String key, String? setup) => states.putIfAbsent(
    setup == null ? key : '$key@$setup',
    () => LiftState(_liftByKey[key]!),
  );

  double bodyweightTrend(DateTime day) {
    for (var i = 1; i < _bwAnchors.length; i++) {
      final (b, wb) = _bwAnchors[i];
      if (!day.isAfter(b)) {
        final (a, wa) = _bwAnchors[i - 1];
        final t = day.difference(a).inDays / b.difference(a).inDays;
        return wa + (wb - wa) * t.clamp(0, 1);
      }
    }
    return _bwAnchors.last.$2;
  }

  /// Weekly adaptation: gains on trained lifts, slow detraining otherwise.
  void weekly(double gainMult) {
    for (final s in states.values) {
      if (s.trainedThisWeek) {
        // Diminishing returns: full rate at the start, ~15% by +35%.
        final headroom = ((1.35 - s.e1rm / s.lift.e1rm) / 0.35).clamp(
          0.15,
          1.0,
        );
        s.e1rm *=
            1 + s.lift.gain * 1.5 / 52 * gainMult * headroom * gauss(1, 0.35);
        if (s.e1rm < s.peak * 0.97) s.e1rm *= 1.012; // regaining is quicker
        s.idleWeeks = 0;
      } else if (++s.idleWeeks >= 2) {
        s.e1rm *= 0.988;
      }
      s.peak = max(s.peak, s.e1rm);
      s.trainedThisWeek = false;
    }
  }
}

/// One generated set, in workout order.
class GenSet {
  GenSet(this.load, this.reps, this.rir, this.warmup);
  final double load;
  final int reps;
  final int? rir;
  final bool warmup;
}

class GenBlock {
  GenBlock(this.key, this.setup, this.slot, this.sets, {this.substituted});
  final String key;
  final String? setup;
  final S slot;
  final List<GenSet> sets;
  final String? substituted;
}

double roundTo(double v, double step) => (v / step).round() * step;

/// Generates one exercise's warm-ups and working sets.
GenBlock simulateBlock(
  Sim sim,
  S slot,
  String key,
  String? setup, {
  required double bodyweight,
  required double readiness,
  required bool deload,
  required bool logRir,
  String? substituted,
}) {
  final s = sim.state(key, setup), lift = s.lift;
  double eff(double load) => load + lift.bwFactor * bodyweight;
  final today = s.e1rm * readiness;
  final targetRir = deload ? min(slot.rir + 2, 5) : slot.rir;
  final sets = deload ? max(1, (slot.sets * 0.6).round()) : slot.sets;
  final range = '${slot.lo}-${slot.hi}';
  final minLoad = lift.bwFactor > 0 ? 0.0 : lift.step;

  double pick(double reps) {
    final raw =
        today / (1 + (reps + targetRir) / 30) - lift.bwFactor * bodyweight;
    if (!lift.addLoad) return 0;
    return max(minLoad, roundTo(raw, lift.step));
  }

  double repsAt(double load) => (today / eff(load) - 1) * 30 - targetRir;

  var load = s.load == null || s.range != range
      ? pick((slot.lo + slot.hi) / 2)
      : (!lift.addLoad
            ? 0.0
            : s.hitTop
            ? s.load! + lift.step
            : s.missedLow
            ? max(minLoad, s.load! - lift.step)
            : s.load!);
  if (lift.addLoad) {
    if (repsAt(load) < slot.lo - 1) load = pick((slot.lo + slot.hi) / 2);
    if (repsAt(load) > slot.hi + 3) load = pick(slot.hi.toDouble());
  }
  if (deload && lift.addLoad) {
    load = max(minLoad, roundTo(load * 0.85, lift.step));
  }

  final out = <GenSet>[];
  if (slot.wu > 0 && load > 0) {
    const ramp = [(0.4, 10), (0.6, 6), (0.75, 4), (0.85, 2)];
    for (final (f, r) in ramp.sublist(ramp.length - slot.wu)) {
      var w = roundTo(load * f, lift.step);
      if (lift.barbell) w = max(20, w);
      if (w >= load) continue;
      out.add(GenSet(w, r, null, true));
    }
  }
  final working = <int>[];
  for (var i = 0; i < sets; i++) {
    // ~1 rep lost per set at moderate effort.
    final capacity = (today * (1 - 0.012 * i) / eff(load) - 1) * 30;
    final lastSet = i == sets - 1;
    final rir = targetRir - (lastSet && sim.rng.nextDouble() < 0.4 ? 1 : 0);
    var reps = (capacity - rir + sim.gauss(0, 0.6)).round();
    final cap = slot.hi + (sim.rng.nextDouble() < 0.15 ? 1 : 0);
    if (reps > cap) reps = deload ? slot.hi : cap;
    // A lifter reaches the planned minimum whenever they can, spending RIR.
    // Short of it, they grind to failure rather than stop with reps left.
    if (capacity >= slot.lo) {
      reps = max(reps, slot.lo);
    } else if (!deload) {
      reps = capacity.floor();
    }
    reps = max(1, min(reps, capacity.floor()));
    final actualRir = (capacity - reps).round().clamp(0, 5);
    working.add(reps);
    out.add(GenSet(load, reps, logRir ? actualRir : null, false));
  }
  if (!deload && substituted == null) {
    final mean = working.reduce((a, b) => a + b) / working.length;
    s
      ..load = load
      ..range = range
      ..hitTop = working.first >= slot.hi && mean >= slot.hi - 1
      ..missedLow = mean < slot.lo - 1;
  }
  s.trainedThisWeek = true;
  return GenBlock(key, setup, slot, out, substituted: substituted);
}

// ── Generator ────────────────────────────────────────────────────────────────

void main() {
  // The asset read of loadBundledCatalog needs the binding.
  TestWidgetsFlutterBinding.ensureInitialized();
  final out = Platform.environment['MOCK_DATASET_OUT'];
  test(
    'generate one synthetic training year as a restorable backup',
    () async {
      final outDir = Directory(out!);
      if (outDir.existsSync() && outDir.listSync().isNotEmpty) {
        fail('MOCK_DATASET_OUT must be a fresh empty directory: $out');
      }
      outDir.createSync(recursive: true);
      await _generate(outDir);
    },
    skip: out == null ? 'set MOCK_DATASET_OUT to generate' : false,
    timeout: const Timeout(Duration(minutes: 30)),
  );
}

final _uuid = const Uuid();
String _id(String key) =>
    _uuid.v5(Namespace.url.value, 'alkion-mock-training-year:$_seed:$key');

/// The load convention CatalogRuntimeState.materialize pairs with a derived
/// resistance [source], restated because the app writes it inline beside its
/// catalogResistanceSource call. The generator checks every stored setup's
/// resistance against the app's function; the convention check below only
/// confirms this restatement was applied.
String _loadConvention(String source) =>
    source == 'external' ? 'reported_mass' : 'unknown';

Future<void> _generate(Directory outDir) async {
  // Exactly the startup load: every bundled asset, verified off the UI
  // isolate against the approved pair. A refusal fails the run.
  final input = await loadBundledCatalog(approval: approvedPublicCatalog);
  final bundle = input.bundle;
  if (bundle == null) fail('the bundled public catalog did not load');
  final manifest =
      jsonDecode(File('${publicCatalogAssets}manifest.json').readAsStringSync())
          as Map<String, dynamic>;
  final listed = {
    for (final row in manifest['files'] as List)
      (row as Map)['path'] as String: row['sha256'] as String,
  };
  expect(bundle.isPublic, isTrue);
  expect(bundle.digest, listed['catalog.json']);
  expect(bundle.catalogRevision, manifest['catalog_revision']);
  final catalog = <String, Object?>{
    'source': 'bundled public catalog (app/assets/catalog)',
    'export_digest': approvedPublicCatalog.exportDigest,
    'manifest_sha256': approvedPublicCatalog.manifestSha256,
    'catalog_revision': bundle.catalogRevision,
    'catalog_json_sha256': bundle.digest,
    'muscles_json_sha256': listed['muscles.json'],
    'muscle_pin_schema': catalogMusclePinSchema,
  };
  final variantByKey = {for (final v in bundle.variants.values) v.key: v};
  for (final key in _liftByKey.keys) {
    if (variantByKey[key]?.measurementProfileKey != 'load_reps') {
      fail('catalog has no load_reps variant "$key"');
    }
  }

  final work = Directory('${outDir.path}/.work')..createSync();
  final identity = await AlkionProfile.open(
    supportRoot: Directory('${work.path}/support/dev.animusstudio.alkion.dev'),
  );
  final db = await LocalStore.open(
    profile: identity,
    expectedProfileId: identity.profileId,
    schema: remoteRecoverySchemaRegistry(),
  );
  try {
    await _populate(db, bundle, variantByKey, outDir, catalog);
    final pins = await _checkMusclePins(db, bundle);
    final receipt = await createBackup(db, outDir);
    final verified = await verifyBackupFile(
      File(receipt.path),
      schema: db.schema,
      restorableOnly: true,
    );
    // Restore the backup into a second, empty disposable support root, as
    // Restore backup on a fresh install does, and resolve every selection's
    // pin from the restored store alone.
    final restoreRoot = Directory(
      '${work.path}/restored/dev.animusstudio.alkion.dev',
    );
    // The support folder's parent exists on a device; the restore prepares
    // beside the support root.
    restoreRoot.parent.createSync();
    final restoreWork = Directory('${work.path}/restore-work')..createSync();
    await RestoreService(
      restoreRoot,
      workDirectory: restoreWork,
    ).restore(File(receipt.path));
    final restoredProfile = (await AlkionProfile.existing(
      supportRoot: restoreRoot,
    ))!;
    expect(restoredProfile.profileId, verified.profileId);
    final restored = await LocalStore.open(
      profile: restoredProfile,
      expectedProfileId: restoredProfile.profileId,
      schema: remoteRecoverySchemaRegistry(),
    );
    final Map<String, Object?> restoredPins;
    try {
      restoredPins = await _checkMusclePins(restored, bundle);
    } finally {
      await restored.close();
    }
    expect(restoredPins, pins);
    final summary = File('${outDir.path}/mock-training-year.summary.json');
    final s = jsonDecode(await summary.readAsString()) as Map<String, Object?>;
    s['muscle_pins'] = pins;
    s['backup'] = {
      'file': receipt.path.split('/').last,
      'backup_id': receipt.path
          .split('/')
          .last
          .replaceFirst(RegExp(r'\.alkionbackup$'), ''),
      'profile_id': verified.profileId,
      'created_at': verified.createdAt,
      'schema_user_version': verified.userVersion,
      'container_sha256': verified.containerSha256,
      'container_bytes': File(receipt.path).lengthSync(),
      'restorable_in_app': true,
      'restored_and_pins_resolved': true,
    };
    await summary.writeAsString(const JsonEncoder.withIndent('  ').convert(s));
    // ignore: avoid_print
    print('backup: ${receipt.path}');
    await _writeStorageReport(
      db,
      outDir,
      snapshotBytes: verified.databaseBytes.length,
      containerBytes: File(receipt.path).lengthSync(),
    );
  } finally {
    await db.close();
    await work.delete(recursive: true);
  }
}

/// Every stored selection in [db] binds the shipped `catalog.json` bytes and
/// a version 3 muscle pin (shared parts in `catalog_pins`) that resolves, from
/// the store alone, to the profile [bundle] builds for its variant, and the
/// current assessment of [bundle] accepts it. Returns the pin counts.
Future<Map<String, Object?>> _checkMusclePins(
  LocalStore db,
  CatalogBundle bundle,
) async {
  final setups = await ProgressExerciseHistory.local(
    db,
  ).watchSetups().first.timeout(const Duration(seconds: 30));
  final selections = [for (final s in setups) s.selection];
  expect(selections, isNotEmpty);
  final repo = CatalogExecutionRepository.local(db);
  final recorded = await repo.resolveMuscles(selections);
  final current = await repo.resolveMuscles(
    selections,
    currentBundle: bundle,
    currentAssessment: true,
  );
  final coverage = <String, int>{};
  for (final selection in selections) {
    final expected = bundle.muscleProfileFor(selection.variantId!)!;
    expect(selection.bundleDigest, bundle.digest);
    expect(selection.musclePinNamespace, catalogMusclePinNamespace);
    expect(
      selection.musclePinDigest,
      sha256.convert(localBytes(expected.toJson())).toString(),
    );
    final pin = recorded[selection.muscleResolutionKey]!;
    expect(pin.available, isTrue, reason: pin.reason);
    expect(pin.profile!.version, 3);
    expect(pin.profile!.toJson(), expected.toJson());
    final now = current[selection.muscleResolutionKey]!;
    expect(now.reason, isNull);
    expect(now.available, isTrue);
    await db.readTransaction((tx) => validateCatalogSelection(tx, selection));
    coverage[expected.coverage] = (coverage[expected.coverage] ?? 0) + 1;
  }
  final rows = await db.getAll(
    'SELECT namespace, schema_version, COUNT(*) AS n FROM catalog_pins '
    'GROUP BY namespace, schema_version ORDER BY namespace, schema_version',
  );
  final byNamespace = <String, Map<String, int>>{
    for (final row in rows) row['namespace'] as String: {},
  };
  for (final row in rows) {
    byNamespace[row['namespace']]![row['schema_version'] as String] =
        row['n'] as int;
  }
  expect(byNamespace[catalogMusclePinNamespace], {
    catalogMusclePinSchema: {
      for (final s in selections) s.musclePinDigest,
    }.length,
  });
  expect(byNamespace[catalogMuscleSharedNamespace]?.keys, [
    catalogMuscleSharedSchema,
  ]);
  return {
    'selections': selections.length,
    'distinct_pins': {for (final s in selections) s.musclePinDigest}.length,
    'coverage_by_selection': coverage,
    'catalog_pins': byNamespace,
  };
}

bool _fixedWidth(String type) =>
    type.contains('INT') ||
    const {'REAL', 'NUMERIC', 'BOOLEAN', 'FLOAT', 'DOUBLE'}.contains(type);

/// Byte accounting of the generated store, for the storage-footprint plan.
/// Tables and columns come from sqlite_master/pragma_table_info; lengths are
/// stored bytes (BLOB length, TEXT as UTF-8 bytes). INTEGER/REAL columns are
/// fixed-width and omitted. Written to storage-report.json in [outDir].
Future<void> _writeStorageReport(
  LocalStore db,
  Directory outDir, {
  required int snapshotBytes,
  required int containerBytes,
}) async {
  int n(Object? v) => (v as num?)?.toInt() ?? 0;
  final tables = <String, Object?>{};
  final names = [
    for (final r in await db.getAll(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name NOT LIKE 'sqlite_%' ORDER BY name",
    ))
      r['name'] as String,
  ];
  for (final t in names) {
    final cols = await db.getAll(
      'SELECT name, type FROM pragma_table_info(?) ORDER BY cid',
      [t],
    );
    final sized = [
      for (final c in cols)
        if (!_fixedWidth((c['type'] as String).toUpperCase()))
          c['name'] as String,
    ];
    final sums = sized.isEmpty
        ? ''
        : ', ${[for (var i = 0; i < sized.length; i++) 'SUM(length(CAST("${sized[i]}" AS BLOB))) AS c$i'].join(', ')}';
    final row = await db.get('SELECT COUNT(*) AS n$sums FROM "$t"');
    final columns = <String, int>{
      for (var i = 0; i < sized.length; i++) sized[i]: n(row['c$i']),
    };
    tables[t] = {
      'rows': n(row['n']),
      'total_bytes': columns.values.fold<int>(0, (a, b) => a + b),
      'column_bytes': columns,
    };
  }
  Future<List<Map<String, Object?>>> grouped(String sql) async => [
    for (final r in await db.getAll(sql))
      {for (final e in r.entries) e.key: e.value},
  ];
  final pages = await db.get(
    'SELECT p.page_count, s.page_size, f.freelist_count FROM pragma_page_count() p, '
    'pragma_page_size() s, pragma_freelist_count() f',
  );
  final counted = tables.values.fold<int>(
    0,
    (a, t) => a + ((t! as Map)['total_bytes'] as int),
  );
  // Storage footprint D5: the share public catalog bundle A-T1b replaces,
  // the muscle pins and the definition inputs that carry them inline.
  final d5 = await db.get(
    "SELECT (SELECT COALESCE(SUM(length(raw_bytes)+length(ancestry_bytes)),0) "
    "FROM catalog_pins WHERE namespace='alkion.exercise-catalog:muscle') "
    'AS muscle_pins, (SELECT COALESCE(SUM(length(input_bytes)),0) '
    "FROM operations WHERE action='catalogDefinitionCreate') "
    'AS definition_inputs',
  );
  final d5Bytes = n(d5['muscle_pins']) + n(d5['definition_inputs']);
  final report = <String, Object?>{
    'seed': _seed,
    // Uncompressed SQLite snapshot inside the backup, whatever the container.
    'snapshot_bytes': snapshotBytes,
    'backup_container_bytes': containerBytes,
    'page_count': n(pages['page_count']),
    'page_size': n(pages['page_size']),
    'freelist_count': n(pages['freelist_count']),
    // Integer columns, indexes and page overhead.
    'unaccounted_bytes': snapshotBytes - counted,
    'd5_share': {
      'muscle_pin_bytes': n(d5['muscle_pins']),
      'definition_input_bytes': n(d5['definition_inputs']),
      'total_bytes': d5Bytes,
      // Stored bytes left out; page overhead stays in, so it is an estimate.
      'snapshot_bytes_without': snapshotBytes - d5Bytes,
    },
    'tables': tables,
    'operations_by_kind': await grouped(
      'SELECT family, target_kind, action, COUNT(*) AS rows, '
      'SUM(length(input_bytes)) AS input_bytes, '
      'SUM(length(result_bytes)) AS result_bytes '
      'FROM operations GROUP BY family, target_kind, action '
      'ORDER BY input_bytes DESC',
    ),
    'record_revisions_by_kind': await grouped(
      'SELECT kind, COUNT(*) AS rows, '
      'SUM(length(payload_bytes)) AS payload_bytes '
      'FROM record_revisions GROUP BY kind ORDER BY payload_bytes DESC',
    ),
    'catalog_pins_by_namespace': await grouped(
      'SELECT namespace, COUNT(*) AS rows, '
      'SUM(length(raw_bytes)) AS raw_bytes, '
      'SUM(length(ancestry_bytes)) AS ancestry_bytes '
      'FROM catalog_pins GROUP BY namespace ORDER BY raw_bytes DESC',
    ),
  };
  await File(
    '${outDir.path}/storage-report.json',
  ).writeAsString(const JsonEncoder.withIndent('  ').convert(report));

  String mb(int b) => (b / 1048576).toStringAsFixed(2).padLeft(8);
  final top = <(int, String)>[
    for (final e in tables.entries)
      for (final c
          in ((e.value as Map)['column_bytes'] as Map<String, int>).entries)
        (c.value, '${e.key}.${c.key}'),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  final lines = <String>[
    'storage report (MiB)',
    '  snapshot ${mb(snapshotBytes)}   container ${mb(containerBytes)}',
    '  D5 share ${mb(d5Bytes)}   snapshot without ${mb(snapshotBytes - d5Bytes)}',
    '  table                              rows   MiB',
    for (final e in tables.entries)
      '  ${e.key.padRight(32)} ${'${(e.value as Map)['rows']}'.padLeft(7)} '
          '${mb((e.value as Map)['total_bytes'] as int)}',
    '  top columns',
    for (final c in top.take(12)) '  ${c.$2.padRight(40)} ${mb(c.$1)}',
  ];
  // ignore: avoid_print
  print(lines.join('\n'));
}

Future<void> _populate(
  LocalStore db,
  CatalogBundle bundle,
  Map<String, CatalogVariant> variantByKey,
  Directory outDir,
  Map<String, Object?> catalog,
) async {
  final sim = Sim();
  final executions = CatalogExecutionRepository.local(db);
  final days = DayTemplateRepository.local(db);
  final workouts = WorkoutRepository.local(db);
  final sessions = SessionRepository.local(db);
  final bodyweights = BodyweightRepository.local(db);

  // Exercise selections, plus named setups.
  final owned = <String, CatalogOwnedSelection>{};
  final deps = <String, List<OperationDependency>>{};
  Future<CatalogOwnedSelection> select(String key, String? setup) async {
    final cacheKey = setup == null ? key : '$key@$setup';
    final hit = owned[cacheKey];
    if (hit != null) return hit;
    final variant = variantByKey[key]!;
    // The resistance the app's catalog picker derives for this variant
    // (CatalogRuntimeState.materialize). A named setup copies it from the
    // standard selection (prepareNewContext).
    final source = catalogResistanceSource(variant);
    final standard =
        owned[key] ??
        await executions.commitPrepared(
          await executions.prepareSelection(
            bundle: bundle,
            variantId: variant.id,
            displayLabel: variant.names['en']!,
            labelPolicy: CatalogIndex.labelPolicy,
            resistanceSource: source,
            loadConvention: _loadConvention(source),
          ),
        );
    owned[key] = standard;
    if (setup == null) return standard;
    final added = await executions.commitPrepared(
      executions.prepareNewContext(
        standard.selection,
        contextId: _id('setup:$key:$setup'),
        nickname: setup,
      ),
    );
    return owned[cacheKey] = CatalogOwnedSelection(
      exercise: standard.exercise,
      selection: added.selection,
      dependencies: added.dependencies,
    );
  }

  Future<List<OperationDependency>> depsFor(
    CatalogSelectionEvidence selection,
  ) async => deps[selection.contextId] ??= await executions
      .dependenciesForSelection(selection);

  // Weekly volume targets.
  final targets = MuscleTargetRepository.local(db);
  for (final MapEntry(key: muscle, value: sets) in _targets.entries) {
    if (!isTargetMuscle(muscle)) continue;
    await targets.commitPrepared(
      targets.prepareTarget(muscle: muscle, sets: sets),
    );
  }

  final json = <String, Object?>{
    'format': _format,
    'seed': _seed,
    'synthetic': true,
    'note':
        'Synthetic test data only. Generated through the app repositories '
        'against the bundled public catalog.',
    'catalog': catalog,
    'range': {'first': isoDay(_first), 'last': isoDay(_last)},
    'targets': _targets,
    'gaps': [
      for (final (a, b, why) in _gaps) {'from': a, 'to': b, 'reason': why},
    ],
  };
  final phasesJson = <Map<String, Object?>>[];
  final sessionsJson = <Map<String, Object?>>[];
  final bodyweightJson = <Map<String, Object?>>[];

  // Active templates of the current phase: day index → (id, slots).
  var phaseIndex = -1;
  var activeDays = <(String, DayTemplate)>[];
  var rotation = 0;
  var sessionNo = 0;
  String? pendingMakeup; // a skipped fixed-split day moved to tomorrow
  var readinessPenalty = 1.0;

  bool inGap(DateTime d) => _gaps.any(
    (g) => !d.isBefore(parseDay(g.$1)) && !d.isAfter(parseDay(g.$2)),
  );

  Future<void> startPhase(int index) async {
    // Archive the previous routine: its days stay, inactive.
    for (final (id, _) in activeDays) {
      final day = (await days.byId(id))!;
      await days.commitPrepared(
        days.prepareSetActive(id, day.localRevision!, false),
      );
    }
    final phase = _phases[index];
    activeDays = [];
    for (final day in phase.days) {
      final slots = <SlotDraft>[];
      final dependencies = <String, OperationDependency>{};
      for (final slot in day.slots) {
        final o = await select(slot.key, phase.setups[slot.key]);
        final draft =
            newSlotDefaults(
                exercise: o.exercise,
                repEntry: slot.lo == slot.hi ? RepEntry.fixed : RepEntry.range,
                rirControls: RirControls.show,
                selection: o.selection,
              )
              ..workSets = slot.sets
              ..warmupSets = slot.wu;
        applyReps(draft, slot.lo, slot.hi);
        applyRir(draft, slot.rir);
        slots.add(draft);
        for (final d in await depsFor(o.selection)) {
          dependencies[d.operationId] = d;
        }
      }
      final intent = days.prepareDay(
        DayDraft(
          name: day.name,
          focus: day.focus,
          weekday: day.weekday,
          slots: slots,
        ),
        dependencies: dependencies.values.toList(),
      );
      await days.commitPrepared(intent);
      final id = intent.action.target.id;
      activeDays.add((id, (await days.byId(id))!));
    }
    rotation = 0;
    phasesJson.add({
      'name': phase.name,
      'from': phase.start,
      'to': phase.end,
      'deload_weeks': phase.deloadWeeks.toList()..sort(),
      'templates': [
        for (final (i, day) in phase.days.indexed)
          {
            'id': activeDays[i].$1,
            'name': day.name,
            'focus': day.focus,
            'weekday': day.weekday,
            'slots': [
              for (final s in day.slots)
                {
                  'exercise': s.key,
                  'setup': phase.setups[s.key],
                  'sets': s.sets,
                  'reps': '${s.lo}-${s.hi}',
                  'rir': s.rir,
                  'warmups': s.wu,
                },
            ],
          },
      ],
      'archived_after': index < _phases.length - 1,
    });
  }

  Future<void> finishSession({
    required DateTime day,
    required List<GenBlock> blocks,
    required String? templateId,
    required DayTemplate? template,
    required String? splitLabel,
    required bool deload,
  }) async {
    sessionNo++;
    final sessionId = _id('session:$sessionNo');
    final dateIso = isoDay(day);
    final saturday = day.weekday >= DateTime.saturday;
    final startMin = saturday
        ? 9 * 60 + 30 + sim.rng.nextInt(120)
        : 17 * 60 + 20 + sim.rng.nextInt(150);
    final setCount = blocks.fold<int>(0, (n, b) => n + b.sets.length);
    final warmups = blocks.fold<int>(
      0,
      (n, b) => n + b.sets.where((s) => s.warmup).length,
    );
    final durationMin =
        (6 + (setCount - warmups) * 2.7 + warmups * 1.1 + sim.gauss(0, 4))
            .round()
            .clamp(20, 140);
    final start = day.add(Duration(minutes: startMin));
    final finish = start.add(Duration(minutes: durationMin));
    final offset = romeOffset(day);

    // Workflow draft, as a live workout leaves it before Finish.
    final draftState = await db.readTransaction(
      (tx) => tx.localState(LocalStateKind.draft, WorkoutRepository.activeKey),
    );
    final draftRevision = await commitWorkflowState(
      db,
      PreparedWorkflowState(
        db,
        {'draftId': sessionId},
        {'draftId': sessionId, 'restStart': null, 'restTotal': 0},
        draftState?['revision'] as int? ?? 0,
      ),
    );

    final sets = <SetWrite>[];
    final dependencies = <String, OperationDependency>{};
    final blocksJson = <Map<String, Object?>>[];
    var setNumber = 1;
    final draftBlocks = <BlockState>[];
    for (final (bi, block) in blocks.indexed) {
      final o = await select(block.key, block.setup);
      final blockDependencies = await depsFor(o.selection);
      for (final d in blockDependencies) {
        dependencies[d.operationId] = d;
      }
      final blockId = _id('block:$sessionNo:$bi');
      Slot? origin;
      if (template != null && block.substituted == null) {
        origin = template.slots
            .where((s) => s.catalog?.contextId == o.selection.contextId)
            .firstOrNull;
      }
      // The block as the live workout opens it: from its day slot
      // (buildFromTemplate), or as an added exercise (addCatalogBlock) for a
      // swap or an off-plan session, with the exact-context reference read
      // before this finish.
      final slot = origin ?? Slot(exerciseId: o.exercise.id, position: bi);
      final reference = await sessions.catalogLoadReference(
        o.selection,
        includeLastSets: true,
      );
      final warmupStates = <SetState>[];
      final workingStates = <SetState>[];
      final setsJson = <Map<String, Object?>>[];
      for (final (si, g) in block.sets.indexed) {
        final load = loadText(g.load);
        final setId = _id('set:$sessionNo:$bi:$si');
        final evidence = CatalogSetEvidence(
          selection: o.selection,
          metrics: {
            'reported_load': CatalogMetricEvidence.fromInput(
              load,
              metric: 'reported_load',
              unit: 'kg',
            ),
            'repetitions': CatalogMetricEvidence.fromInput(
              '${g.reps}',
              metric: 'repetitions',
              unit: 'count',
            ),
          },
        );
        sets.add(
          SetWrite(
            id: setId,
            exerciseId: o.selection.exerciseId,
            setNumber: setNumber++,
            weightKg: null,
            reps: 0,
            rir: g.warmup ? null : g.rir,
            isWarmup: g.warmup,
            catalog: evidence,
            blockId: blockId,
            originSlotId: origin?.id,
            originSlotRevision: origin?.localRevision,
          ),
        );
        // A fresh catalog set (buildCatalogBlock), its values entered
        // (updateCatalogMetric), logged, and its RIR picked from the prompt
        // (setRirFromPrompt).
        final state = SetState(
          id: setId,
          weightKg: 0,
          reps: 0,
          rir: null,
          isWarmup: g.warmup,
          done: true,
          catalog: evidence,
          catalogTouched: true,
        )..weightUnavailable = true;
        if (!g.warmup && g.rir != null) state.rir = g.rir;
        (g.warmup ? warmupStates : workingStates).add(state);
        setsJson.add({
          'warmup': g.warmup,
          'load_kg': load,
          'reps': g.reps,
          'rir': g.rir,
        });
      }
      final draftBlock = BlockState(
        blockId: blockId,
        exercise: o.exercise,
        resolved: resolveSlot(slot, o.exercise),
        originSlotId: origin?.id,
        originSlotRevision: origin?.localRevision,
        catalogSelection: o.selection,
        targetRepRange: authoredRepRangeFor(slot, o.exercise),
        warmupSets: warmupStates,
        workingSets: workingStates,
        // Logging a block's last set collapses it, except the workout's last.
        expanded: bi == blocks.length - 1,
      );
      attachCatalogReference(draftBlock, o.selection, reference);
      draftBlock.catalogDependencies.addAll(blockDependencies);
      draftBlocks.add(draftBlock);
      blocksJson.add({
        'exercise': block.key,
        'name': variantByKey[block.key]!.names['en'],
        'setup': block.setup,
        if (block.substituted != null) 'substituted_for': block.substituted,
        'sets': setsJson,
      });
    }

    // The finish's recovery snapshot, as ActiveSessionController.prepareFinish
    // builds it from the controller's snapshot() of the draft: the finished
    // session with its draft in the recovery form, beside the selections that
    // form names by digest.
    DateTime wall(DateTime t) =>
        DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);
    final name = template?.name ?? splitLabel!;
    final focus = template?.focus ?? '';
    expect(focus.isEmpty ? name : '$name · $focus', splitLabel);
    final draft = SessionDraft.fromJson(
      SessionDraft(
        templateId: templateId,
        name: name,
        focus: focus,
        startedAt: wall(start),
        blocks: draftBlocks,
        identity: sessionId,
      ).toJson(),
    );
    expect(draft.draftId, sessionId);
    final recovery = FinishedSession(
      sessionId: sessionId,
      sessionDate: dateIso,
      finishedAt: wall(finish),
      elapsedSeconds: durationMin * 60,
      draft: draft,
    ).toJson()..['draft'] = draft.toRecoveryJson();

    await workouts.commitPrepared(
      workouts.prepareFinish(
        write: SessionWrite(
          id: sessionId,
          dateIso: dateIso,
          dayTemplateId: templateId,
          splitLabel: splitLabel,
          durationMin: durationMin,
          sets: sets,
        ),
        baseRevision: 0,
        setBases: const {},
        recovery: recovery,
        recoverySelections: draft.recoverySelections.values,
        draftRevision: draftRevision,
        draftId: sessionId,
        finishTimeEvidence: {
          'format': 'alkion-native-finish-time/1',
          'finished_at': offsetInstant(finish, offset),
          'offset_minutes': offset,
          'timezone': offset == 120 ? 'CEST' : 'CET',
          'elapsed_seconds': durationMin * 60,
        },
        dependencies: dependencies.values.toList(),
      ),
    );
    sessionsJson.add({
      'id': sessionId,
      'date': dateIso,
      'started_at': offsetInstant(start, offset),
      'finished_at': offsetInstant(finish, offset),
      'duration_min': durationMin,
      'template_id': templateId,
      'split_label': splitLabel,
      'deload': deload,
      'exercises': blocksJson,
    });
  }

  for (
    var day = _first;
    !day.isAfter(_last);
    day = day.add(const Duration(days: 1))
  ) {
    final dateIso = isoDay(day);
    if (day.weekday == DateTime.monday) {
      if (day != _first) {
        sim.weekly(phaseIndex >= 0 ? _phases[phaseIndex].gainMult : 1);
      }
    }
    final next = phaseIndex + 1;
    if (next < _phases.length && dateIso == _phases[next].start) {
      phaseIndex = next;
      await startPhase(phaseIndex);
    }

    // Morning bodyweight, most days; skipped while away.
    final away =
        dateIso.compareTo('2026-08-03') >= 0 &&
        dateIso.compareTo('2026-08-23') <= 0;
    if (!away && sim.rng.nextDouble() < (day.weekday == 1 ? 0.9 : 0.6)) {
      final water = day.weekday == DateTime.monday ? 0.35 : 0.0;
      final kg =
          ((sim.bodyweightTrend(day) + water + sim.gauss(0, 0.35)) * 10)
              .round() /
          10;
      await bodyweights.logBodyweight(dateIso: dateIso, kg: kg);
      bodyweightJson.add({'date': dateIso, 'kg': kg});
    }

    final bodyweight = sim.bodyweightTrend(day);
    if (_hotelDates.contains(dateIso)) {
      final blocks = [
        for (final s in _hotel)
          simulateBlock(
            sim,
            s,
            s.key,
            _hotelSetup[s.key],
            bodyweight: bodyweight,
            readiness: sim.gauss(0.97, 0.02),
            deload: false,
            logRir: sim.rng.nextDouble() > 0.4,
          ),
      ];
      await finishSession(
        day: day,
        blocks: blocks,
        templateId: null,
        template: null,
        splitLabel: 'Hotel gym',
        deload: false,
      );
      continue;
    }
    if (inGap(day)) {
      if (_gaps.any((g) => g.$3 == 'Flu' && dateIso == g.$2)) {
        readinessPenalty = 0.93;
      }
      pendingMakeup = null;
      continue;
    }
    final phase = _phases[phaseIndex];
    if (day.isAfter(parseDay(phase.end))) continue;

    int? dayIndex = phase.schedule[day.weekday];
    if (dayIndex == null && pendingMakeup != null) {
      dayIndex = int.parse(pendingMakeup);
    }
    pendingMakeup = null;
    if (dayIndex == null) continue;
    final rotating = dayIndex == -1;
    if (rotating) dayIndex = rotation % phase.days.length;

    // Life happens: some planned sessions are missed (more on a 6-day
    // split); a third of fixed-split misses move to the next free day.
    if (sim.rng.nextDouble() < (phase.schedule.length >= 6 ? 0.17 : 0.1)) {
      if (!rotating && sim.rng.nextDouble() < 0.35) {
        pendingMakeup = '$dayIndex';
      }
      continue;
    }
    if (rotating) rotation++;

    final phaseWeek = day.difference(parseDay(phase.start)).inDays ~/ 7 + 1;
    final deload = phase.deloadWeeks.contains(phaseWeek);
    final readiness = sim.gauss(1, 0.02) * readinessPenalty;
    readinessPenalty = min(1, readinessPenalty + 0.02);
    final logRir = sim.rng.nextDouble() > 0.12;
    final plan = phase.days[dayIndex];
    var slots = plan.slots;
    if (sim.rng.nextDouble() < 0.07) {
      slots = slots.sublist(0, slots.length - 1 - sim.rng.nextInt(2));
    }
    final blocks = <GenBlock>[];
    for (final slot in slots) {
      final swap = _substitutes[slot.key];
      final useSwap = swap != null && sim.rng.nextDouble() < 0.06;
      blocks.add(
        simulateBlock(
          sim,
          slot,
          useSwap ? swap : slot.key,
          useSwap ? null : phase.setups[slot.key],
          bodyweight: bodyweight,
          readiness: readiness,
          deload: deload,
          logRir: logRir,
          substituted: useSwap ? slot.key : null,
        ),
      );
    }
    final (templateId, template) = activeDays[dayIndex];
    await finishSession(
      day: day,
      blocks: blocks,
      templateId: templateId,
      template: template,
      splitLabel: '${plan.name} · ${plan.focus}',
      deload: deload,
    );
  }

  // Read back through the app's own read models.
  final sessionCount =
      (await db.get('SELECT COUNT(*) AS n FROM sessions WHERE deleted=0'))['n']
          as int;
  final setCount =
      (await db.get('SELECT COUNT(*) AS n FROM sets WHERE deleted=0'))['n']
          as int;
  final setups = await ProgressExerciseHistory.local(
    db,
  ).watchSetups().first.timeout(const Duration(seconds: 30));
  expect(sessionCount, sessionsJson.length);
  expect(
    setCount,
    sessionsJson.fold<int>(
      0,
      (n, s) =>
          n +
          (s['exercises'] as List).fold<int>(
            0,
            (m, e) => m + ((e as Map)['sets'] as List).length,
          ),
    ),
  );
  expect(setups.length, owned.length);
  expect(setups.every((s) => s.workoutCount > 0), isTrue);

  // Every stored setup carries the resistance the app derives for its
  // variant, so weighted lifts get top sets, PRs and a Progress load chart.
  final keyByVariant = {for (final v in variantByKey.values) v.id: v.key};
  final resistanceByExercise = <String, String>{};
  final resistanceCounts = <String, int>{};
  final chartPoints = <String, int>{};
  for (final setup in setups) {
    final selection = setup.selection;
    final source = catalogResistanceSource(
      bundle.variants[selection.variantId],
    );
    expect(selection.resistanceSource, source);
    expect(selection.loadConvention, _loadConvention(source));
    final mode = '${selection.resistanceSource}/${selection.loadConvention}';
    resistanceByExercise[keyByVariant[selection.variantId]!] = mode;
    resistanceCounts[mode] = (resistanceCounts[mode] ?? 0) + 1;
    final points = await ProgressRepository.local(db)
        .watchCatalogSeriesFor(selection)
        .first
        .timeout(const Duration(seconds: 30));
    final label = selection.contextLabel.isEmpty
        ? keyByVariant[selection.variantId]!
        : '${keyByVariant[selection.variantId]}@${selection.contextLabel}';
    chartPoints[label] = points.length;
    expect(points.isNotEmpty, selection.supportsLoadProgression, reason: label);
  }
  final derived = await db.get(
    "SELECT COUNT(*) AS n, "
    "SUM(json_extract(CAST(coverage_bytes AS TEXT),'\$.supported')) AS supported, "
    "SUM(json_extract(CAST(result_bytes AS TEXT),'\$.is_top_set')) AS top_sets, "
    "SUM(json_extract(CAST(result_bytes AS TEXT),'\$.is_pr')) AS prs "
    "FROM derived_results WHERE profile_version='catalog-load/1'",
  );
  final derivedCounts = {
    for (final e in derived.entries) e.key: (e.value as num?)?.toInt() ?? 0,
  };
  // Independent of the derivations: the sets whose stored setup supports
  // load progression (load_reps, external, reported_mass).
  final supportedSets =
      (await db.get(
            "SELECT COUNT(*) AS n FROM sets s JOIN exercise_tracking_contexts c "
            "ON c.profile_id=s.profile_id AND c.id=s.tracking_context_id "
            "WHERE s.deleted=0 "
            "AND json_extract(CAST(c.execution_bytes AS TEXT),'\$.resistanceSource')='external' "
            "AND json_extract(CAST(c.execution_bytes AS TEXT),'\$.loadConvention')='reported_mass' "
            "AND json_extract(CAST(c.execution_bytes AS TEXT),'\$.profile.key')='load_reps'",
          ))['n']
          as int;
  expect(derivedCounts['n'], setCount);
  expect(derivedCounts['supported'], supportedSets);
  expect(derivedCounts['supported'], greaterThan(0));
  expect(derivedCounts['top_sets'], greaterThan(0));
  expect(derivedCounts['prs'], greaterThan(0));
  expect(chartPoints['back_squat'], greaterThan(0));

  json['phases'] = phasesJson;
  json['sessions'] = sessionsJson;
  json['bodyweight'] = bodyweightJson;
  await File(
    '${outDir.path}/mock-training-year.json',
  ).writeAsString(const JsonEncoder.withIndent(' ').convert(json));

  // A compact summary for humans.
  final perPhase = <String, int>{};
  for (final s in sessionsJson) {
    final date = s['date'] as String;
    final label = s['template_id'] == null
        ? 'Hotel gym (off-plan)'
        : _phases.lastWhere((p) => date.compareTo(p.start) >= 0).name;
    perPhase[label] = (perPhase[label] ?? 0) + 1;
  }
  // Best Epley e1RM per lift in the first and the last 6 training weeks.
  Map<String, double> bestBetween(String from, String to) {
    final best = <String, double>{};
    for (final s in sessionsJson) {
      final date = s['date'] as String;
      if (date.compareTo(from) < 0 || date.compareTo(to) > 0) continue;
      for (final e in (s['exercises'] as List).cast<Map>()) {
        if (e['setup'] != null) continue;
        for (final set in (e['sets'] as List).cast<Map>()) {
          if (set['warmup'] == true) continue;
          final load = double.parse(set['load_kg'] as String);
          final rir = set['rir'] as int? ?? 0;
          final e1 = load * (1 + ((set['reps'] as int) + rir) / 30);
          final k = e['exercise'] as String;
          if (e1 > (best[k] ?? 0)) best[k] = e1;
        }
      }
    }
    return best;
  }

  final early = bestBetween('2025-12-08', '2026-01-23');
  final late = bestBetween('2026-10-19', '2026-12-04');
  await File('${outDir.path}/mock-training-year.summary.json').writeAsString(
    const JsonEncoder.withIndent('  ').convert({
      'format': '$_format-summary',
      'range': json['range'],
      'sessions': sessionCount,
      'sets': setCount,
      'warmup_sets': sessionsJson.fold<int>(
        0,
        (n, s) =>
            n +
            (s['exercises'] as List)
                .expand((e) => (e as Map)['sets'] as List)
                .where((x) => (x as Map)['warmup'] == true)
                .length,
      ),
      'bodyweight_entries': bodyweightJson.length,
      'exercises': owned.keys.where((k) => !k.contains('@')).length,
      'tracking_setups': setups.length,
      'templates': phasesJson.fold<int>(
        0,
        (n, p) => n + (p['templates'] as List).length,
      ),
      'sessions_per_phase': perPhase,
      'deload_sessions': sessionsJson.where((s) => s['deload'] == true).length,
      'substituted_blocks': sessionsJson
          .expand((s) => s['exercises'] as List)
          .where((e) => (e as Map).containsKey('substituted_for'))
          .length,
      'setups_by_resistance': resistanceCounts,
      'resistance_by_exercise': {
        for (final k in resistanceByExercise.keys.toList()..sort())
          k: resistanceByExercise[k],
      },
      'catalog_derived_results': derivedCounts,
      'progress_chart_points': {
        for (final k in chartPoints.keys.toList()..sort()) k: chartPoints[k],
      },
      'e1rm_kg_first_vs_last_6_weeks': {
        for (final k in [
          'back_squat',
          'smith_flat_press',
          'barbell_rdl',
          'conventional_deadlift',
          'barbell_row',
        ])
          k: [
            if (early[k] != null) (early[k]! * 10).round() / 10,
            if (late[k] != null) (late[k]! * 10).round() / 10,
          ],
      },
    }),
  );
}
