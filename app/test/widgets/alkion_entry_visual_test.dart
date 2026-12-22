import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/signin/sign_in_presenter.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/alkion_recovery/first_start_screen.dart';
import 'package:alkion/ui/sync/sync_entry.dart';
import 'package:alkion/ui/sync/sync_sign_in_screen.dart';
import 'package:alkion/widgets/alkion_brand.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../alkion/files/fake_documents.dart';
import '../support/app_fonts.dart';
import '../sync/sign_in_support.dart';
import '../ui/sync_ui_support.dart';

const _captureKey = Key('entry-visual-capture');

Widget _app(Brightness brightness, {String locale = 'en'}) =>
    _themed(brightness, locale: locale, _firstPage());

Widget _themed(Brightness brightness, Widget home, {String locale = 'en'}) =>
    RepaintBoundary(
      key: _captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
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
      ),
    );

Widget _firstPage() => FirstStartScreen(
  key: UniqueKey(),
  service: RestoreService(Directory('/synthetic-unopened-visual-target')),
  state: const FreshRestoreState(canStartLocal: true),
  documents: FakeDocuments(Directory.systemTemp),
  syncEntry: SyncEntry(
    controller: SyncConnectionController(
      secrets: MemorySecretStore(),
      records: PendingSyncRecords(),
    ),
    start: () async => fail('Visuals must not start a profile'),
  ),
  startLocal: () async => fail('Visuals must not start a profile'),
  relaunch: () async => fail('Visuals must not relaunch'),
);

Widget _interrupted() => FirstStartScreen(
  key: UniqueKey(),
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
);

/// Opt-in native raster evidence, stored outside the public source tree.
/// Run through Make with ALKION_ENTRY_CAPTURE_DIR set to an explicit directory.
Future<void> _capture(WidgetTester tester, String name) async {
  for (final element in find.byType(RichText).evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: paragraph.text.toPlainText(),
    );
  }
  expect(tester.takeException(), isNull);
  final directory = Platform.environment['ALKION_ENTRY_CAPTURE_DIR'];
  if (directory == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await tester.runAsync(() async {
    final raster = await boundary.toImage(pixelRatio: 1);
    final bytes = await raster.toByteData(format: ui.ImageByteFormat.png);
    await Directory(directory).create(recursive: true);
    await File(
      '$directory/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    raster.dispose();
  });
}

void main() {
  setUpAll(() async {
    await preloadAppFonts();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  testWidgets('synthetic native first-use visual batch', (tester) async {
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    // Decode the four bounded frames before capturing any animation state.
    await tester.pumpWidget(_app(Brightness.dark));
    final context = tester.element(find.byType(FirstStartScreen));
    await tester.runAsync(() async {
      for (var i = 0; i < 4; i++) {
        await precacheImage(AssetImage(AlkionArm.assetFor(i)), context);
      }
    });
    await tester.pumpWidget(const SizedBox());
    for (final brightness in Brightness.values) {
      final theme = brightness.name;
      await tester.pumpWidget(_app(brightness));
      await tester.pump();
      await _capture(tester, '$theme-390-opening-0');
      for (var i = 1; i <= 3; i++) {
        await tester.pump(const Duration(milliseconds: 400));
        await _capture(tester, '$theme-390-opening-$i');
      }
      await tester.pump(const Duration(milliseconds: 200));
      await _capture(tester, '$theme-390-entry');
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      await _capture(tester, '$theme-390-entry-still');
      await tester.pumpWidget(const SizedBox());
      tester.view.physicalSize = const Size(320, 760);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpWidget(_app(brightness, locale: 'de'));
      await tester.pump();
      await _capture(tester, '$theme-320-2x-de-entry-top');
      await tester.ensureVisible(find.byKey(const Key('first-restore')));
      await tester.pumpAndSettle();
      await _capture(tester, '$theme-320-2x-de-entry-bottom');
      await tester.pumpWidget(const SizedBox());
      tester.view.physicalSize = const Size(390, 844);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    }
  });

  // The sign-in pages on a phone with its system bars, in both themes.
  testWidgets('synthetic sign-in visual batch', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    const phone = Size(412, 892);
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    for (final brightness in Brightness.values) {
      final theme = brightness.name;
      setView(tester, phone);
      await tester.pumpWidget(_app(brightness));
      final context = tester.element(find.byType(FirstStartScreen));
      await tester.runAsync(
        () => precacheImage(AssetImage(AlkionArm.assetFor(3)), context),
      );
      await settle();
      await _capture(tester, '$theme-412-first-page');

      await tester.pumpWidget(_themed(brightness, _interrupted()));
      await settle();
      await _capture(tester, '$theme-412-interrupted');
      setView(tester, const Size(320, 760));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpWidget(
        _themed(brightness, locale: 'de', _interrupted()),
      );
      await settle();
      await _capture(tester, '$theme-320-2x-de-interrupted');
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      setView(tester, phone);

      final rig = SyncRig(tester);
      await tester.pumpWidget(
        _themed(
          brightness,
          SyncSignInScreen(controller: rig.controller, defaultServer: ''),
        ),
      );
      await settle();
      await _capture(tester, '$theme-412-server');

      // The in-app pages of an `oidc` server, as the sign-in asks for them.
      final presenter = animusSignInPresenters.current!;
      final end = DateTime.now().add(const Duration(minutes: 5));
      final account = presenter.ask(
        AnimusSignInStep(
          screen: AnimusSignInScreen.credentials,
          windowEndsAt: end,
        ),
      );
      await settle();
      await tester.enterText(
        find.byKey(const Key('animus-sign-in-username')),
        'sam',
      );
      await tester.enterText(
        find.byKey(const Key('animus-sign-in-password')),
        'synthetic1',
      );
      // The typed character hides, then the enabled button's label fades in.
      await tester.pump(const Duration(seconds: 3));
      await settle();
      await _capture(tester, '$theme-412-account');
      await tester.tap(find.byKey(const Key('animus-sign-in-continue')));
      (await account as AnimusSignInCredentials).take();
      unawaited(
        presenter.ask(
          AnimusSignInStep(screen: AnimusSignInScreen.code, windowEndsAt: end),
        ),
      );
      setView(tester, phone, keyboard: 336);
      await settle();
      await tester.enterText(
        find.byKey(const Key('animus-sign-in-code')),
        '482',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await _capture(tester, '$theme-412-code-keyboard');
      presenter.finish(AnimusSignInEnd.cancelled);
      await settle();
      await rig.close();
    }
  });
}
