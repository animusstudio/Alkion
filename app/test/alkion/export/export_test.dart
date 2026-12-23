import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/export/alkion_exports.dart';
import 'package:alkion/export/export_service.dart';
import 'package:alkion/export/history_csv.dart';
import 'package:alkion/files/document_access.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/finished_catalog_workout.dart';
import '../../support/stored_rows.dart';
import '../../support/synthetic_catalog.dart';
import '../files/fake_documents.dart';

const rich = 'full-rich-synthetic-v1.json';
const seams = 'full-historical-seams-synthetic-v1.json';

Map<String, dynamic> decode(Uint8List bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

bool containsKey(Object? node, String key) => switch (node) {
  final Map m => m.containsKey(key) || m.values.any((v) => containsKey(v, key)),
  final List l => l.any((v) => containsKey(v, key)),
  _ => false,
};

/// The rich fixture's rows, with [edit] applied to the set with [id] and the
/// set `set5` left out when [withoutSet5].
Map<String, Object?> richData({
  bool withoutSet5 = false,
  String? id,
  Map<String, Object?> edit = const {},
}) {
  final data = fixtureData(rich);
  data['sets'] = [
    for (final row in (data['sets'] as List).cast<Map<String, dynamic>>())
      if (!(withoutSet5 && row['id'] == 'set5'))
        row['id'] == id ? {...row, ...edit} : row,
  ];
  return data;
}

/// Local work that the history export must never carry: one active draft,
/// one committed local operation and one recorded attempt.
Future<void> seedPrivateWork(LocalStore store) async {
  await store.apply(
    LocalAction(
      operationId: 'pre-op',
      target: LocalRef(store.profileId, RecordKind.bodyweight, 'native-bw'),
      action: LocalActionKind.bodyweightRecord,
      baseLocalRevision: 0,
      createdAt: OperationInstant('2026-10-15T08:00:00Z'),
      input: {'weight_kg': '70.00'},
    ),
    (tx) async {
      final ref = LocalRef(tx.profileId, RecordKind.bodyweight, 'native-bw');
      final fields = {'date': '2026-10-15', 'weight_kg': '70.00'};
      final revision = await tx.writeRevision(ref, localBytes(fields));
      await tx.putRecord(ref, revision, fields);
      return {'revision': revision};
    },
  );
  await store.writeTransaction((tx) async {
    await tx.putLocalState(
      LocalStateKind.draft,
      'active',
      localBytes({'draftId': 'pre-draft', 'planned': 'kept'}),
      expectedRevision: 0,
    );
    await tx
        .execute('INSERT INTO operation_attempts VALUES(?,?,?,?,?,?,?,?,?,?)', [
          tx.profileId,
          'bodyweight',
          'pre-op',
          'attempt-1',
          'synthetic-translation/1',
          Uint8List.fromList(utf8.encode('{"synthetic":true}')),
          'synthetic-hash',
          Uint8List.fromList(utf8.encode('{}')),
          null,
          '2026-10-15T08:01:00Z',
        ]);
  });
}

void main() {
  test(
    'document export publishes complete local original and keeps it on cancel, provider failure and changed readback',
    () async {
      final out = await Directory.systemTemp.createTemp(
        'alkion-export-documents-',
      );
      try {
        final documents = FakeDocuments(out);
        final delivery = DocumentExportDelivery(documents, directory: out);
        final bytes = Uint8List.fromList([0, 10, 255, 44]);
        final saved = await delivery.deliver(bytes, 'synthetic.json');
        expect(saved.outcome, ExportOutcome.providerVerified);
        expect(await File(documents.sources.last).readAsBytes(), bytes);
        documents.cancelSave = true;
        final cancelled = await delivery.deliver(bytes, 'synthetic.json');
        expect(cancelled.outcome, ExportOutcome.cancelled);
        expect(await File(cancelled.path!).readAsBytes(), bytes);
        documents.cancelSave = false;
        documents.saveError = const DocumentException(
          'document_permission_denied',
        );
        await expectLater(
          delivery.deliver(bytes, 'synthetic.json'),
          throwsA(isA<DocumentException>()),
        );
        expect(await File(documents.sources.last).readAsBytes(), bytes);
        documents.saveError = null;
        documents.corruptReadback = true;
        await expectLater(
          delivery.deliver(
            Uint8List.fromList(List.filled(100, 42)),
            'synthetic.json',
          ),
          throwsA(isA<DocumentException>()),
        );
        expect(
          await File(documents.sources.last).readAsBytes(),
          List.filled(100, 42),
        );
      } finally {
        await out.delete(recursive: true);
      }
    },
  );

  test(
    'AC-16 history sharing: exact loads or explicit unavailable, no IDs or recovery evidence',
    () async {
      final h = await StoreHarness.open('export-history');
      try {
        await seedPrivateWork(h.store);
        // Rows without catalog bytes, on purpose: the export's branch for sets
        // without catalog evidence (exact `weight_kg`/`reps` text).
        await seedStoredRows(h.store, richData(withoutSet5: true));
        await seedStoredRows(h.store, fixtureData(seams));
        final service = ExportService(h.store);
        final bytes = (await service.historyBytes(
          from: '2026-02-01',
          to: '2026-12-31',
        ))!;
        final doc = decode(bytes);
        expect(doc['format'], historyExportFormat);
        expect(doc['importable'], isFalse);
        expect(containsKey(doc, 'id'), isFalse);
        expect(containsKey(doc, 'source_revision_id'), isFalse);
        final text = utf8.decode(bytes);
        for (final private in [
          'pre-draft',
          'pre-op',
          'attempt-1',
          'native-bw',
          'set1',
          's1',
        ]) {
          expect(text.contains(private), isFalse, reason: private);
        }
        expect(text, contains('"value": "80.125000000000000001"'));
        final coverage = doc['coverage'] as Map;
        expect(coverage['sessions_without_qualified_date_excluded'], 1);
        expect(coverage['sets_with_unavailable_load'], 2);
        expect(coverage['sessions_with_uncertain_order'], 1);
        final allSets = [
          for (final s in doc['sessions'] as List)
            for (final e in (s as Map)['exercises'] as List)
              for (final set in (e as Map)['sets'] as List) set as Map,
        ];
        expect(allSets, hasLength(11));
        final unknown = allSets.where(
          (s) => (s['weight_kg'] as Map)['state'] == 'empty',
        );
        expect(unknown.map((s) => (s['weight_kg'] as Map)['value']).toSet(), {
          null,
        });
        expect(
          await service.historyBytes(from: '2030-01-01', to: '2030-12-31'),
          isNull,
        );
        final out = await Directory.systemTemp.createTemp('alkion-export-out-');
        try {
          final empty = await ExportService(
            h.store,
            delivery: DirectoryExportDelivery(out),
          ).exportHistory(from: DateTime(2030), to: DateTime(2030, 12, 31));
          expect(empty.outcome, ExportOutcome.empty);
          expect(out.listSync(), isEmpty);
        } finally {
          await out.delete(recursive: true);
        }
      } finally {
        await h.close();
      }
    },
  );

  test('AC-16 directory publication is atomic and never overwrites', () async {
    final out = await Directory.systemTemp.createTemp('alkion-export-out-');
    try {
      final delivery = DirectoryExportDelivery(out);
      final bytes = Uint8List.fromList([0, 10, 255, 44]);
      final saved = await delivery.deliver(bytes, 'alkion-synthetic.bin');
      expect(saved.outcome, ExportOutcome.saved);
      expect(await File(saved.path!).readAsBytes(), bytes);
      Matcher exists() => throwsA(
        isA<StoreException>().having(
          (e) => e.category,
          'c',
          'export_destination_exists',
        ),
      );
      await expectLater(
        delivery.deliver(bytes, 'alkion-synthetic.bin'),
        exists(),
      );
      // An unrelated file already holding the name is never replaced, even
      // without any pre-check: exclusive publication refuses it.
      final occupied = File('${out.path}/alkion-occupied.bin');
      await occupied.writeAsString('pre-existing user file', flush: true);
      await expectLater(
        delivery.deliver(bytes, 'alkion-occupied.bin'),
        exists(),
      );
      expect(await occupied.readAsString(), 'pre-existing user file');
      expect(
        out.listSync().map((e) => e.path).where((p) => p.contains('.partial')),
        isEmpty,
      );
      expect(out.listSync(), hasLength(2));
    } finally {
      await out.delete(recursive: true);
    }
  });

  test(
    'history order is deterministic; tied ordinals are flagged uncertain',
    () async {
      final h = await StoreHarness.open('export-history-ties');
      try {
        // set2 takes set1's ordinal: a tie inside one exercise of s1. Rows
        // without catalog bytes, on purpose: the export's order and tie
        // branch for sets without catalog evidence.
        await seedStoredRows(
          h.store,
          richData(id: 'set2', edit: {'set_number': 1, 'weight_kg': '82.5000'}),
        );
        final service = ExportService(h.store);
        Map<String, dynamic> session(Map<String, dynamic> doc, String date) =>
            (doc['sessions'] as List).cast<Map<String, dynamic>>().singleWhere(
              (s) => s['date'] == date,
            );
        final first = decode(
          (await service.historyBytes(from: '2026-02-01', to: '2026-03-31'))!,
        );
        final second = decode(
          (await service.historyBytes(from: '2026-02-01', to: '2026-03-31'))!,
        );
        expect(session(first, '2026-02-28')['order_uncertain'], isTrue);
        expect(session(first, '2026-03-01')['order_uncertain'], isFalse);
        expect((first['coverage'] as Map)['sessions_with_uncertain_order'], 1);
        first.remove('exported_at');
        second.remove('exported_at');
        expect(second, first);
        final tiedLoads = [
          for (final set
              in ((session(first, '2026-02-28')['exercises'] as List).first
                      as Map)['sets']
                  as List)
            ((set as Map)['weight_kg'] as Map)['value'],
        ];
        // Tie-break by stored id, then the second exercise group follows.
        expect(tiedLoads, ['80.125000000000000001', '82.5000']);
      } finally {
        await h.close();
      }
    },
  );

  group('spreadsheet', () {
    late StoreHarness h;
    late CatalogOwnedSelection curl, press;
    setUp(() async {
      h = await StoreHarness.open('export-csv');
      final bundle = syntheticCatalogBundle();
      curl = await seedCatalogExercise(h.store, bundle, SyntheticVariant.curl);
      press = await seedCatalogExercise(
        h.store,
        bundle,
        SyntheticVariant.standingPress,
      );
    });
    tearDown(() => h.close());

    Future<List<String>> csv() async => _csvLines(
      (await ExportService(h.store).historyBytes(
        from: '2026-01-01',
        to: '2026-12-31',
        format: HistoryFileFormat.csv,
      ))!,
    );
    Future<void> note(String id, String text) => h.store.writeTransaction(
      (tx) => tx.execute('UPDATE sessions SET notes=? WHERE id=?', [text, id]),
    );

    test(
      'the columns, a byte order mark, CRLF and a file named .csv',
      () async {
        await finishCatalogWorkout(h.store, 'w', DateTime(2026, 12, 7), [
          (curl, '60', '8', false),
        ]);
        expect(await csv(), [
          _header,
          '2026-12-07,Synthetic,Neutral dumbbell curl,,,1,working,60,kg,'
              'reported_mass,8,,,,,2,50,',
        ]);
        final out = await Directory.systemTemp.createTemp('alkion-export-csv-');
        try {
          final saved =
              await ExportService(
                h.store,
                delivery: DirectoryExportDelivery(out),
              ).exportHistory(
                from: DateTime(2026),
                to: DateTime(2026, 12, 31),
                format: HistoryFileFormat.csv,
              );
          expect(
            saved.path,
            matches(r'alkion-history-2026-01-01_2026-12-31-\d{8}T\d{6}Z\.csv$'),
          );
        } finally {
          await out.delete(recursive: true);
        }
      },
    );

    test('a load stays as recorded in its own unit, kg or lb', () async {
      await finishCatalogWorkout(h.store, 'w', DateTime(2026, 12, 7), [
        (curl, '62.50', '8', false),
      ]);
      final sessions = SessionRepository.local(h.store);
      final first = (await sessions.setsForSession('w')).first;
      await sessions.preloadCatalogDependencies(curl.selection);
      await sessions.commitPrepared(
        sessions.prepareCatalogSetAdd(
          sessionId: 'w',
          workoutRevision: first.workoutRevision!,
          evidence: CatalogSetEvidence(
            selection: curl.selection,
            metrics: loadAndReps('135', '5', unit: 'lb'),
          ),
          blockId: first.blockId!,
        ),
      );
      final lines = await csv();
      expect(lines[1], contains(',1,working,62.50,kg,reported_mass,8,'));
      expect(lines[2], contains(',2,working,135,lb,reported_mass,5,'));
    });

    test('drops follow their set with its number, a warm-up says so, and '
        'sets count per exercise over the workout', () async {
      await finishCatalogWorkout(
        h.store,
        'w',
        DateTime(2026, 12, 7),
        [
          (curl, '20', '10', true),
          (press, '40', '10', false),
          (curl, '60', '8', false),
        ],
        drops: const {
          2: [('47.5', '8'), ('37.5', '7')],
        },
        supersets: {curl.exercise.id: 'x', press.exercise.id: 'x'},
      );
      // exercise, superset, set, type, load, reps, rir
      expect(
        [
          for (final line in (await csv()).skip(1))
            [
              for (final i in const [2, 4, 5, 6, 7, 10, 15]) line.split(',')[i],
            ].join('|'),
        ],
        [
          'Neutral dumbbell curl|1|1|warmup|20|10|',
          '${press.selection.displayLabel}|1|1|working|40|10|2',
          'Neutral dumbbell curl|1|2|working|60|8|2',
          'Neutral dumbbell curl|1|2|drop|47.5|8|',
          'Neutral dumbbell curl|1|2|drop|37.5|7|',
        ],
      );
    });

    test('a set without catalog data gives its weight and reps, and what is '
        'unknown stays empty', () async {
      // Rows without catalog bytes, on purpose.
      await seedStoredRows(h.store, richData(withoutSet5: true));
      await seedStoredRows(h.store, fixtureData(seams));
      final rows = [for (final l in (await csv()).skip(1)) l.split(',')];
      final known = rows.singleWhere((r) => r[7] == '80.125000000000000001');
      expect(known.sublist(8, 10), ['kg', '']);
      final unknown = rows.where((r) => r[7].isEmpty).toList();
      expect(unknown, hasLength(2));
      for (final r in unknown) {
        expect(r.sublist(8, 10), ['', '']);
      }
      for (final r in rows) {
        expect(r.sublist(11, 15), ['', '', '', '']);
      }
    });

    test('each workout carries its own notes, which the JSON export leaves '
        'out', () async {
      await finishCatalogWorkout(h.store, 'b', DateTime(2026, 12, 9), [
        (curl, '60', '8', false),
      ]);
      await finishCatalogWorkout(h.store, 'a', DateTime(2026, 12, 7), [
        (curl, '60', '8', false),
      ]);
      await note('a', 'first');
      await note('b', 'second, "slow"\nnext line');
      final lines = await csv();
      expect(lines[1], startsWith('2026-12-07,'));
      expect(lines[1], endsWith(',50,first'));
      expect(lines[2], startsWith('2026-12-09,'));
      expect(lines[2], endsWith(',50,"second, ""slow""\nnext line"'));
      final json = utf8.decode(
        (await ExportService(
          h.store,
        ).historyBytes(from: '2026-12-01', to: '2026-12-31'))!,
      );
      expect(json, isNot(contains('notes')));
      expect(json, isNot(contains('second')));
    });

    test('workouts without a set leave nothing to save', () {
      final document = _oneSet();
      ((document['sessions'] as List).single as Map)['exercises'] = const [];
      expect(historyCsvBytes(document, [null]), isNull);
    });

    test('commas, quotes and line breaks are quoted', () {
      final lines = _csvLines(
        historyCsvBytes(_oneSet(label: 'Legs, heavy', name: 'The "big" one'), [
          'one\r\ntwo',
        ])!,
      );
      expect(
        lines.skip(1).join('\r\n'),
        '2026-12-07,"Legs, heavy","The ""big"" one",,,1,,,,,,,,,,,,"one\r\ntwo"',
      );
    });

    test('text that reads as a formula gets an apostrophe, a number does '
        'not', () {
      for (final start in ['=', '+', '-', '@', '\t', '\r']) {
        final text = utf8.decode(
          historyCsvBytes(_oneSet(name: '${start}x'), [null])!,
        );
        expect(text, contains("'${start}x"), reason: start);
      }
      final lines = _csvLines(
        historyCsvBytes(
          _oneSet(
            set: {
              'weight_kg': {'value': '-5', 'state': 'valid'},
            },
          ),
          ['=1+1'],
        )!,
      );
      expect(lines[1], "2026-12-07,Legs,Squat,,,1,,-5,kg,,,,,,,,,'=1+1");
    });

    test('duration and distance carry their units, and accents survive', () {
      Map<String, Object?> metric(String raw, String unit) => {
        'state': 'valid',
        'raw': raw,
        'unit': unit,
      };
      final lines = _csvLines(
        historyCsvBytes(
          _oneSet(
            name: 'Développé',
            set: {
              'measurements': {
                'duration': metric('90', 's'),
                'distance': metric('400', 'm'),
              },
            },
          ),
          [null],
        )!,
      );
      expect(lines[1], '2026-12-07,Legs,Développé,,,1,,,,,,90,s,400,m,,,');
    });
  });

  group('supersets and drop sets S15', () {
    late StoreHarness h;
    late CatalogOwnedSelection curl, press;
    setUp(() async {
      h = await StoreHarness.open('export-supersets');
      final bundle = syntheticCatalogBundle();
      curl = await seedCatalogExercise(h.store, bundle, SyntheticVariant.curl);
      press = await seedCatalogExercise(
        h.store,
        bundle,
        SyntheticVariant.standingPress,
      );
    });
    tearDown(() => h.close());

    Future<Uint8List> export() async => exportBytes(
      (await h.store.readTransaction(
        (tx) => buildHistoryExport(
          tx,
          from: '2026-12-01',
          to: '2026-12-31',
          exportedAt: '2026-12-23T08:00:00Z',
        ),
      ))!,
    );
    List<Map<dynamic, dynamic>> exercises(Uint8List bytes) =>
        (((decode(bytes)['sessions'] as List).single as Map)['exercises']
                as List)
            .cast();

    test('a workout without either exports byte for byte as before', () async {
      await finishCatalogWorkout(h.store, 'w', DateTime(2026, 12, 7), [
        (curl, '60', '8', false),
      ]);
      expect(utf8.decode(await export()), _plainExport);
    });

    test('a set holds its drops and an exercise the number of its superset, '
        'also in a section of its own', () async {
      await finishCatalogWorkout(
        h.store,
        'w',
        DateTime(2026, 12, 7),
        [(curl, '60', '8', false), (press, '40', '10', false)],
        drops: const {
          0: [('47.5', '8'), ('37.5', '7')],
        },
        supersets: {curl.exercise.id: 'x', press.exercise.id: 'x'},
      );
      // A set of the first exercise, added later at the end.
      final sessions = SessionRepository.local(h.store);
      final first = (await sessions.setsForSession('w')).first;
      await sessions.preloadCatalogDependencies(curl.selection);
      await sessions.commitPrepared(
        sessions.prepareCatalogSetAdd(
          sessionId: 'w',
          workoutRevision: first.workoutRevision!,
          evidence: CatalogSetEvidence(
            selection: curl.selection,
            metrics: loadAndReps('35', '8'),
          ),
          blockId: first.blockId!,
        ),
      );
      final bytes = await export();
      final all = exercises(bytes);
      expect([for (final e in all) e['superset']], [1, 1, 1]);
      final sets = [for (final e in all) ...(e['sets'] as List).cast<Map>()];
      expect(sets.first['drops'], [
        for (final (load, reps) in [('47.5', '8'), ('37.5', '7')])
          {
            for (final MapEntry(:key, :value) in loadAndReps(
              load,
              reps,
            ).entries)
              key: value.toJson(),
          },
      ]);
      expect(sets.skip(1).any((set) => set.containsKey('drops')), isFalse);
      expect(containsKey(decode(bytes), 'superset_id'), isFalse);
    });
  });
}

const _header =
    'date,workout,exercise,setup,superset,set,type,load,load_unit,'
    'load_convention,reps,duration,duration_unit,distance,distance_unit,rir,'
    'workout_minutes,workout_notes';

/// The lines of [bytes] after the byte order mark, without the last CRLF.
List<String> _csvLines(Uint8List bytes) {
  expect(bytes.take(3), [0xEF, 0xBB, 0xBF]);
  final text = utf8.decode(bytes.sublist(3));
  expect(text, endsWith('\r\n'));
  return text.substring(0, text.length - 2).split('\r\n');
}

/// A document of one session with one set, as `buildHistoryExport` shapes it.
Map<String, Object?> _oneSet({
  String label = 'Legs',
  String name = 'Squat',
  Map<String, Object?> set = const {},
}) => {
  'sessions': [
    {
      'date': '2026-12-07',
      'label': label,
      'duration_min': {'value': null, 'state': 'unavailable'},
      'exercises': [
        {
          'name': name,
          'sets': [set],
        },
      ],
    },
  ],
};

/// The export of one plain workout, from the exporter before drops and
/// supersets existed.
const _plainExport = r'''
{
  "format": "alkion-history-export",
  "version": 2,
  "kind": "history-share",
  "importable": false,
  "exported_at": "2026-12-23T08:00:00Z",
  "unit": "kg",
  "date_range": {
    "from": "2026-12-01",
    "to": "2026-12-31"
  },
  "sessions": [
    {
      "date": "2026-12-07",
      "label": "Synthetic",
      "duration_min": {
        "value": 50,
        "state": "valid"
      },
      "order_uncertain": false,
      "exercises": [
        {
          "name": "Neutral dumbbell curl",
          "muscle_group": "",
          "execution": {
            "label": "Neutral dumbbell curl",
            "setup": "",
            "setup_ordinal": 1,
            "measurement_profile": {
              "format": "alkion-catalog-measurement-profile",
              "version": 1,
              "key": "load_reps",
              "requiredMetrics": [
                "reported_load",
                "repetitions"
              ],
              "optionalMetrics": [],
              "progressionPolicy": "load_reps_only"
            },
            "resistance_source": "external",
            "load_convention": "reported_mass"
          },
          "sets": [
            {
              "measurements": {
                "repetitions": {
                  "state": "valid",
                  "raw": "8",
                  "unit": "count"
                },
                "reported_load": {
                  "state": "valid",
                  "raw": "60",
                  "unit": "kg"
                }
              },
              "rir": {
                "value": 2,
                "state": "valid"
              },
              "warmup": {
                "value": false,
                "state": "valid"
              },
              "captured_top_set": {
                "value": false,
                "state": "valid"
              },
              "captured_pr": {
                "value": false,
                "state": "valid"
              }
            }
          ]
        }
      ]
    }
  ],
  "coverage": {
    "sessions_without_qualified_date_excluded": 0,
    "sets_with_unavailable_load": 0,
    "sessions_with_uncertain_order": 0,
    "excluded": "identifiers, source evidence, drafts, outbox, attempts, reviews and recovery state",
    "load_fallback": "none; unavailable loads are never shown as zero"
  }
}
''';
