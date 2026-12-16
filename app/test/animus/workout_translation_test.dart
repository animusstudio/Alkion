import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/animus/catalog_workout_translation.dart';
import 'package:alkion/animus/workout_translation.dart';
import 'package:alkion/catalog/catalog_bundle.dart' show catalogCanonicalJson;
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart' show localBytes;
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import '../../tool/alkion_store_recovery.dart' show syntheticProfile;

void main() {
  test(
    'all 17 actual typed canonical measurements match bytes/hash and budget',
    () {
      final root = Directory('test/fixtures/animus_workout_upload');
      final manifest =
          jsonDecode(File('${root.path}/manifest.json').readAsStringSync())
              as Map;
      var measured = 0;
      for (final raw in manifest['cases'] as List) {
        final capture = raw as Map;
        if (capture['canonical'] == null) continue;
        final golden = capture['canonical'] as Map;
        final wire = File(
          '${root.path}/${golden['request']}',
        ).readAsBytesSync();
        final encoded = AnimusCommandBytes(
          uploadMap(jsonDecode(utf8.decode(wire))),
        );
        expect(
          encoded.canonical.length,
          golden['canonical_bytes'],
          reason: capture['case'] as String,
        );
        expect(
          encoded.canonicalHash,
          golden['canonical_sha256'],
          reason: capture['case'] as String,
        );
        expect(
          encoded.withinBudget,
          (golden['canonical_bytes'] as int) <=
                  (golden['canonical_limit'] as int) &&
              wire.length <= animusWireLimit,
          reason: capture['case'] as String,
        );
        measured++;
      }
      expect(measured, 17);
    },
  );
  test(
    'typed timestamp hashing trims Dart fractional zeroes without changing frozen wire evidence',
    () {
      final request = uploadMap(
        jsonDecode(
          File(
            'test/fixtures/animus_workout_upload/10-pinned-workout-finish.request.json',
          ).readAsStringSync(),
        ),
      );
      final original = AnimusCommandBytes(request);
      (request['workout'] as Map)['finished_at'] =
          '2026-10-29T00:15:17.000000+02:00';
      final dartTime = AnimusCommandBytes(request);
      expect(dartTime.canonicalHash, original.canonicalHash);
      expect(dartTime.canonical, original.canonical);
      expect(dartTime.wireHash, isNot(original.wireHash));
    },
  );
  test(
    'actual UI metadata preserves absent, empty and text without inventing a null clear',
    () {
      final capture = uploadMap(
        jsonDecode(
          File(
            'test/fixtures/animus_workout_send_ui/finish-null-notes.request.json',
          ).readAsStringSync(),
        ),
      );
      // Measured by production Go PrepareCommand from the exact UI capture.
      // Only notes omission changes; this is not a corrected HTTP200 fixture.
      final original = AnimusCommandBytes(capture);
      expect(original.canonical.length, 7419);
      expect(
        original.canonicalHash,
        '91fb381e8185f8484387689529eb0dbe7b4ec350a267caf74e5d2822be2381f2',
      );
      final corrected = uploadMap(jsonDecode(jsonEncode(capture)));
      (uploadMap(corrected['workout'])['workout'] as Map).remove('notes');
      final omitted = AnimusCommandBytes(corrected);
      expect(omitted.canonical.length, 7415);
      expect(
        omitted.canonicalHash,
        '880f76fd6b3053ee558e4610c66bffdddb032744d00802e1c3a3e22947b8a550',
      );
      final metadata = uploadMap(uploadMap(capture['workout'])['workout']);
      expect(metadata['notes'], uploadValue(null));
      final absent = <String, dynamic>{
        'split_label': uploadMap(metadata['split_label'])['value'],
      };
      expect(nativeWorkoutMetadata(absent).containsKey('notes'), isFalse);
      for (final value in ['', 'Saved note']) {
        final mapped = nativeWorkoutMetadata({...absent, 'notes': value});
        expect(mapped['notes'], uploadValue(value));
      }
      for (final value in [null, 3, false]) {
        expect(
          () => nativeWorkoutMetadata({...absent, 'notes': value}),
          throwsFormatException,
        );
      }
    },
  );

  group('catalog workout send (v2)', () {
    // The capture's v1 requests (S10) are left to the native encoder's own
    // fixtures above: it keeps a typed value's raw object in the key order
    // Alkion sends, and the capture sent those keys sorted.
    test(
      'every captured v2 request encodes to the canonical size, hash and budget the server measured',
      () {
        var hashed = 0, sized = 0;
        for (final capture in _cases) {
          final golden = capture['canonical'] as Map?;
          if (golden == null) continue;
          final name = capture['case'] as String;
          final wire = _bytes(uploadMap(capture['request'])['file']);
          final command = uploadMap(jsonDecode(utf8.decode(wire)));
          if (![
            animusDefinitionV2,
            animusWorkoutV2,
          ].contains(command['semantic_version'])) {
            continue;
          }
          final encoded = AnimusCommandBytes(command);
          expect(encoded.wire.length, wire.length, reason: name);
          // A command the server never prepared (refused while decoding)
          // has no measured canonical form.
          if (golden['canonical_bytes'] == 0) continue;
          expect(
            encoded.canonical.length,
            golden['canonical_bytes'],
            reason: name,
          );
          expect(
            encoded.withinBudget,
            (golden['canonical_bytes'] as int) <=
                    (golden['canonical_limit'] as int) &&
                wire.length <= animusWireLimit,
            reason: name,
          );
          sized++;
          if (golden['canonical_sha256'] == null) continue;
          expect(
            encoded.canonicalHash,
            golden['canonical_sha256'],
            reason: name,
          );
          hashed++;
        }
        expect(sized, 39);
        expect(hashed, 27);
      },
    );

    test('the contract, capability and versions are the captured ones', () {
      expect(
        _manifest['translation_contract'],
        animusCatalogWorkoutTranslation,
      );
      expect(_manifest['required_capability'], animusCatalogWorkoutCapability);
      expect(_manifest['required_semantic_versions'], {
        'definitions': animusDefinitionV2,
        'workouts': animusWorkoutV2,
      });
    });

    test(
      'each prepared finish translates from its stored workout to the captured request, with its elapsed seconds in place of its start',
      () {
        final covered = <String>{};
        for (final capture in _cases) {
          final name = capture['case'] as String;
          final hash = (capture['canonical'] as Map?)?['canonical_sha256'];
          if (hash == null ||
              _request(name)['semantic_version'] != animusWorkoutV2 ||
              name == _unnormalized) {
            continue;
          }
          // The capture sent a start and no elapsed seconds; the span between
          // its start and finish is the elapsed time the app stored.
          final workout = uploadMap(_request(name)['workout']);
          final elapsed = _time(_stored(name).finish)['elapsed_seconds'];
          expect(
            DateTime.parse(workout['finished_at'] as String).difference(
              DateTime.parse(
                uploadMap(workout['draft'])['started_at'] as String,
              ),
            ),
            Duration(seconds: elapsed as int),
            reason: name,
          );
          expect(
            utf8.decode(catalogCommandBytes(_finishCommand(name)).wire),
            jsonEncode(_sentForm(name)),
            reason: name,
          );
          covered.add(name);
        }
        // Reps and load, duration, a custom exercise, warm-ups, RIR null
        // and 0, lb, optional metrics absent, missing and empty, a zero
        // load, two setups on one and two digests (C10), the server's
        // refusals and the replays.
        expect(covered, hasLength(21));
        expect(
          covered,
          containsAll([
            '05-workout-finish',
            '11-workout-two-setups-first-digest',
            '12-workout-two-setups-two-digests',
            '30-workout-optional-absent-missing-empty-zero-load',
            '46-workout-first-arrival',
          ]),
        );
      },
    );

    test(
      'each definition holds the exercise identity and targets the local exercise id',
      () {
        final workout = _translate('05-workout-finish');
        expect(
          [for (final d in workout.definitions) d.custom],
          [false, false, true],
        );
        final edited = _translate(
          '05-workout-finish',
          groups: {'Synthetic pulls', 'Synthetic group'},
        );
        final definitions = {
          '01-definition-press-create': workout.definitions[0],
          '02-definition-hold-create': workout.definitions[1],
          '03-definition-custom-row-create': workout.definitions[2],
          '39-definition-custom-row-edit': edited.definitions[2],
          '44-definition-pull-create': _translate(
            '46-workout-first-arrival',
          ).definitions.single,
        };
        for (final MapEntry(key: name, value: definition)
            in definitions.entries) {
          final request = _request(name);
          expect(uploadMap(request['target'])['id'], definition.exerciseId);
          final bytes = catalogCommandBytes(
            definition.command(
              operationId: request['operation_id'] as String,
              baseRevision: request['base_revision'] as int,
            ),
          );
          expect(bytes.wire, _requestBytes(name), reason: name);
          expect(
            bytes.canonicalHash,
            _golden(name)['canonical_sha256'],
            reason: name,
          );
        }
        // A catalog definition holds no revision pin; those travel only in
        // the workout's selections.
        expect(workout.definitions[0].body.keys, {
          'catalogNamespace',
          'exerciseId',
          'profile',
          'variantId',
        });
      },
    );

    test(
      'remote ids are the local ids, and a second translation gives the same bytes',
      () {
        final stored = _stored('05-workout-finish');
        final translation = translateCatalogWorkout(
          stored.finish,
          executionDefinitions: stored.definitions,
        );
        expect(translation.operationId, stored.finish['operation_id']);
        expect(translation.workoutId, uploadMap(stored.finish['target'])['id']);
        final sets = {
          for (final set in _sets(stored.finish)) set['id']: uploadMap(set),
        };
        final selections = {
          for (final e in translation.selections)
            e['id']: uploadMap(e['selection']),
        };
        for (final block in translation.blocks) {
          final exercise = uploadMap(block['exercise'])['id'];
          for (final set in (block['sets'] as List).map(uploadMap)) {
            expect(sets[set['id']]!['block_id'], block['id']);
            expect(sets[set['id']]!['exercise_id'], exercise);
            expect(selections[set['selection_id']]!['exerciseId'], exercise);
          }
        }
        expect(sets, hasLength(7));
        expect(
          [for (final d in translation.definitions) d.exerciseId],
          [for (final b in translation.blocks) uploadMap(b['exercise'])['id']],
        );
        final again = translateCatalogWorkout(
          _stored('05-workout-finish').finish,
          executionDefinitions: stored.definitions,
        );
        final request = _request('05-workout-finish');
        Uint8List wire(CatalogWorkoutTranslation t) => catalogCommandBytes(
          t.finishCommand(
            definitionRevisions: _bases(request),
            dependencies: _dependencies(request),
          ),
        ).wire;
        expect(wire(again), wire(translation));
      },
    );

    test(
      'the finish is normalized as the server records it, compared by canonical JSON',
      () {
        for (final (finish, read) in [
          ('05-workout-finish', '06-workout-read'),
          (_unnormalized, _unnormalized),
          ('12-workout-two-setups-two-digests', '13-workout-two-digests-read'),
        ]) {
          final response = _response(read);
          final record = uploadMap(
            uploadMap(response['record'] ?? response)['workout_v2'],
          );
          expect(
            catalogCanonicalJson(_translate(finish).normalized),
            catalogCanonicalJson({
              'selections': record['selections'],
              'blocks': record['blocks'],
            }),
            reason: finish,
          );
        }
        // Stored in the captured order: a working set first, a warm-up with
        // RIR 3, another working set, then a warm-up after working sets.
        final stored = _sets(_stored(_unnormalized).finish).take(4);
        expect(
          [for (final s in stored) (s['is_warmup'], s['rir'])],
          [(0, 2), (1, 3), (0, 0), (1, null)],
        );
        final translation = _translate(_unnormalized);
        expect(
          [
            for (final b in translation.blocks)
              for (final s in (b['sets'] as List).map(uploadMap))
                (s['set_number'], s['is_warmup'], s['rir']),
          ],
          [
            (1, true, null),
            (2, true, null),
            (3, false, 2),
            (4, false, 0),
            (5, false, null),
            (6, false, null),
            (7, false, 1),
          ],
        );
        // The client never sends the unnormalized request the server was
        // given in that case.
        expect(
          catalogCommandBytes(_finishCommand(_unnormalized)).canonicalHash,
          isNot(_golden(_unnormalized)['canonical_sha256']),
        );
      },
    );

    test(
      'stored set evidence of version 1, as an object or as nested bytes, and version 2 translate alike',
      () {
        const name = '05-workout-finish';
        for (final form in _Evidence.values) {
          final stored = _stored(name, form: form);
          final first = _sets(stored.finish).first['catalog_set_bytes'];
          switch (form) {
            case _Evidence.v2:
              expect(uploadMap(first)['version'], 2);
            case _Evidence.v1:
              expect(uploadMap(first)['version'], 1);
              expect(
                uploadMap(stored.finish['input']),
                isNot(contains('selections')),
              );
            case _Evidence.v1Bytes:
              expect(first, isA<List>());
          }
          expect(
            catalogCommandBytes(_finishCommand(name, form: form)).canonicalHash,
            AnimusCommandBytes(_sentForm(name)).canonicalHash,
            reason: form.name,
          );
        }
      },
    );

    test(
      'two setups of one exercise on two catalog digests share one definition (C10)',
      () {
        final bundles = uploadMap(_manifest['catalog_bundles']);
        for (final (name, digests) in [
          (
            '11-workout-two-setups-first-digest',
            [bundles['revision_1'], bundles['revision_1']],
          ),
          (
            '12-workout-two-setups-two-digests',
            [bundles['revision_1'], bundles['revision_2']],
          ),
        ]) {
          final translation = _translate(name);
          final selections = [
            for (final e in translation.selections) uploadMap(e['selection']),
          ];
          expect(translation.definitions, hasLength(1), reason: name);
          expect(translation.blocks, hasLength(1), reason: name);
          expect([for (final s in selections) s['bundleDigest']], digests);
          expect(
            {for (final s in selections) s['exerciseId']},
            {translation.definitions.single.exerciseId},
          );
          expect(
            {for (final s in selections) s['contextId']},
            hasLength(2),
            reason: name,
          );
        }
      },
    );

    test(
      'decimal text, units, warm-ups and RIR null versus 0 are sent as stored',
      () {
        final sets = [
          for (final b in _translate('05-workout-finish').blocks)
            ...(b['sets'] as List).map(uploadMap),
        ];
        expect(
          [for (final s in sets) s['rir']],
          [null, null, 2, 0, null, null, 1],
        );
        expect(
          [for (final s in sets) s['is_warmup']],
          [true, true, false, false, false, false, false],
        );
        expect(uploadMap(sets[2]['measurements'])['reported_load'], {
          'state': 'valid',
          'raw': '62.5',
          'unit': 'kg',
        });
        expect(uploadMap(sets[6]['measurements'])['reported_load'], {
          'state': 'valid',
          'raw': '135',
          'unit': 'lb',
        });
        // Text a number would not keep is sent as typed: neither rounded nor
        // converted.
        final stored = _stored('05-workout-finish');
        _metrics(stored.finish, 2)['reported_load'] = {
          'state': 'valid',
          'raw': '62.50',
          'unit': 'kg',
        };
        _metrics(stored.finish, 6)['reported_load'] = {
          'state': 'valid',
          'raw': '135.0',
          'unit': 'lb',
        };
        final request = _request('05-workout-finish');
        final bytes = catalogCommandBytes(
          translateCatalogWorkout(
            stored.finish,
            executionDefinitions: stored.definitions,
          ).finishCommand(
            definitionRevisions: _bases(request),
            dependencies: _dependencies(request),
          ),
        );
        for (final text in [
          '{"state":"valid","raw":"62.50","unit":"kg"}',
          '{"state":"valid","raw":"135.0","unit":"lb"}',
        ]) {
          expect(utf8.decode(bytes.wire), contains(text));
          expect(utf8.decode(bytes.canonical), contains(text));
        }
      },
    );

    test('a workout that cannot be sent stays local with a typed reason', () {
      final hold = uploadMap(_sets(_stored('05-workout-finish').finish)[4]);
      final cases = <CatalogSendRefusal, List<_Change>>{
        CatalogSendRefusal.unsupportedWorkout: [
          (f, _) => f['action'] = 'catalogWorkoutReplace',
          (f, _) => f['action'] = 'workoutFinish',
          (f, _) => f['base_local_revision'] = 1,
          (f, _) => _input(f).remove('catalog_contract'),
        ],
        CatalogSendRefusal.missingTimeEvidence: [
          (f, _) => _input(f).remove('finish_time_evidence'),
          (f, _) => _time(f)['format'] = 'alkion-other-time/1',
          (f, _) => _time(f)['finished_at'] = '2026-12-05T18:30:00',
          (f, _) => _time(f)['offset_minutes'] = 0,
          (f, _) => _time(f)['timezone'] = '',
          (f, _) => _time(f)['elapsed_seconds'] = -1,
          (f, _) => _time(f)['elapsed_seconds'] = '3600',
          // More than the server can round to minutes.
          (f, _) => _time(f)['elapsed_seconds'] = 0x7fffffffffffffff - 29,
          (f, _) => _session(f)['date'] = '2026-12-06',
        ],
        CatalogSendRefusal.missingMetric: [
          (f, _) => _metrics(f, 2).remove('repetitions'),
          (f, _) => _metrics(f, 2)['repetitions'] = {
            'state': 'empty',
            'raw': '',
            'unit': 'count',
          },
          (f, _) => _metrics(f, 4)['duration'] = {
            'state': 'missing',
            'raw': null,
            'unit': 's',
          },
        ],
        CatalogSendRefusal.metricState: [
          (f, _) => _metrics(f, 5)['repetitions'] = {
            'state': 'invalid',
            'raw': '5x',
            'unit': 'count',
          },
          (f, _) => _metrics(f, 5)['repetitions'] = {
            'state': 'unavailable',
            'raw': null,
            'unit': 'count',
          },
          (f, _) => _metrics(f, 2)['reported_load'] = {
            'state': 'nullValue',
            'raw': null,
            'unit': 'kg',
          },
        ],
        CatalogSendRefusal.invalidValues: [
          (f, _) => _set(f, 2)['rir'] = 6,
          (f, _) => _set(f, 2)['rir'] = '2',
          (f, _) => _set(f, 2)['is_warmup'] = true,
          (f, _) => _set(f, 2)['id'] = 'not-an-id',
          (f, _) => _set(f, 3)['id'] = _set(f, 2)['id'],
          (f, _) => _set(f, 2)['block_id'] = null,
          (f, _) => _set(f, 2)['exercise_id'] = hold['exercise_id'],
          (f, _) => _set(f, 4)['block_id'] = _set(f, 2)['block_id'],
          (f, _) => f['operation_id'] = 'not-an-id',
          (f, _) => _metrics(f, 2)['duration'] = {
            'state': 'valid',
            'raw': '45',
            'unit': 's',
          },
          (f, _) => _input(f).remove('selections'),
          (f, _) => _session(f)['split_label'] = 3,
          (f, _) => _input(f)['sets'] = <Object?>[],
          (f, _) {
            for (final set in _sets(f)) {
              set['is_warmup'] = 1;
              set['rir'] = null;
            }
          },
        ],
        CatalogSendRefusal.unsupportedExercise: [
          (f, _) => _set(f, 2)['catalog_set_bytes'] = null,
          (_, d) => d.remove(_rowId),
          (_, d) => d[_rowId] = CatalogExecutionDefinition(
            profile: CatalogMeasurementProfileEvidence.forKey(
              'reps_duration_optional_load',
            ),
            displayLabel: 'Synthetic custom row',
          ).toJson(),
          (_, d) => d[_rowId] = [1, 2, 3],
          (f, _) {
            // Another setup of the bar press naming the floor hold's variant:
            // the two setups no longer share one definition.
            final objects = _alkionObjects('selections');
            final other = CatalogSelectionEvidence.fromJson({
              ...uploadMap(objects['press_r1_close_grip']),
              'variantId': uploadMap(objects['hold_r1_default'])['variantId'],
            });
            _carried(f)[other.digest] = other.toJson();
            _evidence(f, 3)['selectionDigest'] = other.digest;
          },
        ],
        CatalogSendRefusal.tooLarge: [
          (f, _) => _input(f)['sets'] = [
            for (var i = 0; i <= animusWorkoutSetLimit; i++)
              {..._set(f, 2), 'id': _id(i)},
          ],
          (f, _) => _input(f)['sets'] = [
            for (var i = 0; i <= animusWorkoutBlockLimit; i++)
              {..._set(f, 2), 'id': _id(i), 'block_id': _id(1000 + i)},
          ],
          // Under the wire budget, but each `<` is six canonical bytes.
          (f, _) => _session(f)['split_label'] = '<' * 200000,
          // A custom definition over its 64 KiB canonical budget.
          (_, d) => d[_rowId] = CatalogExecutionDefinition(
            profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
            displayLabel: 'Synthetic custom row',
            personalGroups: {
              for (var i = 0; i < 100; i++) 'Synthetic ${'g' * 990} $i',
            },
          ).toJson(),
        ],
      };
      for (final MapEntry(key: reason, value: changes) in cases.entries) {
        for (final (index, change) in changes.indexed) {
          final stored = _stored('05-workout-finish');
          final definitions = {...stored.definitions};
          change(stored.finish, definitions);
          expect(
            () => translateCatalogWorkout(
              stored.finish,
              executionDefinitions: definitions,
            ),
            throwsA(
              isA<CatalogWorkoutRefused>().having(
                (e) => e.reason,
                'reason',
                reason,
              ),
            ),
            reason: '${reason.name} #$index',
          );
        }
      }
      // The most elapsed seconds the server takes are sent as stored.
      final longest = _stored('05-workout-finish');
      _time(longest.finish)['elapsed_seconds'] = 0x7fffffffffffffff - 30;
      expect(
        translateCatalogWorkout(
          longest.finish,
          executionDefinitions: longest.definitions,
        ).elapsedSeconds,
        0x7fffffffffffffff - 30,
      );
      // The sender's own over-budget commands are refused as well.
      for (final name in [
        '51-workout-canonical-budget',
        '52-workout-wire-budget',
      ]) {
        expect(
          () => catalogCommandBytes(_request(name)),
          throwsA(
            isA<CatalogWorkoutRefused>().having(
              (e) => e.reason,
              'reason',
              CatalogSendRefusal.tooLarge,
            ),
          ),
          reason: name,
        );
      }
    });

    test(
      'a lone surrogate in stored text is sent as U+FFFD, as the server reads it',
      () {
        final stored = _stored('05-workout-finish');
        _session(stored.finish)['split_label'] =
            'Synthetic \uD800 push \u{1F4AA}';
        // Another setup of the bar press, whose context label holds one.
        final objects = _alkionObjects('selections');
        final other = CatalogSelectionEvidence.fromJson({
          ...uploadMap(objects['press_r1_close_grip']),
          'contextLabel': 'Synthetic \uDC00 grip',
        });
        _carried(stored.finish)[other.digest] = other.toJson();
        _evidence(stored.finish, 3)['selectionDigest'] = other.digest;
        final row = CatalogSelectionEvidence.fromJson(
          uploadMap(objects['custom_row']),
        );
        final translation = translateCatalogWorkout(
          stored.finish,
          executionDefinitions: {
            ...stored.definitions,
            _rowId: CatalogExecutionDefinition(
              profile: row.profile,
              displayLabel: 'Synthetic \uD800 row',
              personalGroups: {'Synthetic \uDBFF'},
            ).toJson(),
          },
        );
        final request = _request('05-workout-finish');
        for (final (command, texts) in [
          (
            translation.finishCommand(
              definitionRevisions: _bases(request),
              dependencies: _dependencies(request),
            ),
            ['"Synthetic \uFFFD push \u{1F4AA}"', '"Synthetic \uFFFD grip"'],
          ),
          (
            translation.definitions[2].command(operationId: _id(3)),
            ['"Synthetic \uFFFD row"', '"Synthetic \uFFFD"'],
          ),
        ]) {
          final bytes = catalogCommandBytes(command);
          for (final form in [bytes.wire, bytes.canonical]) {
            final text = utf8.decode(form);
            expect(text, isNot(contains(RegExp(r'\\u[dD][89a-fA-F]'))));
            for (final t in texts) {
              expect(text, contains(t));
            }
          }
        }
        expect(
          catalogCanonicalJson(translation.normalized),
          contains('"Synthetic \uFFFD grip"'),
        );
      },
    );

    test(
      'a v2 instant keeps the nine fractional digits the server reads, and a v1 instant its own',
      () {
        final request = _request('05-workout-finish');
        final workout = request['workout'] as Map;
        for (final (stored, canonical) in [
          ('00.1234567891234+01:00', '00.123456789+01:00'),
          ('00.1200000009+01:00', '00.12+01:00'),
          ('00.0000000001+01:00', '00+01:00'),
        ]) {
          workout['finished_at'] = '2026-12-05T18:30:$stored';
          (workout['draft'] as Map)['started_at'] = '2026-12-05T17:30:$stored';
          final bytes = AnimusCommandBytes(request);
          final text = utf8.decode(bytes.canonical);
          expect(text, contains('"finished_at":"2026-12-05T18:30:$canonical"'));
          expect(text, contains('"started_at":"2026-12-05T17:30:$canonical"'));
          expect(
            utf8.decode(bytes.wire),
            contains('"finished_at":"2026-12-05T18:30:$stored"'),
          );
        }
        final native = uploadMap(
          jsonDecode(
            File(
              'test/fixtures/animus_workout_upload/10-pinned-workout-finish.request.json',
            ).readAsStringSync(),
          ),
        );
        (native['workout'] as Map)['finished_at'] =
            '2026-10-29T00:15:17.1234567891+02:00';
        expect(
          utf8.decode(AnimusCommandBytes(native).canonical),
          contains('"2026-10-29T00:15:17.1234567891+02:00"'),
        );
      },
    );

    test(
      'a custom exercise finish the app writes translates from its store',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'alkion-catalog-translation-',
        );
        final profile = await syntheticProfile(root);
        final store = await LocalStore.open(
          profile: profile,
          expectedProfileId: profile.profileId,
          schema: catalogExecutionSchemaRegistry(),
        );
        try {
          final catalog = CatalogExecutionRepository.local(store);
          final owned = await catalog.commitPrepared(
            await catalog.prepareSelection(
              displayLabel: 'Synthetic custom press',
              customId: const Uuid().v4(),
              profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
              personalGroups: {'Synthetic group'},
              resistanceSource: 'external',
              loadConvention: 'reported_mass',
            ),
          );
          SetState set(String load, {required bool warmup, int? rir}) =>
              SetState(
                id: const Uuid().v4(),
                weightKg: 20,
                reps: 8,
                rir: rir,
                isWarmup: warmup,
                done: true,
                catalog: CatalogSetEvidence(
                  selection: owned.selection,
                  metrics: {
                    'reported_load': CatalogMetricEvidence.fromInput(
                      load,
                      metric: 'reported_load',
                      unit: 'kg',
                    ),
                    'repetitions': CatalogMetricEvidence.fromInput(
                      '8',
                      metric: 'repetitions',
                      unit: 'count',
                    ),
                  },
                ),
              );
          final at = DateTime.utc(2026, 10, 30, 14, 51, 50, 666, 62);
          final drafts = DraftStore.local(store);
          await drafts.load();
          final controller = ActiveSessionController(draftStore: drafts)
            ..seedForTest(
              SessionDraft(
                templateId: null,
                name: 'Synthetic',
                focus: '',
                startedAt: at.subtract(const Duration(seconds: 3725)),
                blocks: [
                  BlockState(
                    exercise: owned.exercise,
                    resolved: ResolvedSlot(
                      exercise: owned.exercise,
                      workSets: 1,
                      warmupSets: 1,
                      repLow: 8,
                      repHigh: 8,
                      rirLow: null,
                      rirHigh: null,
                      rirPolicy: 'off',
                    ),
                    warmupSets: [set('20', warmup: true)],
                    workingSets: [
                      set('20.000000000000001', warmup: false, rir: 0),
                    ],
                    expanded: true,
                    catalogSelection: owned.selection,
                    catalogDependencies: owned.dependencies,
                  ),
                ],
              ),
            );
          final String id;
          try {
            await controller.flushPersistence();
            final workouts = WorkoutRepository.local(store);
            controller.prepareFinish(workouts, at: at);
            id = await controller.commitFinish(workouts);
          } finally {
            controller.dispose();
          }
          final operation = await store.get(
            'SELECT action,input_bytes FROM operations WHERE target_id=?',
            [id],
          );
          expect(operation['action'], 'catalogWorkoutFinish');
          final exercise = await store.get(
            'SELECT execution_definition_bytes FROM exercises WHERE id=?',
            [owned.exercise.id],
          );
          final translation = translateCatalogWorkout(
            uploadMap(
              jsonDecode(
                utf8.decode((operation['input_bytes'] as List).cast<int>()),
              ),
            ),
            executionDefinitions: {
              owned.exercise.id: exercise['execution_definition_bytes'],
            },
          );
          expect(translation.workoutId, id);
          expect(translation.finishedAt, '2026-10-30T14:51:50.666062Z');
          expect(translation.elapsedSeconds, 3725);
          final definition = translation.definitions.single;
          expect(definition.exerciseId, owned.exercise.id);
          expect(definition.body, {
            'displayLabel': 'Synthetic custom press',
            'personalGroups': ['Synthetic group'],
            'profile': owned.selection.profile.toJson(),
          });
          expect(
            translation.selections.single['selection'],
            owned.selection.toJson(),
          );
          final sets = (translation.blocks.single['sets'] as List)
              .map(uploadMap)
              .toList();
          expect(
            [for (final s in sets) (s['is_warmup'], s['rir'])],
            [(true, null), (false, 0)],
          );
          expect(
            uploadMap(
              uploadMap(sets[1]['measurements'])['reported_load'],
            )['raw'],
            '20.000000000000001',
          );
          final bytes = catalogCommandBytes(
            translation.finishCommand(
              definitionRevisions: {owned.exercise.id: 1},
            ),
          );
          // The stored finish and elapsed timer, and no invented start.
          for (final text in [
            '"elapsed_seconds":3725',
            '"started_at":null',
            '"finished_at":"2026-10-30T14:51:50.666062Z"',
          ]) {
            expect(utf8.decode(bytes.canonical), contains(text));
          }
        } finally {
          await store.close();
          await root.delete(recursive: true);
        }
      },
    );
  });
}

const _catalogFixtures = 'test/fixtures/animus_catalog_workout_upload';

// The capture's finish whose stored order the client normalizes first.
const _unnormalized = '08-workout-unnormalized-finish';

// The synthetic custom row exercise of the capture.
const _rowId = '60367f16-9760-56bb-962c-e56a8f1eca24';

List<int> _bytes(Object? file) =>
    File('$_catalogFixtures/$file').readAsBytesSync();

Map<String, dynamic> _fixture(Object? file) =>
    uploadMap(jsonDecode(utf8.decode(_bytes(file))));

final _manifest = _fixture('manifest.json');

final _cases = (_manifest['cases'] as List).map(uploadMap).toList();

final _alkion = _fixture('alkion-selections.json');

Map<String, dynamic> _alkionObjects(String table) => uploadMap(_alkion[table]);

Map<String, dynamic> _case(String name) =>
    _cases.singleWhere((c) => c['case'] == name);

Map<String, dynamic> _golden(String name) =>
    uploadMap(_case(name)['canonical']);

List<int> _requestBytes(String name) =>
    _bytes(uploadMap(_case(name)['request'])['file']);

Map<String, dynamic> _request(String name) =>
    _fixture(uploadMap(_case(name)['request'])['file']);

Map<String, dynamic> _response(String name) =>
    _fixture(uploadMap(_case(name)['response'])['file']);

String _id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

/// How a stored finish holds its set evidence: `alkion-catalog-set` version
/// 2 beside the selections it names, version 1 embedding its selection, or
/// version 1 as the nested bytes of the older writers.
enum _Evidence { v2, v1, v1Bytes }

typedef _Change =
    void Function(
      Map<String, dynamic> finish,
      Map<String, Object?> definitions,
    );

/// The finish the app stores for the workout a captured request sends, and
/// the stored execution definitions of its custom exercises; the shape
/// `WorkoutRepository.prepareFinish` writes, read back from its canonical
/// bytes. The selections and metrics are Alkion's own objects
/// (`alkion-selections.json`), except a selection the capture constructed
/// (the case's note says how), which is the request's. The request supplies
/// the ids, warm-up flags, RIR, order and split label; the time evidence is
/// its finish instant at its offset, with the seconds since its start as the
/// elapsed seconds.
({Map<String, dynamic> finish, Map<String, Object?> definitions}) _stored(
  String name, {
  _Evidence form = _Evidence.v2,
  Set<String> groups = const {'Synthetic group'},
}) {
  final request = _request(name), constructed = _case(name)['constructed'];
  final workout = uploadMap(request['workout']);
  final draft = uploadMap(workout['draft']);
  Map<String, dynamic> own(Object? object, String table) {
    final known = [
      for (final value in _alkionObjects(table).values)
        if (catalogCanonicalJson(value) == catalogCanonicalJson(object))
          uploadMap(value),
    ];
    if (known.isEmpty && constructed != null) return uploadMap(object);
    expect(known, isNotEmpty, reason: '$name: not an Alkion object');
    return known.first;
  }

  final selections = {
    for (final e in (draft['selections'] as List).map(uploadMap))
      e['id']: CatalogSelectionEvidence.fromJson(
        own(e['selection'], 'selections'),
      ),
  };
  final evidence = <CatalogSetEvidence>[];
  final sets = <Map<String, Object?>>[];
  for (final block in (draft['blocks'] as List).map(uploadMap)) {
    for (final set in (block['sets'] as List).map(uploadMap)) {
      final written = CatalogSetEvidence(
        selection: selections[set['selection_id']]!,
        metrics: {
          for (final MapEntry(:key, :value) in uploadMap(
            set['measurements'],
          ).entries)
            key: CatalogMetricEvidence.fromJson(own(value, 'metrics')),
        },
      );
      evidence.add(written);
      sets.add({
        'id': set['id'],
        'exercise_id': uploadMap(block['exercise'])['id'],
        'set_number': sets.length + 1,
        'weight_kg': null,
        'reps': null,
        'rir': set['rir'],
        'is_warmup': set['is_warmup'] == true ? 1 : 0,
        'catalog_set_bytes': switch (form) {
          _Evidence.v2 => written.toStoredJson(),
          _Evidence.v1 => written.toJson(),
          _Evidence.v1Bytes => localBytes(written.toJson()),
        },
        'tracking_context_id': written.selection.contextId,
        'block_id': block['id'],
      });
    }
  }
  final finished = workout['finished_at'] as String;
  final offset = finished.substring(finished.length - 6);
  final action = {
    'format': 'alkion-local-action/1',
    'operation_id': request['operation_id'],
    'target': {
      'profile_id': _id(1),
      'kind': 'workout',
      'id': uploadMap(request['target'])['id'],
    },
    'action': 'catalogWorkoutFinish',
    'base_local_revision': 0,
    'semantic_version': 1,
    'eligibility': 'unsupportedMapping',
    'created_at': finished,
    'origin': null,
    'input': {
      'catalog_contract': 1,
      if (form == _Evidence.v2) 'selections': catalogIntentSelections(evidence),
      'session': {
        'date': finished.substring(0, 10),
        'original_day_id': null,
        'split_label':
            (uploadMap(workout['workout'])['split_label'] as Map?)?['value'],
        'duration_min': 60,
      },
      'sets': sets,
      'set_bases': <String, Object?>{},
      'recovery': <String, Object?>{},
      'draft_revision': 1,
      'draft_id': _id(2),
      'finish_time_evidence': {
        'format': 'alkion-native-finish-time/1',
        'finished_at': finished,
        'offset_minutes':
            (int.parse(offset.substring(1, 3)) * 60 +
                int.parse(offset.substring(4))) *
            (offset.startsWith('-') ? -1 : 1),
        'timezone': 'Synthetic',
        'elapsed_seconds': DateTime.parse(
          finished,
        ).difference(DateTime.parse(draft['started_at'] as String)).inSeconds,
      },
    },
    'dependencies': <Object?>[],
  };
  return (
    finish: uploadMap(jsonDecode(utf8.decode(localBytes(action)))),
    definitions: {
      for (final s in selections.values)
        if (s.variantId == null)
          s.exerciseId: localBytes(
            CatalogExecutionDefinition(
              profile: s.profile,
              displayLabel: s.displayLabel,
              personalGroups: groups,
            ).toJson(),
          ),
    },
  );
}

CatalogWorkoutTranslation _translate(
  String name, {
  _Evidence form = _Evidence.v2,
  Set<String> groups = const {'Synthetic group'},
}) {
  final stored = _stored(name, form: form, groups: groups);
  return translateCatalogWorkout(
    stored.finish,
    executionDefinitions: stored.definitions,
  );
}

Map<String, int> _bases(Map<String, dynamic> request) => {
  for (final base
      in (uploadMap(request['workout'])['definition_bases'] as List).map(
        uploadMap,
      ))
    uploadMap(base['target'])['id'] as String: base['revision'] as int,
};

List<String> _dependencies(Map<String, dynamic> request) =>
    (request['dependencies'] as List? ?? const []).cast<String>();

/// The finish command of a capture's stored workout, with the capture's
/// acknowledged definition revisions and dependencies.
Map<String, Object?> _finishCommand(
  String name, {
  _Evidence form = _Evidence.v2,
}) {
  final request = _request(name);
  return _translate(name, form: form).finishCommand(
    definitionRevisions: _bases(request),
    dependencies: _dependencies(request),
  );
}

/// The captured finish request of [name] in the form the app sends it: no
/// start, and the span between the captured start and finish as its elapsed
/// seconds. The capture's own elapsed seconds are none.
Map<String, dynamic> _sentForm(String name) {
  final request = _request(name);
  final workout = request['workout'] as Map, draft = workout['draft'] as Map;
  expect(draft['elapsed_seconds'], 0, reason: name);
  draft['elapsed_seconds'] = DateTime.parse(
    workout['finished_at'] as String,
  ).difference(DateTime.parse(draft['started_at'] as String)).inSeconds;
  draft['started_at'] = null;
  return request;
}

Map<String, dynamic> _input(Map<String, dynamic> finish) =>
    finish['input'] as Map<String, dynamic>;

List<Map<String, dynamic>> _sets(Map<String, dynamic> finish) =>
    (_input(finish)['sets'] as List).cast<Map<String, dynamic>>();

Map<String, dynamic> _set(Map<String, dynamic> finish, int index) =>
    _sets(finish)[index];

Map<String, dynamic> _evidence(Map<String, dynamic> finish, int index) =>
    _set(finish, index)['catalog_set_bytes'] as Map<String, dynamic>;

Map<String, dynamic> _metrics(Map<String, dynamic> finish, int index) =>
    _evidence(finish, index)['metrics'] as Map<String, dynamic>;

Map<String, dynamic> _session(Map<String, dynamic> finish) =>
    _input(finish)['session'] as Map<String, dynamic>;

Map<String, dynamic> _carried(Map<String, dynamic> finish) =>
    _input(finish)['selections'] as Map<String, dynamic>;

Map<String, dynamic> _time(Map<String, dynamic> finish) =>
    _input(finish)['finish_time_evidence'] as Map<String, dynamic>;
