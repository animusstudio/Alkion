import 'dart:async';

import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/core/secret_store.dart';
import 'package:alkion/sync/engine/clashes.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/engine/sync_storage.dart';
import 'package:alkion/sync/scheduler.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/sync/sync_activity.dart';
import 'package:alkion/ui/sync/sync_entry.dart';
import 'package:alkion/widgets/alkion_brand.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/layout_expect.dart';
import '../sync/sign_in_support.dart';

Widget syncApp(Widget home, {String locale = 'en'}) => MaterialApp(
  theme: buildTheme(Brightness.dark, accents[0]),
  locale: Locale(locale),
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

/// A view with a phone's status and navigation bars, reset after the test.
void setView(WidgetTester tester, Size size, {double keyboard = 0}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 24);
  tester.view.padding = FakeViewPadding(top: 44, bottom: keyboard > 0 ? 0 : 24);
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.reset);
}

/// The arm and everything down to [last] are one block in the middle of what
/// the system bars leave, in both directions.
void expectCentredBlock(WidgetTester tester, Finder last) {
  final view = tester.view, size = view.physicalSize;
  final arm = tester.getRect(find.byType(AlkionArm));
  final end = tester.getRect(last);
  expect(arm.center.dx, closeTo(size.width / 2, .5));
  expect(end.center.dx, closeTo(size.width / 2, .5));
  expect(
    (arm.top + end.bottom) / 2,
    closeTo((view.padding.top + size.height - view.padding.bottom) / 2, .5),
  );
}

/// No word is split, and no text is cut short by an ellipsis or a line limit.
void expectWholeText(WidgetTester tester, {String? where}) {
  expectNoSplitWords(tester, where: where);
  for (final element in find.byType(RichText).evaluate()) {
    final text = element.renderObject! as RenderParagraph;
    expect(
      text.didExceedMaxLines,
      isFalse,
      reason: '$where: ${text.text.toPlainText()}',
    );
  }
}

/// Pumps until [done], letting real socket I/O progress between frames.
Future<void> waitUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (done()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  throw TestFailure('Timed out waiting for the screen');
}

Future<void> waitForKey(WidgetTester tester, String key) =>
    waitUntil(tester, () => find.byKey(Key(key)).evaluate().isNotEmpty);

Future<void> tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 50));
}

/// A controller over an in-memory record and secret store, plus the servers
/// a test started (closed by [close]).
final class SyncRig {
  SyncRig(this.tester) {
    controller = SyncConnectionController(secrets: _guarded, records: records);
  }

  final WidgetTester tester;
  final secrets = MemorySecretStore();
  late final _guarded = _Guarded(secrets);

  /// Makes the secret store refuse to remove a token.
  set failDelete(bool value) => _guarded.failDelete = value;
  final records = PendingSyncRecords();
  late final SyncConnectionController controller;
  final _closers = <Future<void> Function()>[];

  Future<T> real<T>(Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<T> serve<T>(
    Future<T> Function() start,
    Future<void> Function(T) close,
  ) async {
    final server = await real(start);
    _closers.add(() => close(server));
    return server;
  }

  Future<void> close({bool disposeController = true}) async {
    await tester.pumpWidget(const SizedBox());
    if (disposeController) controller.dispose();
    await real(() async {
      for (final close in _closers.reversed) {
        await close();
      }
    });
  }

  /// Nothing was kept anywhere: no token, no record.
  void expectNothingStored() {
    expect(secrets.writes, isEmpty);
    expect(secrets.values, isEmpty);
    expect(records.record, isNull);
  }
}

/// The in-memory secret store, able to refuse a delete.
final class _Guarded implements SyncSecretStore {
  _Guarded(this.inner);
  final MemorySecretStore inner;
  bool failDelete = false;

  @override
  Future<String?> read(SyncSecretKey key) => inner.read(key);

  @override
  Future<void> write(SyncSecretKey key, String value) =>
      inner.write(key, value);

  @override
  Future<void> delete(SyncSecretKey key) async {
    if (failDelete) throw const SyncSecretStoreUnavailable();
    await inner.delete(key);
  }
}

/// The engine and scheduler as the screens use them, driven by the test.
final class FakeSource implements SyncActivitySource {
  FakeSource({
    this.state = const SyncSchedulerState(phase: SyncSchedulerPhase.idle),
  });

  @override
  SyncSchedulerState state;
  final _states = StreamController<SyncSchedulerState>.broadcast();
  final _applied = StreamController<List<SyncAppliedRecord>>.broadcast();
  SyncActivitySnapshot snapshot = const SyncActivitySnapshot(
    status: SyncStatus(waiting: 0, marks: []),
    records: [],
  );
  SyncRecordActionOutcome outcome = SyncRecordActionOutcome.done;
  final calls = <String>[];

  /// The clashes the last Use mine or Keep answered.
  SyncRecordClashes? answered;
  int reads = 0;
  bool readFails = false;

  /// Holds [syncNow] until completed.
  Completer<void>? holdSync;

  void emit(SyncSchedulerState next) {
    state = next;
    _states.add(next);
  }

  void apply(List<SyncAppliedRecord> records) => _applied.add(records);

  @override
  Stream<SyncSchedulerState> get states => _states.stream;
  @override
  Stream<List<SyncAppliedRecord>> get applied => _applied.stream;

  @override
  Future<SyncActivitySnapshot> read() async {
    reads++;
    if (readFails) throw StateError('store in recovery');
    return snapshot;
  }

  @override
  Future<SyncSchedulerState> syncNow() async {
    calls.add('syncNow');
    await holdSync?.future;
    holdSync = null;
    return state;
  }

  @override
  Future<void> answerMerge(SyncMergeAnswer answer) async =>
      calls.add('answerMerge ${answer.name}');

  @override
  Future<void> sendEverythingAgain() async => calls.add('sendEverythingAgain');

  @override
  Future<SyncRecordActionOutcome> useServerVersion(
    SyncCollection collection,
    String wireId,
  ) async {
    calls.add('useServerVersion ${collection.name}/$wireId');
    return outcome;
  }

  @override
  Future<SyncRecordActionOutcome> useMine(
    SyncCollection collection,
    String wireId,
    SyncRecordClashes? shown,
  ) async {
    calls.add('useMine ${collection.name}/$wireId');
    answered = shown;
    return outcome;
  }

  @override
  Future<SyncRecordActionOutcome> keepCurrent(
    SyncCollection collection,
    String wireId,
    SyncRecordClashes? shown,
  ) async {
    calls.add('keepCurrent ${collection.name}/$wireId');
    answered = shown;
    return outcome;
  }
}

/// Synthetic clashes, as the engine lists them (use my values plan).
SyncRowContent side(Map<String, Object?> fields, {bool deleted = false}) =>
    SyncRowContent(revision: deleted ? 3 : 2, deleted: deleted, fields: fields);

const removedSide = SyncRowContent(revision: 3, deleted: true, fields: {});

/// One clash of a [kind] row; [changed] defaults to the fields that differ.
SyncClash clashOf(
  String kind,
  SyncRowContent now,
  SyncRowContent yours, {
  String id = 'row',
  Set<String>? changed,
  SyncRowPlace place = const SyncRowPlace(),
}) => SyncClash(
  row: LocalRevision(kind, id, now.revision),
  now: now,
  yours: yours,
  changed:
      changed ??
      (now.deleted || yours.deleted
          ? const {}
          : {
              for (final MapEntry(:key, :value) in yours.fields.entries)
                if ('$value' != '${now.fields[key]}') key,
            }),
  place: place,
);

SyncRecordClashes clashesOf(
  SyncLocalKind kind,
  List<SyncClash> rows, {
  SyncCollection collection = SyncCollection.workouts,
  SyncSupersets? supersets,
}) => SyncRecordClashes(
  collection: collection,
  wireId: 'wire-r1',
  local: SyncLocalRecord(kind, 'r1'),
  rows: rows,
  returns: {for (final row in rows) row.row: row.yours.revision},
  recordRemoved: false,
  supersets: supersets,
);

/// The selection of a load × reps exercise [name].
Map<String, Object?> selectionOf(String name, {String label = ''}) =>
    CatalogSelectionEvidence(
      exerciseId: name,
      contextId: 'setup-$name',
      contextRevision: 1,
      profile: CatalogMeasurementProfileEvidence.forKey('load_reps'),
      displayLabel: name,
      contextLabel: label,
    ).toJson();

Map<String, Object?> metric(String raw, String unit, {String? state}) => {
  'state': state ?? 'valid',
  'raw': raw,
  'unit': unit,
};

/// A set row of the exercise 'bench', as a clash holds it.
SyncRowContent setSide(
  String load,
  String reps, {
  String unit = 'kg',
  int? rir,
  bool warmup = false,
  int number = 1,
  String label = '',
}) => side({
  'exercise_id': 'bench',
  'set_number': number,
  'rir': rir,
  'is_warmup': warmup ? 1 : 0,
  'catalog_set_bytes': {
    'format': 'alkion-catalog-set',
    'version': 1,
    'selection': selectionOf('bench', label: label),
    'metrics': {
      'reported_load': metric(load, unit),
      'repetitions': metric(reps, 'count'),
    },
  },
});

SyncRowPlace benchPlace(int number, {String name = 'Bench press'}) =>
    SyncRowPlace(exercises: {'bench': name}, number: number);

/// [set] with a drop of seven repetitions for each of [loads].
SyncRowContent withDrops(
  SyncRowContent set,
  List<String> loads, {
  String unit = 'kg',
  String? state,
}) => side({
  ...set.fields,
  'catalog_set_bytes': {
    ...set.fields['catalog_set_bytes']! as Map<String, Object?>,
    'drops': [
      for (final load in loads)
        {
          'metrics': {
            'reported_load': metric(load, unit, state: state),
            'repetitions': metric('7', 'count'),
          },
        },
    ],
  },
});
