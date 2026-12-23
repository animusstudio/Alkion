import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:alkion/export/export_service.dart';
import 'package:alkion/ui/alkion_recovery/recovery_screen.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:alkion/widgets/row_spinner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../alkion/files/fake_documents.dart';
import '../support/screen_harness.dart';

/// Holds each delivery until the test ends it.
final class _HeldDelivery implements ExportDelivery {
  final names = <String>[];
  var result = Completer<ExportResult>();
  @override
  Future<ExportResult> deliver(Uint8List bytes, String filename) {
    names.add(filename);
    return result.future;
  }
}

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

  testWidgets('one export runs at a time, and both rows are free again after a '
      'cancel and after a failure', (tester) async {
    final delivery = _HeldDelivery();
    await openProfile(tester, delivery: delivery);
    final csv = find.byKey(const Key('profile-export-csv'));
    final json = find.byKey(const Key('profile-export'));
    Future<void> tap(Finder row) async {
      await scrollIntoView(tester, find.byType(ProfileScreen), row);
      await tester.tap(row);
      await settleReal(tester, ticks: 5);
    }

    Future<void> run() async {
      final before = delivery.names.length;
      await tap(csv);
      await tester.tap(find.text('Save'));
      for (var i = 0; i < 100 && delivery.names.length == before; i++) {
        await settleReal(tester, ticks: 1);
      }
      expect(delivery.names, hasLength(before + 1));
    }

    Finder busy(Finder row) =>
        find.descendant(of: row, matching: find.byType(RowSpinner));

    await run();
    expect(busy(csv), findsOneWidget);
    expect(busy(json), findsNothing);
    await tap(json);
    await tap(csv);
    expect(find.byType(DateRangePickerDialog), findsNothing);
    expect(delivery.names, hasLength(1));
    delivery.result.complete(const ExportResult(ExportOutcome.cancelled));
    await settleUntilFound(tester, find.text('OK'), where: 'export cancelled');
    await tester.tap(find.text('OK'));
    await settleReal(tester, ticks: 10);
    expect(busy(csv), findsNothing);

    delivery.result = Completer();
    await run();
    delivery.result.completeError(StateError('synthetic'));
    await settleUntilFound(tester, find.text('OK'), where: 'export failure');
    await tester.tap(find.text('OK'));
    await settleReal(tester, ticks: 10);
    expect(busy(csv), findsNothing);
    await tap(json);
    expect(find.byType(DateRangePickerDialog), findsOneWidget);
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
