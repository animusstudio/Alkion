// Muscle group keys: the catalog's muscle browse groups, which also key saved
// weekly targets, and their localized labels.

import 'package:flutter/widgets.dart';

import '../catalog/catalog_browse.dart';
import '../l10n/app_localizations.dart';

/// The groups weekly targets are kept for and weekly volume counts: the
/// catalog's muscle browse groups, in its browse order. The eight original
/// keys (chest … triceps) are among them, so targets saved under those keys
/// keep working.
const Set<String> kTargetMuscleKeys = CatalogBrowse.muscleKeys;

/// Whether [key] is one of [kTargetMuscleKeys].
bool isTargetMuscle(String key) => kTargetMuscleKeys.contains(key);

/// Localized display label for a muscle group [key]. Every catalog muscle
/// browse group maps to an ARB string; any other non-empty key falls back to
/// the title-cased [muscleLabel].
String localizedMuscle(BuildContext context, String key) {
  final l = AppLocalizations.of(context);
  switch (key) {
    case 'chest':
      return l.muscleChest;
    case 'back':
      return l.muscleBack;
    case 'shoulders':
      return l.muscleShoulders;
    case 'quads':
      return l.muscleQuads;
    case 'hamstrings':
      return l.muscleHamstrings;
    case 'calves':
      return l.muscleCalves;
    case 'biceps':
      return l.muscleBiceps;
    case 'triceps':
      return l.muscleTriceps;
    case 'forearms':
      return l.bodyForearms;
    case 'glutes':
      return l.bodyGlutes;
    case 'core':
      return l.bodyCore;
    case 'adductors':
      return l.bodyAdductors;
    case 'abductors':
      return l.bodyAbductors;
    default:
      return muscleLabel(key);
  }
}

// ── English fallback labels ──────────────────────────────────────────────────
// The fallback [localizedMuscle] uses for a key without an ARB string. No
// screen reads or shows an exercise's stored `muscle_group` column, and
// nothing here is muscle attribution.

/// English labels of the eight original muscle group keys, in their display
/// order.
const Map<String, String> kMuscleLabels = {
  'chest': 'Chest',
  'back': 'Back',
  'shoulders': 'Shoulders',
  'quads': 'Quads',
  'hamstrings': 'Hamstrings',
  'calves': 'Calves',
  'biceps': 'Biceps',
  'triceps': 'Triceps',
};

/// Returns the display label for a muscle [key].
///
/// Known keys resolve via [kMuscleLabels]; unknown non-empty keys are
/// title-cased; empty string is returned as-is. The parentheses around the
/// `?:` are required because `??` binds tighter than `?:`.
String muscleLabel(String key) =>
    kMuscleLabels[key] ??
    (key.isEmpty ? key : key[0].toUpperCase() + key.substring(1));

/// Orders [present] muscles in canonical display order (known muscles first,
/// in [kMuscleLabels] insertion order), then unknown muscles sorted
/// alphabetically.
List<String> orderedMuscles(Iterable<String> present) {
  final known = kMuscleLabels.keys
      .where(present.contains)
      .toList(); // canonical order
  final extra = present.where((m) => !kMuscleLabels.containsKey(m)).toList()
    ..sort(); // unknowns last
  return [...known, ...extra];
}
