import 'dart:convert';
import 'dart:io';

import 'package:alkion/catalog/catalog_bundle.dart' show catalogHash;
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/catalog_load_history.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/progress_sets.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/catalog_rows.dart';

/// Storage footprint T1: the one resolver of stored catalog set evidence
/// (D6) and the one comparison of exact-context keys (D7), pinned on
/// synthetic evidence only.
void main() {
  /// A synthetic selection whose loads are comparable (external, reported
  /// mass), so load readers consider it.
  CatalogSelectionEvidence loadSelection(String exerciseId) =>
      CatalogSelectionEvidence.fromJson({
        ...syntheticSelection(exerciseId).toJson(),
        'resistanceSource': 'external',
        'loadConvention': 'reported_mass',
      });

  CatalogSetEvidence evidence(String exerciseId, String load, String reps) =>
      CatalogSetEvidence(
        selection: loadSelection(exerciseId),
        metrics: {
          'reported_load': CatalogMetricEvidence.fromInput(
            load,
            metric: 'reported_load',
            unit: 'kg',
          ),
          'repetitions': CatalogMetricEvidence.fromInput(
            reps,
            metric: 'repetitions',
            unit: 'count',
          ),
        },
      );

  /// A resolver whose loader records every batch it is asked for.
  (CatalogSetResolver, List<Set<String>>) counting([
    Map<String, CatalogSelectionEvidence> store = const {},
  ]) {
    final calls = <Set<String>>[];
    return (
      CatalogSetResolver((digests) async {
        calls.add({...digests});
        return {
          for (final digest in digests)
            if (store[digest] != null) digest: store[digest]!,
        };
      }),
      calls,
    );
  }

  /// The error a direct decode of [stored] throws, as before T1.
  Object directError(Object stored) {
    try {
      CatalogSetEvidence.fromJson(decodeCatalogBytes(stored));
    } catch (error) {
      return error;
    }
    fail('expected $stored to be unreadable');
  }

  group('v1 set evidence', () {
    test('decodes exactly as a direct decode, and never reaches the '
        'loader', () async {
      final a = evidence('press', '80.125', '5');
      final b = evidence('row', '62.5', '8');
      final rows = [
        for (var i = 0; i < 200; i++) i.isEven ? a.bytes : b.bytes,
        null,
      ];
      final (resolver, calls) = counting();
      await resolver.resolve(rows);
      expect(calls, isEmpty);
      for (final bytes in rows.nonNulls) {
        final resolved = resolver.decode(bytes);
        final direct = CatalogSetEvidence.fromJson(decodeCatalogBytes(bytes));
        expect(resolved.bytes, bytes);
        expect(resolved.bytes, direct.bytes);
      }
      // Set evidence nested as a JSON number array (an operation input).
      final nested = jsonDecode(jsonEncode(a.bytes)) as List;
      expect(CatalogSetResolver.preResolved().decode(nested).bytes, a.bytes);
      expect(calls, isEmpty);
    });

    test('a resolved value is parsed and decoded once per read', () async {
      final bytes = evidence('press', '80', '5').bytes;
      final (resolver, _) = counting();
      await resolver.resolve([bytes, bytes]);
      final first = resolver.decode(bytes);
      expect(identical(resolver.decode(bytes), first), isTrue);
      // A synchronous decoder given the resolver shares that decode.
      final set = LoggedSet.fromRow({
        'id': 'set',
        'exercise_id': 'press',
        'set_number': 1,
        'is_warmup': 0,
        'catalog_set_bytes': bytes,
      }, catalog: resolver);
      expect(identical(set.catalog, first), isTrue);
    });

    test('undecodable evidence throws what a direct decode throws, from '
        'decode only', () async {
      final valid = evidence('press', '80', '5').toJson();
      final cases = <Object>[
        [0xff, 0xfe],
        utf8.encode('{not json'),
        utf8.encode('[1,2]'),
        localBytes({...valid, 'version': 2}),
        localBytes({...valid, 'format': 'alkion-catalog-set/2'}),
        localBytes({...valid, 'extra': true}),
        localBytes({
          ...valid,
          'metrics': {
            'reported_load': {'state': 'valid', 'raw': 'x', 'unit': 'kg'},
          },
        }),
        'not bytes',
      ];
      final (resolver, calls) = counting();
      await resolver.resolve(cases);
      expect(calls, isEmpty);
      for (final stored in cases) {
        final expected = directError(stored);
        expect(
          () => resolver.decode(stored),
          throwsA(
            predicate(
              (Object e) =>
                  e.runtimeType == expected.runtimeType &&
                  e.toString() == expected.toString(),
            ),
          ),
          reason: '$stored',
        );
        // Asking again reports it again; nothing is cached as readable.
        expect(() => resolver.decode(stored), throwsA(anything));
      }
    });

    test('readers keep their unreadable paths: never skipped silently, '
        'never zero', () async {
      final selection = loadSelection('press');
      final good = evidence('press', '80', '5').bytes;
      final bad = utf8.encode('{not json');
      final (resolver, _) = counting();
      await resolver.resolve([good, bad]);
      Map<String, dynamic> row(String id, Object bytes) => {
        'id': id,
        'session_id': 'session',
        'exercise_id': 'press',
        'set_number': id == 'good' ? 1 : 2,
        'is_warmup': 0,
        'catalog_set_bytes': bytes,
        'date': '2026-11-23',
        'weight_kg': '0',
        'reps': 0,
      };
      // Progress counts it as unreadable evidence.
      final parsed = parseProgressSetRows([
        row('good', good),
        row('bad', bad),
      ], catalog: resolver);
      expect(parsed.rows.map((r) => r.setId), ['good']);
      expect(parsed.excluded.single.setId, 'bad');
      expect(
        parsed.excluded.single.reason,
        ProgressExclusion.unreadableEvidence,
      );
      // Recent PRs shows its values as unavailable, not zero.
      expect(
        StatsRepository.recentPrFromRow(row('bad', bad), catalog: resolver),
        (exerciseId: 'press', weight: null, reps: null, date: '2026-11-23'),
      );
      // History and load observations refuse it.
      expect(
        () => LoggedSet.fromRow(row('bad', bad), catalog: resolver),
        throwsFormatException,
      );
      expect(
        () => catalogLoadObservations(
          [row('good', good), row('bad', bad)],
          selection,
          catalog: resolver,
        ),
        throwsFormatException,
      );
      // Prefill skips it and keeps the readable set.
      expect(
        catalogLastSets(
          [row('bad', bad), row('good', good)],
          selection,
          catalog: resolver,
        ).single.metrics['reported_load']!.raw,
        '80',
      );
    });
  });

  group('referenced selections', () {
    final press = loadSelection('press');
    final row = loadSelection('row');

    test('load once per read, in one batch, only what is not held', () async {
      final (resolver, calls) = counting({'a': press, 'b': row});
      await resolver.loadSelections(['a', 'b', 'a']);
      expect(calls, [
        {'a', 'b'},
      ]);
      await resolver.loadSelections(['a', 'b']);
      await resolver.resolve([evidence('press', '80', '5').bytes]);
      expect(calls, hasLength(1));
      expect(identical(resolver.selection('a'), press), isTrue);
      expect(identical(resolver.selection('b'), row), isTrue);
      // A digest the store cannot supply stays unresolved (unreadable) and
      // is asked for again by the next batch, alone.
      await resolver.loadSelections(['a', 'missing']);
      expect(calls.last, {'missing'});
      expect(() => resolver.selection('missing'), throwsFormatException);
      await resolver.loadSelections(['missing']);
      expect(calls, hasLength(3));
    });

    test('pre-resolved selections serve a decode without a store', () async {
      final resolver = CatalogSetResolver.preResolved({'a': press});
      expect(identical(resolver.selection('a'), press), isTrue);
      await resolver.loadSelections(['a', 'b']);
      expect(() => resolver.selection('b'), throwsFormatException);
    });

    test('resolve loads what stored values reference in one batch, and asks '
        'again for a miss on the same values', () async {
      // No stored format references a selection yet, so the documents here
      // name one through a test-only reading of their embedded selection.
      final pinned = <String, CatalogSelectionEvidence>{};
      final calls = <Set<String>>[];
      final resolver = CatalogSetResolver.withReferences((digests) async {
        calls.add({...digests});
        return {
          for (final digest in digests)
            if (pinned[digest] != null) digest: pinned[digest]!,
        };
      }, (document) => {'pin:${(document['selection'] as Map)['exerciseId']}'});
      final pressBytes = evidence('press', '80', '5').bytes;
      final rowBytes = evidence('row', '60', '8').bytes;
      await resolver.resolve([pressBytes, rowBytes, pressBytes, null]);
      expect(calls, [
        {'pin:press', 'pin:row'},
      ]);
      expect(() => resolver.selection('pin:press'), throwsFormatException);
      // The pin is written since; resolving the same byte objects asks again.
      pinned['pin:press'] = press;
      await resolver.resolve([pressBytes, rowBytes]);
      expect(calls.last, {'pin:press', 'pin:row'});
      expect(identical(resolver.selection('pin:press'), press), isTrue);
      expect(() => resolver.selection('pin:row'), throwsFormatException);
      // A held selection is not asked for again; the remaining miss is.
      await resolver.resolve([pressBytes, rowBytes]);
      expect(calls.last, {'pin:row'});
      // A decoded value needs nothing more.
      expect(resolver.decode(pressBytes).bytes, pressBytes);
      final asked = calls.length;
      await resolver.resolve([pressBytes]);
      expect(calls, hasLength(asked));
      pinned['pin:row'] = row;
      await resolver.resolve([rowBytes]);
      expect(calls.last, {'pin:row'});
      expect(identical(resolver.selection('pin:row'), row), isTrue);
      expect(resolver.decode(rowBytes).bytes, rowBytes);
    });
  });

  group('selection pins (real SQLite)', () {
    late Directory root;
    late LocalStore db;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('alkion-set-resolver-');
      final identity = await AlkionProfile.open(
        supportRoot: Directory(
          '${root.path}/synthetic/dev.animusstudio.alkion.dev',
        ),
      );
      db = await LocalStore.open(
        profile: identity,
        expectedProfileId: identity.profileId,
        schema: catalogExecutionSchemaRegistry(),
      );
    });

    tearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });

    Future<void> pin(
      String namespace,
      String id,
      List<int> raw, {
      String? digest,
    }) => db.writeTransaction(
      (tx) => tx.execute('INSERT INTO catalog_pins VALUES(?,?,?,?,?,?,?,?)', [
        tx.profileId,
        namespace,
        id,
        digest ?? id,
        'synthetic',
        raw,
        localBytes({}),
        '2026-12-05T00:00:00Z',
      ]),
    );

    String hash(List<int> bytes) => sha256.convert(bytes).toString();

    test('only trusted pins of the selection namespace resolve, in a read '
        'or a write transaction', () async {
      final press = localBytes(loadSelection('press').toJson());
      final row = localBytes(loadSelection('row').toJson());
      final garbage = utf8.encode('{not json');
      final trusted = hash(press), tampered = hash(row);
      await pin(catalogSelectionPinNamespace, trusted, press);
      // Bytes that do not hash to their key, a key/digest disagreement,
      // undecodable bytes, and a valid selection in another namespace.
      await pin(catalogSelectionPinNamespace, tampered, press);
      await pin(catalogSelectionPinNamespace, hash(garbage), garbage);
      await pin(catalogSelectionPinNamespace, hash([...row, 32]), [
        ...row,
        32,
      ], digest: trusted);
      await pin('alkion-exercises:execution', hash(row), row);
      final wanted = {
        trusted,
        tampered,
        hash(garbage),
        hash([...row, 32]),
        hash(row),
        hash([1]),
      };
      for (final found in [
        await db.readTransaction((tx) => loadCatalogSelectionPins(tx, wanted)),
        await db.writeTransaction((tx) => loadCatalogSelectionPins(tx, wanted)),
      ]) {
        expect(found.keys, [trusted]);
        expect(localBytes(found[trusted]!.toJson()), press);
      }
      final resolver = catalogSetResolverFor(db);
      await resolver.loadSelections(wanted);
      expect(localBytes(resolver.selection(trusted).toJson()), press);
      for (final digest in wanted.difference({trusted})) {
        expect(() => resolver.selection(digest), throwsFormatException);
      }
      await db.readTransaction((tx) async {
        final inTransaction = catalogSetResolver(tx);
        await inTransaction.loadSelections([trusted]);
        expect(inTransaction.selection(trusted).exerciseId, 'press');
      });
    });

    test('a batch above the parameter limit is one load', () async {
      final press = localBytes(loadSelection('press').toJson());
      await pin(catalogSelectionPinNamespace, hash(press), press);
      final wanted = {
        hash(press),
        for (var i = 0; i < 600; i++) hash([i]),
      };
      final found = await db.readTransaction(
        (tx) => loadCatalogSelectionPins(tx, wanted),
      );
      expect(found.keys, [hash(press)]);
    });
  });

  group('compatibility key (D7)', () {
    final press = loadSelection('press').compatibilityKey;
    final row = loadSelection('row').compatibilityKey;
    final relabeled = loadSelection(
      'press',
    ).withContextLabel('Bench B', 2).compatibilityKey;

    test('the hashed form is sha256 of the raw key, as lowercase hex', () {
      final digest = catalogCompatibilityDigest(press);
      expect(digest, sha256.convert(utf8.encode(press)).toString());
      expect(digest, catalogHash(press));
      expect(digest, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(catalogCompatibilityDigest(digest), digest);
      expect(press, startsWith('['));
    });

    test('raw and hashed keys compare by the setup they name', () {
      expect(sameCatalogCompatibilityKey(press, press), isTrue);
      expect(sameCatalogCompatibilityKey(press, relabeled), isTrue);
      expect(sameCatalogCompatibilityKey(press, row), isFalse);
      final pressHash = catalogCompatibilityDigest(press);
      final rowHash = catalogCompatibilityDigest(row);
      expect(sameCatalogCompatibilityKey(press, pressHash), isTrue);
      expect(sameCatalogCompatibilityKey(pressHash, press), isTrue);
      expect(sameCatalogCompatibilityKey(pressHash, pressHash), isTrue);
      expect(sameCatalogCompatibilityKey(press, rowHash), isFalse);
      expect(sameCatalogCompatibilityKey(rowHash, press), isFalse);
      expect(sameCatalogCompatibilityKey(pressHash, rowHash), isFalse);
    });
  });

  group('every production read decodes through a resolver', () {
    /// The lib/ sources with whole-line comments blanked, by path.
    Map<String, String> sources() => {
      for (final file
          in Directory('lib')
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart')))
        file.path.replaceAll(r'\', '/'): file
            .readAsLinesSync()
            .map((line) => line.trimLeft().startsWith('//') ? '' : line)
            .join('\n'),
    };
    int lineOf(String source, int offset) =>
        '\n'.allMatches(source.substring(0, offset)).length + 1;

    test('readers taking a resolver are always given one', () {
      // Each defaults to a store-less resolver for its existing tests; a
      // production call without `catalog:` could not read a stored
      // selection, so it would fail on evidence that references one.
      // `unique`: the name means only the reader, so a bare use is a
      // tear-off. The two-argument functions cannot be torn off into a
      // one-argument map, and `catalogLastSets` is also a block field, so
      // only their calls (not member accesses) are checked.
      const readers = [
        (name: 'LoggedSet.fromRow', unique: true),
        (name: 'recentPrFromRow', unique: true),
        (name: 'parseProgressSetRows', unique: true),
        (name: 'catalogLastSets', unique: false),
        (name: 'catalogLoadObservations', unique: false),
      ];
      final missing = <String>[];
      final checked = <String>{};
      for (final MapEntry(key: path, value: source) in sources().entries) {
        for (final reader in readers) {
          final pattern = RegExp(
            '(?<![A-Za-z0-9_\$])${RegExp.escape(reader.name)}(?![A-Za-z0-9_])',
          );
          for (final match in pattern.allMatches(source)) {
            final at = '$path:${lineOf(source, match.start)} ${reader.name}';
            final rest = source.substring(match.end).trimLeft();
            final member = match.start > 0 && source[match.start - 1] == '.';
            if (!rest.startsWith('(')) {
              if (reader.unique) missing.add('$at (tear-off)');
              continue;
            }
            if (!reader.unique && member) continue;
            var depth = 0, end = 0;
            for (var i = 0; i < rest.length; i++) {
              if (rest[i] == '(') depth++;
              if (rest[i] == ')' && --depth == 0) {
                end = i;
                break;
              }
            }
            final arguments = rest.substring(0, end + 1);
            if (arguments.contains('CatalogSetResolver? catalog')) continue;
            checked.add(path);
            if (!RegExp(r'\bcatalog:').hasMatch(arguments)) missing.add(at);
          }
        }
      }
      expect(missing, isEmpty);
      // The scan sees the production readers it guards.
      expect(
        checked,
        containsAll([
          'lib/data/progress_repository.dart',
          'lib/data/session_repository.dart',
          'lib/data/stats_repository.dart',
          'lib/data/progress_sets.dart',
          'lib/data/catalog_load_history.dart',
        ]),
      );
    });

    test('no stored set evidence is decoded outside the resolver', () {
      // The resolver itself, and the active draft's own JSON (T2 note).
      const allowed = {
        'lib/domain/catalog_execution.dart',
        'lib/session/active_session_controller.dart',
      };
      final direct = <String>[];
      for (final MapEntry(key: path, value: source) in sources().entries) {
        if (allowed.contains(path)) continue;
        for (final match in RegExp(
          r'CatalogSetEvidence\.fromJson\b',
        ).allMatches(source)) {
          direct.add('$path:${lineOf(source, match.start)}');
        }
      }
      expect(direct, isEmpty);
    });
  });
}
