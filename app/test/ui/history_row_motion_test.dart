import 'dart:async';

import 'package:alkion/data/models.dart';
import 'package:alkion/data/session_repository.dart';
import 'package:alkion/data/session_writer.dart' show UnsavedEditors;
import 'package:alkion/theme/motion.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/glyph_loading.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../support/l10n_harness.dart';
import '../support/reveal_trace.dart';

// How a History row opens, frame by frame at 120 Hz: one fold from the tap
// frame whatever the read's timing, the row below moving only with it, no
// cover or dissolve for a read within the grace period, and one read per
// row however often it is pressed. Synthetic sets only.

const frame = Duration(microseconds: 8333);

/// Holds each read until [release]; counts them.
class _Sessions implements SessionRepository {
  _Sessions(this.sets);
  List<LoggedSet> sets;
  final reads = <String, int>{};

  /// Reads of the first row.
  int get loads => reads[_first.id] ?? 0;
  bool hold = false;
  final _held = <Completer<List<LoggedSet>>>[];

  @override
  Future<List<LoggedSet>> setsForSession(String sessionId) {
    reads[sessionId] = (reads[sessionId] ?? 0) + 1;
    if (!hold) return Future.value(sets);
    final read = Completer<List<LoggedSet>>();
    _held.add(read);
    return read.future;
  }

  void release() {
    for (final read in _held) {
      read.complete(sets);
    }
    _held.clear();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Five exercises of three sets; the open row shows one line for each.
final _sets = [
  for (var e = 0; e < 5; e++)
    for (var s = 0; s < 3; s++)
      LoggedSet(
        id: 'set-$e-$s',
        exerciseId: 'ex$e',
        setNumber: e * 3 + s + 1,
        weightKg: 40.0 + e * 5 + s,
        reps: 8,
        isWarmup: false,
        isTopSet: s == 2,
        isPr: false,
      ),
];

final _catalog = {
  for (var e = 0; e < 5; e++)
    'ex$e': Exercise(
      id: 'ex$e',
      name: 'Synthetic exercise $e',
      slug: 'ex$e',
      compound: true,
      isTemplate: false,
    ),
};

HistorySessionRow _row(String id, String day) => HistorySessionRow(
  localRevision: 1,
  id: id,
  date: '2026-09-$day',
  splitLabel: 'Workout $id',
  durationMin: 40,
  exerciseCount: 5,
  prCount: 0,
  tonnageKg: 500,
);

final _first = _row('A', '23');

/// [count] rows, the first one [_first], in a scrolling list.
Widget _list(
  _Sessions repo, {
  int count = 2,
  bool catalogLoaded = true,
  HistorySessionRow? first,
}) => wrapL10n(
  ListView(
    children: [
      for (var i = 0; i < count; i++)
        SessionCard(
          key: ValueKey('card-$i'),
          session: i == 0 ? first ?? _first : _row('R$i', '${10 + i}'),
          catalogMap: _catalog,
          catalogLoaded: catalogLoaded,
          sessionRepo: repo,
          units: UnitService(),
        ),
    ],
  ),
);

final _header = find.byKey(const ValueKey('history-expand-A'));
final _nextHeader = find.byKey(const ValueKey('history-expand-R1'));
final _fold = find.descendant(
  of: find.byKey(const ValueKey('card-0')),
  matching: find.byType(Fold),
);

/// The reveal's cover or dissolving front over the open row.
final _cover = find.byKey(GlyphReveal.overlayKey);

/// The painted skeleton.
final _skeleton = find.byKey(const Key('history-session-loading'));

/// The skeleton's space, held unpainted while the read is in its grace.
final _held = find.byKey(
  const Key('history-session-loading'),
  skipOffstage: false,
);

double _height(WidgetTester tester) => tester.getSize(_fold).height;
double _below(WidgetTester tester) => tester.getTopLeft(_nextHeader).dy;

typedef _Sample = ({double height, double below, bool covered});

Future<List<_Sample>> _trace(
  WidgetTester tester, {
  int frames = 84,
  void Function(int frame)? onFrame,
}) async {
  final samples = <_Sample>[];
  for (var i = 0; i < frames; i++) {
    onFrame?.call(i);
    await tester.pump(frame);
    samples.add((
      height: _height(tester),
      below: _below(tester),
      covered: _cover.evaluate().isNotEmpty || _skeleton.evaluate().isNotEmpty,
    ));
  }
  return samples;
}

/// The visible `weight × reps` lines of the open row.
List<String> _rows(WidgetTester tester) => [
  for (final r in tester.widgetList<RichText>(
    find.descendant(
      of: find.byType(SessionCardBody),
      matching: find.byType(RichText),
    ),
  ))
    if (r.text.toPlainText(includeSemanticsLabels: false).contains('×'))
      r.text.toPlainText(includeSemanticsLabels: false),
];

void main() {
  setUpAll(() => initializeDateFormatting());
  setUp(UnsavedEditors.instance.resetForTesting);
  tearDown(UnsavedEditors.instance.resetForTesting);

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// The open row's resting height and lines, for a read that returns at
  /// once.
  Future<(double, List<String>)> reference(WidgetTester tester) async {
    final repo = _Sessions(_sets);
    await tester.pumpWidget(_list(repo));
    await tester.tap(_header);
    await tester.pumpAndSettle();
    final result = (_height(tester), _rows(tester));
    await tester.pumpWidget(const SizedBox());
    return result;
  }

  for (final (name, frames) in [
    ('in the tap frame', 0),
    ('after 25 ms', 3),
    ('after 100 ms', 12),
  ]) {
    testWidgets('a read that returns $name opens in one fold, the row below '
        'moving only with it, and ends as the others do', (tester) async {
      await phone(tester);
      final (rest, lines) = await reference(tester);
      expect(lines, hasLength(5));

      final repo = _Sessions(_sets)..hold = true;
      await tester.pumpWidget(_list(repo));
      final belowClosed = _below(tester);
      await tester.tap(_header);
      if (frames == 0) repo.release();
      final samples = await _trace(
        tester,
        // Frame i is pumped at i × 8.33 ms after the tap.
        onFrame: (i) {
          if (i > 0 && i == frames) repo.release();
        },
      );
      expect(repo.loads, 1);

      // The first frame is the tap frame: the body is laid out at zero
      // height and the fold moves from the next one.
      final heights = [0.0, ...samples.map((s) => s.height)];
      final belows = [belowClosed, ...samples.map((s) => s.below)];
      expect(heights[1], 0);
      final settled = heights.indexWhere((h) => h == rest);
      expect(settled, greaterThan(1), reason: '$heights');
      var largest = 0.0;
      for (var i = 1; i < heights.length; i++) {
        final step = heights[i] - heights[i - 1];
        // Nothing else moves the row below: no 12 dp padding, no jump.
        expect(belows[i] - belows[i - 1], closeTo(step, 1e-6));
        if (i > 1 && i <= settled) {
          expect(step, greaterThan(0), reason: 'stalled at $i: $heights');
        }
        largest = step > largest ? step : largest;
      }
      expect(largest, lessThanOrEqualTo(rest * .06), reason: '$heights');
      expect(heights.skip(settled), everyElement(rest));
      if (frames < 12) {
        // Within the grace period: no skeleton, no cover, no dissolve.
        expect(samples.where((s) => s.covered), isEmpty);
      }
      await tester.pumpAndSettle();
      expect(_cover.evaluate().isEmpty || _skeleton.evaluate().isEmpty, isTrue);
      expect(_rows(tester), lines);
      expect(_height(tester), rest);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a read that outlasts the grace period shows the skeleton, '
      'then the content, in the same fold', (tester) async {
    await phone(tester);
    final (rest, lines) = await reference(tester);
    final repo = _Sessions(_sets)..hold = true;
    await tester.pumpWidget(_list(repo));
    await tester.tap(_header);
    await tester.pump(frame);
    expect(_held, findsOneWidget, reason: 'a space, not a skeleton, yet');
    expect(_skeleton, findsNothing);
    await tester.pump(Motion.grace);
    expect(_skeleton, findsOneWidget);
    repo.release();
    await tester.pumpAndSettle();
    expect(_rows(tester), lines);
    expect(_height(tester), rest);
  });

  testWidgets('a read that returns just after the grace keeps its skeleton '
      'six ticks, then sweeps it away top-down on the tick', (tester) async {
    await phone(tester);
    final repo = _Sessions(_sets)..hold = true;
    await tester.pumpWidget(_list(repo));
    await tester.tap(_header);
    await tester.pump(frame);
    await tester.pump(Motion.grace);
    expect(_skeleton, findsOneWidget);
    repo.release();
    final samples = await traceReveal(
      tester,
      of: find.byKey(const ValueKey('card-0')),
      frames: 80,
    );
    final uncovered = samples.indexWhere((s) => s.dissolving);
    expect(uncovered, greaterThan(0));
    expect(samples.take(uncovered).every((s) => s.skeleton), isTrue);
    expect(
      frame * (uncovered + 2),
      greaterThanOrEqualTo(Motion.skeletonMinimum),
    );
    expect(samples.where((s) => s.dissolving).map((s) => s.shape).toSet(), {
      GlyphRevealShape.sweep,
    });
    final fronts = [
      for (final s in samples)
        if (s.dissolving) s.front,
    ];
    expectOnTicks(fronts, reason: 'History row sweep');
    // A sweep: the front's rows only grow.
    for (var i = 1; i < fronts.length; i++) {
      expect(fronts[i]!, greaterThanOrEqualTo(fronts[i - 1]!));
    }
    expect(samples.last.overlay, isFalse);
    expect(_rows(tester), hasLength(5));
  });

  testWidgets('a press reads on pointer-down, so a row whose read returns '
      'before tap-up opens straight to its exercises', (tester) async {
    await phone(tester);
    final repo = _Sessions(_sets)..hold = true;
    await tester.pumpWidget(_list(repo));
    final press = await tester.startGesture(tester.getCenter(_header));
    expect(repo.loads, 1);
    await tester.pump(const Duration(milliseconds: 40));
    repo.release();
    await tester.pump(const Duration(milliseconds: 40));
    await press.up();
    await tester.pump();
    expect(find.byType(SessionCardBody), findsOneWidget);
    expect(_held, findsNothing);
    await tester.pumpAndSettle();
    expect(repo.loads, 1);
    expect(_rows(tester), hasLength(5));
  });

  testWidgets('a press that becomes a scroll, or is cancelled, reads once '
      'and opens nothing; the tap that follows reads nothing more', (
    tester,
  ) async {
    await phone(tester);
    final repo = _Sessions(_sets);
    await tester.pumpWidget(_list(repo, count: 20));
    for (var i = 0; i < 2; i++) {
      final press = await tester.startGesture(tester.getCenter(_header));
      await tester.pump(const Duration(milliseconds: 30));
      await press.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 30));
      await press.up();
      await tester.pumpAndSettle();
      expect(_height(tester), 0);
      expect(find.byType(SessionCardBody), findsNothing);
      await tester.drag(find.byType(ListView), const Offset(0, 300));
      await tester.pumpAndSettle();
    }
    final cancelled = await tester.startGesture(tester.getCenter(_header));
    await tester.pump(const Duration(milliseconds: 30));
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(_height(tester), 0);
    expect(find.byType(SessionCardBody), findsNothing);
    expect(repo.loads, 1);

    await tester.tap(_header);
    await tester.pump();
    expect(find.byType(SessionCardBody), findsOneWidget);
    await tester.pumpAndSettle();
    expect(repo.loads, 1);
  });

  testWidgets('a re-opened row neither reads nor reveals again', (
    tester,
  ) async {
    await phone(tester);
    final repo = _Sessions(_sets)..hold = true;
    await tester.pumpWidget(_list(repo));
    await tester.tap(_header);
    // The grace runs from the open row's first frame.
    await tester.pump(frame);
    await tester.pump(Motion.grace);
    expect(_skeleton, findsOneWidget);
    repo.release();
    await tester.pumpAndSettle();
    await tester.tap(_header);
    await tester.pumpAndSettle();
    expect(find.byType(SessionCardBody), findsNothing);
    // The list rebuilds with the same row object: nothing to read again.
    await tester.pumpWidget(_list(repo));

    await tester.tap(_header);
    final samples = await _trace(tester, frames: 60);
    expect(samples.where((s) => s.covered), isEmpty);
    expect(repo.loads, 1);
    expect(_rows(tester), hasLength(5));
  });

  testWidgets('a row whose workout changes while it closes keeps its sets '
      'until its fold has closed', (tester) async {
    await phone(tester);
    final repo = _Sessions(_sets);
    await tester.pumpWidget(_list(repo));
    await tester.tap(_header);
    await tester.pumpAndSettle();
    final rest = _height(tester);
    await tester.tap(_header);
    final heights = [rest];
    for (var i = 0; i < 6; i++) {
      await tester.pump(frame);
      heights.add(_height(tester));
    }
    // A watch emission mid-collapse: a new row object, one exercise fewer.
    repo.sets = _sets.where((s) => s.exerciseId != 'ex4').toList();
    await tester.pumpWidget(_list(repo, first: _row('A', '23')));
    heights.add(_height(tester));
    for (var i = 0; i < 60; i++) {
      if (_height(tester) > 0) {
        expect(_rows(tester), hasLength(5), reason: 'closing frame $i');
      }
      await tester.pump(frame);
      heights.add(_height(tester));
    }
    expect(heights.last, 0);
    for (var i = 1; i < heights.length; i++) {
      final step = heights[i] - heights[i - 1];
      expect(step, lessThanOrEqualTo(0), reason: '$heights');
      expect(step, greaterThanOrEqualTo(-rest * .06), reason: '$heights');
    }
    expect(repo.loads, 1);
    // Opened again, it reads the changed workout.
    await tester.tap(_header);
    await tester.pumpAndSettle();
    expect(repo.loads, 2);
    expect(_rows(tester), hasLength(4));
  });

  testWidgets('a closed row whose workout changed opens to the new sets only, '
      'never the old ones first', (tester) async {
    await phone(tester);
    final repo = _Sessions(_sets);
    await tester.pumpWidget(_list(repo));
    await tester.tap(_header);
    await tester.pumpAndSettle();
    final old = _rows(tester);
    expect(old, hasLength(5));
    await tester.tap(_header);
    await tester.pumpAndSettle();

    // The workout is edited while its row is closed: one exercise fewer,
    // and the watch builds a new row object for it.
    repo
      ..sets = _sets.where((s) => s.exerciseId != 'ex4').toList()
      ..hold = true;
    await tester.pumpWidget(_list(repo, first: _row('A', '23')));
    expect(repo.loads, 1, reason: 'a closed row does not read on a change');

    await tester.tap(_header);
    expect(repo.loads, 2);
    for (var i = 0; i < 6; i++) {
      await tester.pump(frame);
      expect(_rows(tester), isEmpty, reason: 'old sets shown at frame $i');
      expect(_held, findsOneWidget);
      expect(_skeleton, findsNothing);
    }
    repo.release();
    await tester.pumpAndSettle();
    expect(_rows(tester), hasLength(4));
    expect(_rows(tester), old.take(4).toList());
    expect(repo.loads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mid-collapse the exercises are still there, and a tap mid-way '
      'turns the fold from where it is', (tester) async {
    await phone(tester);
    final repo = _Sessions(_sets);
    await tester.pumpWidget(_list(repo));
    await tester.tap(_header);
    await tester.pumpAndSettle();
    final rest = _height(tester);

    await tester.tap(_header);
    final closing = await _trace(tester, frames: 12);
    expect(closing.last.height, inExclusiveRange(0, rest));
    expect(find.byType(SessionCardBody), findsOneWidget);
    expect(_rows(tester), hasLength(5));

    final step = (closing.last.height - closing[10].height).abs();
    await tester.tap(_header);
    final opening = await _trace(tester);
    expect(
      (opening.first.height - closing.last.height).abs(),
      lessThanOrEqualTo(step + 1e-6),
    );
    expect(opening.last.height, rest);
    expect(repo.loads, 1);
  });

  testWidgets('under reduced motion the row opens and closes in one frame '
      'with no framework error', (tester) async {
    await phone(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final repo = _Sessions(_sets);
    await tester.pumpWidget(_list(repo));
    await tester.tap(_header);
    await tester.pump();
    final open = _height(tester);
    expect(open, greaterThan(300));
    expect(_rows(tester), hasLength(5));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.tap(_header);
    await tester.pump();
    expect(_height(tester), 0);
    expect(find.byType(SessionCardBody), findsNothing);

    // A slow read under reduced motion: space, skeleton, content.
    final slow = _Sessions(_sets)..hold = true;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_list(slow));
    await tester.tap(_header);
    await tester.pump();
    await tester.pump(Motion.grace);
    expect(_skeleton, findsOneWidget);
    slow.release();
    await tester.pump();
    await tester.pump();
    expect(_height(tester), open);
    expect(tester.takeException(), isNull);
  });
}
