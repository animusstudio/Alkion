// Live workout usability D1 (docs/plans/2026-12-18-live-workout-usability.md):
// a set never opens empty. Seed (A1), carry forward (A2), unchanged plan and
// history prefill (A3) and drafts written before and after the change (A17).
import 'dart:convert';
import 'dart:io';

import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart'
    show CatalogLastSet, CatalogLoadReference;
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/catalog_set_defaults.dart';
import 'package:alkion/util/prescription_format.dart' show RepPair;
import 'package:flutter_test/flutter_test.dart';

import '../support/catalog_rows.dart';
import '../support/screen_harness.dart' show FixtureDatabase, seedExercise;

const _seed = CatalogValueOrigin.seed;
const _carried = CatalogValueOrigin.carried;

Exercise _ex(String id) =>
    Exercise(id: id, name: id, slug: id, compound: true, isTemplate: false);

/// The selection [seedExercise] stores for [exId].
CatalogSelectionEvidence _selection(
  String exId, {
  String profile = 'load_reps',
}) =>
    syntheticSelection(exId, label: exId, externalLoad: true, profile: profile);

CatalogMetricEvidence _v(String metric, String text, [String? unit]) =>
    CatalogMetricEvidence.fromInput(
      text,
      metric: metric,
      unit: unit ?? CatalogMetricEvidence.defaultUnit(metric),
    );

/// Each metric as `raw unit`, the bytes that matter.
Map<String, String> _raw(SetState s) => {
  for (final e in s.catalog!.metrics.entries)
    e.key: '${e.value.raw} ${e.value.unit}',
};

BlockState _built(
  String exId, {
  int work = 3,
  int warm = 1,
  RepPair? repRange,
  Map<String, CatalogMetricEvidence> targets = const {},
  CatalogLoadReference reference = const CatalogLoadReference(),
  String profile = 'load_reps',
  String loadUnit = 'kg',
}) => buildCatalogBlock(
  resolved: ResolvedSlot(
    exercise: _ex(exId),
    workSets: work,
    warmupSets: warm,
    repLow: 5,
    repHigh: 12,
    rirLow: null,
    rirHigh: null,
  ),
  selection: _selection(exId, profile: profile),
  repRange: repRange,
  targets: targets,
  reference: reference,
  loadUnit: loadUnit,
);

SessionDraft _draft(List<BlockState> blocks) => SessionDraft(
  templateId: 'day',
  name: 'Synthetic',
  focus: '',
  startedAt: DateTime.now().subtract(const Duration(minutes: 20)),
  blocks: blocks,
);

ActiveSessionController _seeded(List<BlockState> blocks) {
  final c = ActiveSessionController()..seedForTest(_draft(blocks));
  addTearDown(c.dispose);
  return c;
}

/// Types [load] × [reps] on [set] as the live editor does, then logs it.
void _logTyped(
  ActiveSessionController c,
  SetState set,
  String load,
  String reps, {
  String unit = 'kg',
}) {
  c.updateCatalogMetric(set, 'reported_load', load, unit: unit);
  c.updateCatalogMetric(set, 'repetitions', reps);
  c.focusSet(set);
  c.logLiveSet();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('A1 seed', () {
    test('no plan values and no history: reps at the plan low end or 8, '
        'weight 0 in kg, every value marked as seeded', () {
      final ranged = _built('ranged', repRange: (low: 10, high: 12));
      final plain = _built('plain');
      expect(ranged.workingSets.map(_raw), [
        for (var i = 0; i < 3; i++)
          {'reported_load': '0 kg', 'repetitions': '10 count'},
      ]);
      expect(plain.workingSets.map(_raw), [
        for (var i = 0; i < 3; i++)
          {'reported_load': '0 kg', 'repetitions': '8 count'},
      ]);
      // A warm-up never takes the working prescription: 8, not the range.
      expect(_raw(ranged.warmupSets.single), {
        'reported_load': '0 kg',
        'repetitions': '8 count',
      });
      for (final set in [...ranged.allSets, ...plain.allSets]) {
        expect(set.catalogOrigins, {
          'reported_load': _seed,
          'repetitions': _seed,
        });
        expect(set.catalogTouched, isFalse);
        expect(set.catalog!.validForLogging, isTrue);
      }
    });

    test('lb display: the seed is 0 lb, and a unit change moves only seeds '
        'that still follow a log', () {
      final lb = _built('lb', loadUnit: 'lb');
      expect(_raw(lb.workingSets.first)['reported_load'], '0 lb');

      final b = _built('switch', work: 3, warm: 2);
      final c = _seeded([b]);
      final [logged, carried, touched] = b.workingSets;
      final [loggedSeed, warmSeed] = b.warmupSets;
      c.updateCatalogMetric(touched, 'repetitions', '9');
      c.focusSet(loggedSeed);
      c.logLiveSet(); // the seed itself, untouched
      _logTyped(c, logged, '40', '10');
      expect(_raw(warmSeed)['reported_load'], '0 kg', reason: 'carried 0 kg');
      expect(warmSeed.catalogOrigins['reported_load'], _carried);
      final fresh = _built('fresh', work: 1, warm: 0);
      c.draft.blocks.add(fresh);
      final seed = fresh.workingSets.single;

      c.loadUnit = 'lb';
      expect(c.loadUnit, 'lb');
      expect(_raw(seed)['reported_load'], '0 lb');
      expect(seed.catalogOrigins['reported_load'], _seed);
      expect(_raw(logged)['reported_load'], '40 kg', reason: 'logged');
      expect(_raw(loggedSeed)['reported_load'], '0 kg', reason: 'logged');
      expect(_raw(carried)['reported_load'], '40 kg', reason: 'carried');
      expect(_raw(warmSeed)['reported_load'], '0 kg', reason: 'carried');
      expect(_raw(touched)['reported_load'], '0 kg', reason: 'touched');
      c.loadUnit = 'lb';
      expect(_raw(seed)['reported_load'], '0 lb');
      c.loadUnit = 'kg';
      expect(_raw(seed)['reported_load'], '0 kg');
      expect(() => c.loadUnit = 'stone', throwsArgumentError);
      expect(c.loadUnit, 'kg');
    });

    test('only metrics of the measurement profile are seeded', () {
      expect(
        _raw(_built('reps', profile: 'reps_distance_optional').workingSets[0]),
        {'repetitions': '8 count'},
        reason: 'no load metric: no weight; the optional distance stays unset',
      );
      expect(
        _raw(_built('hold', profile: 'duration_load_optional').workingSets[0]),
        {'reported_load': '0 kg'},
        reason: 'no repetitions metric: no reps; the duration stays unset',
      );
      expect(
        _built(
          'run',
          profile: 'distance_duration',
        ).workingSets[0].catalog!.metrics,
        isEmpty,
      );
    });

    for (final unit in ['kg', 'lb']) {
      test('a logged seed stores exactly what typing it in $unit stores', () {
        final seeded = _built('seeded', work: 1, warm: 0);
        final typed = _built('typed', work: 1, warm: 0);
        final c = _seeded([seeded, typed]);
        c.loadUnit = unit;
        final set = seeded.workingSets.single;
        final typedSet = typed.workingSets.single;
        // The live editor writes the ruler's text in the displayed unit.
        c.updateCatalogMetric(typedSet, 'reported_load', '0', unit: unit);
        c.updateCatalogMetric(typedSet, 'repetitions', '8');
        c.focusSet(set);
        expect(c.logLiveSet()?.set, same(set));
        expect(set.done, isTrue);
        expect(set.catalogTouched, isFalse);
        expect(
          set.catalog!.metrics.map((k, v) => MapEntry(k, v.toJson())),
          typedSet.catalog!.metrics.map((k, v) => MapEntry(k, v.toJson())),
        );
      });
    }

    test('logged seeds are stored as typed; unlogged pending sets are '
        'dropped at finish, as before', () async {
      final b = _built('bench', work: 3, warm: 1);
      final source = _seeded([b]);
      final draft = source.snapshot();
      final dir = await Directory.systemTemp.createTemp('alkion-live-values-');
      final db = await FixtureDatabase.open(dir);
      final drafts = DraftStore.local(db);
      await drafts.load();
      await seedExercise(db, 'bench', 'bench');
      await drafts.save(draft);
      final c = ActiveSessionController.fromDraft(draft, draftStore: drafts);
      addTearDown(() async {
        c.dispose();
        await db.close();
        await dir.delete(recursive: true);
      });
      final block = c.draft.blocks.single;
      final first = block.workingSets.first;
      c.focusSet(first);
      c.logLiveSet();
      await c.flushPersistence();
      final id = await c.commitFinish(WorkoutRepository.local(db));
      final rows = await db.getAll(
        'SELECT * FROM sets WHERE session_id=? AND deleted=0',
        [id],
      );
      expect(rows.map((r) => r['id']), [first.id]);
      final typed = CatalogSetEvidence(
        selection: first.catalog!.selection,
        metrics: {
          'reported_load': _v('reported_load', '0'),
          'repetitions': _v('repetitions', '8'),
        },
      );
      expect(rows.single['catalog_set_bytes'], typed.storedBytes);
    });
  });

  group('A2 carry forward', () {
    test('a logged set carries its values to the untouched pending sets of '
        'its kind and to a set added later; a touched set keeps its own', () {
      final b = _built(
        'press',
        work: 4,
        warm: 1,
        repRange: (low: 10, high: 12),
      );
      final c = _seeded([b]);
      final [first, second, touched, fourth] = b.workingSets;
      c.updateCatalogMetric(touched, 'reported_load', '35');
      _logTyped(c, first, '40', '11');
      for (final set in [second, fourth]) {
        expect(_raw(set), {
          'reported_load': '40 kg',
          'repetitions': '11 count',
        });
        expect(set.catalogOrigins, {
          'reported_load': _carried,
          'repetitions': _carried,
        });
        expect(set.catalogTouched, isFalse);
      }
      expect(_raw(touched), {
        'reported_load': '35 kg',
        'repetitions': '10 count',
      });
      expect(touched.catalogOrigins, isEmpty);
      // Warm-ups and working sets never feed each other.
      expect(_raw(b.warmupSets.single), {
        'reported_load': '0 kg',
        'repetitions': '8 count',
      });
      c.addSet(b);
      expect(_raw(b.workingSets.last), {
        'reported_load': '40 kg',
        'repetitions': '11 count',
      });
      expect(b.workingSets.last.catalogOrigins.values.toSet(), {_carried});
      // A second log carries again: the last log wins.
      _logTyped(c, second, '42.5', '10');
      expect(_raw(fourth), {
        'reported_load': '42.5 kg',
        'repetitions': '10 count',
      });
      expect(_raw(b.workingSets.last)['reported_load'], '42.5 kg');
      expect(_raw(touched)['reported_load'], '35 kg');
    });

    test(
      'a plan or history value keeps its own; only marked metrics follow',
      () {
        final planned = _built('planned', repRange: (low: 6, high: 6), warm: 0);
        final known = _built(
          'known',
          warm: 0,
          reference: CatalogLoadReference(
            lastSets: [
              CatalogLastSet(
                isWarmup: false,
                metrics: {
                  'reported_load': _v('reported_load', '60'),
                  'repetitions': _v('repetitions', '8'),
                },
              ),
            ],
          ),
        );
        final c = _seeded([planned, known]);
        // Fixed plan reps are the plan's; the load is seeded.
        expect(planned.workingSets[1].catalogOrigins, {'reported_load': _seed});
        _logTyped(c, planned.workingSets.first, '50', '7');
        expect(_raw(planned.workingSets[1]), {
          'reported_load': '50 kg',
          'repetitions': '6 count',
        });
        expect(planned.workingSets[1].catalogOrigins, {
          'reported_load': _carried,
        });
        // History: set 2 has no same-numbered set and no top set, so it was
        // seeded; set 1 held history values and kept nothing marked.
        expect(known.workingSets[0].catalogOrigins, isEmpty);
        expect(known.workingSets[1].catalogOrigins.keys.toSet(), {
          'reported_load',
          'repetitions',
        });
        _logTyped(c, known.workingSets[2], '65', '6');
        expect(_raw(known.workingSets[0]), {
          'reported_load': '60 kg',
          'repetitions': '8 count',
        });
        expect(_raw(known.workingSets[1]), {
          'reported_load': '65 kg',
          'repetitions': '6 count',
        });
      },
    );

    test('warm-ups carry to warm-ups only, and a set added later of each '
        'kind takes its own kind\'s values', () {
      final b = _built('squat', work: 2, warm: 2);
      final c = _seeded([b]);
      _logTyped(c, b.warmupSets.first, '20', '12');
      expect(_raw(b.warmupSets[1]), {
        'reported_load': '20 kg',
        'repetitions': '12 count',
      });
      for (final set in b.workingSets) {
        expect(_raw(set), {'reported_load': '0 kg', 'repetitions': '8 count'});
      }
      c.addSet(b);
      expect(_raw(b.workingSets.last), {
        'reported_load': '0 kg',
        'repetitions': '8 count',
      });
      expect(b.workingSets.last.catalogOrigins.values.toSet(), {_seed});
      c.addWarmupSet(b);
      expect(_raw(b.warmupSets.last), {
        'reported_load': '20 kg',
        'repetitions': '12 count',
      });
    });

    test('an Update carries only from the set the last log came from; '
        'Mark as not done changes no value', () {
      final b = _built('row', work: 4, warm: 0);
      final c = _seeded([b]);
      final [one, two, three, four] = b.workingSets;
      _logTyped(c, one, '30', '10');
      _logTyped(c, two, '32.5', '10');
      expect(_raw(three)['reported_load'], '32.5 kg');
      // Correcting an older set changes only that set.
      c.focusSet(one);
      c.updateCatalogMetric(one, 'reported_load', '31');
      c.logLiveSet();
      expect(_raw(three)['reported_load'], '32.5 kg');
      expect(_raw(four)['reported_load'], '32.5 kg');
      // Correcting the last logged set carries the correction.
      c.focusSet(two);
      c.updateCatalogMetric(two, 'reported_load', '35');
      c.logLiveSet();
      expect(_raw(three)['reported_load'], '35 kg');
      expect(_raw(four)['reported_load'], '35 kg');

      // Undo of a log: nothing changes value; the un-logged set keeps its
      // marks and follows the next log again.
      _logTyped(c, three, '35', '9');
      expect(_raw(four)['repetitions'], '9 count');
      List<Object?> values() => [
        for (final s in b.allSets)
          [_raw(s), s.catalogOrigins.map((k, v) => MapEntry(k, v.name))],
        [for (final carry in b.catalogCarried) carry.toJson()],
      ];
      final before = jsonEncode(values());
      expect(c.undoLog(three), isTrue);
      expect(three.done, isFalse);
      expect(jsonEncode(values()), before);
      expect(_raw(three), {'reported_load': '35 kg', 'repetitions': '9 count'});
      expect(_raw(four), {'reported_load': '35 kg', 'repetitions': '9 count'});
      // `three` was typed before its log, so it is touched and stays.
      expect(three.catalogTouched, isTrue);
      final untouched = _built('pull', work: 3, warm: 0);
      c.draft.blocks.add(untouched);
      final [p1, p2, p3] = untouched.workingSets;
      c.focusSet(p2);
      c.logLiveSet(); // the seed, untouched
      expect(c.undoLog(p2), isTrue);
      expect(p2.catalogOrigins.values.toSet(), {_seed});
      _logTyped(c, p1, '50', '5');
      expect(_raw(p2), {'reported_load': '50 kg', 'repetitions': '5 count'});
      expect(_raw(p3), {'reported_load': '50 kg', 'repetitions': '5 count'});
    });

    test('a stored set and a set of another context never take a log\'s '
        'values', () {
      final b = _built('bench', work: 1, warm: 0);
      final other = _selection('bench-other');
      final stored = SetState(
        id: 'stored',
        weightKg: 0,
        reps: 0,
        rir: null,
        isWarmup: false,
        done: false,
        localRevision: 4,
        catalog: CatalogSetEvidence(
          selection: b.catalogSelection!,
          metrics: {'repetitions': _v('repetitions', '5')},
        ),
      )..weightUnavailable = true;
      final elsewhere = SetState(
        id: 'elsewhere',
        weightKg: 0,
        reps: 0,
        rir: null,
        isWarmup: false,
        done: false,
        catalog: CatalogSetEvidence(
          selection: other,
          metrics: {
            'reported_load': _v('reported_load', '0'),
            'repetitions': _v('repetitions', '8'),
          },
        ),
        catalogOrigins: const {'reported_load': _seed, 'repetitions': _seed},
      )..weightUnavailable = true;
      b.workingSets.addAll([stored, elsewhere]);
      final c = _seeded([b]);
      _logTyped(c, b.workingSets.first, '70', '3');
      expect(
        _raw(stored),
        {'repetitions': '5 count'},
        reason: 'stored evidence is never replaced, and no load is invented',
      );
      expect(_raw(elsewhere), {
        'reported_load': '0 kg',
        'repetitions': '8 count',
      });
    });

    test('evidence assigned from outside the seed and carry paths is the '
        'set\'s own', () {
      final b = _built('dip', work: 2, warm: 0);
      final c = _seeded([b]);
      b.workingSets[1].catalog = syntheticSetEvidence(
        'dip',
        '15',
        '6',
        selection: b.catalogSelection,
      );
      expect(b.workingSets[1].catalogOrigins, isEmpty);
      _logTyped(c, b.workingSets.first, '20', '5');
      expect(_raw(b.workingSets[1]), {
        'reported_load': '15 kg',
        'repetitions': '6 count',
      });
    });
  });

  group('A3 plan and history prefill', () {
    test('every unmarked value is exactly the pre-change prefill', () {
      final targets = {'reported_load': _v('reported_load', '77.5', 'lb')};
      final reference = CatalogLoadReference(
        lastSets: [
          CatalogLastSet(
            isWarmup: true,
            metrics: {
              'reported_load': _v('reported_load', '20'),
              'repetitions': _v('repetitions', '010'),
            },
          ),
          CatalogLastSet(
            isWarmup: false,
            metrics: {
              'reported_load': _v('reported_load', '50'),
              'repetitions': _v('repetitions', '9'),
            },
          ),
        ],
        lastMetrics: {
          'reported_load': _v('reported_load', '55'),
          'repetitions': _v('repetitions', '6'),
        },
      );
      for (final (range, slotTargets) in [
        ((low: 6, high: 6), targets),
        ((low: 6, high: 10), const <String, CatalogMetricEvidence>{}),
        (null, targets),
      ]) {
        final b = _built(
          'plan',
          work: 3,
          warm: 2,
          repRange: range,
          targets: slotTargets,
          reference: reference,
        );
        for (final set in b.allSets) {
          final kind = set.isWarmup ? b.warmupSets : b.workingSets;
          final before = catalogSetDefaults(
            selection: b.catalogSelection!,
            isWarmup: set.isWarmup,
            index: kind.indexOf(set),
            slotTargets: slotTargets,
            fixedReps: range != null && range.low == range.high
                ? range.low
                : null,
            lastSets: reference.lastSets,
            lastTop: reference.lastMetrics,
          );
          final own = {
            for (final e in set.catalog!.metrics.entries)
              if (!set.catalogOrigins.containsKey(e.key)) e.key: e.value,
          };
          expect(
            own.map((k, v) => MapEntry(k, v.toJson())),
            before.map((k, v) => MapEntry(k, v.toJson())),
          );
          expect(set.catalogOrigins.keys.toSet(), {
            for (final metric in catalogSeedMetrics)
              if (!before.containsKey(metric)) metric,
          });
        }
      }
    });
  });

  group('A17 drafts', () {
    Map<String, dynamic> oldDraft() =>
        jsonDecode(
              File(
                'test/fixtures/session/synthetic-draft-a7cf9cb8.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;

    test('a draft saved at a7cf9cb8 reads back byte for byte', () {
      final json = oldDraft();
      expect(
        jsonEncode(SessionDraft.fromJson(oldDraft()).toJson()),
        jsonEncode(json),
      );
    });

    test('a draft saved at a7cf9cb8 resumes with every stored value, the set '
        'order and the open and closed exercises unchanged; its empty '
        'pending sets open seeded, then carry after a log', () {
      final json = oldDraft();
      final c = ActiveSessionController.fromDraft(SessionDraft.fromJson(json));
      addTearDown(c.dispose);
      final [fresh, known] = c.draft.blocks;
      final [oldFresh, oldKnown] = [
        for (final block in json['blocks'] as List) block as Map,
      ];
      List<String> ids(Map block) => [
        for (final key in ['warmupSets', 'workingSets'])
          for (final set in block[key] as List) (set as Map)['id'] as String,
      ];
      expect(fresh.allSets.map((s) => s.id), ids(oldFresh));
      expect(known.allSets.map((s) => s.id), ids(oldKnown));
      expect([fresh.expanded, known.expanded], [true, false]);
      expect(fresh.catalogCarried, isEmpty, reason: 'no log values kept');

      Map<String, Object?> metricsOf(Map block, String id) {
        for (final key in ['warmupSets', 'workingSets']) {
          for (final set in block[key] as List) {
            if ((set as Map)['id'] == id) {
              return Map.of(
                (set['catalog'] as Map)['metrics'] as Map<String, dynamic>,
              );
            }
          }
        }
        throw StateError(id);
      }

      // Every value the draft held is kept, unmarked.
      for (final (block, old) in [(fresh, oldFresh), (known, oldKnown)]) {
        for (final set in block.allSets) {
          final held = metricsOf(old, set.id);
          for (final MapEntry(:key, :value) in held.entries) {
            expect(set.catalog!.metrics[key]!.toJson(), value);
            expect(set.catalogOrigins.containsKey(key), isFalse);
          }
        }
      }
      final [logged, empty, touched, added] = fresh.workingSets;
      expect(logged.done, isTrue);
      expect(_raw(logged), {
        'reported_load': '40 kg',
        'repetitions': '10 count',
      });
      // A touched set keeps what it holds, even without a load.
      expect(_raw(touched), {'repetitions': '12 count'});
      expect(touched.catalogOrigins, isEmpty);
      // Empty pending sets open seeded: the plan's low end (10), warm-ups 8.
      for (final set in [empty, added]) {
        expect(_raw(set), {'reported_load': '0 kg', 'repetitions': '10 count'});
        expect(set.catalogOrigins.values.toSet(), {_seed});
      }
      expect(_raw(fresh.warmupSets.single), {
        'reported_load': '0 kg',
        'repetitions': '8 count',
      });
      expect(_raw(known.warmupSets.single), {
        'reported_load': '0 kg',
        'repetitions': '8 count',
      });
      // Plan and history values of the closed exercise are untouched.
      for (final set in known.workingSets) {
        expect(_raw(set), {
          'reported_load': '62.5 kg',
          'repetitions': '6 count',
        });
        expect(set.catalogOrigins, isEmpty);
      }
      // The next log carries to the seeded set only.
      _logTyped(c, empty, '45', '11');
      expect(_raw(added), {
        'reported_load': '45 kg',
        'repetitions': '11 count',
      });
      expect(_raw(touched), {'repetitions': '12 count'});
    });

    test('a draft saved by this build resumes with the same values, marks '
        'and carry-forward', () {
      final b = _built(
        'press',
        work: 4,
        warm: 1,
        repRange: (low: 10, high: 12),
      );
      final c1 = _seeded([b]);
      _logTyped(c1, b.workingSets.first, '40', '11');
      c1.updateCatalogMetric(b.workingSets[2], 'reported_load', '35');
      c1.addSet(b);
      final saved = jsonEncode(c1.snapshot().toJson());
      final c2 = ActiveSessionController.fromDraft(
        SessionDraft.fromJson(jsonDecode(saved) as Map<String, dynamic>),
      );
      addTearDown(c2.dispose);
      expect(jsonEncode(c2.snapshot().toJson()), saved);
      // The same next steps give the same workout in both.
      for (final c in [c1, c2]) {
        final block = c.draft.blocks.single;
        _logTyped(c, block.workingSets[1], '42.5', '10');
        c.addSet(block);
        c.addWarmupSet(block);
      }
      List<Object?> shape(ActiveSessionController c) => [
        for (final s in c.draft.blocks.single.allSets)
          [s.done, s.catalogTouched, _raw(s), s.catalogOrigins],
      ];
      expect(shape(c2), shape(c1));
      expect(shape(c2).length, 8, reason: '2 warm-ups and 6 working sets');
    });

    test('the marks and carried values stay out of a finish\'s recovery '
        'snapshot, which builds before them read', () {
      final b = _built('press', work: 2, warm: 0);
      final c = _seeded([b]);
      _logTyped(c, b.workingSets.first, '40', '11');
      final draft = jsonEncode(c.draft.toJson());
      expect(draft, contains('"catalogOrigins"'));
      expect(draft, contains('"catalogCarried"'));
      final recovery = jsonEncode(c.draft.toRecoveryJson());
      expect(recovery, isNot(contains('catalogOrigins')));
      expect(recovery, isNot(contains('catalogCarried')));
    });

    test('malformed marks and carried values make the draft unreadable', () {
      final b = _built('press', work: 2, warm: 0);
      final c = _seeded([b]);
      _logTyped(c, b.workingSets.first, '40', '11');
      Map<String, dynamic> json() =>
          jsonDecode(jsonEncode(c.draft.toJson())) as Map<String, dynamic>;
      Map<String, dynamic> set(Map<String, dynamic> d) =>
          ((d['blocks'] as List).single['workingSets'] as List)[1]
              as Map<String, dynamic>;
      for (final damage in <void Function(Map<String, dynamic>)>[
        (d) => set(d)['catalogOrigins'] = {'reported_load': 'guess'},
        (d) => set(d)['catalogOrigins'] = {'duration': 'seed'},
        (d) => set(d)['catalogOrigins'] = ['seed'],
        (d) =>
            ((d['blocks'] as List).single['catalogCarried'] as List)
                    .single['extra'] =
                true,
      ]) {
        final damaged = json();
        damage(damaged);
        expect(() => SessionDraft.fromJson(damaged), throwsFormatException);
      }
      expect(SessionDraft.fromJson(json()).blocks, hasLength(1));
      expect(
        SessionDraft.fromJson(
          json(),
        ).blocks.single.workingSets[1].catalog!.metrics['reported_load']!.state,
        ValueState.valid,
      );
    });
  });
}
