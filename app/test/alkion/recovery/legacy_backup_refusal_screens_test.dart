import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/files/document_access.dart';
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/recovery_host.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/recovery/stored_copy_sizes.dart';
import 'package:alkion/store/generation_selection.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/alkion_recovery/first_start_screen.dart';
import 'package:alkion/ui/alkion_recovery/legacy_profile_screen.dart';
import 'package:alkion/ui/alkion_recovery/recovery_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../support/app_fonts.dart';
import '../../support/backup_proof.dart' as proof;
import '../../support/move_aside_fixtures.dart';
import '../domains/local_screen_harness.dart';
import '../files/fake_documents.dart';
import 'first_start_restore_test.dart' show openOfflineChoices;
import 'legacy_backup_fixtures.dart';

// Catalog send follow-ups D4, F6 to F8 (plan T4), on the screens. The legacy
// profile screen checks the backup and then moves the whole root aside
// before it restores: each case is refused at the check, so nothing moves.
// The message shows in the place and style of the other refusals on the
// legacy profile screen, the first-use restore and the Profile restore, in
// English, Italian, German and Spanish, at 320dp and 2x text.

const _locales = ['en', 'it', 'de', 'es'];

/// The Profile restore's host for the screen: verification exactly as
/// [RuntimeRecoveryHost.verifyBackup] runs it (the store's own registry).
/// A refused check never reaches the restore.
final class _Host implements RecoveryHost {
  _Host(this.store, this.zone);
  final LocalStore store;
  final Zone zone;
  @override
  bool get workoutActive => false;
  @override
  String get profileId => store.profileId;
  @override
  Future<VerifiedBackup> verifyBackup(String path) =>
      zone.run(() => verifyBackupFile(File(path), schema: store.schema));
  @override
  Future<void> restoreBackup(String path) async =>
      fail('a refused check never reaches the restore');
  @override
  Future<BackupReceipt> createBackup() async => fail('no backup here');
  @override
  Future<DateTime?> lastBackupCreated() async => null;
  @override
  Future<StoredCopySizes> storedCopies() async =>
      throw const FileSystemException('not read here');
}

void _narrowLargeText(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 760);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void _fits(WidgetTester tester, String where) {
  expectCompleteTextAndActions(tester);
  expect(tester.takeException(), isNull, reason: where);
}

Future<void> _tapDialogAction(WidgetTester tester, String label) async {
  final action = find.text(label).last;
  await tester.ensureVisible(action);
  await tester.pump();
  await tester.tap(action);
  await tester.pump();
}

Future<void> _settleWhile(WidgetTester tester, bool Function() waiting) async {
  for (var i = 0; i < 400 && waiting(); i++) {
    await settleReal(tester, ticks: 1);
  }
  expect(waiting(), isFalse);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preloadAppFonts);
  late Directory temp;
  final built = <int, LegacyBackups>{};
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp(
      'alkion-legacy-refusal-screens-',
    );
    for (final version in [currentSchemaVersion, compatViewRemovalVersion]) {
      built[version] = await buildLegacyBackups(temp, version);
    }
  });
  tearDownAll(() => temp.delete(recursive: true));

  // The screens below read the message through the getter; this pins its
  // words in each language.
  test('F8: the refusal message reads the same in every language', () {
    expect(
      {
        for (final locale in ['en', 'it', 'de', 'es'])
          locale: lookupAppLocalizations(
            Locale(locale),
          ).alkionRestoreBackupFromOlderApp,
      },
      {
        'en':
            "This backup is from an older version of the app and can't be "
            'restored. Choose a different backup.',
        'it':
            "Questo backup viene da una versione precedente dell'app e non può "
            'essere ripristinato. Scegli un altro backup.',
        'de':
            'Dieses Backup stammt aus einer älteren Version der App und kann '
            'nicht wiederhergestellt werden. Wähle ein anderes Backup.',
        'es':
            'Esta copia de seguridad es de una versión anterior de la app y no '
            'se puede restaurar. Elige otra copia.',
      },
    );
  });

  var serial = 0;
  Directory caseRoot(String name) =>
      Directory(p.join(temp.path, 'screen-${serial++}-$name'))..createSync();

  testWidgets('legacy profile screen: Restore backup refuses each case at '
      'schema 8 and 9 at its check, before anything moves; the root and its '
      'siblings are byte for byte as before', (tester) async {
    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final en = lookupAppLocalizations(const Locale('en'));
    final caseDir = (await tester.runAsync(() async {
      final caseDir = caseRoot('legacy');
      await legacyProfile(caseDir);
      return caseDir;
    }))!;
    final root = proof.supportRootOf(caseDir);
    for (final backups in built.values) {
      for (final MapEntry(key: name, value: receipt) in backups.cases.entries) {
        final where = '${backups.version} $name';
        final before = (await tester.runAsync(
          () async => treeListing(caseDir),
        ))!;
        var relaunches = 0;
        await tester.pumpWidget(
          KeyedSubtree(
            key: UniqueKey(),
            child: AlkionLegacyProfileApp(
              supportRoot: root,
              relaunch: () async => relaunches++,
              present: (_) => fail('$where: nothing replaces the screen'),
            ),
          ),
        );
        await tester.enterText(
          find.byKey(const Key('legacy-backup-path')),
          receipt.path,
        );
        await press(tester, find.byKey(const Key('legacy-restore')));
        await settleUntil(
          tester,
          find.text(en.alkionRestoreBackupFromOlderApp),
        );
        // The same place and style as the other refusals: the failure line
        // and its category beneath it.
        expect(
          tester.widget<Text>(find.byKey(const Key('legacy-failure'))).data,
          en.alkionRestoreBackupFromOlderApp,
          reason: where,
        );
        expect(find.text(backupLegacyProfile), findsOneWidget, reason: where);
        expect(
          find.text(en.alkionLegacyProfileRestoreConfirmTitle),
          findsNothing,
          reason: where,
        );
        await settleReal(tester, ticks: 3);
        expect(relaunches, 0, reason: where);
        await tester.runAsync(() async {
          expect(treeListing(caseDir), before, reason: where);
          expect(
            siblingNames(root).where((name) => name.contains('-preserved-')),
            isEmpty,
            reason: '$where: nothing moved aside',
          );
        });
      }
    }
    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 6)));

  for (final version in [currentSchemaVersion, compatViewRemovalVersion]) {
    testWidgets('legacy profile screen: the clean backup at $version (the '
        'same profile without the planted row) restores as before', (
      tester,
    ) async {
      tester.platformDispatcher.localesTestValue = [const Locale('en')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final en = lookupAppLocalizations(const Locale('en'));
      final backups = built[version]!;
      final (caseDir, before) = (await tester.runAsync(() async {
        final caseDir = caseRoot('legacy-clean-$version');
        final root = await legacyProfile(caseDir);
        return (caseDir, treeListing(root));
      }))!;
      final root = proof.supportRootOf(caseDir);
      var relaunches = 0;
      await tester.pumpWidget(
        AlkionLegacyProfileApp(
          supportRoot: root,
          relaunch: () async => relaunches++,
          present: (_) => fail('no failure screen'),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('legacy-backup-path')),
        backups.clean.path,
      );
      await press(tester, find.byKey(const Key('legacy-restore')));
      await settleUntil(
        tester,
        find.text(en.alkionLegacyProfileRestoreConfirmTitle),
      );
      await _tapDialogAction(tester, en.alkionLegacyProfileRestore);
      await _settleWhile(tester, () => relaunches == 0);
      await tester.runAsync(() async {
        final preserved = siblingNames(root).singleWhere(
          (n) => n.startsWith('.${AlkionIdentity.applicationId}-preserved-2'),
        );
        expect(
          treeListing(Directory(p.join(root.parent.path, preserved))),
          before,
          reason: 'the legacy profile moved aside unchanged',
        );
        final restored = (await AlkionProfile.existing(supportRoot: root))!;
        expect(restored.profileId, backups.profileId);
        final directory = await proof.profileDirectoryOf(root.parent);
        final intent = File(
          p.join(
            generationDirectory(directory, selectedRestoreId(directory)!),
            restoreIntentName,
          ),
        ).readAsStringSync();
        expect((jsonDecode(intent) as Map)['mode'], 'fresh');
        final store = await proof.openStore(caseDir);
        await store.close();
      });
      await tester.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  testWidgets('F8: the legacy profile screen shows the message in every '
      'language at 320dp and 2x text', (tester) async {
    _narrowLargeText(tester);
    final receipt =
        built[currentSchemaVersion]!.cases['a set without catalog data']!;
    final caseDir = (await tester.runAsync(() async {
      final caseDir = caseRoot('legacy-languages');
      await legacyProfile(caseDir);
      return caseDir;
    }))!;
    final root = proof.supportRootOf(caseDir);
    for (final locale in _locales) {
      tester.platformDispatcher.localesTestValue = [Locale(locale)];
      final l = lookupAppLocalizations(Locale(locale));
      await tester.pumpWidget(
        KeyedSubtree(
          key: UniqueKey(),
          child: AlkionLegacyProfileApp(
            supportRoot: root,
            relaunch: () async => fail('$locale: nothing relaunches'),
            present: (_) => fail('$locale: nothing replaces the screen'),
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('legacy-backup-path')),
        receipt.path,
      );
      await press(tester, find.byKey(const Key('legacy-restore')));
      await settleUntil(tester, find.text(l.alkionRestoreBackupFromOlderApp));
      await settleReal(tester, ticks: 3);
      _fits(tester, '$locale legacy screen');
    }
    tester.platformDispatcher.clearLocalesTestValue();
    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('F6, F8: first-use restore refuses the backup at its check, '
      'creates nothing and shows the message in every language at 320dp '
      'and 2x text', (tester) async {
    _narrowLargeText(tester);
    final receipt = built[currentSchemaVersion]!
        .cases['a stored draft with a block without a selection']!;
    final (caseDir, documents) = (await tester.runAsync(() async {
      // A phone picks the file through the documents provider.
      final documents = FakeDocuments(caseRoot('first-provider'))
        ..selection = await inspectDocument(
          File(receipt.path),
          name: 'synthetic.alkionbackup',
          maxBytes: maxBackupBytes,
        );
      return (caseRoot('first'), documents);
    }))!;
    final root = proof.supportRootOf(caseDir);
    for (final locale in _locales) {
      final l = lookupAppLocalizations(Locale(locale));
      final before = (await tester.runAsync(() async => treeListing(caseDir)))!;
      await tester.pumpWidget(
        KeyedSubtree(
          key: UniqueKey(),
          child: MaterialApp(
            theme: buildTheme(Brightness.dark, accents[0]),
            locale: Locale(locale),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: FirstStartScreen(
              service: RestoreService(root),
              state: const FreshRestoreState(canStartLocal: true),
              startLocal: () async => fail('$locale: no profile is started'),
              relaunch: () async => fail('$locale: nothing relaunches'),
              documents: documents,
            ),
          ),
        ),
      );
      await openOfflineChoices(tester);
      final restore = find.byKey(const Key('first-restore'));
      await tester.ensureVisible(restore);
      await tester.pump();
      await press(tester, restore);
      final message = l.alkionRestoreFailedBody(
        l.alkionRestoreBackupFromOlderApp,
      );
      await settleUntil(tester, find.text(message));
      expect(find.text(backupLegacyProfile), findsOneWidget, reason: locale);
      expect(
        find.text(l.alkionFirstRestoreConfirm),
        findsNothing,
        reason: '$locale: refused before the confirmation',
      );
      await settleReal(tester, ticks: 3);
      _fits(tester, '$locale first-use');
      await tester.runAsync(() async {
        expect(treeListing(caseDir), before, reason: locale);
        expect(root.existsSync(), isFalse, reason: locale);
      });
    }
    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('F8: Profile restore shows the message in its failure dialog '
      'in every language at 320dp and 2x text; nothing is restored', (
    tester,
  ) async {
    _narrowLargeText(tester);
    final receipt = built[compatViewRemovalVersion]!
        .cases['an exercise without catalog data']!;
    final h = ScreenHarness();
    await h.open(tester);
    late _Host host;
    await tester.runAsync(() async => host = _Host(h.database, Zone.current));
    try {
      for (final locale in _locales) {
        final l = lookupAppLocalizations(Locale(locale));
        await tester.pumpWidget(
          KeyedSubtree(
            key: UniqueKey(),
            child: h.wrap(
              const AlkionRecoveryScreen(),
              locale: Locale(locale),
              extra: [Provider<RecoveryHost?>.value(value: host)],
            ),
          ),
        );
        await settleUntil(tester, find.byKey(const Key('backup-restore')));
        final field = find.byKey(const Key('backup-path'));
        await tester.ensureVisible(field);
        await tester.enterText(field, receipt.path);
        await press(tester, find.byKey(const Key('backup-restore')));
        await settleUntil(
          tester,
          find.text(
            l.alkionBackupFailedMessage(l.alkionRestoreBackupFromOlderApp),
          ),
        );
        expect(find.text(l.alkionBackupFailed), findsOneWidget);
        expect(find.text(l.alkionRestoreConfirmTitle), findsNothing);
        await settleReal(tester, ticks: 3);
        _fits(tester, '$locale Profile restore dialog');
        // At 2x text the dialog scrolls; Details may sit below its fold.
        final toggle = find.byKey(const Key('w-details-toggle'));
        await tester.ensureVisible(toggle);
        await tester.pump();
        await tester.tap(toggle);
        await tester.pump();
        expect(find.text(backupLegacyProfile), findsOneWidget, reason: locale);
        _fits(tester, '$locale Profile restore details');
        await _tapDialogAction(tester, l.commonOk);
        await settleReal(tester, ticks: 5);
      }
      await h.unmount(tester);
    } finally {
      await h.close();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
