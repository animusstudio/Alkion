import 'dart:async';

import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/training_preferences_sheet.dart';
import 'package:alkion/widgets/plan_form.dart';
import 'package:alkion/widgets/text_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/layout_expect.dart';
import '../support/screen_harness.dart';

/// Real SQLite underneath; only a gate or a refusal is injected.
class _GatedPreferences extends RealZoneDatabase {
  _GatedPreferences(LocalDatabase database) : super(database, Zone.current);
  Completer<void>? gate;
  bool refuse = false;
  int writes = 0;

  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) async {
    writes++;
    await gate?.future;
    if (refuse) throw const StoreException('synthetic_write_failure');
    return super.writeTransaction(callback, expected: expected);
  }
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  late _GatedPreferences database;
  late SettingsService settings;

  Future<void> openSheet(
    WidgetTester tester, {
    double width = 412,
    double textScale = 1,
    Locale locale = const Locale('en'),
  }) async {
    await harness.open(tester);
    await tester.runAsync(() async {
      database = _GatedPreferences(harness.database);
      settings = SettingsService.local(database);
      await settings.load();
    });
    addTearDown(settings.dispose);
    setPhone(tester, width: width, textScale: textScale);
    await tester.pumpWidget(
      harness.wrap(
        locale: locale,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showTrainingPreferencesSheet(context, settings),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settleReal(tester, ticks: 10);
  }

  Finder compound() => find.ancestor(
    of: find.text('COMPOUND REST'),
    matching: find.byType(Column),
  );
  Finder inc() => find
      .descendant(
        of: compound().first,
        matching: find.byKey(const Key('stepper-inc')),
      )
      .first;

  testWidgets('rapid taps while a write runs store the displayed value', (
    tester,
  ) async {
    await openSheet(tester);
    expect(find.text('180s'), findsOneWidget);
    database.gate = (await tester.runAsync(() async => Completer<void>()))!;
    for (var i = 0; i < 3; i++) {
      await tester.tap(inc());
      await tester.pump();
    }
    expect(find.text('225s'), findsOneWidget);
    await tester.runAsync(() async => database.gate!.complete());
    await settleReal(tester, ticks: 10);
    await tester.runAsync(() async {
      final reopened = SettingsService.local(harness.database);
      await reopened.load();
      expect(reopened.restCompoundSeconds, 225);
      reopened.dispose();
    });
    expect(settings.restCompoundSeconds, 225);
    expect(find.text('225s'), findsOneWidget);
    expect(find.text("Couldn't save"), findsNothing);
    await harness.unmount(tester);
  });

  Future<void> saveWhileGated(WidgetTester tester) async {
    await openSheet(tester);
    database.gate = (await tester.runAsync(() async => Completer<void>()))!;
    await tester.tap(inc());
    await tester.pump();
  }

  Future<void> finishSave(WidgetTester tester) async {
    await tester.runAsync(() async => database.gate!.complete());
    await settleReal(tester, ticks: 10);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await harness.unmount(tester);
  }

  testWidgets('the saving bar spins', (tester) async {
    await saveWhileGated(tester);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await finishSave(tester);
  });

  testWidgets('the saving bar is a still line under reduced motion', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await saveWhileGated(tester);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.hasRunningAnimations, isFalse);
    await finishSave(tester);
  });

  testWidgets('rest stops at 900 s', (tester) async {
    await openSheet(tester);
    await tester.runAsync(() => settings.setRestCompoundSeconds(885));
    await settleReal(tester, ticks: 3);
    await tester.tap(inc());
    await settleReal(tester, ticks: 5);
    expect(find.text('900s'), findsOneWidget);
    await tester.tap(inc());
    await settleReal(tester, ticks: 5);
    expect(find.text('900s'), findsOneWidget);
    expect(find.text('915s'), findsNothing);
    expect(settings.restCompoundSeconds, 900);
    await harness.unmount(tester);
  });

  testWidgets('after a failed write the steppers are disabled until Retry', (
    tester,
  ) async {
    await openSheet(tester);
    database.refuse = true;
    await tester.tap(inc());
    await settleReal(tester, ticks: 5);
    expect(find.text("Couldn't save"), findsOneWidget);
    final attempts = database.writes;
    await tester.tap(inc(), warnIfMissed: false);
    await settleReal(tester, ticks: 5);
    expect(find.text('195s'), findsOneWidget);
    expect(database.writes, attempts, reason: 'a blocked tap writes nothing');
    database.refuse = false;
    await tester.tap(find.text('Retry'));
    await settleReal(tester, ticks: 10);
    expect(find.text("Couldn't save"), findsNothing);
    await tester.tap(inc());
    await settleReal(tester, ticks: 10);
    expect(find.text('210s'), findsOneWidget);
    await tester.runAsync(() async {
      final reopened = SettingsService.local(harness.database);
      await reopened.load();
      expect(reopened.restCompoundSeconds, 210);
      reopened.dispose();
    });
    await harness.unmount(tester);
  });

  testWidgets('rep entry and RIR controls are text tabs that write their '
      'choice', (tester) async {
    await openSheet(tester);
    expect(find.byWidgetPredicate((w) => w is ChipSelect), findsNothing);
    final rep = find.byKey(const Key('training-rep-entry'));
    final rir = find.byKey(const Key('training-rir-controls'));
    expect(tester.widget<TextTabs<RepEntry>>(rep).selected, settings.repEntry);
    expect(
      tester.widget<TextTabs<RirControls>>(rir).selected,
      settings.rirControls,
    );
    final rangeBefore = settings.repEntry;
    final next = rangeBefore == RepEntry.fixed ? 'range' : 'fixed';
    await tester.tap(find.byKey(ValueKey('training-rep-entry-$next')));
    await settleReal(tester, ticks: 10);
    expect(settings.repEntry.name, next);
    expect(tester.widget<TextTabs<RepEntry>>(rep).selected.name, next);
    await tester.runAsync(() async {
      final reopened = SettingsService.local(harness.database);
      await reopened.load();
      expect(reopened.repEntry.name, next);
      reopened.dispose();
    });
    await harness.unmount(tester);
  });

  testWidgets('the screen-on switch starts on and stores off', (tester) async {
    await openSheet(tester);
    final toggle = find.descendant(
      of: find.byKey(const Key('training-keep-screen-on')),
      matching: find.byType(Toggle),
    );
    expect(tester.widget<Toggle>(toggle).value, isTrue);
    await tester.ensureVisible(toggle);
    await tester.pump();
    await tester.tap(toggle);
    await settleReal(tester, ticks: 10);
    expect(tester.widget<Toggle>(toggle).value, isFalse);
    await tester.runAsync(() async {
      final reopened = SettingsService.local(harness.database);
      await reopened.load();
      expect(reopened.keepScreenOn, isFalse);
      reopened.dispose();
    });
    await harness.unmount(tester);
  });

  testWidgets('a tab tap while a write runs selects nothing', (tester) async {
    await openSheet(tester);
    final rir = settings.rirControls;
    database.gate = (await tester.runAsync(() async => Completer<void>()))!;
    final next = settings.repEntry == RepEntry.fixed ? 'range' : 'fixed';
    await tester.tap(find.byKey(ValueKey('training-rep-entry-$next')));
    await tester.pump();
    final writes = database.writes;
    final other = rir == RirControls.off ? 'show' : 'off';
    await tester.tap(find.byKey(ValueKey('training-rir-controls-$other')));
    await tester.pump();
    expect(database.writes, writes, reason: 'the second tap is ignored');
    await tester.runAsync(() async => database.gate!.complete());
    await settleReal(tester, ticks: 10);
    expect(settings.repEntry.name, next);
    expect(settings.rirControls, rir);
    await harness.unmount(tester);
  });

  for (final code in ['en', 'de', 'it']) {
    testWidgets('the heading and tabs fit whole at 320dp 2.0x $code', (
      tester,
    ) async {
      await openSheet(tester, width: 320, textScale: 2, locale: Locale(code));
      for (final key in const [
        Key('training-preferences-heading'),
        Key('training-preferences-hint'),
        Key('training-rep-entry'),
        Key('training-rir-controls'),
        Key('training-keep-screen-on'),
      ]) {
        final tabs = find.byKey(key);
        await tester.ensureVisible(tabs);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$key $code');
        expectNoSplitWords(tester, within: tabs, where: '$key $code');
        for (final p in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: tabs, matching: find.byType(RichText)),
        )) {
          expect(
            p.didExceedMaxLines,
            isFalse,
            reason: '"${p.text.toPlainText()}" is cut short ($code)',
          );
        }
        final rect = tester.getRect(tabs);
        expect(rect.right, lessThanOrEqualTo(320), reason: '$key $code');
      }
      await harness.unmount(tester);
    });
  }

  testWidgets('each tab field is named once to a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await openSheet(tester);
    for (final (key, name) in const [
      (Key('training-rep-entry'), 'Rep entry'),
      (Key('training-rir-controls'), 'RIR controls'),
    ]) {
      final named = find.bySemanticsLabel(
        RegExp('^${RegExp.escape(name)}\$', caseSensitive: false),
      );
      expect(named, findsOneWidget, reason: name);
      // The one node is the tabs' group, which holds the options.
      final group = tester.getSemantics(find.byKey(key));
      expect(group.label, name);
      final options = <String>[];
      group.visitChildren((child) {
        options.add(child.label);
        return true;
      });
      expect(options, hasLength(2), reason: name);
    }
    semantics.dispose();
    await harness.unmount(tester);
  });
}
