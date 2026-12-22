import 'dart:convert';

import 'package:alkion/catalog/catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_fixture.dart';

void main() {
  CatalogBundle bundle() =>
      CatalogBundle.fromJsonString(jsonEncode(syntheticCatalog()));
  Set<String> variants(CatalogSearchResult r, {bool suggested = false}) =>
      (suggested ? r.suggested : r.strict)
          .where((h) => h.kind == 'variant')
          .map((h) => h.key)
          .toSet();

  test(
    'indexed composition intersects explicit qualifiers and absent facets fail closed',
    () {
      final i = CatalogIndex(bundle());
      expect(variants(i.search('hammer curl preacher DB')), {
        'preacher_neutral_curl',
      });
      expect(variants(i.search('curl neutral machine')), isEmpty);
      expect(i.search('curl magical').strict, isEmpty);
      expect(i.search('curl magical').suggested, isEmpty);
      expect(i.search('curl unknown words overflow').strict, isEmpty);
      // The best few exercises first, then the family or collection.
      expect(i.search('curl').rows.map((h) => h.kind), [
        for (var n = 0; n < 4; n++) 'variant',
        'family',
      ]);
      expect(i.search('Hammer curl').rows.map((h) => h.kind), [
        'variant',
        'variant',
        'collection',
      ]);
      expect(
        i.search('hammer curl preacher DB').rows.single.variantId,
        isNotNull,
      );
    },
  );
  test('plural, joined and split spellings find the same exercises', () {
    final source = syntheticCatalog();
    for (final (n, text) in ['Push up', 'Pulldown', 'Bench presses'].indexed) {
      source['aliases'].add({
        'id': 'spelling-$n',
        'text': text,
        'locale': 'en',
        'target': {'kind': 'variant', 'id': source['variants'][n]['id']},
      });
    }
    final i = CatalogIndex(CatalogBundle.fromJsonString(jsonEncode(source)));
    for (final (query, key) in [
      ('push ups', 'neutral_curl'),
      ('pushup', 'neutral_curl'),
      ('PushUps', 'neutral_curl'),
      ('pull down', 'preacher_neutral_curl'),
      ('pull-downs', 'preacher_neutral_curl'),
      ('bench press', 'preacher_cable_curl'),
    ]) {
      expect(variants(i.search(query)), {key}, reason: query);
      expect(i.search(query).strict.first.key, key, reason: query);
    }
    // A plural still being typed, and words that only happen to be adjacent.
    expect(variants(i.search('bench pres')), {'preacher_cable_curl'});
    expect(i.search('pressup').strict, isEmpty);
    expect(i.search('down pull').strict, isEmpty);
    expect(catalogNormalize('Push-ups'), 'push ups');
  });

  test('equal matches follow the lead, the priority, then the name', () {
    final source = syntheticCatalog();
    // Ids and facets would order these the other way round.
    for (final (n, key) in {
      13: 'jump_rope',
      14: 'rope_pushdown',
      15: 'back_squat',
    }.entries.map((e) => (e.key - 10, e.value))) {
      final row = source['variants'][n];
      source['muscle_profiles'][n]['id'] = 'muscle-$key';
      row['key'] = key;
    }
    for (final v in source['variants']) {
      source['scoped_terms'].addAll([
        for (final word in ['corda', 'attrezzo'])
          {
            'id': 'order-$word-${v['id']}',
            'text': '$word esercizio',
            'locale': 'it',
            'target': {'kind': 'variant', 'id': v['id']},
          },
      ]);
    }
    final i = CatalogIndex(CatalogBundle.fromJsonString(jsonEncode(source)));
    List<String> keys(String query) => [
      for (final id in i.variantOrder(i.search(query).strict))
        i.bundle.variants[id]!.key,
    ];
    expect(keys('attrezzo').take(3), [
      'back_squat',
      'rope_pushdown',
      'jump_rope',
    ]);
    expect(keys('corda').take(3), ['jump_rope', 'back_squat', 'rope_pushdown']);
    // The rest by facet count, then by name.
    expect(keys('corda').skip(3).take(3), [
      'neutral_curl',
      'preacher_cable_curl',
      'preacher_neutral_curl',
    ]);
    // A lead adds nothing to a query it does not match.
    expect(keys('hold'), isNot(contains('jump_rope')));
  });

  test('recent exercises lead equal matches only and add none', () {
    CatalogHit hit(String id, int match) => CatalogHit(
      kind: 'variant',
      id: id,
      key: id,
      tier: 1,
      label: id,
      recognizedQuery: '',
      match: match,
    );
    final hits = [hit('exact', 0), hit('a', 15), hit('b', 15), hit('c', 15)];
    expect(catalogRecentFirst(hits, ['c', 'b', 'elsewhere']).map((h) => h.id), [
      'exact',
      'c',
      'b',
      'a',
    ]);
  });

  test('qualifiers and scoped vocabulary never expose a carrier family', () {
    final source = syntheticCatalog();
    source['scoped_terms'].add({
      'id': 'synthetic-scoped-corner',
      'text': 'curl corner',
      'locale': 'en',
      'target': {'kind': 'family', 'id': source['families'][0]['id']},
      'selector': {
        'facets': {
          'grip': ['neutral'],
        },
        'excluded_facets': {
          'support': ['preacher_bench'],
        },
      },
    });
    final i = CatalogIndex(CatalogBundle.fromJsonString(jsonEncode(source)));
    for (final query in ['neutral', 'preacher', 'curl corner']) {
      final result = i.search(query);
      expect(result.rows, isNotEmpty);
      expect(result.rows.every((h) => !h.isNavigation), isTrue, reason: query);
      final children = result.rows.expand(i.variantsFor).toList();
      expect(
        children.map((v) => v.key),
        isNot(contains('unknown_machine_curl')),
        reason: query,
      );
      if (query == 'neutral') {
        expect(children.map((v) => v.key).toSet(), {
          'neutral_curl',
          'preacher_neutral_curl',
        });
        expect(children.every((v) => v.facets['grip'] == 'neutral'), isTrue);
      } else if (query == 'preacher') {
        expect(children.map((v) => v.key).toSet(), {
          'preacher_neutral_curl',
          'preacher_cable_curl',
        });
      } else {
        expect(children.map((v) => v.key).toSet(), {'neutral_curl'});
      }
    }
  });

  test('scoped family aliases pin admitted children through drill-down', () {
    final source = syntheticCatalog();
    source['aliases'].add({
      'id': 'synthetic-familiar-corner',
      'text': 'My neutral corner',
      'locale': 'en',
      'target': {'kind': 'family', 'id': source['families'][0]['id']},
      'selector': {
        'facets': {
          'grip': ['neutral'],
        },
        'excluded_facets': {
          'support': ['preacher_bench'],
        },
      },
    });
    final i = CatalogIndex(CatalogBundle.fromJsonString(jsonEncode(source)));
    final result = i.search('My neutral corner');
    final navigation = result.rows.singleWhere((h) => h.isNavigation);
    expect(navigation.kind, 'family');
    expect(i.variantsFor(navigation).map((v) => v.key), ['neutral_curl']);
    expect(
      navigation.admittedVariantIds,
      result.strict.where((h) => h.kind == 'variant').map((h) => h.id).toList(),
    );
    expect(
      () => navigation.admittedVariantIds!.clear(),
      throwsUnsupportedError,
    );
    expect(
      i.variantsFor(
        navigation,
        filter: const CatalogFilter(equipmentKinds: ['machine']),
      ),
      isEmpty,
    );
  });

  test(
    'genuine family and collection navigation retain query and filter admission',
    () {
      final b = bundle(), i = CatalogIndex(b);
      const filter = CatalogFilter(
        facets: {
          'grip': ['neutral'],
        },
      );
      for (final result in [
        i.search('Curl', filter: filter),
        i.search('', filter: filter),
      ]) {
        final navigation = result.rows.singleWhere((h) => h.isNavigation);
        final children = i.variantsFor(navigation);
        expect(children.map((v) => v.key).toSet(), {
          'neutral_curl',
          'preacher_neutral_curl',
        });
        expect(children.every((v) => v.facets['grip'] == 'neutral'), isTrue);
      }
      final hammer = i.search('Hammer curl').rows.last;
      expect(i.variantsFor(hammer).map((v) => v.key).toSet(), {
        'neutral_curl',
        'preacher_neutral_curl',
      });
      final preacher = i.search('Preacher curl').rows.last;
      expect(i.variantsFor(preacher).map((v) => v.key).toSet(), {
        'preacher_neutral_curl',
        'preacher_cable_curl',
      });
      expect(b.variantsForFamily(b.families.values.first.id).length, 4);
    },
  );

  test(
    'exact, prefix and visible bounded typo lanes protect literals and digits',
    () {
      final i = CatalogIndex(bundle());
      expect(
        i.search('Standing barbell shoulder press').strict.first.key,
        'standing_press',
      );
      expect(variants(i.search('curl dumbbe')), contains('neutral_curl'));
      final typo = i.search('hamemr curl preacher');
      expect(variants(typo, suggested: true), {'preacher_neutral_curl'});
      expect(typo.corrections, contains('hammer curl preacher'));
      expect(typo.strict, isEmpty);
      expect(i.search('hamemr2 curl').suggested, isEmpty);
      expect(i.search('dbx curl').suggested, isEmpty);
      expect(i.search('x ' * 13).status, 'input_limit');
      expect(i.search('x' * 201).status, 'input_limit');
    },
  );
  test(
    'Latin accents combining forms fullwidth case and punctuation lookup preserve labels',
    () {
      final i = CatalogIndex(bundle());
      expect(
        i.search('ＣＵＲＬ—ＣＡＦＥ́').strict.any((h) => h.kind == 'family'),
        isTrue,
      );
      expect(
        catalogNormalize('Straße ÇURL café e\u0301'),
        'strasse curl cafe e',
      );
      expect(catalogNormalize('Hammer™ curl'), 'hammer curl');
      expect(
        i.labelFor(
          'family',
          bundle().families.values.first.id,
          query: 'curl café',
        ),
        'Curl',
      );
    },
  );
  test('EN IT DE ES policy separates retrieval and visible naming', () {
    final b = bundle();
    final en = CatalogIndex(b), it = CatalogIndex(b, locale: 'it');
    expect(
      en.search('Lento avanti').variantIds,
      it.search('Lento avanti').variantIds,
    );
    expect(
      it.search('Lento avanti').rows.last.label,
      'Distensioni sopra la testa',
    );
    expect(
      it.search('RDL').strict.first.label,
      'Distensioni in piedi con bilanciere',
    );
    for (final locale in ['de', 'es']) {
      final i = CatalogIndex(b, locale: locale);
      expect(
        i.search('Lento avanti').variantIds,
        en.search('Lento avanti').variantIds,
      );
      expect(i.search('Shoulder press').rows.last.label, 'Shoulder press');
      expect(
        i.variantLabel(b.variants.values.first.id),
        'Neutral dumbbell curl',
      );
    }
    expect(
      it.variantLabel(b.variants.values.first.id),
      'Curl con manubri a presa neutra',
    );
  });
  test('available DE and ES names are retrieved and displayed locally', () {
    final source = syntheticCatalog();
    source['variants'][0]['names']['de'] = 'Synthetische Kurzhantelübung';
    source['variants'][0]['names']['es'] = 'Ejercicio sintético con mancuernas';
    final b = CatalogBundle.fromJsonString(jsonEncode(source));
    for (final entry in {
      'de': 'Synthetische Kurzhantelübung',
      'es': 'Ejercicio sintético con mancuernas',
    }.entries) {
      final index = CatalogIndex(b, locale: entry.key);
      expect(index.variantLabel(b.variants.values.first.id), entry.value);
      expect(index.search(entry.value).strict.first.key, 'neutral_curl');
      expect(
        index.search('Neutral dumbbell curl').strict.first.key,
        'neutral_curl',
      );
    }
  });

  test(
    'effective profile and locale vocabulary fence identity and personal labels verbatim',
    () {
      final b = bundle(), id = b.variants.values.first.id;
      final a = CatalogPersonalAlias(
        id: 'a',
        profileId: 'one',
        locale: 'en',
        text: 'My café 💪',
        kind: 'variant',
        targetId: id,
      );
      final foreign = CatalogPersonalAlias(
        id: 'b',
        profileId: 'two',
        locale: 'en',
        text: 'Forbidden word',
        kind: 'variant',
        targetId: id,
      );
      final active = CatalogIndex(
        b,
        profileId: 'one',
        personalAliases: [a, foreign],
      );
      final same = CatalogIndex(b, profileId: 'one', personalAliases: [a]);
      expect(active.identity, same.identity);
      expect(active.variantLabel(id), 'My café 💪');
      expect(
        CatalogIndex(
          b,
          profileId: 'one',
          locale: 'it',
          personalAliases: [a],
        ).variantLabel(id),
        'My café 💪',
      );
      expect(active.search('Forbidden word').strict, isEmpty);
      expect(
        CatalogIndex(
          b,
          profileId: 'one',
          locale: 'it',
          personalAliases: [a],
        ).search('My café').strict,
        isEmpty,
      );
      expect(
        CatalogIndex(b, profileId: 'two', personalAliases: [a]).identity,
        isNot(active.identity),
      );
      final changed = syntheticCatalog();
      changed['aliases'][0]['text'] = 'Another familiar name';
      final second = CatalogBundle.fromJsonString(jsonEncode(changed));
      expect(CatalogIndex(second).identity, isNot(CatalogIndex(b).identity));
      expect(
        CatalogIndex(second).search('Hammer curl').identity,
        isNot(CatalogIndex(b).search('Hammer curl').identity),
      );
    },
  );
  test(
    'read-only details preserve all eight profiles and explicit unknown muscle coverage',
    () {
      final b = bundle();
      expect(b.measurementProfiles.length, 8);
      expect(b.measurementProfiles['duration_load_optional']!.requiredMetrics, [
        'duration',
      ]);
      expect(b.measurementProfiles['duration_load_optional']!.optionalMetrics, [
        'reported_load',
      ]);
      expect(b.variants.values.first.muscleCoverage, 'partial');
      expect(b.variants.values.last.muscleCoverage, 'unknown');
      expect(b.variants.values.last.muscleRelationships, isEmpty);
      expect(() => b.variants.clear(), throwsUnsupportedError);
      expect(
        () => b.variants.values.first.facets.clear(),
        throwsUnsupportedError,
      );
      expect(
        () => b.measurementProfiles['load_reps']!.requiredMetrics.clear(),
        throwsUnsupportedError,
      );
    },
  );
  test(
    'malformed newer tampered invalid stable/referential and metric data fail visibly',
    () {
      expect(
        () => CatalogBundle.fromJsonString('{'),
        throwsA(isA<CatalogFormatException>()),
      );
      final json = jsonEncode(syntheticCatalog());
      expect(
        () => CatalogBundle.fromJsonString(json, expectedSha256: '0' * 64),
        throwsA(isA<CatalogFormatException>()),
      );
      expect(
        CatalogBundle.fromJsonString(
          json,
          expectedSha256: bundle().digest,
        ).variants.length,
        13,
      );
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (j) => j['schema_version'] = 2,
        (j) => j['families'][0]['id'] = 'temporary-name',
        (j) => j['variants'][0]['family_id'] = 'missing',
        (j) => j['variants'][0]['measurement_profile'] = 'bogus',
        (j) => j['variants'][0]['facets']['grip'] = 'assumed',
        (j) => j['muscle_profiles'].removeLast(),
        (j) => j['muscle_profiles'][0]['variant_revision'] = 2,
        (j) => j['muscle_profiles'][0]['relationships'][0]['anatomy_node_id'] =
            'missing',
        (j) => j['muscle_profiles'][0]['relationships'].add(
          j['muscle_profiles'][0]['relationships'][0],
        ),
        (j) => j['muscle_profiles'][1]['relationships'].add({
          'anatomy_node_id': 'elbow_flexors',
          'role': 'primary',
        }),
        (j) => j['measurement_profiles'][0]['required_metrics'] = ['duration'],
        (j) => j['aliases'][0]['target']['id'] = 'missing',
        (j) => j['equipment_models'].add({
          'id': 'bogus',
          'verification_status': 'candidate',
        }),
      ]) {
        final j = syntheticCatalog();
        mutate(j);
        expect(
          () => CatalogBundle.fromJsonString(jsonEncode(j)),
          throwsA(isA<CatalogFormatException>()),
        );
      }
    },
  );
  test(
    'localized distinctions use only dimensions needed among current siblings',
    () {
      final b = bundle(), rows = b.variants.values.toList();
      expect(CatalogLabels('it').distinction(rows[0], [rows[0]]), '');
      expect(
        CatalogLabels('en').distinction(rows[0], [rows[0], rows[1]]),
        '',
      ); // Missing support remains unspecified.
      expect(
        CatalogLabels('it').distinction(rows[1], [rows[0], rows[1]]),
        'Panca Scott',
      );
      expect(CatalogLabels('de').equipment('dumbbell'), 'Kurzhanteln');
      expect(CatalogLabels('es').facet('grip', 'neutral'), 'Agarre neutro');
      expect(
        CatalogLabels('it').facet('unknown', 'raw_internal_value'),
        'Configurazione non specificata',
      );
    },
  );
}
