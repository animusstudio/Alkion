import 'dart:async';
import 'dart:io';

import 'package:alkion/data/workflow_state_quarantine.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/backup.dart' as backup show createBackup;
import 'package:alkion/recovery/recovery_host.dart';
import 'package:alkion/recovery/stored_copies.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/alkion_recovery/recovery_app.dart';
import 'package:alkion/ui/alkion_recovery/recovery_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../domains/local_screen_harness.dart';
import '../files/fake_documents.dart';
import 'keep_all_test.dart' show seedNewerWork;

/// Real backup and verification in [directory]; restore is only recorded.
/// The last receipt and check are kept so the technical lines can be matched.
final class _Host implements RecoveryHost {
  _Host(
    this.store,
    this.zone,
    this.directory, {
    this.last,
    this.copies = const StoredCopySizes(),
  });
  final LocalStore store;
  final Zone zone;
  final Directory directory;
  final DateTime? last;
  final StoredCopySizes copies;
  final restored = <String>[];
  BackupReceipt? receipt;
  VerifiedBackup? checked;
  String? foreignProfileId;
  @override
  bool workoutActive = false;
  @override
  String get profileId => foreignProfileId ?? store.profileId;
  @override
  Future<BackupReceipt> createBackup() async {
    final created = await zone.run(() => backup.createBackup(store, directory));
    return receipt = created;
  }

  @override
  Future<VerifiedBackup> verifyBackup(String path) async {
    final verified = await zone.run(
      () => verifyBackupFile(File(path), workDirectory: directory),
    );
    return checked = verified;
  }

  @override
  Future<void> restoreBackup(String path) async => restored.add(path);
  @override
  Future<DateTime?> lastBackupCreated() async => last;
  @override
  Future<StoredCopySizes> storedCopies() async => copies;
}

/// One completed restore, one kept workout state and newer work: every
/// Details section has something to show.
Future<void> _seedFull(LocalStore store) async {
  await store.writeTransaction(
    (tx) => tx.execute('INSERT INTO restore_journal VALUES(?,?,?,1,2,?,?)', [
      tx.profileId,
      'rs-0123456789abcdef0123456789abcdef',
      'selection',
      localBytes({'synthetic': 'restore'}),
      '2026-11-18T09:00:00Z',
    ]),
  );
  await store.writeTransaction(
    (tx) => tx.addReview(
      id: 'wq-synthetic-kept',
      category: workflowQuarantineCategory,
      evidence: localBytes({
        'format': workflowQuarantineFormat,
        'kind': 'draft',
        'rows': const [],
      }),
    ),
  );
  await seedNewerWork(
    store,
    table: 'sets',
    disposition: 'newer_than_backup',
    count: 3,
  );
}

const _knownCopies = StoredCopySizes(
  backups: 1540000,
  exports: 4200,
  staging: 98765,
);

/// Every key that belongs to the Details section.
const _detailsKeys = [
  'backup-check',
  'backup-choose',
  'backup-chosen',
  'stored-backups',
  'stored-exports',
  'stored-staging',
  'kept-workout-data',
  'restore-review-groups',
  'restore-keep-all',
  'restore-technical',
];

/// Words that must never reach the front, per locale (lower case).
const _forbidden = {
  'en': [
    'sha-256',
    'digest',
    'manifest',
    'schema',
    'staging',
    'byte',
    'rows',
    'fenced',
  ],
  'it': [
    'sha-256',
    'digest',
    'manifest',
    'schema',
    'staging',
    'byte',
    'righe',
    'recintat',
  ],
  'de': [
    'sha-256',
    'hash',
    'prüfsumme',
    'manifest',
    'schema',
    'staging',
    'byte',
    'zeile',
  ],
  'es': [
    'sha-256',
    'hash',
    'resumen criptogr',
    'manifiesto',
    'esquema',
    'staging',
    'byte',
    'filas',
  ],
};

final _details = find.byKey(const Key('recovery-details'));

String _shownText(WidgetTester tester) => [
  for (final element in find.byType(RichText).evaluate())
    (element.renderObject! as RenderParagraph).text.toPlainText(),
].join('\n');

bool? _expanded(WidgetTester tester) =>
    tester.getSemantics(_details).flagsCollection.isExpanded.toBoolOrNull();

Future<void> _toggle(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

int _sentences(String text) => text
    .split(RegExp(r'[.!?](\s|$)'))
    .where((part) => part.trim().isNotEmpty)
    .length;

void main() {
  late ScreenHarness h;
  late Directory out;
  late _Host host;

  Future<void> mount(
    WidgetTester tester, {
    required Future<void> Function(LocalStore) seed,
    StoredCopySizes copies = const StoredCopySizes(),
    Locale locale = const Locale('en'),
    FakeDocuments Function(Directory out)? documents,
  }) async {
    h = ScreenHarness();
    await h.open(tester, seed: seed);
    FakeDocuments? picker;
    await tester.runAsync(() async {
      out = await Directory.systemTemp.createTemp('alkion-recovery-details-');
      picker = documents?.call(out);
      host = _Host(
        h.database,
        Zone.current,
        out,
        last: DateTime.utc(2026, 11, 5, 12),
        copies: copies,
      );
    });
    await tester.pumpWidget(
      h.wrap(
        AlkionRecoveryScreen(documents: picker),
        locale: locale,
        extra: [Provider<RecoveryHost?>.value(value: host)],
      ),
    );
    await settleUntil(tester, find.byKey(const Key('backup-last')));
    await settleReal(tester, ticks: 3);
  }

  Future<void> finish(WidgetTester tester) async {
    await h.unmount(tester);
    await h.close();
    await tester.runAsync(() => out.delete(recursive: true));
  }

  for (final code in const ['en', 'it', 'de', 'es']) {
    final l = lookupAppLocalizations(Locale(code));

    testWidgets(
      '$code: the front is backup, restore and the last backup; Details is collapsed',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await mount(
          tester,
          seed: _seedFull,
          copies: _knownCopies,
          locale: Locale(code),
        );
        try {
          expect(find.byKey(const Key('backup-last')), findsOneWidget);
          final create = find.byKey(const Key('backup-create'));
          expect(
            find.descendant(
              of: create,
              matching: find.text(l.alkionBackupCreate),
            ),
            findsOneWidget,
          );
          expect(tester.widget(create), isA<FilledButton>());
          expect(
            find.descendant(
              of: find.byKey(const Key('backup-restore')),
              matching: find.text(l.alkionRestoreAction),
            ),
            findsOneWidget,
          );
          expect(find.text(l.plainRecoveryRestoreExplain), findsOneWidget);
          expect(find.byKey(const Key('backup-path')), findsOneWidget);
          expect(find.text(l.plainRecoveryDetails), findsOneWidget);
          expect(_expanded(tester), isFalse);
          expect(tester.getSize(_details).height, greaterThanOrEqualTo(48));
          for (final key in _detailsKeys) {
            expect(find.byKey(Key(key)), findsNothing, reason: key);
          }
          for (final header in [
            l.alkionBackupFileSection,
            l.alkionStoredCopies,
            l.alkionKeptDataSection,
            l.alkionRestoreHistory,
            l.alkionRestoreReviewsSection,
          ]) {
            expect(find.text(header), findsNothing, reason: header);
          }
          final shown = _shownText(tester).toLowerCase();
          for (final word in _forbidden[code]!) {
            expect(shown, isNot(contains(word)), reason: word);
          }
        } finally {
          semantics.dispose();
          await finish(tester);
        }
      },
    );

    // The remaining cases predate de/es coverage; only the front check above
    // (forbidden words) runs in all four locales.
    if (code == 'de' || code == 'es') continue;

    testWidgets(
      '$code: Details reaches restore history, kept data, newer work and stored copies',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await mount(
          tester,
          seed: _seedFull,
          copies: _knownCopies,
          locale: Locale(code),
        );
        try {
          await _toggle(tester, _details);
          expect(_expanded(tester), isTrue);
          expect(find.text(l.alkionBackupFileSection), findsOneWidget);
          expect(find.byKey(const Key('backup-check')), findsOneWidget);
          expect(find.text(l.alkionStoredCopies), findsOneWidget);
          for (final id in ['backups', 'exports', 'staging']) {
            expect(find.byKey(Key('stored-$id')), findsOneWidget, reason: id);
          }
          expect(find.text(l.alkionKeptDataSection), findsOneWidget);
          expect(find.byKey(const Key('kept-workout-data')), findsOneWidget);
          expect(find.text(l.alkionRestoreHistory), findsOneWidget);
          expect(
            find.textContaining(l.alkionRestoreHistoryRow('').trim()),
            findsOneWidget,
          );
          expect(find.text(l.alkionRestoreReviewsSection), findsOneWidget);
          expect(
            find.text(l.alkionReviewNewer(l.alkionReviewSets(3))),
            findsOneWidget,
          );
          expect(find.byKey(const Key('restore-keep-all')), findsOneWidget);
          final technical = find.byKey(const Key('restore-technical'));
          expect(find.text(l.alkionRestoreTechnicalShow), findsOneWidget);
          await _toggle(tester, technical);
          expect(
            find.textContaining('rs-0123456789abcdef0123456789abcdef'),
            findsOneWidget,
          );
          expect(find.text('sets · newer_than_backup · 3'), findsOneWidget);
          expect(tester.takeException(), isNull);
          // Closing hides every section again.
          await _toggle(tester, _details);
          expect(_expanded(tester), isFalse);
          for (final key in _detailsKeys) {
            expect(find.byKey(Key(key)), findsNothing, reason: key);
          }
        } finally {
          semantics.dispose();
          await finish(tester);
        }
      },
    );

    testWidgets('$code: sections with nothing to show are absent', (
      tester,
    ) async {
      await mount(tester, seed: (_) async {}, locale: Locale(code));
      try {
        await _toggle(tester, _details);
        // Check always renders: it has actions.
        expect(find.text(l.alkionBackupFileSection), findsOneWidget);
        expect(find.byKey(const Key('backup-check')), findsOneWidget);
        for (final absent in [
          l.alkionStoredCopies,
          l.alkionKeptDataSection,
          l.alkionRestoreHistory,
          l.alkionRestoreReviewsSection,
          l.alkionRestoreTechnicalShow,
        ]) {
          expect(find.text(absent), findsNothing, reason: absent);
        }
        for (final key in [
          'stored-backups',
          'stored-exports',
          'stored-staging',
          'kept-workout-data',
          'restore-review-groups',
          'restore-keep-all',
          'restore-technical',
        ]) {
          expect(find.byKey(Key(key)), findsNothing, reason: key);
        }
        expect(tester.takeException(), isNull);
      } finally {
        await finish(tester);
      }
    });

    testWidgets(
      '$code: restore asks in one sentence and the done screen says reopen',
      (tester) async {
        expect(_sentences(l.alkionRestoreConfirmMessage), 1);
        expect(_sentences(l.alkionRestoreDoneBody), 1);
        await mount(tester, seed: (_) async {}, locale: Locale(code));
        try {
          final receipt = await tester.runAsync(host.createBackup);
          await tester.enterText(
            find.byKey(const Key('backup-path')),
            receipt!.path,
          );
          await press(tester, find.byKey(const Key('backup-restore')));
          await settleUntil(tester, find.text(l.alkionRestoreConfirmTitle));
          expect(
            find.textContaining(l.alkionRestoreConfirmMessage),
            findsOneWidget,
          );
          final shown = _shownText(tester).toLowerCase();
          for (final word in _forbidden[code]!) {
            expect(shown, isNot(contains(word)), reason: word);
          }
          await tester.tap(find.text(l.commonCancel).last);
          await settleReal(tester, ticks: 4);
          expect(host.restored, isEmpty);
        } finally {
          await finish(tester);
        }
        await tester.pumpWidget(
          AlkionRecoveryApp.restored(
            relaunch: () async {},
            locale: Locale(code),
          ),
        );
        await tester.pump();
        expect(find.text(l.alkionRestoreDoneTitle), findsOneWidget);
        expect(find.text(l.alkionRestoreDoneBody), findsOneWidget);
        expect(find.text(l.alkionRestoreReopen), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      '$code: a backup from another install never says to clear storage',
      (tester) async {
        for (final text in [
          l.alkionBackupForeignTitle,
          l.alkionBackupForeignProfile,
        ]) {
          expect(text, isNot(contains('Android')));
        }
        await mount(tester, seed: (_) async {}, locale: Locale(code));
        try {
          final receipt = await tester.runAsync(host.createBackup);
          await tester.enterText(
            find.byKey(const Key('backup-path')),
            receipt!.path,
          );
          host.foreignProfileId = 'another-synthetic-profile';
          await press(tester, find.byKey(const Key('backup-restore')));
          await settleUntil(tester, find.text(l.alkionBackupForeignTitle));
          expect(find.text(l.alkionBackupForeignProfile), findsOneWidget);
          expect(find.textContaining('Android'), findsNothing);
          expect(find.text(l.alkionRestoreConfirmTitle), findsNothing);
          await dismissDialog(tester, find.text(l.alkionBackupForeignTitle));
          expect(host.restored, isEmpty);
        } finally {
          await finish(tester);
        }
      },
    );
  }

  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets(
    'desktop backup and check dialogs are plain; the facts are in technical details',
    (tester) async {
      await mount(tester, seed: (_) async {});
      try {
        await press(tester, find.byKey(const Key('backup-create')));
        await settleUntil(tester, find.text(en.alkionBackupCreated));
        expect(find.text(en.plainRecoveryBackupSavedBody), findsOneWidget);
        expect(find.textContaining('SHA-256'), findsNothing);
        expect(find.textContaining(out.path), findsNothing);
        await dismissDialog(tester, find.text(en.alkionBackupCreated));
        final receipt = host.receipt!;
        await tester.enterText(
          find.byKey(const Key('backup-path')),
          receipt.path,
        );
        await _toggle(tester, _details);
        await press(tester, find.byKey(const Key('backup-check')));
        await settleUntil(tester, find.text(en.alkionBackupCheckOk));
        expect(find.textContaining('You can restore from it.'), findsOneWidget);
        for (final word in ['manifest', 'schema', 'rows', 'SHA-256']) {
          expect(find.textContaining(word), findsNothing, reason: word);
        }
        await dismissDialog(tester, find.text(en.alkionBackupCheckOk));
        final technical = find.byKey(const Key('restore-technical'));
        expect(technical, findsOneWidget);
        await _toggle(tester, technical);
        expect(
          find.text(
            en.plainRecoveryTechDigest(
              receipt.verified.containerSha256.substring(0, 16),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.text(en.plainRecoveryTechPath(receipt.path)),
          findsOneWidget,
        );
        expect(
          find.text(
            en.plainRecoveryTechCheck(host.checked!.facts.state.rowCount),
          ),
          findsOneWidget,
        );
        expect(host.restored, isEmpty);
      } finally {
        await finish(tester);
      }
    },
  );

  testWidgets(
    'phone Back up now saves the copy in one tap and never shows a file path',
    (tester) async {
      late FakeDocuments documents;
      await mount(
        tester,
        seed: (_) async {},
        documents: (out) => documents = FakeDocuments(out),
      );
      try {
        expect(find.byKey(const Key('backup-path')), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('backup-create')),
            matching: find.text(en.alkionBackupCreate),
          ),
          findsOneWidget,
        );
        await press(tester, find.byKey(const Key('backup-create')));
        await settleUntil(tester, find.text(en.alkionDocumentSaved));
        expect(documents.sources, hasLength(1), reason: 'saved in one tap');
        expect(find.textContaining('Saved as '), findsOneWidget);
        expect(find.textContaining('SHA-256'), findsNothing);
        expect(find.textContaining(out.path), findsNothing);
        await dismissDialog(tester, find.text(en.alkionDocumentSaved));
        await _toggle(tester, _details);
        await _toggle(tester, find.byKey(const Key('restore-technical')));
        expect(
          find.text(
            en.plainRecoveryTechDigest(
              host.receipt!.verified.containerSha256.substring(0, 16),
            ),
          ),
          findsOneWidget,
        );
        expect(find.textContaining(out.path), findsNothing);
        expect(
          find.textContaining(en.plainRecoveryTechPath('').trim()),
          findsNothing,
        );
      } finally {
        await finish(tester);
      }
    },
  );
}
