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
    final first = <String, int>{}, total = <String, int>{};
    final missed = <String>[];
    for (final line in File(
      'test/fixtures/catalog_search_queries.txt',
    ).readAsLinesSync()) {
      if (line.startsWith('#')) continue;
      final [set, query, accepted] = line.split('|');
      final keys = order(set == 'italian' ? italian : english, query);
      total.update(set, (n) => n + 1, ifAbsent: () => 1);
      // An exercise the bundle does not hold counts as a miss.
      if (keys.isNotEmpty && accepted.split(',').contains(keys.first)) {
        first.update(set, (n) => n + 1, ifAbsent: () => 1);
      } else {
        missed.add('$set: $query');
      }
    }
    expect(total, {'english': 184, 'italian': 127, 'common': 100});
    for (final set in total.keys) {
      expect(
        first[set]! / total[set]!,
        greaterThanOrEqualTo(.75),
        reason: '$set missed: ${missed.where((m) => m.startsWith(set))}',
      );
    }
  });

  test('the best known words always lead with their exercise', () {
    const wanted = {
      'squat': 'back_squat',
      'curl': 'standing_dumbbell_curl',
      'biceps curl': 'standing_dumbbell_curl',
      'lat pulldown': 'wide_grip_pulldown',
      'lat pull down': 'wide_grip_pulldown',
      'chest': 'machine_flat_press',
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
    const italianWanted = {
      'panca inclinata': 'incline_dumbbell_press',
      'lat machine': 'wide_grip_pulldown',
      'stacco': 'conventional_deadlift',
      'chest press': 'machine_flat_press',
      'petto': 'machine_flat_press',
      'glutei': 'barbell_hip_thrust',
      'tricipiti': 'rope_pushdown',
    };
    for (final MapEntry(key: query, value: key) in italianWanted.entries) {
      expect(order(italian, query).first, key, reason: query);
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

  test('every ordered key is in the bundle, except the ones it lacks', () {
    final held = {for (final v in english.bundle.variants.values) v.key};
    final named = {
      ...catalogPriority.keys,
      ...catalogQueryLeads.values.expand((k) => k),
    };
    // A renamed or dropped key would lose its place without this list.
    expect(named.difference(held), {
      'bar_hang',
      'barbell_bench_press',
      'barbell_curl',
      'barbell_pendlay_row',
      'barbell_preacher_curl',
      'bench_dip',
      'close_grip_push_up',
      'concentration_curl',
      'dumbbell_bench_press',
      'dumbbell_hammer_curl',
      'dumbbell_preacher_curl',
      'ez_preacher_curl',
      'floor_bicycle_crunch',
    });
  });

  test('five exercises come before the family in the full result', () {
    final rows = english.search('curl').rows;
    expect(rows.take(5).map((h) => h.isNavigation), everyElement(isFalse));
    expect(rows[5].isNavigation, isTrue);
  });
}
