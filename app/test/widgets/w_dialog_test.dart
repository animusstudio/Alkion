import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/files/document_access.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/motion.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/w_dialog.dart';

import '../support/app_fonts.dart';

const _frame = Duration(microseconds: 8333);

void main() {
  setUpAll(preloadAppFonts);
  // showWConfirm now resolves its default cancel label from AppLocalizations,
  // so the host must supply the localization delegates.
  Widget host(
    void Function(BuildContext) onTap, {
    Locale locale = const Locale('en'),
  }) => MaterialApp(
    theme: buildTheme(Brightness.dark, accents[0]),
    locale: locale,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (ctx) =>
          TextButton(onPressed: () => onTap(ctx), child: const Text('open')),
    ),
  );

  testWidgets('an empty message renders no blank body line', (tester) async {
    await tester.pumpWidget(
      host(
        (ctx) => showWConfirm(
          ctx,
          title: 'Discard unsaved changes?',
          message: '',
          confirmLabel: 'Discard',
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Discard unsaved changes?'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    final dialogTexts = find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(Text),
    );
    for (final t in tester.widgetList<Text>(dialogTexts)) {
      expect(t.data, isNotEmpty);
    }
    // Title plus two action labels only.
    expect(dialogTexts, findsNWidgets(3));
  });

  testWidgets('showWConfirm returns true on confirm, false on cancel', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      host((ctx) async {
        result = await showWConfirm(
          ctx,
          title: 'Delete it?',
          message: 'Gone forever.',
          confirmLabel: 'Delete',
          destructive: true,
        );
      }),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Delete it?'), findsOneWidget);
    expect(find.text('Gone forever.'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(result, isTrue);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });

  testWidgets('showWDialog returns the tapped action value', (tester) async {
    String? result;
    await tester.pumpWidget(
      host((ctx) async {
        result = await showWDialog<String>(
          ctx,
          title: 'Pick one',
          message: 'Choose.',
          actions: const [
            WDialogAction(label: 'Left', value: 'left', destructive: true),
            WDialogAction(label: 'Right', value: 'right'),
          ],
        );
      }),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Left'));
    await tester.pumpAndSettle();
    expect(result, 'left');
  });

  testWidgets(
    'large-text dialog scrolls safely and actions retain 48dp targets',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light, defaultWorkoutAccent),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              padding: const EdgeInsets.only(top: 24, bottom: 24),
            ),
            child: child!,
          ),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showWDialog<bool>(
                  context,
                  title: 'Keep your workout',
                  message: List.filled(
                    5,
                    'Your recorded sets stay on this device.',
                  ).join(' '),
                  actions: const [
                    WDialogAction(label: 'Continue', value: true),
                  ],
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Continue'));
      await tester.pumpAndSettle();
      final button = find.widgetWithText(TextButton, 'Continue');
      final rect = tester.getRect(button);
      expect(rect.width, greaterThanOrEqualTo(48));
      expect(rect.height, greaterThanOrEqualTo(48));
      expect(rect.bottom, lessThanOrEqualTo(456));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(result, isTrue);
    },
  );

  testWidgets('system Back dismisses the dialog without selecting an action', (
    tester,
  ) async {
    bool? result = true;
    await tester.pumpWidget(
      host((context) async {
        result = await showWConfirm(
          context,
          title: 'Keep editing?',
          message: 'Your changes are still here.',
          confirmLabel: 'Continue',
        );
      }),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.text('Keep editing?'), findsNothing);
  });

  testWidgets('barrier dismiss returns null', (tester) async {
    bool? result = true;
    await tester.pumpWidget(
      host((ctx) async {
        result = await showWConfirm(
          ctx,
          title: 'Sure?',
          message: 'msg',
          confirmLabel: 'OK',
        );
      }),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5)); // barrier
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
  group('showWriteFailed', () {
    const secret = '/data/user/0/synthetic/private/alkion.sqlite';
    final dialogActions = find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(TextButton),
    );
    const leaks = [
      '/data/user',
      'synthetic',
      'StoreException',
      'DocumentException',
      'StateError',
      'Bad state',
      'Alkion store',
      'original retained',
    ];

    Future<void> open(WidgetTester tester, Object error, Locale locale) async {
      await tester.pumpWidget(
        host((ctx) => showWriteFailed(ctx, error), locale: locale),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    void expectNoLeaks(String where) {
      for (final leak in leaks) {
        expect(find.textContaining(leak), findsNothing, reason: '$where $leak');
      }
    }

    for (final code in ['en', 'it']) {
      final locale = Locale(code);

      testWidgets('a refused write: one generic message, one action ($code)', (
        tester,
      ) async {
        final l = lookupAppLocalizations(locale);
        await open(tester, const StoreException('recovery_required'), locale);
        expect(find.text(l.alkionStoreRecoveryTitle), findsOneWidget);
        expect(find.text(l.alkionStoreRecoveryBody), findsOneWidget);
        expect(find.byKey(const Key('w-dialog-details')), findsNothing);
        expect(find.text(l.plainRecoveryDetails), findsNothing);
        expect(find.textContaining('recovery_required'), findsNothing);
        expect(dialogActions, findsOneWidget);
        expectNoLeaks(code);
        await tester.tap(find.widgetWithText(TextButton, l.commonOk));
        await tester.pumpAndSettle();
        expect(find.text(l.alkionStoreRecoveryBody), findsNothing);
      });

      testWidgets('a file failure keeps only its category code ($code)', (
        tester,
      ) async {
        final l = lookupAppLocalizations(locale);
        await open(
          tester,
          const DocumentException(
            'document_readback_mismatch',
            originalPath: secret,
          ),
          locale,
        );
        expect(find.text(l.editorSaveFailed), findsOneWidget);
        expect(find.text(l.errorFile), findsOneWidget);
        // The category code is hidden until Details is opened.
        expect(find.byKey(const Key('w-dialog-details')), findsNothing);
        expect(find.textContaining('document_readback_mismatch'), findsNothing);
        expect(find.text(l.plainRecoveryDetails), findsOneWidget);
        expectNoLeaks(code);
        await tester.tap(find.text(l.plainRecoveryDetails));
        await tester.pumpAndSettle();
        final details = tester.widget<Text>(
          find.byKey(const Key('w-dialog-details')),
        );
        expect(details.data, 'document_readback_mismatch');
        expect(dialogActions, findsOneWidget);
        expectNoLeaks(code);
        // And closes again.
        await tester.tap(find.text(l.plainRecoveryDetails));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('w-dialog-details')), findsNothing);
      });

      testWidgets('a non-store failure shows no raw text ($code)', (
        tester,
      ) async {
        final l = lookupAppLocalizations(locale);
        await open(tester, StateError(secret), locale);
        expect(find.text(l.editorSaveFailed), findsOneWidget);
        expect(find.text(l.errorUnexpected), findsOneWidget);
        expect(find.byKey(const Key('w-dialog-details')), findsNothing);
        expect(find.text(l.plainRecoveryDetails), findsNothing);
        expectNoLeaks(code);
      });
    }
  });

  group('motion', () {
    Future<void> openDialog(WidgetTester tester) async {
      await tester.pumpWidget(
        host(
          (ctx) => showWConfirm(
            ctx,
            title: 'Leave?',
            message: 'msg',
            confirmLabel: 'Leave',
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
    }

    double opacity(WidgetTester tester) => tester
        .widget<FadeTransition>(
          find
              .ancestor(
                of: find.text('Leave?'),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;

    testWidgets('fades in over base on the shared curve', (tester) async {
      await openDialog(tester);
      expect(opacity(tester), 0);
      await tester.pump(Motion.base ~/ 2);
      expect(opacity(tester), closeTo(Motion.curve.transform(.5), .01));
      await tester.pump(Motion.base ~/ 2);
      expect(opacity(tester), 1);
      await tester.pump(_frame);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('leaves at once on the exit curve over fast', (tester) async {
      await openDialog(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      final first = opacity(tester);
      await tester.pump(_frame);
      final second = opacity(tester);
      expect(first, 1);
      // By the second frame of the exit the dialog has visibly faded.
      expect(second, lessThan(.8));
      await tester.pump(Motion.fast ~/ 2 - _frame);
      expect(opacity(tester), closeTo(1 - Motion.curve.transform(.5), .01));
      await tester.pump(Motion.fast ~/ 2 + _frame);
      expect(find.text('Leave?'), findsNothing);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('a close during the entrance reverses from where it is', (
      tester,
    ) async {
      await openDialog(tester);
      await tester.pump(Motion.base ~/ 4);
      final before = opacity(tester);
      await tester.tap(find.text('Cancel'), warnIfMissed: false);
      await tester.pump();
      await tester.pump(_frame);
      expect(opacity(tester), lessThanOrEqualTo(before));
      expect(opacity(tester), greaterThan(before - .2));
      await tester.pumpAndSettle();
      expect(find.text('Leave?'), findsNothing);
    });

    testWidgets('under reduced motion opens and closes in one frame', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures.allOn;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await openDialog(tester);
      expect(opacity(tester), 1);
      expect(tester.hasRunningAnimations, isFalse);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(find.text('Leave?'), findsNothing);
      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
