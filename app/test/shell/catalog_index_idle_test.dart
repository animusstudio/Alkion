import 'dart:async';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_loading.dart';
import 'package:alkion/catalog_ui/catalog_picker.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/shell/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

// The catalog's search index for the language in use is built once, at the
// first frame boundary after the shell is shown at which nothing animates, so
// the exercise picker's first frame finds it ready. A picker that opens first
// builds it itself and the idle build then adds nothing. Synthetic catalog
// and a disposable store only; frames are driven explicitly.

/// Keeps one transient frame callback registered for [frames] frames, as a
/// running animation does.
void _animateFor(int frames) {
  if (frames == 0) return;
  SchedulerBinding.instance.scheduleFrameCallback(
    (_) => _animateFor(frames - 1),
  );
}

/// What the index says about [queries], in a form two indexes can be
/// compared by.
List<Object?> _results(CatalogIndex index, List<String> queries) => [
  for (final query in queries)
    () {
      final result = index.search(query);
      List<String> hits(List<CatalogHit> list) => [
        for (final h in list)
          '${h.kind}|${h.id}|${h.key}|${h.tier}|${h.label}|${h.recognizedQuery}'
              '|${h.admittedVariantIds}',
      ];
      return [
        query,
        result.status,
        hits(result.strict),
        hits(result.suggested),
        hits(result.secondaryStrict),
        hits(result.secondarySuggested),
        result.corrections,
        result.unresolvedTokens,
        result.identity,
      ];
    }(),
];

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  late CatalogBundle bundle;

  Future<void> mount(
    WidgetTester tester, {
    bool reveal = false,
    Locale locale = const Locale('en'),
  }) async {
    bundle = syntheticCatalogBundle();
    await harness.open(tester, catalog: bundle);
    setPhone(tester, width: 412, height: 900);
    await tester.pumpWidget(
      harness.wrap(
        CatalogReadyReveal.startup(enabled: reveal, child: const AppShell()),
        locale: locale,
      ),
    );
  }

  Future<void> openPicker(WidgetTester tester) async {
    unawaited(
      showCatalogPicker(
        tester.element(find.byType(AppShell)),
        state: harness.catalog,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CatalogPicker), findsOneWidget);
  }

  testWidgets('nothing is built while the startup reveal runs, and one index '
      'once it is over', (tester) async {
    await mount(tester, reveal: true);
    expect(harness.catalog.indexBuilds, 0);
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        SchedulerBinding.instance.transientCallbackCount,
        greaterThan(0),
        reason: 'the reveal is still animating',
      );
      expect(harness.catalog.indexBuilds, 0, reason: 'frame $i of the reveal');
    }
    await settleReal(tester, ticks: 30);
    expect(harness.catalog.indexBuilds, 1);
    expect(
      identical(harness.catalog.index('en'), harness.catalog.index('en')),
      isTrue,
    );
    expect(harness.catalog.indexBuilds, 1);
  });

  testWidgets('opening the picker after the idle build builds nothing', (
    tester,
  ) async {
    await mount(tester);
    await settleReal(tester, ticks: 30);
    expect(harness.catalog.indexBuilds, 1);
    await openPicker(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.catalog.indexBuilds, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a picker that opens before idle builds the index once and the '
      'idle build adds none', (tester) async {
    await mount(tester, reveal: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.catalog.indexBuilds, 0);
    await openPicker(tester);
    expect(harness.catalog.indexBuilds, 1, reason: 'built by the picker');
    await settleReal(tester, ticks: 30);
    expect(harness.catalog.indexBuilds, 1, reason: 'the idle build found it');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the idle build follows the language in use', (tester) async {
    await mount(tester, locale: const Locale('it'));
    await settleReal(tester, ticks: 30);
    expect(harness.catalog.indexBuilds, 1);
    final italian = harness.catalog.index('it');
    expect(harness.catalog.indexBuilds, 1, reason: 'the Italian one was built');
    expect(italian.locale, 'it');
    expect(italian.identity, isNot(harness.catalog.index('en').identity));
    expect(harness.catalog.indexBuilds, 2, reason: 'English builds lazily');
  });

  testWidgets('a shell without a catalog schedules nothing', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 412, height: 900);
    await tester.pumpWidget(harness.wrap(const AppShell()));
    await settleReal(tester, ticks: 30);
    expect(tester.takeException(), isNull);
    expect(find.byType(AppShell), findsOneWidget);
  });

  testWidgets('a state disposed before idle builds nothing', (tester) async {
    bundle = syntheticCatalogBundle();
    await harness.open(tester, catalog: bundle);
    final state = CatalogRuntimeState(bundle, harness.database);
    _animateFor(3);
    state.buildIndexWhenIdle('en');
    await tester.pump();
    expect(state.indexBuilds, 0);
    state.dispose();
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(state.indexBuilds, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the idle build waits for running animations and builds once', (
    tester,
  ) async {
    bundle = syntheticCatalogBundle();
    await harness.open(tester, catalog: bundle);
    final state = harness.catalog;
    await tester.pumpWidget(const SizedBox());
    _animateFor(3);
    state.buildIndexWhenIdle('en');
    for (var i = 0; i < 2; i++) {
      await tester.pump();
      expect(state.indexBuilds, 0, reason: 'frame $i still animates');
    }
    await tester.pump();
    expect(state.indexBuilds, 1, reason: 'the last animation frame is over');
    state.buildIndexWhenIdle('en');
    await tester.pump();
    expect(state.indexBuilds, 1, reason: 'a second request finds it built');
  });

  testWidgets('a prebuilt index answers every query as a fresh one does', (
    tester,
  ) async {
    bundle = syntheticCatalogBundle();
    await harness.open(tester, catalog: bundle);
    final state = harness.catalog;
    const queries = [
      '',
      'curl',
      'curls',
      'prss',
      'press',
      'standing',
      'seated press',
      'cable',
      'neutral curl',
      'machine',
      'zzzz',
      'bicep',
    ];
    for (final locale in ['en', 'it']) {
      final fresh = CatalogIndex(
        bundle,
        locale: locale,
        profileId: state.indexProfileId,
        generation: harness.database.token.generation,
      );
      state.buildIndexWhenIdle(locale);
      expect(
        _results(state.index(locale), queries),
        _results(fresh, queries),
        reason: locale,
      );
    }
  });
}
