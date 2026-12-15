import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/widgets/stat_band.dart';

import '../support/layout_expect.dart';
import '../support/screen_harness.dart';

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  final band = find.byKey(const ValueKey('profile-stats-band'));
  Finder cell(int i) => find.byKey(ValueKey('profile-stat-$i'));
  Finder inCell(int i, Finder matching) =>
      find.descendant(of: cell(i), matching: matching);

  HistorySessionRow workout(String id, int prs) => HistorySessionRow(
    id: id,
    date: '2026-10-0${id.length}',
    exerciseCount: 3,
    prCount: prs,
    tonnageKg: 0,
  );

  Future<void> pumpProfile(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    Stream<List<HistorySessionRow>>? sessions,
    Stream<List<BodyweightEntry>>? bodyweight,
  }) async {
    await tester.pumpWidget(
      harness.wrap(
        ProfileScreen(
          onClose: () {},
          onLogout: () async {},
          auth: Object(),
          statSessions: sessions,
          statBodyweight: bodyweight,
        ),
        locale: locale,
      ),
    );
    await settleReal(tester, ticks: 5);
  }

  testWidgets('shows the three figures and speaks each with its label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await harness.open(tester);
    setPhone(tester, width: 412);
    // Three workouts carrying two, two and one PRs: distinct figures, so a
    // swapped pair fails. seedLong logs a bodyweight today.
    await pumpProfile(
      tester,
      sessions: Stream.value([
        workout('a', 2),
        workout('bb', 2),
        workout('ccc', 1),
      ]),
    );
    final l = AppLocalizations.of(tester.element(find.byType(ProfileScreen)));
    expect(inCell(0, find.text('3')), findsOneWidget);
    expect(inCell(1, find.text('5')), findsOneWidget);
    expect(inCell(2, find.text('82.4')), findsOneWidget);
    expect(inCell(2, find.text('kg')), findsOneWidget);
    expect(
      tester.getSemantics(cell(0)).label,
      contains(l.profileStatSessions.toUpperCase()),
    );
    expect(tester.getSemantics(cell(0)).label, contains('3'));
    expect(
      tester.getSemantics(cell(1)).label,
      contains(l.profileStatPrs.toUpperCase()),
    );
    expect(tester.getSemantics(cell(1)).label, contains('5'));
    final spoken = tester.getSemantics(cell(2)).label;
    expect(spoken, contains(l.profileStatBodyweight.toUpperCase()));
    expect(spoken, contains('82.4'));
    expect(spoken, contains('kg'));
    expect(
      find.byKey(const ValueKey('profile-stats-unavailable')),
      findsNothing,
    );

    harness.units.setUnit(Unit.lb);
    await settleReal(tester, ticks: 5);
    final lb = harness.units.fmtBw(82.4);
    expect(inCell(2, find.text(lb)), findsOneWidget);
    expect(inCell(2, find.text('lb')), findsOneWidget);
    expect(inCell(2, find.text('kg')), findsNothing);
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('the band is flat: no card, fill or radius around a figure', (
    tester,
  ) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    await pumpProfile(tester);
    expect(band, findsOneWidget);
    expect(find.byType(StatBand), findsOneWidget);
    final boxes = find.descendant(
      of: band,
      matching: find.byType(DecoratedBox),
    );
    expect(boxes, findsWidgets);
    for (final box in tester.widgetList<DecoratedBox>(boxes)) {
      final decoration = box.decoration as BoxDecoration;
      expect(decoration.color, isNull);
      expect(decoration.borderRadius, isNull);
    }
    expect(
      find.descendant(of: band, matching: find.byType(Card)),
      findsNothing,
    );
    await harness.unmount(tester);
  });

  testWidgets('while the streams load every figure is a spoken dash, never '
      'a zero', (tester) async {
    final semantics = tester.ensureSemantics();
    await harness.open(tester);
    setPhone(tester, width: 412);
    final sessions = StreamController<List<HistorySessionRow>>();
    final bodyweight = StreamController<List<BodyweightEntry>>();
    addTearDown(sessions.close);
    addTearDown(bodyweight.close);
    await pumpProfile(
      tester,
      sessions: sessions.stream,
      bodyweight: bodyweight.stream,
    );
    final l = AppLocalizations.of(tester.element(find.byType(ProfileScreen)));
    for (var i = 0; i < 3; i++) {
      expect(inCell(i, find.text('—')), findsOneWidget);
      final spoken = tester.getSemantics(cell(i)).label;
      expect(spoken, contains(l.todayStatLoading));
      expect(spoken, isNot(contains('—')));
    }
    expect(inCell(2, find.text('kg')), findsNothing);
    for (final zero in ['0', '0kg', '0.0']) {
      expect(find.text(zero), findsNothing, reason: zero);
    }
    expect(
      find.byKey(const ValueKey('profile-stats-unavailable')),
      findsNothing,
    );
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('failed reads show and speak every figure as not loaded, never '
      'a zero', (tester) async {
    final semantics = tester.ensureSemantics();
    await harness.open(tester);
    setPhone(tester, width: 412);
    await pumpProfile(
      tester,
      sessions: Stream<List<HistorySessionRow>>.error(StateError('synthetic')),
      bodyweight: Stream<List<BodyweightEntry>>.error(StateError('synthetic')),
    );
    final l = AppLocalizations.of(tester.element(find.byType(ProfileScreen)));
    for (var i = 0; i < 3; i++) {
      expect(inCell(i, find.text('—')), findsOneWidget);
      final spoken = tester.getSemantics(cell(i)).label;
      expect(spoken, contains(l.plainTodayCouldntLoad));
      expect(spoken, isNot(contains(l.todayStatLoading)));
      expect(spoken, isNot(contains('—')));
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('profile-stats-unavailable')),
        matching: find.text(l.plainTodayCouldntLoad),
      ),
      findsOneWidget,
    );
    for (final zero in ['0', '0kg', '0.0']) {
      expect(find.text(zero), findsNothing, reason: zero);
    }
    expect(find.textContaining('synthetic'), findsNothing);
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('one failed source leaves the other figures known', (
    tester,
  ) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    await pumpProfile(
      tester,
      sessions: Stream.value([workout('a', 2), workout('bb', 1)]),
      bodyweight: Stream<List<BodyweightEntry>>.error(StateError('synthetic')),
    );
    expect(inCell(0, find.text('2')), findsOneWidget);
    expect(inCell(1, find.text('3')), findsOneWidget);
    expect(inCell(2, find.text('—')), findsOneWidget);
    await harness.unmount(tester);
  });

  testWidgets('no workouts reads as zero known workouts, no bodyweight as a '
      'dash', (tester) async {
    await harness.open(tester, seed: (_) async {});
    setPhone(tester, width: 412);
    await pumpProfile(tester);
    expect(inCell(0, find.text('0')), findsOneWidget);
    expect(inCell(1, find.text('0')), findsOneWidget);
    expect(inCell(2, find.text('—')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('profile-stats-unavailable')),
      findsNothing,
    );
    await harness.unmount(tester);
  });

  testWidgets('a bodyweight with no entry yet speaks why, not the dash', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await harness.open(tester, seed: (_) async {});
    setPhone(tester, width: 412);
    await pumpProfile(tester);
    final l = AppLocalizations.of(tester.element(find.byType(ProfileScreen)));
    expect(inCell(2, find.text('—')), findsOneWidget);
    final spoken = tester.getSemantics(cell(2)).label;
    expect(spoken, contains(l.profileStatBodyweight.toUpperCase()));
    expect(spoken, contains(l.bodyweightEmpty));
    expect(spoken, isNot(contains('—')));
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('a unit change cross-fades the band; a new list does not', (
    tester,
  ) async {
    await harness.open(tester);
    setPhone(tester, width: 412);
    final sessions = StreamController<List<HistorySessionRow>>();
    addTearDown(sessions.close);
    sessions.add([workout('a', 1)]);
    await pumpProfile(tester, sessions: sessions.stream);
    expect(band, findsOneWidget);

    // New data, same unit: the band updates in place, never fades.
    sessions.add([workout('a', 1), workout('bb', 2)]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(band, findsOneWidget);
    expect(inCell(0, find.text('2')), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(band, findsOneWidget);

    // New unit: the old band is still there mid-fade, then only the new one.
    harness.units.setUnit(Unit.lb);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(band, findsNWidgets(2));
    await tester.pump(const Duration(seconds: 1));
    expect(band, findsOneWidget);
    expect(inCell(2, find.text('lb')), findsOneWidget);
    await harness.unmount(tester);
  });

  // The latest bodyweight has no value: the dash and its dated detail are the
  // longest content the band carries.
  Future<void> seedUnavailableLatest(FixtureDatabase d) async {
    await seedLong(d);
    await d.execute(
      'INSERT INTO bodyweight_logs (id,date,weight_kg) VALUES (?,?,?)',
      ['latest', isoDate(DateTime.now()), 'unavailable'],
    );
  }

  for (final c in layoutConditions) {
    final name = describeCondition(c);
    testWidgets('the band holds at $name', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: c.width, textScale: c.textScale);
      await pumpProfile(tester, locale: c.locale);
      expectLayoutHolds(tester, 'Profile band $name');
      expectNoSplitWords(tester, within: band, where: 'Profile band $name');
      expect(tester.getSize(band).width, c.width - 32, reason: name);
      await harness.unmount(tester);
    });

    testWidgets('the band holds when the reads failed at $name', (
      tester,
    ) async {
      await harness.open(tester);
      setPhone(tester, width: c.width, textScale: c.textScale);
      await pumpProfile(
        tester,
        locale: c.locale,
        sessions: Stream<List<HistorySessionRow>>.error(StateError('x')),
        bodyweight: Stream<List<BodyweightEntry>>.error(StateError('x')),
      );
      for (var i = 0; i < 3; i++) {
        expect(inCell(i, find.text('—')), findsOneWidget);
      }
      expect(
        find.byKey(const ValueKey('profile-stats-unavailable')),
        findsOneWidget,
      );
      expectLayoutHolds(tester, 'Profile band failed $name');
      expectNoSplitWords(tester, within: band, where: 'band failed $name');
      expectNoSplitWords(
        tester,
        within: find.byKey(const ValueKey('profile-stats-unavailable')),
        where: 'band failed line $name',
      );
      await harness.unmount(tester);
    });

    testWidgets('the band holds with an unavailable latest weight at $name', (
      tester,
    ) async {
      await harness.open(tester, seed: seedUnavailableLatest);
      setPhone(tester, width: c.width, textScale: c.textScale);
      await pumpProfile(tester, locale: c.locale);
      expect(inCell(2, find.text('—')), findsOneWidget);
      expectLayoutHolds(tester, 'Profile band unavailable $name');
      expectNoSplitWords(tester, within: band, where: 'band $name');
      await harness.unmount(tester);
    });
  }
}
