import 'dart:io';

import 'package:alkion/export/export_service.dart';
import 'package:alkion/ui/alkion_recovery/recovery_screen.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../alkion/files/fake_documents.dart';
import '../support/screen_harness.dart';

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  Future<void> openProfile(
    WidgetTester tester, {
    ExportDelivery? delivery,
  }) async {
    await harness.open(tester);
    setPhone(tester, width: 320, textScale: 2);
    await tester.pumpWidget(
      harness.wrap(ProfileScreen(onClose: () {}, exportDelivery: delivery)),
    );
    await settleReal(tester);
  }

  testWidgets('Data offers backup and history sharing, with no Reps import', (
    tester,
  ) async {
    await openProfile(tester);
    final share = find.text('Share workout history');
    await scrollIntoView(tester, find.byType(ProfileScreen), share);
    final data = find.byKey(const Key('profile-data-actions'));
    expect(
      find.descendant(of: data, matching: find.text('Backup & restore')),
      findsOneWidget,
    );
    expect(find.descendant(of: data, matching: share), findsOneWidget);
    expect(find.textContaining('Import'), findsNothing);
    expect(find.textContaining('Reps'), findsNothing);
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  testWidgets('Save as a spreadsheet saves a .csv as text/csv', (tester) async {
    final out = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('alkion-profile-csv-'),
    ))!;
    addTearDown(() => out.deleteSync(recursive: true));
    final documents = FakeDocuments(out);
    await openProfile(
      tester,
      delivery: DocumentExportDelivery(documents, directory: out),
    );
    final row = find.byKey(const Key('profile-export-csv'));
    await scrollIntoView(tester, find.byType(ProfileScreen), row);
    await tester.tap(row);
    await settleUntilFound(
      tester,
      find.byType(DateRangePickerDialog),
      where: 'spreadsheet date range',
    );
    await tester.tap(find.text('Save'));
    await settleUntilFound(tester, find.text('OK'), where: 'spreadsheet saved');
    expect(documents.savedName, endsWith('.csv'));
    expect(documents.savedMimeType, 'text/csv');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  testWidgets('Backup & restore opens backup actions', (tester) async {
    await openProfile(tester);
    final action = find.text('Backup & restore');
    await scrollIntoView(tester, find.byType(ProfileScreen), action);
    await tester.tap(action);
    await settleUntilFound(
      tester,
      find.byType(AlkionRecoveryScreen),
      where: 'backup route',
    );
    expect(find.byKey(const Key('backup-create')), findsOneWidget);
    await harness.unmount(tester);
  });

  testWidgets(
    'Share workout history opens the existing date picker; cancel stays in Profile',
    (tester) async {
      await openProfile(tester);
      final action = find.text('Share workout history');
      await scrollIntoView(tester, find.byType(ProfileScreen), action);
      await tester.tap(action);
      await settleUntilFound(
        tester,
        find.byType(DateRangePickerDialog),
        where: 'history date range',
      );
      Navigator.of(tester.element(find.byType(DateRangePickerDialog))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(find.byType(DateRangePickerDialog), findsNothing);
      expect(tester.takeException(), isNull);
      await harness.unmount(tester);
    },
  );
}
