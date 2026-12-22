import 'dart:io';

import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/ui/alkion_recovery/first_start_screen.dart';
import 'package:alkion/ui/sync/sync_entry.dart';
import 'package:alkion/widgets/alkion_brand.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/sync_reference/reference_server.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/sync/core/tokens.dart';

import '../alkion/files/fake_documents.dart';
import '../sync/sign_in_support.dart';
import '../support/app_fonts.dart';
import '../support/layout_expect.dart';
import 'sync_ui_support.dart';

AppLocalizations _l(String locale) => lookupAppLocalizations(Locale(locale));

void main() {
  setUpAll(preloadAppFonts);
  setUp(() => HttpOverrides.global = null);

  void reduceMotion(WidgetTester tester) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }

  Widget page({
    SyncEntry? syncEntry,
    required List<String> calls,
    FakeDocuments? documents,
    String locale = 'en',
    Directory? root,
  }) => syncApp(
    FirstStartScreen(
      service: RestoreService(
        root ?? Directory('/synthetic-unopened-entry-target'),
      ),
      state: const FreshRestoreState(canStartLocal: true),
      startLocal: () async => calls.add('start'),
      relaunch: () async {},
      documents: documents,
      syncEntry: syncEntry,
    ),
    locale: locale,
  );

  testWidgets('the first page offers three choices and each does its own '
      'thing', (tester) async {
    reduceMotion(tester);
    final l = _l('en');
    final rig = SyncRig(tester);
    final calls = <String>[];
    final docs = FakeDocuments(Directory.systemTemp);
    final entry = SyncEntry(
      controller: rig.controller,
      start: () async => calls.add('start-connected'),
    );
    await tester.pumpWidget(
      page(syncEntry: entry, calls: calls, documents: docs),
    );
    await tester.pump();
    expect(find.text(l.syncStartOnPhone), findsOneWidget);
    expect(find.text(l.syncSignIn), findsOneWidget);
    expect(find.text(l.syncRestoreBackup), findsOneWidget);
    expect(find.text(l.alkionEntryTitle), findsOneWidget);

    await tapKey(tester, 'first-sync-sign-in');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('sync-address')), findsOneWidget);
    await tapKey(tester, 'sync-back');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('first-start-local')), findsOneWidget);
    expect(calls, isEmpty);
    rig.expectNothingStored();

    await tapKey(tester, 'first-restore');
    await tester.pump(const Duration(milliseconds: 100));
    expect(docs.opens, 1, reason: 'Restore a backup picks the backup file');

    expect(calls, isEmpty);
    await rig.close(disposeController: false);
  });

  for (final size in const [Size(412, 892), Size(1280, 800)]) {
    testWidgets('A1: the first page is one centred block at '
        '${size.width.round()} dp', (tester) async {
      reduceMotion(tester);
      setView(tester, size);
      final rig = SyncRig(tester);
      await tester.pumpWidget(
        page(
          syncEntry: SyncEntry(controller: rig.controller, start: () async {}),
          calls: [],
          documents: FakeDocuments(Directory.systemTemp),
        ),
      );
      await tester.pump();
      expectCentredBlock(tester, find.byKey(const Key('first-restore')));
      expect(tester.getSize(find.byType(AlkionArm)).width, 216);
      expect(find.byType(AlkionBrandName), findsOneWidget);
      await rig.close(disposeController: false);
    });
  }

  testWidgets('Start on this phone starts the local profile', (tester) async {
    reduceMotion(tester);
    final rig = SyncRig(tester);
    final calls = <String>[];
    final temp = await rig.real(
      () => Directory.systemTemp.createTemp('alkion-sync-first'),
    );
    final root = Directory('${temp.path}/dev.animusstudio.alkion.dev');
    await tester.pumpWidget(
      page(
        syncEntry: SyncEntry(controller: rig.controller, start: () async {}),
        calls: calls,
        root: root,
      ),
    );
    await tester.pump();
    await tapKey(tester, 'first-start-local');
    await waitUntil(tester, () => calls.isNotEmpty);
    await tester.pump(const Duration(milliseconds: 100));
    expect(calls, ['start']);
    rig.expectNothingStored();
    await rig.close(disposeController: false);
    await rig.real(() => temp.delete(recursive: true));
  });

  testWidgets('Sign in connects first and only then starts the profile', (
    tester,
  ) async {
    reduceMotion(tester);
    final rig = SyncRig(tester);
    final server = await rig.serve(ReferenceServer.start, (s) => s.close());
    final calls = <String>[];
    final entry = SyncEntry(
      controller: rig.controller,
      start: () async {
        calls.add('start-connected');
        expect(rig.records.record!.signedIn, isTrue);
      },
    );
    await tester.pumpWidget(page(syncEntry: entry, calls: calls));
    await tester.pump();
    await tapKey(tester, 'first-sync-sign-in');
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(
      find.byKey(const Key('sync-address')),
      server.address,
    );
    await tapKey(tester, 'sync-continue');
    await waitForKey(tester, 'sync-http-continue');
    expect(calls, isEmpty);
    await tapKey(tester, 'sync-http-continue');
    await waitForKey(tester, 'sync-done');
    expect(calls, isEmpty, reason: 'the account is shown first');
    await tapKey(tester, 'sync-done');
    await tester.pump(const Duration(seconds: 1));
    expect(calls, ['start-connected']);
    await rig.close(disposeController: false);
  });

  Future<FakeSyncServer> tokenServer(SyncRig rig) async {
    final server = await rig.serve(FakeSyncServer.start, (s) => s.close());
    server.challenge = (form) =>
        (200, {'authorization_code': server.issueCode(form)});
    return server;
  }

  testWidgets('a profile that cannot start does not leave the tokens behind', (
    tester,
  ) async {
    reduceMotion(tester);
    final rig = SyncRig(tester);
    final server = await tokenServer(rig);
    final entry = SyncEntry(
      controller: rig.controller,
      start: () async => throw StateError('the profile could not start'),
    );
    final temp = await rig.real(
      () => Directory.systemTemp.createTemp('alkion-sync-first'),
    );
    await tester.pumpWidget(
      page(
        syncEntry: entry,
        calls: [],
        root: Directory('${temp.path}/dev.animusstudio.alkion.dev'),
      ),
    );
    await tester.pump();
    await tapKey(tester, 'first-sync-sign-in');
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(
      find.byKey(const Key('sync-address')),
      server.address,
    );
    await tapKey(tester, 'sync-continue');
    await waitForKey(tester, 'sync-http-continue');
    await tapKey(tester, 'sync-http-continue');
    await waitForKey(tester, 'sync-done');
    expect(rig.secrets.values, hasLength(1));
    await tapKey(tester, 'sync-done');
    await waitUntil(tester, () => rig.secrets.values.isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(rig.records.record!.signedIn, isFalse);
    expect(rig.controller.phase, SyncConnectionPhase.disconnected);
    // The failure shows on the page, which offers the three choices again.
    expect(find.byKey(const Key('first-start-local')), findsOneWidget);
    expect(find.byKey(const Key('first-sync-sign-in')), findsOneWidget);
    await rig.close(disposeController: false);
    await rig.real(() => temp.delete(recursive: true));
  });

  testWidgets('Start on this phone after signing in removes that '
      'connection\u2019s tokens', (tester) async {
    reduceMotion(tester);
    final rig = SyncRig(tester);
    final server = await tokenServer(rig);
    await rig.real(() async {
      final c = rig.controller;
      await c.connect(server.address);
      c.acceptHttpWarning();
      await c.chooseMethod(SyncSignInMethod.steps);
    });
    expect(rig.secrets.values, hasLength(1));
    final temp = await rig.real(
      () => Directory.systemTemp.createTemp('alkion-sync-first'),
    );
    final calls = <String>[];
    await tester.pumpWidget(
      page(
        syncEntry: SyncEntry(controller: rig.controller, start: () async {}),
        calls: calls,
        root: Directory('${temp.path}/dev.animusstudio.alkion.dev'),
      ),
    );
    await tester.pump();
    await tapKey(tester, 'first-start-local');
    await waitUntil(tester, () => calls.isNotEmpty);
    expect(calls, ['start']);
    expect(rig.secrets.values, isEmpty);
    expect(rig.records.record!.signedIn, isFalse);
    await rig.close(disposeController: false);
    await rig.real(() => temp.delete(recursive: true));
  });

  for (final locale in ['en', 'de', 'it', 'es']) {
    testWidgets('the first page fits at 320 dp and twice the text ($locale)', (
      tester,
    ) async {
      reduceMotion(tester);
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final rig = SyncRig(tester);
      await tester.pumpWidget(
        page(
          syncEntry: SyncEntry(controller: rig.controller, start: () async {}),
          calls: [],
          documents: FakeDocuments(Directory.systemTemp),
          locale: locale,
        ),
      );
      await tester.pump();
      final l = _l(locale);
      expect(find.text(l.syncStartOnPhone), findsOneWidget);
      expect(find.text(l.syncSignIn), findsOneWidget);
      expect(find.text(l.syncRestoreBackup), findsOneWidget);
      expectNoSplitWords(tester, where: locale);
      expect(tester.takeException(), isNull);
      await rig.close(disposeController: false);
    });
  }
}
