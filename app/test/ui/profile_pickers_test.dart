import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/body_figure.dart';
import 'package:alkion/ui/character_body.dart';
import 'package:alkion/data/body_workload.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/units/unit_service.dart';

import '../support/screen_harness.dart';
import '../support/icon_finders.dart';

class _RefusingPreferences extends RealZoneDatabase {
  _RefusingPreferences(LocalDatabase database) : super(database, Zone.current);
  bool refuse = true;

  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) => refuse
      ? Future.error(const StoreException('synthetic_write_failure'))
      : super.writeTransaction(callback, expected: expected);
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  Future<void> pumpProfile(WidgetTester tester, Locale locale) async {
    setPhone(tester, width: 412);
    await tester.pumpWidget(
      harness.wrap(
        ProfileScreen(onClose: () {}, onLogout: () async {}, auth: Object()),
        locale: locale,
      ),
    );
    await settleReal(tester);
  }

  Finder sheetRow(int i) => find.byKey(ValueKey('sheet-action-$i'));

  for (final code in ['en', 'de', 'es', 'it']) {
    testWidgets(
      'Appearance artwork picker selects, persists and updates body in $code',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await harness.open(tester);
        await pumpProfile(tester, Locale(code));
        final l = lookupAppLocalizations(Locale(code));
        await scrollIntoView(
          tester,
          find.byType(ProfileScreen),
          find.text(l.bodyArtworkStyle),
        );
        await tester.tap(find.text(l.bodyArtworkStyle));
        await settleReal(tester, ticks: 10);
        expect(
          tester
              .getSemantics(sheetRow(0))
              .getSemanticsData()
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
        await tester.tap(
          find.descendant(
            of: sheetRow(1),
            matching: find.text(l.bodyFemaleArtwork),
          ),
        );
        await settleReal(tester, ticks: 10);
        expect(harness.settings.bodyStyle, 'female');
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.text(l.bodyFemaleArtwork), findsOneWidget);
        await tester.tap(find.text(l.bodyArtworkStyle));
        await settleReal(tester, ticks: 10);
        expect(
          tester
              .getSemantics(sheetRow(1))
              .getSemanticsData()
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
        await tester.runAsync(() async {
          await harness.settings.flushPersistence();
          final loaded = SettingsService.local(harness.database);
          await loaded.load();
          expect(loaded.bodyStyle, 'female');
          loaded.dispose();
        });
        semantics.dispose();
        // Both production artwork hosts observe the same saved preference.
        await harness.unmount(tester);
        await tester.pumpWidget(
          harness.wrap(
            Scaffold(
              body: BodyFigure(
                workload: calculateWorkoutWorkload(
                  mode: WorkoutWorkloadMode.planned,
                  exercises: const [],
                ),
              ),
            ),
            locale: Locale(code),
          ),
        );
        await settleReal(tester, ticks: 5);
        CharacterBody art() =>
            tester.widget<CharacterBody>(find.byType(CharacterBody));
        expect(art().style, CharacterBodyStyle.female);
        await tester.tap(find.byType(CharacterBody));
        await settleReal(tester, ticks: 10);
        expect(art().compact, isFalse);
        expect(art().style, CharacterBodyStyle.female);
        expect(find.text(l.bodyArtworkStyle), findsNothing);
        expect(find.text(l.bodyMaleArtwork), findsNothing);
        expect(find.text(l.bodyFemaleArtwork), findsNothing);
        expect(tester.takeException(), isNull);
        await harness.unmount(tester);
      },
    );
  }

  testWidgets('a failed unit write shows the write-failed dialog and stays '
      'owed until it lands', (tester) async {
    await harness.open(tester);
    late _RefusingPreferences database;
    late UnitService units;
    await tester.runAsync(() async {
      database = _RefusingPreferences(harness.database);
      units = UnitService.local(database);
      await units.load();
    });
    addTearDown(units.dispose);
    setPhone(tester, width: 412);
    await tester.pumpWidget(
      harness.wrap(
        ProfileScreen(onClose: () {}),
        extra: [ChangeNotifierProvider<UnitService>.value(value: units)],
      ),
    );
    await settleReal(tester);
    await scrollIntoView(tester, find.byType(ProfileScreen), find.text('lb'));
    await tester.tap(find.text('lb'));
    await settleReal(tester, ticks: 10);
    expect(find.text("Couldn't save"), findsOneWidget);
    expect(units.unit, Unit.lb);
    await tester.tap(find.text('OK'));
    await settleReal(tester, ticks: 10);
    database.refuse = false;
    var done = false;
    Object? failure;
    unawaited(
      units.flushPersistence().then(
        (_) => done = true,
        onError: (Object e) {
          failure = e;
          done = true;
        },
      ),
    );
    for (var tick = 0; tick < 100 && !done; tick++) {
      await settleReal(tester, ticks: 1);
    }
    expect(failure, isNull);
    await tester.runAsync(() async {
      final reopened = UnitService.local(harness.database);
      await reopened.load();
      expect(reopened.unit, Unit.lb);
      reopened.dispose();
    });
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  testWidgets(
    'artwork write failure is visible and its owed selection retries',
    (tester) async {
      await harness.open(tester);
      late _RefusingPreferences database;
      late SettingsService settings;
      await tester.runAsync(() async {
        database = _RefusingPreferences(harness.database);
        settings = SettingsService.local(database);
        await settings.load();
      });
      addTearDown(settings.dispose);
      setPhone(tester, width: 412);
      await tester.pumpWidget(
        harness.wrap(
          ProfileScreen(onClose: () {}),
          extra: [
            ChangeNotifierProvider<SettingsService>.value(value: settings),
          ],
        ),
      );
      await settleReal(tester);
      await scrollIntoView(
        tester,
        find.byType(ProfileScreen),
        find.text('Artwork style'),
      );
      await tester.tap(find.text('Artwork style'));
      await settleReal(tester, ticks: 10);
      await tester.tap(
        find.descendant(of: sheetRow(1), matching: find.text('Female artwork')),
      );
      await settleReal(tester, ticks: 10);
      expect(find.text("Couldn't save"), findsOneWidget);
      expect(settings.bodyStyle, 'female');
      await tester.tap(find.text('OK'));
      await settleReal(tester, ticks: 10);
      expect(find.text('Female artwork'), findsOneWidget);
      await tester.runAsync(() async {
        final beforeRetry = SettingsService.local(harness.database);
        await beforeRetry.load();
        expect(beforeRetry.bodyStyle, 'male');
        beforeRetry.dispose();
      });
      database.refuse = false;
      // The failed save began in widget fake time. Keep pumping its queued
      // continuations while the retried transaction uses real database IO.
      var retryDone = false;
      Object? retryError;
      unawaited(
        settings.flushPersistence().then(
          (_) => retryDone = true,
          onError: (Object error) {
            retryError = error;
            retryDone = true;
          },
        ),
      );
      for (var tick = 0; tick < 100 && !retryDone; tick++) {
        await settleReal(tester, ticks: 1);
      }
      expect(
        retryDone,
        isTrue,
        reason: 'The retained save must finish retrying',
      );
      expect(retryError, isNull);
      await tester.runAsync(() async {
        final afterRetry = SettingsService.local(harness.database);
        await afterRetry.load();
        expect(afterRetry.bodyStyle, 'female');
        afterRetry.dispose();
      });
      expect(tester.takeException(), isNull);
      await harness.unmount(tester);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('a pressed accent swatch paints the neutral highlight in '
        '${brightness.name}', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: 412);
      final theme = buildTheme(brightness, accents[1]);
      final tokens = theme.extension<WorkoutTokens>()!;
      await tester.pumpWidget(
        harness.wrap(
          Theme(
            data: theme,
            child: ProfileScreen(onClose: () {}),
          ),
        ),
      );
      await settleReal(tester);
      final swatch = find.byKey(const ValueKey('profile-accent-3'));
      await scrollIntoView(tester, find.byType(ProfileScreen), swatch);
      final overlay = tester.widget<IconButton>(swatch).style!.overlayColor!;
      expect(
        overlay.resolve({WidgetState.pressed}),
        tokens.text.withValues(alpha: .075),
      );
      expect(
        overlay.resolve({WidgetState.focused}),
        tokens.focus.withValues(alpha: .16),
      );
      final material = Material.of(
        tester.element(
          find.descendant(of: swatch, matching: find.byType(InkWell)),
        ),
      );
      final gesture = await tester.startGesture(tester.getCenter(swatch));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        material,
        paints..rect(color: tokens.text.withValues(alpha: .075)),
      );
      await gesture.cancel();
      await tester.pump();
      await harness.unmount(tester);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'all six accent choices remain usable and persisted at 320dp 2x in ${brightness.name}',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await harness.open(tester);
        await tester.runAsync(() => harness.settings.setAccent(accents[1]));
        setPhone(tester, width: 320, textScale: 2);
        await tester.pumpWidget(
          harness.wrap(
            Theme(
              data: buildTheme(brightness, accents[1]),
              child: ProfileScreen(onClose: () {}),
            ),
          ),
        );
        await settleReal(tester);
        Finder swatch(int i) => find.byKey(ValueKey('profile-accent-${i + 1}'));
        await scrollIntoView(tester, find.byType(ProfileScreen), swatch(0));
        expect(
          harness.settings.accent,
          accents[1],
          reason: 'an explicit stored legacy accent is retained',
        );
        for (var i = 0; i < accents.length; i++) {
          await scrollIntoView(tester, find.byType(ProfileScreen), swatch(i));
          final bounds = tester.getRect(swatch(i));
          expect(bounds.width, greaterThanOrEqualTo(48));
          expect(bounds.height, greaterThanOrEqualTo(48));
          // The target may reach into the inset but stays on screen; the dot
          // itself stays in the 16 dp content column.
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(320));
          final dot = tester.getRect(
            find.descendant(of: swatch(i), matching: find.byType(Container)),
          );
          expect(dot.width, 28);
          expect(dot.left, greaterThanOrEqualTo(16));
          expect(dot.right, lessThanOrEqualTo(304));
          // The first dot of each line sits on the text edge, in line with
          // the "Accent" label above.
          if (i == 0) {
            expect(dot.left, 16);
            expect(dot.left, tester.getTopLeft(find.text('Accent')).dx);
          }
          await tester.tap(swatch(i));
          await settleReal(tester, ticks: 2);
          expect(harness.settings.accent, accents[i]);
          final selected = find
              .ancestor(of: swatch(i), matching: find.byType(Semantics))
              .first;
          expect(
            tester
                .getSemantics(selected)
                .getSemanticsData()
                .flagsCollection
                .isSelected,
            Tristate.isTrue,
          );
          final check = tester.widget<AlkionIcon>(
            find.descendant(
              of: swatch(i),
              matching: findGlyph(AlkionGlyph.check),
            ),
          );
          final a = check.color!.computeLuminance();
          final b = accents[i].computeLuminance();
          final contrast = a > b
              ? (a + 0.05) / (b + 0.05)
              : (b + 0.05) / (a + 0.05);
          expect(
            contrast,
            greaterThanOrEqualTo(4.5),
            reason: 'the selected mark remains readable for choice ${i + 1}',
          );
        }
        await tester.runAsync(() async {
          await harness.settings.flushPersistence();
          final reloaded = SettingsService.local(harness.database);
          await reloaded.load();
          expect(reloaded.accent, accents.last);
          reloaded.dispose();
        });
        expect(tester.takeException(), isNull);
        semantics.dispose();
        await harness.unmount(tester);
      },
    );
  }

  testWidgets('the goal sheet checks the current goal after its label and '
      'keeps every target icon', (tester) async {
    final semantics = tester.ensureSemantics();
    await harness.open(tester, prefs: {'settings.bodyweight_goal': 'bulk'});
    await pumpProfile(tester, const Locale('en'));
    final goalRow = find.text('Goal');
    await scrollIntoView(tester, find.byType(ProfileScreen), goalRow);
    await tester.tap(goalRow);
    await settleUntilFound(tester, sheetRow(2), where: 'goal sheet');
    await settleReal(tester, ticks: 10);
    // Rows follow BodyweightGoal.values: cut, bulk, maintain.
    final check = find.descendant(
      of: find.byType(BottomSheet),
      matching: findGlyph(AlkionGlyph.check),
    );
    expect(check, findsOneWidget);
    expect(find.descendant(of: sheetRow(1), matching: check), findsOneWidget);
    expect(
      tester.getRect(check).left,
      greaterThan(
        tester
            .getRect(
              find.descendant(of: sheetRow(1), matching: find.text('Bulk')),
            )
            .right,
      ),
      reason: 'the check should trail the label',
    );
    for (var i = 0; i < 3; i++) {
      expect(
        find.descendant(
          of: sheetRow(i),
          matching: findGlyph(AlkionGlyph.target),
        ),
        findsOneWidget,
        reason: 'row $i',
      );
      expect(
        tester
            .getSemantics(sheetRow(i))
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        i == 1 ? Tristate.isTrue : Tristate.none,
        reason: 'row $i',
      );
    }
    semantics.dispose();
    await harness.unmount(tester);
  });

  // In English this passed before: the en ARB happened to hold endonyms.
  testWidgets('in an Italian UI the language sheet and row name German '
      '"Deutsch"', (tester) async {
    await harness.open(tester);
    await pumpProfile(tester, const Locale('it'));
    final languageRow = find.text('Lingua');
    await scrollIntoView(tester, find.byType(ProfileScreen), languageRow);
    expect(find.text('Predefinita di sistema'), findsOneWidget);
    await tester.tap(languageRow);
    await settleUntilFound(
      tester,
      find.text('Italiano'),
      where: 'language picker',
    );
    // Let the sheet finish sliding in, so the tap lands on its row.
    await settleReal(tester, ticks: 10);
    expect(find.text('Tedesco'), findsNothing);
    await tester.tap(find.text('Deutsch'));
    await settleReal(tester, ticks: 10);
    expect(harness.settings.localeOverride, 'de');
    expect(find.byType(BottomSheet), findsNothing);
    expect(
      find.text('Deutsch'),
      findsOneWidget,
      reason: 'the Language row should name the choice in its own language',
    );
    expect(find.text('Tedesco'), findsNothing);

    // Reopened, the sheet checks the stored choice, not the system row.
    await tester.tap(languageRow);
    await settleUntilFound(tester, sheetRow(4), where: 'language picker again');
    await settleReal(tester, ticks: 10);
    final check = find.descendant(
      of: find.byType(BottomSheet),
      matching: findGlyph(AlkionGlyph.check),
    );
    expect(check, findsOneWidget);
    expect(
      find.descendant(of: sheetRow(3), matching: check),
      findsOneWidget,
      reason: 'the Deutsch row should carry the check',
    );
    await harness.unmount(tester);
  });
}
