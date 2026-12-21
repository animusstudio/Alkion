import 'dart:async';
import 'dart:io';

import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/bodyweight_view.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import '../../tool/sync_reference/reference_server.dart';
import '../alkion/domains/local_screen_harness.dart' show RealZoneDatabase;
import '../support/app_fonts.dart';
import '../sync/bodies/measure_support.dart';
import '../sync/engine/engine_support.dart' hide SettingFormat;
import 'sync_ui_support.dart';

// Sync engine plan C6, E-A9: a screen that lists synced records shows what
// a cycle wrote from the server, without a restart. The list reads its
// repository's watch, which sees the engine's writes to the same store.

void main() {
  setUpAll(preloadAppFonts);
  // The reference server is real: no test HTTP stand-in.
  setUp(() => HttpOverrides.global = null);

  testWidgets('E-A9 the weigh-in list shows a change made on the server '
      'after the next cycle', (tester) async {
    late ReferenceServer server;
    late Phone a, b;
    late UnitService units;
    late SettingsService settings;
    late String theirs;
    late RealZoneDatabase database;
    await tester.runAsync(() async {
      await initializeDateFormatting();
      server = await ReferenceServer.start(policy: SyncPolicy.merge);
      a = await Phone.open(server, formats: measure);
      b = await Phone.open(server, formats: measure);
      await weigh(a.store, '2026-12-01', '72.0');
      await a.synced();
      await b.synced();
      theirs = (await weighRows(b.store, '2026-12-01')).first['id'] as String;
      // The screen's reads run where the store lives, not in fake time.
      database = RealZoneDatabase(a.store, Zone.current);
      units = UnitService.local(database);
      settings = SettingsService.local(database);
      await units.load();
      await settings.load();
    });

    Finder weight(String value) =>
        find.textContaining(value, findRichText: true);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<LocalDatabase>.value(value: database),
          ChangeNotifierProvider<UnitService>.value(value: units),
          ChangeNotifierProvider<SettingsService>.value(value: settings),
        ],
        child: syncApp(
          Scaffold(body: BodyweightView(now: DateTime(2026, 12, 2))),
        ),
      ),
    );
    await waitUntil(tester, () => weight('72').evaluate().isNotEmpty);
    expect(weight('74.5'), findsNothing);

    await tester.runAsync(() async {
      await reweigh(b.store, theirs, '74.5');
      await b.synced();
      expect((await a.synced()).downloaded, 1);
    });
    await waitUntil(tester, () => weight('74.5').evaluate().isNotEmpty);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      settings.dispose();
      units.dispose();
      await a.close();
      await b.close();
      await server.close();
    });
  });
}
