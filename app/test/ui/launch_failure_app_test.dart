import 'dart:async';
import 'dart:io';

import 'package:alkion/files/document_access.dart';
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/main.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/util/error_message.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/layout_expect.dart';

void main() {
  setUpAll(preloadAppFonts);

  final retry = find.byKey(const Key('launch-failure-retry'));
  final details = find.byKey(const Key('launch-failure-details'));
  final category = find.byKey(const Key('launch-failure-category'));
  final message = find.byKey(const Key('launch-failure-message'));
  final en = lookupAppLocalizations(const Locale('en'));
  String name() => AlkionIdentity.displayName;
  String front(WidgetTester tester) => tester.widget<Text>(message).data!;

  void useDevice(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    Brightness brightness = Brightness.dark,
  }) {
    tester.platformDispatcher.localesTestValue = [locale];
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  }

  testWidgets('main() failure screen: Try again re-runs the whole launch', (
    tester,
  ) async {
    useDevice(tester);
    final presented = <Widget>[];
    var roots = 0, launches = 0;
    await startAlkion(
      supportRoot: () async {
        roots++;
        if (roots == 1) throw const StoreException('identity_mismatch');
        return Directory('/nonexistent-synthetic-root');
      },
      launch: (_) async => launches++,
      present: presented.add,
    );
    expect(presented.single, isA<AlkionPreflightApp>());
    await tester.pumpWidget(presented.single);
    expect(find.text(en.launchFailureTitle(name())), findsOneWidget);
    // identity_mismatch has no bucket of its own: one generic sentence.
    expect(front(tester), en.errorUnexpected);
    await tester.tap(retry);
    await tester.pump();
    expect(roots, 2);
    expect(launches, 1);
    expect(presented, hasLength(1), reason: 'the retried launch succeeded');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a launchAlkion failure screen relaunches through its caller', (
    tester,
  ) async {
    useDevice(tester);
    var relaunches = 0;
    final gate = Completer<void>();
    await tester.pumpWidget(
      AlkionPreflightApp(
        error: const StoreException('profile_in_use'),
        relaunch: () {
          relaunches++;
          return gate.future;
        },
      ),
    );
    await tester.tap(retry);
    await tester.tap(retry, warnIfMissed: false);
    await tester.pump();
    expect(relaunches, 1);
    expect(tester.widget<FilledButton>(retry).onPressed, isNull);
    gate.complete();
    await tester.pump();
    expect(tester.widget<FilledButton>(retry).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an error unrelated to storage is not called a storage failure', (
    tester,
  ) async {
    useDevice(tester);
    await tester.pumpWidget(
      AlkionPreflightApp(
        error: StateError('/private/synthetic/path leaked'),
        relaunch: () async {},
      ),
    );
    expect(front(tester), en.errorUnexpected);
    expect(find.textContaining(en.launchFailureStorage), findsNothing);
    expect(find.text('StateError'), findsNothing);
    expect(find.textContaining('/private/synthetic'), findsNothing);
    // Collapsed by default; only the type, never the raw text, when opened.
    expect(category, findsNothing);
    await tester.tap(details);
    await tester.pump();
    expect(find.text('StateError'), findsOneWidget);
    expect(find.textContaining('/private/synthetic'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a refused store reads as storage; its category is collapsed', (
    tester,
  ) async {
    useDevice(tester);
    await tester.pumpWidget(
      const AlkionPreflightApp(error: StoreException('recovery_required')),
    );
    expect(front(tester), en.launchFailureStorage);
    expect(retry, findsNothing, reason: 'no relaunch, no Try again');
    expect(find.text('recovery_required'), findsNothing);
    await tester.tap(details);
    await tester.pump();
    expect(find.text('recovery_required'), findsOneWidget);
    final semantics = tester.getSemantics(details);
    expect(semantics.flagsCollection.isExpanded, isNotNull);
    await tester.tap(details);
    await tester.pump();
    expect(category, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final brightness in Brightness.values) {
    testWidgets('follows the ${brightness.name} system theme', (tester) async {
      useDevice(tester, brightness: brightness);
      await tester.pumpWidget(
        const AlkionPreflightApp(error: StoreException('profile_in_use')),
      );
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(
        scaffold.backgroundColor,
        brightness == Brightness.dark
            ? WorkoutTokens.dark(accents[0]).bg
            : WorkoutTokens.light(accents[0]).bg,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final code in ['en', 'it', 'de']) {
    testWidgets('speaks the device language: $code', (tester) async {
      final l = lookupAppLocalizations(Locale(code));
      useDevice(tester, locale: Locale(code));
      await tester.pumpWidget(
        AlkionPreflightApp(
          error: const StoreException('profile_in_use'),
          relaunch: () async {},
        ),
      );
      expect(find.text(l.launchFailureTitle(name())), findsOneWidget);
      expect(
        front(tester),
        l.errorBusy,
        reason: 'one sentence, the mapped one',
      );
      expect(find.text(l.launchFailureTryAgain), findsOneWidget);
      expect(find.text(l.launchFailureDetails), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  // One sample per bucket. Each carries text that must stay off the front.
  const secret = '/data/user/0/synthetic/private/alkion.sqlite';
  final samples = <Object>[
    const StoreException('revision_conflict'),
    const StoreException('recovery_required'),
    const StoreException('profile_in_use'),
    const DocumentException('document_source_changed', originalPath: secret),
    const GenerationSelectionException('fresh_restore_interrupted'),
    const StoreException('backup_corrupt'),
    const StoreException('backup_resource_limit'),
    StateError(secret),
    const FormatException(secret),
  ];
  const leaks = [
    '/data/user',
    'synthetic',
    'StoreException',
    'DocumentException',
    'GenerationSelectionException',
    'StateError',
    'FormatException',
    'Bad state',
    'Alkion store',
    'original retained',
  ];

  for (final code in ['en', 'it']) {
    testWidgets('every error kind: one sentence, nothing raw on the front '
        '($code)', (tester) async {
      final l = lookupAppLocalizations(Locale(code));
      useDevice(tester, locale: Locale(code));
      for (final error in samples) {
        await tester.pumpWidget(
          AlkionPreflightApp(error: error, relaunch: () async {}),
        );
        final where = '$code ${error.runtimeType}';
        final shown = front(tester);
        final expected = switch (error) {
          StoreException(category: 'recovery_required') =>
            l.launchFailureStorage,
          _ => userMessage(l, error).message,
        };
        expect(shown, expected, reason: where);
        expect(shown, isNot(contains(l.launchFailurePreserved)), reason: where);
        // Collapsed by default: no details line on the front.
        expect(category, findsNothing, reason: where);
        for (final leak in leaks) {
          expect(
            find.textContaining(leak),
            findsNothing,
            reason: '$where $leak',
          );
        }
        // A category code is a snake_case word, so it is also off the front.
        expect(find.textContaining('_'), findsNothing, reason: where);
        // Opened, the section holds the category or the type name, never
        // the exception text or the retained path.
        await tester.tap(details);
        await tester.pump();
        final detail = tester.widget<SelectableText>(category).data!;
        expect(detail, isNot(contains('/')), reason: where);
        expect(detail, isNot(contains('synthetic')), reason: where);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('no error at all reads as storage, with no details', (
    tester,
  ) async {
    useDevice(tester, locale: const Locale('it'));
    await tester.pumpWidget(const AlkionPreflightApp());
    final it = lookupAppLocalizations(const Locale('it'));
    expect(front(tester), it.launchFailureStorage);
    expect(details, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final code in ['en', 'it', 'de', 'es']) {
    testWidgets('fits 320 dp at 2x text in $code', (tester) async {
      tester.view.physicalSize = const Size(640, 1280);
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      useDevice(tester, locale: Locale(code));
      await tester.pumpWidget(
        AlkionPreflightApp(
          error: const StoreException('selected_generation_unreadable'),
          relaunch: () async {},
        ),
      );
      await tester.tap(details);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expectNoSplitWords(tester, where: code);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
