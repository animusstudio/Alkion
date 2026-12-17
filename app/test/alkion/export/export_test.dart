import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/export/alkion_exports.dart';
import 'package:alkion/export/export_service.dart';
import 'package:alkion/files/document_access.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/stored_rows.dart';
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
}
