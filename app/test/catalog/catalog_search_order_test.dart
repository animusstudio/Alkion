// Search order over the shipped catalog: common words, in the order the picker
// lists the exercises, must lead with the exercise most people mean.
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog/catalog_priority.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CatalogIndex english, italian;

  setUpAll(() async {
    final input = await loadBundledCatalog(approval: approvedPublicCatalog);
    english = CatalogIndex(input.bundle!);
    italian = CatalogIndex(input.bundle!, locale: 'it');
  });

  /// Strict matches as the picker lists them; suggestions only without any.
  List<String> order(CatalogIndex index, String query) {
    final result = index.search(query);
    final ids = index.variantOrder(
      result.variantIds.isEmpty ? result.suggested : result.strict,
    );
    return [for (final id in ids) index.bundle.variants[id]!.key];
  }

  test('common words lead with the exercise most people mean', () {
    final first = <String, int>{}, topThree = <String, int>{};
    final total = <String, int>{};
    final missed = <String>[];
    for (final line in File(
      'test/fixtures/catalog_search_queries.txt',
    ).readAsLinesSync()) {
      if (line.startsWith('#')) continue;
      final [set, query, accepted] = line.split('|');
      final keys = order(set == 'italian' ? italian : english, query);
      total.update(set, (n) => n + 1, ifAbsent: () => 1);
      // An exercise the bundle does not hold counts as a miss.
      final wanted = accepted.split(',');
      if (keys.take(3).any(wanted.contains)) {
        topThree.update(set, (n) => n + 1, ifAbsent: () => 1);
      }
      if (keys.isNotEmpty && wanted.contains(keys.first)) {
        first.update(set, (n) => n + 1, ifAbsent: () => 1);
      } else {
        missed.add('$set: $query');
      }
    }
    expect(total, {'english': 184, 'italian': 127, 'common': 100});
    for (final set in total.keys) {
      final reason = '$set missed: ${missed.where((m) => m.startsWith(set))}';
      expect(
        first[set]! / total[set]!,
        greaterThanOrEqualTo(.9),
        reason: reason,
      );
      expect(
        topThree[set]! / total[set]!,
        greaterThanOrEqualTo(.95),
        reason: reason,
      );
    }
  });

  test('the best known words always lead with their exercise', () {
    const wanted = {
      'bench press': 'barbell_bench_press',
      'panca piana': 'barbell_bench_press',
      'dumbbell bench press': 'dumbbell_bench_press',
      'barbell curl': 'barbell_curl',
      'hammer curl': 'dumbbell_hammer_curl',
      'chest press': 'machine_flat_press',
      // The Italian name of the machine is this text.
      'shoulder press': 'standing_barbell_press',
      'v up': 'dynamic_v_up',
      'squat': 'back_squat',
      'curl': 'standing_dumbbell_curl',
      'biceps curl': 'standing_dumbbell_curl',
      'lat pulldown': 'wide_grip_pulldown',
      'lat pull down': 'wide_grip_pulldown',
      'chest': 'barbell_bench_press',
      'biceps': 'standing_dumbbell_curl',
      'triceps': 'rope_pushdown',
      'glutes': 'barbell_hip_thrust',
      'sit ups': 'floor_sit_up',
      'situp': 'floor_sit_up',
      'pushup': 'push_up',
      'pull ups': 'pull_up',
      'skullcrusher': 'ez_skull_crusher',
      'dead lift': 'conventional_deadlift',
      'sumo deadlift': 'sumo_deadlift',
      'reverse pec deck': 'machine_reverse_fly',
      'incline bench press': 'incline_barbell_press',
      'dumbbell lunge': 'dumbbell_forward_lunge',
      'floor press': 'barbell_floor_press',
      'rowing machine': 'rowing_ergometer',
      'lower back': 'machine_back_extension',
      'obliques': 'side_plank',
    };
    for (final MapEntry(key: query, value: key) in wanted.entries) {
      expect(order(english, query).first, key, reason: query);
    }
    for (final MapEntry(key: query, value: key) in const {
      'ski erg': 'ski_ergometer',
      'battle rope': 'alternating_battle_rope_wave',
      'battle ropes': 'alternating_battle_rope_wave',
      'tib raise': 'bodyweight_tibialis_raise',
      'toe raise': 'bodyweight_tibialis_raise',
      'TRX': 'suspension_push_up',
      'glute bridge': 'bodyweight_glute_bridge',
    }.entries) {
      for (final index in [english, italian]) {
        expect(order(index, query).first, key, reason: query);
      }
    }
    const italianWanted = {
      'panca piana': 'barbell_bench_press',
      'bench press': 'barbell_bench_press',
      'panca manubri': 'dumbbell_bench_press',
      'curl': 'standing_dumbbell_curl',
      'curl martello': 'dumbbell_hammer_curl',
      'hammer curl': 'dumbbell_hammer_curl',
      'shoulder press': 'machine_shoulder_press',
      'alzate a 90': 'bent_over_dumbbell_reverse_fly',
      'panca inclinata': 'incline_dumbbell_press',
      'lat machine': 'wide_grip_pulldown',
      'stacco': 'conventional_deadlift',
      'chest press': 'machine_flat_press',
      'petto': 'barbell_bench_press',
      'glutei': 'barbell_hip_thrust',
      'tricipiti': 'rope_pushdown',
    };
    for (final MapEntry(key: query, value: key) in italianWanted.entries) {
      expect(order(italian, query).first, key, reason: query);
    }
  });

  test('a name an earlier bundle showed still leads to its exercise', () {
    for (final line in File(
      'test/fixtures/catalog_earlier_names.txt',
    ).readAsLinesSync()) {
      if (line.startsWith('#')) continue;
      final [key, ...names] = line.split('|');
      for (final name in names) {
        for (final index in [english, italian]) {
          expect(order(index, name).first, key, reason: name);
        }
      }
    }
  });

  test('a muscle word lists its own exercises before name matches', () {
    final chest = CatalogFilter(groupKey: 'chest');
    final bundle = english.bundle;
    final targets = [
      for (final id in english.variantOrder(english.search('chest').strict))
        chest.matches(bundle.variants[id]!, browse: bundle.browse),
    ];
    final own = targets.where((target) => target).length;
    expect(own, greaterThan(10));
    expect(targets.take(own), everyElement(isTrue));
    expect(order(english, 'chest'), contains('chest_supported_dumbbell_row'));
  });

  test('every ordered key is in the bundle', () {
    final held = {for (final v in english.bundle.variants.values) v.key};
    // A renamed or dropped key would lose its place without this check.
    expect(
      {
        ...catalogPriority.keys,
        ...catalogQueryLeads.values.expand((k) => k),
      }.difference(held),
      isEmpty,
    );
  });

  test('five exercises come before the family in the full result', () {
    final rows = english.search('curl').rows;
    expect(rows.take(5).map((h) => h.isNavigation), everyElement(isFalse));
    expect(rows[5].isNavigation, isTrue);
  });
}
