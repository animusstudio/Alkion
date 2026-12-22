import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/engine/sync_engine.dart';
import 'package:alkion/sync/scheduler.dart';
import 'package:alkion/theme/typography.dart';
import 'package:alkion/ui/profile_rows.dart';
import 'package:alkion/ui/sync/sync_activity.dart';
import 'package:alkion/ui/sync/sync_profile_section.dart';
import 'package:alkion/ui/sync/sync_sign_in_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/app_fonts.dart';
import '../sync/sign_in_support.dart';
import 'sync_ui_support.dart';

final l = lookupAppLocalizations(const Locale('en'));

// Optional pictures of the Server group's states, for a look by eye:
// SERVER_GROUP_CAPTURE_DIR=/tmp/server-group make -C app test
//   TEST=test/ui/sync_profile_section_test.dart
final _captures = Platform.environment['SERVER_GROUP_CAPTURE_DIR'];

void main() {
  setUpAll(preloadAppFonts);
  setUp(() => HttpOverrides.global = null);

  Widget profile(SyncConnectionController? sync) => syncApp(
    Scaffold(
      body: SingleChildScrollView(
        child: ListenableProvider<SyncConnectionController?>.value(
          value: sync,
          child: const ProfileConnectionSection(),
        ),
      ),
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<FakeSyncServer> server(SyncRig rig) async {
    final s = await rig.serve(FakeSyncServer.start, (s) => s.close());
    s.challenge = (form) => (200, {'authorization_code': s.issueCode(form)});
    return s;
  }

  Future<void> connect(SyncRig rig, FakeSyncServer s) => rig.real(() async {
    final c = rig.controller;
    await c.connect(s.address);
    c.acceptHttpWarning();
    await c.chooseMethod(SyncSignInMethod.steps);
    expect(c.phase, SyncConnectionPhase.connected);
  });

  testWidgets('with no sync connection Profile shows no connection group', (
    tester,
  ) async {
    await tester.pumpWidget(profile(null));
    expect(find.byKey(const Key('sync-profile-group')), findsNothing);

    final rig = SyncRig(tester);
    await tester.pumpWidget(profile(rig.controller));
    expect(find.byKey(const Key('sync-profile-group')), findsOneWidget);
    await rig.close();
  });

  testWidgets('a profile started on this phone can connect later', (
    tester,
  ) async {
    final rig = SyncRig(tester);
    await tester.pumpWidget(profile(rig.controller));
    expect(find.text(l.syncRowNone), findsOneWidget);
    expect(find.text(l.syncStateNotConnected), findsOneWidget);
    await tapKey(tester, 'sync-profile-row');
    await settle(tester);
    expect(find.byType(SyncSignInScreen), findsOneWidget);
    expect(find.byKey(const Key('sync-address')), findsOneWidget);
    rig.expectNothingStored();
    await rig.close();
  });

  testWidgets('C8: the row shows server, account and state; Disconnect '
      'confirms, removes the tokens and keeps the rest', (tester) async {
    final rig = SyncRig(tester);
    final s = await server(rig);
    await connect(rig, s);
    await tester.pumpWidget(profile(rig.controller));
    expect(find.text('Fake server'), findsOneWidget);
    expect(find.text('Sam Example'), findsOneWidget);
    expect(find.text(l.syncStateConnected), findsOneWidget);
    expect(rig.secrets.values, hasLength(1));

    await tapKey(tester, 'sync-profile-row');
    await settle(tester);
    expect(find.text(l.syncChangeServer), findsOneWidget);
    expect(find.text(l.syncSignInAgainTitle), findsNothing);
    await tester.tap(find.text(l.syncDisconnect));
    await settle(tester);
    // Confirm: says what stays on the phone.
    expect(find.text(l.syncDisconnectBody('Fake server')), findsOneWidget);
    expect(rig.secrets.values, hasLength(1), reason: 'not before the confirm');
    await tester.tap(find.widgetWithText(TextButton, l.syncDisconnect));
    await waitUntil(
      tester,
      () => rig.controller.phase == SyncConnectionPhase.disconnected,
    );
    await settle(tester);
    expect(rig.secrets.values, isEmpty);
    final kept = rig.records.record!;
    expect(
      (kept.signedIn, kept.accountId, kept.serverName),
      (false, 'account-7f3c', 'Fake server'),
    );
    expect(find.text(l.syncStateNotConnected), findsOneWidget);
    expect(find.text('Fake server'), findsOneWidget);

    // Signing in again finds the same server and account.
    await tapKey(tester, 'sync-profile-row');
    await settle(tester);
    final field = tester.widget<TextField>(
      find.byKey(const Key('sync-address')),
    );
    expect(field.controller!.text, s.address);
    await tapKey(tester, 'sync-continue');
    await waitForKey(tester, 'sync-done');
    expect(find.text('Sam Example'), findsWidgets);
    expect(rig.records.record!.identity, kept.identity);
    expect(rig.records.record!.accountId, kept.accountId);
    await rig.close();
  });

  testWidgets('Change server leaves the connection until another is made', (
    tester,
  ) async {
    final rig = SyncRig(tester);
    final s = await server(rig);
    await connect(rig, s);
    await tester.pumpWidget(profile(rig.controller));
    await tapKey(tester, 'sync-profile-row');
    await settle(tester);
    await tester.tap(find.text(l.syncChangeServer));
    await settle(tester);
    expect(find.byKey(const Key('sync-address')), findsOneWidget);
    expect(rig.secrets.values, hasLength(1));
    // Back out: the connection is as it was.
    await tapKey(tester, 'sync-back');
    await settle(tester);
    expect(rig.controller.phase, SyncConnectionPhase.connected);
    expect(find.text(l.syncStateConnected), findsOneWidget);
    await rig.close();
  });

  testWidgets('C9: a revoked token reads Sign in again, apart from the '
      'errors, and keeps everything', (tester) async {
    final rig = SyncRig(tester);
    final s = await server(rig);
    await connect(rig, s);
    s.revokeAll();
    await rig.real(rig.controller.checkSession);
    expect(rig.controller.phase, SyncConnectionPhase.signInAgain);
    await tester.pumpWidget(profile(rig.controller));
    expect(find.text(l.syncSignInAgainTitle), findsOneWidget);
    expect(find.text(l.syncStateConnected), findsNothing);
    expect(rig.records.record!.signedIn, isTrue);

    await tapKey(tester, 'sync-profile-row');
    await settle(tester);
    // The sheet offers to sign in again next to the other two.
    expect(find.text(l.syncSignInAgainTitle), findsNWidgets(2));
    expect(find.text(l.syncDisconnect), findsOneWidget);
    expect(find.text(l.syncChangeServer), findsOneWidget);
    await rig.close();
  });

  testWidgets('C7, C9: Sign in again has its own message on the screen', (
    tester,
  ) async {
    final rig = SyncRig(tester);
    final s = await server(rig);
    await connect(rig, s);
    s.revokeAll();
    await rig.real(rig.controller.checkSession);
    await tester.pumpWidget(
      syncApp(SyncSignInScreen(controller: rig.controller, defaultServer: '')),
    );
    expect(find.text(l.syncSignInAgainBody('Fake server')), findsOneWidget);
    expect(find.text(l.syncErrorForbidden), findsNothing);
    expect(find.text(l.syncErrorAccountUnavailable), findsNothing);
    await rig.close();
  });

  testWidgets('a Disconnect that cannot remove the tokens says so and can be '
      'tried again', (tester) async {
    final rig = SyncRig(tester);
    final s = await server(rig);
    await connect(rig, s);
    await tester.pumpWidget(profile(rig.controller));
    rig.failDelete = true;
    await tapKey(tester, 'sync-profile-row');
    await settle(tester);
    await tester.tap(find.text(l.syncDisconnect));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, l.syncDisconnect));
    await waitUntil(
      tester,
      () => rig.controller.phase == SyncConnectionPhase.failed,
    );
    await settle(tester);
    expect(find.text(l.syncErrorSecureStorage), findsOneWidget);
    // Not shown as disconnected: the tokens are still stored.
    expect(find.text(l.syncStateNotConnected), findsNothing);
    expect(find.text(l.syncStateConnected), findsOneWidget);
    expect(rig.secrets.values, hasLength(1));
    expect(rig.records.record!.signedIn, isTrue);

    // The manage sheet is still there; the second try works.
    rig.failDelete = false;
    await tapKey(tester, 'sync-profile-row');
    await settle(tester);
    await tester.tap(find.text(l.syncDisconnect));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, l.syncDisconnect));
    await waitUntil(
      tester,
      () => rig.controller.phase == SyncConnectionPhase.disconnected,
    );
    await settle(tester);
    expect(find.text(l.syncErrorSecureStorage), findsNothing);
    expect(find.text(l.syncStateNotConnected), findsOneWidget);
    expect(rig.secrets.values, isEmpty);
    await rig.close();
  });

  testWidgets('Sign in again opens with the address of the connection, even '
      'when it cannot be reached', (tester) async {
    final rig = SyncRig(tester);
    final s = await server(rig);
    await connect(rig, s);
    s.revokeAll();
    await rig.real(rig.controller.checkSession);
    // The server is gone when the user comes back.
    final address = s.address;
    await rig.real(s.close);
    await tester.pumpWidget(profile(rig.controller));
    await tapKey(tester, 'sync-profile-row');
    await settle(tester);
    await tester.tap(find.text(l.syncSignInAgainTitle).last);
    await settle(tester);
    await waitUntil(
      tester,
      () => rig.controller.phase == SyncConnectionPhase.failed,
    );
    await settle(tester);
    expect(find.text(l.syncErrorUnreachable), findsOneWidget);
    // The address problem shows the form again, with the connection's address.
    final field = tester.widget<TextField>(
      find.byKey(const Key('sync-address')),
    );
    expect(field.controller!.text, address);
    await rig.close();
  });

  /// The group over a real connection and a sync the test drives.
  Widget group(
    SyncConnectionController sync,
    SyncActivity activity, {
    String locale = 'en',
  }) => syncApp(
    ChangeNotifierProvider<SyncActivity?>.value(
      value: activity,
      child: ListenableProvider<SyncConnectionController?>.value(
        value: sync,
        child: const Scaffold(
          body: SingleChildScrollView(child: ProfileConnectionSection()),
        ),
      ),
    ),
    locale: locale,
  );

  (FakeSource, SyncActivity) syncing(WidgetTester tester) {
    final source = FakeSource();
    final sources = ValueNotifier<SyncActivitySource?>(source);
    final activity = SyncActivity(sources, disconnect: () async {});
    addTearDown(activity.dispose);
    return (source, activity);
  }

  testWidgets('A5 connected, the Server group is its label line and one row; '
      'signed out, the plain label', (tester) async {
    final rig = SyncRig(tester);
    final s = await server(rig);
    await connect(rig, s);
    final (source, activity) = syncing(tester);
    await tester.pumpWidget(group(rig.controller, activity));
    await settle(tester);
    expect(find.byKey(const Key('sync-status')), findsOneWidget);
    expect(find.byKey(const Key('sync-refresh')), findsOneWidget);
    expect(find.byType(ProfileRow), findsOneWidget);
    expect(find.text(l.syncSendEverythingAgain), findsNothing);
    await tapKey(tester, 'sync-refresh');
    await settle(tester);
    expect(source.calls, ['syncNow']);

    await rig.real(rig.controller.disconnect);
    await settle(tester);
    expect(find.text(l.syncGroup.toUpperCase()), findsOneWidget);
    expect(find.byKey(const Key('sync-status')), findsNothing);
    expect(find.byKey(const Key('sync-refresh')), findsNothing);
    await rig.close();
  });

  testWidgets('A5 the label line is as high with the sync state as without', (
    tester,
  ) async {
    final rig = SyncRig(tester);
    final s = await server(rig);
    await connect(rig, s);
    final (_, activity) = syncing(tester);
    await tester.pumpWidget(profile(rig.controller));
    double line() => tester.getSize(find.byType(ProfileGroupLabel)).height;
    final plain = line();
    await tester.pumpWidget(group(rig.controller, activity));
    await settle(tester);
    expect(line(), closeTo(plain, 2));
    await rig.close();
  });

  testWidgets(
    'captures the Server group',
    (tester) async {
      WidgetsApp.debugAllowBannerOverride = false;
      addTearDown(() => WidgetsApp.debugAllowBannerOverride = true);
      for (final face in [
        (WorkoutType.body().fontFamily!, 'SpaceGrotesk-Regular.ttf'),
        (
          WorkoutType.body(weight: FontWeight.w500).fontFamily!,
          'SpaceGrotesk-Medium.ttf',
        ),
      ]) {
        await tester.runAsync(
          () => (FontLoader(
            face.$1,
          )..addFont(rootBundle.load('assets/google_fonts/${face.$2}'))).load(),
        );
      }
      final rig = SyncRig(tester);
      final s = await server(rig);
      await connect(rig, s);
      final (source, activity) = syncing(tester);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 14, 5);
      const idle = SyncSchedulerState(phase: SyncSchedulerPhase.idle);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1;
      for (final (size, width, scale, locale) in [
        ('412', 412.0, 1.0, 'en'),
        ('320-de', 320.0, 1.0, 'de'),
        ('320-2x-de', 320.0, 2.0, 'de'),
      ]) {
        tester.view.physicalSize = Size(width, scale > 1 ? 460 : 230);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        for (final (name, waiting, at, state) in [
          ('synced', 0, today, idle),
          ('waiting', 2, today, idle),
          ('never', 0, null, idle),
          (
            'syncing',
            0,
            today,
            const SyncSchedulerState(phase: SyncSchedulerPhase.running),
          ),
          (
            'retry',
            2,
            DateTime(now.year, now.month, now.day - 1),
            SyncSchedulerState(
              phase: SyncSchedulerPhase.waitingToRetry,
              nextAt: today.add(const Duration(minutes: 15)),
            ),
          ),
          (
            'paused',
            2,
            today,
            const SyncSchedulerState(
              phase: SyncSchedulerPhase.paused,
              pause: SyncPauseReason.signInAgain,
            ),
          ),
        ]) {
          await tester.pumpWidget(const SizedBox());
          source.snapshot = SyncActivitySnapshot(
            status: SyncStatus(
              lastSuccessAt: at,
              waiting: waiting,
              marks: const [],
            ),
            records: const [],
          );
          source.emit(state);
          await activity.refresh();
          const key = ValueKey('server-group-capture');
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: group(rig.controller, activity, locale: locale),
            ),
          );
          await settle(tester);
          expect(tester.takeException(), isNull);
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(key),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final file = File('${_captures!}/server-$size-$name.png');
            await file.create(recursive: true);
            await file.writeAsBytes(png!.buffer.asUint8List());
          });
        }
      }
      await rig.close();
    },
    skip: _captures == null || !Directory(_captures!).isAbsolute,
  );
}
