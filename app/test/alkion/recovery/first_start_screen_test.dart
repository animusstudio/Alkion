import 'dart:async';
import 'dart:io';

import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/alkion_recovery/first_start_screen.dart';
import 'package:alkion/widgets/alkion_brand.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../domains/local_screen_harness.dart' show settleReal;
import '../files/fake_documents.dart';
import 'first_start_restore_test.dart' show firstActionReady, openFirstChoices;
import '../../support/app_fonts.dart';
import '../../ui/sync_ui_support.dart'
    show expectCentredBlock, expectWholeText, setView;

Widget _app(
  Widget home, {
  String locale = 'en',
  Brightness brightness = Brightness.dark,
}) => MaterialApp(
  theme: buildTheme(brightness, accents[0]),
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

void _narrow(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 760);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures.allOn;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

void _completeParagraphs(WidgetTester tester) {
  for (final element in find.byType(RichText).evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: paragraph.text.toPlainText(),
    );
  }
  for (final element
      in find.byWidgetPredicate((w) => w is ButtonStyleButton).evaluate()) {
    final size = tester.getSize(find.byWidget(element.widget));
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  }
  expect(tester.takeException(), isNull);
}

void main() {
  setUpAll(preloadAppFonts);

  for (final locale in ['en', 'it']) {
    testWidgets(
      'without a sync entry the page offers Start and Restore only, with no sign-in ($locale)',
      (tester) async {
        final l = lookupAppLocalizations(Locale(locale));
        await tester.pumpWidget(
          _app(
            FirstStartScreen(
              service: RestoreService(
                Directory('/synthetic-unopened-entry-target'),
              ),
              state: const FreshRestoreState(canStartLocal: true),
              startLocal: () async {},
              relaunch: () async {},
            ),
            locale: locale,
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('first-sync-sign-in')), findsNothing);
        expect(find.byKey(const Key('first-start-local')), findsOneWidget);
        expect(find.byKey(const Key('first-restore')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('first-start-local')),
            matching: find.text(l.syncStartOnPhone),
          ),
          findsOneWidget,
        );
        _completeParagraphs(tester);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'production large-text first page starts at the top and picker cancellation keeps its position',
    (tester) async {
      _narrow(tester);
      late Directory temp;
      await tester.runAsync(() async {
        temp = await Directory.systemTemp.createTemp('alkion-entry-scroll-');
      });
      addTearDown(() => temp.delete(recursive: true));
      final root = Directory('${temp.path}/${AlkionIdentity.applicationId}');
      final documents = FakeDocuments(temp);
      await tester.pumpWidget(
        AlkionFirstStartApp(
          service: RestoreService(root),
          state: const FreshRestoreState(canStartLocal: true),
          documents: documents,
          startLocal: () async {
            fail('Navigation must not create a profile');
          },
          relaunch: () async {
            fail('Picker cancellation must not relaunch');
          },
        ),
      );
      await tester.pumpAndSettle();
      ScrollPosition position() =>
          tester.state<ScrollableState>(find.byType(Scrollable)).position;
      final viewport = tester.getRect(find.byType(SingleChildScrollView));
      expect(position().pixels, 0);
      expect(
        tester.getRect(find.byType(AlkionArm)).top,
        greaterThanOrEqualTo(viewport.top),
      );
      final restore = find.byKey(const Key('first-restore'));
      await tester.ensureVisible(restore);
      await tester.pumpAndSettle();
      final beforeCancel = position().pixels;
      await tester.tap(restore);
      await firstActionReady(tester);
      expect(documents.opens, 1);
      expect(position().pixels, beforeCancel);
      expect(find.byKey(const Key('first-start-local')), findsOneWidget);
      expect(root.existsSync(), isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'production first-start app follows system light and dark themes',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures.allOn;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpWidget(
        AlkionFirstStartApp(
          service: RestoreService(
            Directory('/synthetic-unopened-entry-target'),
          ),
          state: const FreshRestoreState(canStartLocal: true),
          startLocal: () async {
            fail('Changing theme must not create a profile');
          },
          relaunch: () async {
            fail('Changing theme must not relaunch');
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(FirstStartScreen))).brightness,
        Brightness.light,
      );
      await openFirstChoices(tester);
      for (final brightness in [Brightness.dark, Brightness.light]) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(FirstStartScreen));
        expect(Theme.of(context).brightness, brightness);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          context.tokens.bg,
        );
        expect(find.byKey(const Key('first-start-local')), findsOneWidget);
        expect(find.byType(AlkionBrandName), findsOneWidget);
        _completeParagraphs(tester);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'first-start choices and interrupted copy stay complete in four locales, light/dark, 320dp/2x',
    (tester) async {
      _narrow(tester);
      final digest = List.filled(64, 'a').join();
      final service = RestoreService(Directory('/synthetic-unopened-target'));
      final states = [
        const FreshRestoreState(canStartLocal: true),
        FreshRestoreState(
          canStartLocal: false,
          pending: PendingRestore('rs-synthetic', {
            'backup': {'container_sha256': digest},
          }),
        ),
        FreshRestoreState(
          canStartLocal: false,
          pending: PendingRestore('rs-synthetic', {
            'backup': {'container_sha256': digest},
            'staged': <String, Object?>{},
          }),
        ),
      ];
      for (final brightness in Brightness.values) {
        for (final locale in ['en', 'de', 'es', 'it']) {
          for (var i = 0; i < states.length; i++) {
            final state = states[i];
            await tester.pumpWidget(
              _app(
                FirstStartScreen(
                  key: ValueKey('$brightness-$locale-$i'),
                  service: service,
                  state: state,
                  documents: FakeDocuments(Directory.systemTemp),
                  startLocal: () async {
                    fail('Layout must not start a profile');
                  },
                  relaunch: () async {
                    fail('Layout must not relaunch');
                  },
                ),
                locale: locale,
                brightness: brightness,
              ),
            );
            await tester.pump();
            expect(find.byType(AlkionBrandName), findsOneWidget);
            expect(find.text('Alkion'), findsOneWidget);
            expect(find.text('by Animus'), findsOneWidget);
            expect(find.byType(AlkionArm), findsOneWidget);
            expectWholeText(tester, where: '$locale $i');
            if (state.canStartLocal) {
              // No sync entry here: Sign in is not offered.
              expect(find.byKey(const Key('first-sync-sign-in')), findsNothing);
              _completeParagraphs(tester);
              await openFirstChoices(tester);
            }
            expect(
              find.byKey(const Key('first-start-local')),
              state.canStartLocal ? findsOneWidget : findsNothing,
            );
            final action = find.byKey(
              Key(
                state.canComplete ? 'first-restore-complete' : 'first-restore',
              ),
            );
            expect(action, findsOneWidget);
            if (state.pending != null) {
              // The backup's checksum stays behind the collapsed Details.
              expect(find.text('SHA-256 $digest'), findsNothing);
              final details = find.byKey(const Key('first-restore-details'));
              await tester.ensureVisible(details);
              await tester.tap(details);
              await tester.pump();
              expect(find.text('SHA-256 $digest'), findsOneWidget);
            }
            _completeParagraphs(tester);
            await tester.ensureVisible(action);
            await tester.pump();
            expect(
              tester
                  .getRect(action)
                  .overlaps(const Rect.fromLTWH(0, 0, 320, 760)),
              isTrue,
            );
          }
        }
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'cancel keeps the empty installation; local busy/error permits a deliberate retry',
    (tester) async {
      _narrow(tester);
      late Directory temp;
      await tester.runAsync(() async {
        temp = await Directory.systemTemp.createTemp('alkion-first-ui-');
      });
      final root = Directory('${temp.path}/${AlkionIdentity.applicationId}');
      final service = RestoreService(root);
      final documents = FakeDocuments(temp);
      final gate = Completer<void>();
      var localCalls = 0;
      var relaunches = 0;
      await tester.pumpWidget(
        _app(
          FirstStartScreen(
            service: service,
            state: const FreshRestoreState(canStartLocal: true),
            documents: documents,
            startLocal: () async {
              localCalls++;
              await gate.future;
              throw StateError('synthetic_local_failure');
            },
            relaunch: () async {
              relaunches++;
            },
          ),
        ),
      );
      await tester.pump();
      await openFirstChoices(tester);
      final restore = find.byKey(const Key('first-restore'));
      await tester.ensureVisible(restore);
      await tester.tap(restore);
      await firstActionReady(tester);
      expect(documents.opens, 1);
      expect(localCalls, 0);
      expect(relaunches, 0);
      expect(root.existsSync(), isFalse);
      expect(tester.widget<TextButton>(restore).onPressed, isNotNull);
      final local = find.byKey(const Key('first-start-local'));
      await tester.ensureVisible(local);
      await tester.tap(local);
      for (var i = 0; i < 100 && localCalls == 0; i++) {
        await settleReal(tester, ticks: 1);
      }
      expect(localCalls, 1);
      expect(tester.widget<FilledButton>(local).onPressed, isNull);
      expect(tester.widget<TextButton>(restore).onPressed, isNull);
      gate.complete();
      for (
        var i = 0;
        i < 100 && tester.widget<FilledButton>(local).onPressed == null;
        i++
      ) {
        await settleReal(tester, ticks: 1);
      }
      final l = AppLocalizations.of(
        tester.element(find.byType(FirstStartScreen)),
      );
      final failure = find.text(l.alkionRestoreFailedBody(l.errorUnexpected));
      expect(failure, findsOneWidget);
      await tester.ensureVisible(failure);
      _completeParagraphs(tester);
      expect(tester.widget<FilledButton>(local).onPressed, isNotNull);
      expect(tester.widget<TextButton>(restore).onPressed, isNotNull);
      expect(localCalls, 1);
      expect(relaunches, 0);
      expect(root.existsSync(), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => temp.delete(recursive: true));
    },
  );

  testWidgets('A1, A3: an interrupted restore is one centred block too', (
    tester,
  ) async {
    setView(tester, const Size(412, 892));
    await tester.pumpWidget(
      _app(
        FirstStartScreen(
          service: RestoreService(Directory('/synthetic-unopened-target')),
          state: FreshRestoreState(
            canStartLocal: false,
            pending: PendingRestore('rs-synthetic', {
              'backup': {'container_sha256': List.filled(64, 'a').join()},
              'staged': <String, Object?>{},
            }),
          ),
          startLocal: () async {},
          relaunch: () async {},
        ),
      ),
    );
    await tester.pump();
    final l = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l.alkionRestoreInterruptedTitle), findsOneWidget);
    expect(find.text(l.alkionFirstResumeBody), findsOneWidget);
    expect(find.byKey(const Key('first-restore-details')), findsOneWidget);
    expectCentredBlock(tester, find.byKey(const Key('first-restore-complete')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('normal phone first page shows its choices without scrolling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(
      _app(
        FirstStartScreen(
          service: RestoreService(
            Directory('/synthetic-unopened-entry-target'),
          ),
          state: const FreshRestoreState(canStartLocal: true),
          startLocal: () async {},
          relaunch: () async {},
        ),
      ),
    );
    await tester.pump();
    const screen = Rect.fromLTWH(0, 0, 390, 844);
    for (final key in const ['first-start-local', 'first-restore']) {
      final rect = tester.getRect(find.byKey(Key(key)));
      expect(screen.contains(rect.topLeft), isTrue, reason: key);
      expect(screen.contains(rect.bottomRight), isTrue, reason: key);
    }
    _completeParagraphs(tester);
    await tester.pumpWidget(const SizedBox());
  });
}
