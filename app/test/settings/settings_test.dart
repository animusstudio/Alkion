import 'dart:convert';
import 'dart:io';
import 'package:alkion/store/local_store.dart';
import '../alkion/domains/local_screen_harness.dart' show openDomainStore;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';

void main() {
  late Directory root;
  late LocalStore database;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-settings');
    database = await openDomainStore(root);
  });
  tearDown(() async {
    await database.close();
    await root.delete(recursive: true);
  });
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SettingsService', () {
    test(
      'notification explainer key: absent reads unexplained, then round-trips',
      () async {
        final svc = SettingsService.local(database);
        await svc.load();
        expect(svc.notificationsExplained, isFalse);
        await svc.setMode('light');
        await svc.flushPersistence();
        final row = await database.readTransaction(
          (tx) => tx.localState(LocalStateKind.semanticSetting, 'settings'),
        );
        expect(
          utf8.decode((row!['payload_bytes'] as List).cast<int>()),
          isNot(contains('notifications_explained')),
          reason: 'the optional key stays absent until the explainer shows',
        );
        await svc.setNotificationsExplained();
        await svc.flushPersistence();
        final reloaded = SettingsService.local(database);
        await reloaded.load();
        expect(reloaded.notificationsExplained, isTrue);
        expect(reloaded.mode, 'light');
        // Another setting written later keeps the key.
        await reloaded.setMode('dark');
        await reloaded.flushPersistence();
        final again = SettingsService.local(database);
        await again.load();
        expect(again.notificationsExplained, isTrue);
      },
    );

    test('the offer of exact alarms: absent until it was made, kept, never '
        'synced', () async {
      Future<Map<String, dynamic>> stored() async {
        final row = await database.readTransaction(
          (tx) => tx.localState(LocalStateKind.semanticSetting, 'settings'),
        );
        return jsonDecode(
              utf8.decode((row!['payload_bytes'] as List).cast<int>()),
            )
            as Map<String, dynamic>;
      }

      final svc = SettingsService.local(database);
      await svc.load();
      expect(svc.exactAlarmsOffered, isFalse);
      await svc.setNotificationsExplained();
      expect(await stored(), isNot(contains('exact_alarms_offered')));
      await svc.setExactAlarmsOffered();
      final reloaded = SettingsService.local(database);
      await reloaded.load();
      expect(reloaded.exactAlarmsOffered, isTrue);
      expect(reloaded.notificationsExplained, isTrue);
      await reloaded.setMode('light');
      expect((await stored())['exact_alarms_offered'], isTrue);
      final synced = await database.readTransaction(
        (tx) => tx.getAll('SELECT setting_key FROM sync_setting_revisions'),
      );
      final keys = [for (final row in synced) row['setting_key']];
      expect(keys, contains('mode'));
      expect(keys, isNot(contains('exact_alarms_offered')));
    });

    test('keep screen on: on without the key, kept, never synced', () async {
      Future<Map<String, dynamic>> stored() async {
        final row = await database.readTransaction(
          (tx) => tx.localState(LocalStateKind.semanticSetting, 'settings'),
        );
        return jsonDecode(
              utf8.decode((row!['payload_bytes'] as List).cast<int>()),
            )
            as Map<String, dynamic>;
      }

      Future<List<int>> syncRows() async => [
        for (final table in ['sync_changes', 'sync_setting_revisions'])
          (await database.readTransaction(
            (tx) => tx.getAll('SELECT * FROM $table'),
          )).length,
      ];

      final svc = SettingsService.local(database);
      await svc.load();
      expect(svc.keepScreenOn, isTrue);
      await svc.setMode('light');
      expect(await stored(), isNot(contains('keep_screen_on')));
      final before = await syncRows();

      await svc.setKeepScreenOn(false);
      expect((await stored())['keep_screen_on'], isFalse);
      expect((await stored())['mode'], 'light');
      expect(await syncRows(), before);
      final reloaded = SettingsService.local(database);
      await reloaded.load();
      expect(reloaded.keepScreenOn, isFalse);

      await reloaded.setKeepScreenOn(true);
      final again = SettingsService.local(database);
      await again.load();
      expect(again.keepScreenOn, isTrue);
      expect(await syncRows(), before);
    });

    test('defaults: dark mode, accents[0], Athlete, no connection', () async {
      final svc = SettingsService.local(database);
      await svc.load();

      expect(svc.mode, 'dark');
      expect(svc.brightness, Brightness.dark);
      expect(svc.accent, accents[0]);
      expect(svc.accentColor, accents[0]);
      expect(svc.profileName, 'Athlete');
      expect(svc.serverUrl, '');
    });

    test('setMode light → brightness is light and persists', () async {
      final svc = SettingsService.local(database);
      await svc.load();
      await svc.setMode('light');

      expect(svc.brightness, Brightness.light);

      // Verify persisted: a new instance loading from the same prefs reads light.
      final svc2 = SettingsService.local(database);
      await svc2.load();
      expect(svc2.mode, 'light');
      expect(svc2.brightness, Brightness.light);
    });

    test('setAccent persists and reconstructs via fromARGB', () async {
      final svc = SettingsService.local(database);
      await svc.load();
      await svc.setAccent(accents[1]);

      expect(svc.accent, accents[1]);

      final svc2 = SettingsService.local(database);
      await svc2.load();
      expect(svc2.accent, accents[1]);
    });

    test('unknown accent int on load falls back to accents[0]', () async {
      // Seed an int that doesn't match any of the 4 accents.
      await LocalPreferences(database, 'settings').save({'accent': 0xFFFF0000});
      final svc = SettingsService.local(database);
      await svc.load();
      expect(svc.accent, accents[0]);
    });
  });

  group('UnitService persistence', () {
    test('load defaults to kg', () async {
      final svc = UnitService.local(database);
      await svc.load();
      expect(svc.unit, Unit.kg);
    });

    test('setUnit lb persists; reload reads lb', () async {
      final svc = UnitService.local(database);
      await svc.load();
      svc.setUnit(Unit.lb);

      // Allow the fire-and-forget write to the prefs to complete.
      await svc.flushPersistence();

      final svc2 = UnitService.local(database);
      await svc2.load();
      expect(svc2.unit, Unit.lb);
    });
  });
}
