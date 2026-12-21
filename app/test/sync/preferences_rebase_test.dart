import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/sync_tables.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:flutter_test/flutter_test.dart';

// Sync engine plan C3: a local preference save that meets a row a sync
// cycle wrote meanwhile is rebuilt on it and saved, never left failing
// until a restart. The user's keys win, the server's other keys stay.

void main() {
  late Directory root;
  late LocalStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('alkion-pref-rebase-');
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    store = await LocalStore.open(
      profile: profile,
      expectedProfileId: profile.profileId,
    );
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  Future<Map<String, Object?>> row(String key) async {
    final row = await store.getOptional(
      "SELECT payload_bytes FROM local_state WHERE state_key=?",
      [key],
    );
    return jsonDecode(utf8.decode((row!['payload_bytes'] as List).cast<int>()))
        as Map<String, Object?>;
  }

  Future<List<(String, String, String)>> history() async => [
    for (final r in await store.getAll(
      'SELECT setting_key,value_json,origin FROM sync_setting_revisions '
      'ORDER BY position',
    ))
      (
        r['setting_key'] as String,
        r['value_json'] as String,
        r['origin'] as String,
      ),
  ];

  /// A sync cycle applying a server setting, as the setting format writes
  /// it; it holds the write until [release] completes.
  Future<void> serverWrite(
    String stateKey,
    Map<String, Object?> changes, {
    required Completer<void> inside,
    required Future<void> release,
  }) => store.writeTransaction((tx) async {
    final current = await tx.localState(
      LocalStateKind.semanticSetting,
      stateKey,
    );
    final old = current == null
        ? <String, Object?>{}
        : jsonDecode(
                utf8.decode((current['payload_bytes'] as List).cast<int>()),
              )
              as Map<String, Object?>;
    final bytes = localBytes({...old, ...changes});
    await tx.putLocalState(
      LocalStateKind.semanticSetting,
      stateKey,
      bytes,
      expectedRevision: current?['revision'] as int? ?? 0,
    );
    await recordSettingRevisions(
      tx,
      stateKey,
      bytes,
      origin: SettingOrigin.server,
      serverVersion: 'v-1',
      editedAt: DateTime.now(),
    );
    inside.complete();
    await release;
  });

  test('a save that starts while a cycle applies a server setting succeeds '
      'without a restart; both values are kept and the history grows once '
      'per committed save', () async {
    final settings = SettingsService.local(store);
    addTearDown(settings.dispose);
    await settings.load();
    await settings.setMode('dark');
    final before = await history();

    final inside = Completer<void>(), release = Completer<void>();
    final applying = serverWrite(
      'settings',
      {'mode': 'light'},
      inside: inside,
      release: release.future,
    );
    await inside.future;
    // Built on the old row: its base is now stale.
    final saving = settings.setProfileName('Synthetic Name');
    release.complete();
    await applying;
    await saving;
    await settings.flushPersistence();

    expect(await row('settings'), containsPair('mode', 'light'));
    expect(
      await row('settings'),
      containsPair('profile_name', 'Synthetic Name'),
    );
    expect(settings.mode, 'light');
    expect(settings.profileName, 'Synthetic Name');
    expect((await history()).skip(before.length), [
      ('mode', '"light"', 'server'),
      ('profile_name', '"Synthetic Name"', 'local'),
    ]);
    expect(settings.saveOwed, isFalse);

    // The next save is built on the merged row as usual.
    await settings.setRestCompoundSeconds(200);
    expect(await row('settings'), containsPair('mode', 'light'));
    expect(await row('settings'), containsPair('rest_compound_seconds', 200));
  });

  test('changes queued behind the stale one are rebuilt too, so none brings '
      "back the server's old value", () async {
    final settings = SettingsService.local(store);
    addTearDown(settings.dispose);
    await settings.load();
    await settings.setMode('dark');
    final inside = Completer<void>(), release = Completer<void>();
    final applying = serverWrite(
      'settings',
      {'mode': 'light', 'body_style': 'female'},
      inside: inside,
      release: release.future,
    );
    await inside.future;
    final first = settings.setProfileName('First');
    final second = settings.setRestIsolationSeconds(75);
    release.complete();
    await applying;
    await first;
    await second;
    final stored = await row('settings');
    expect(stored['mode'], 'light');
    expect(stored['body_style'], 'female');
    expect(stored['profile_name'], 'First');
    expect(stored['rest_isolation_seconds'], 75);
    expect(settings.bodyStyle, 'female');
  });

  test("the user's own change of a key the server also changed wins", () async {
    final settings = SettingsService.local(store);
    addTearDown(settings.dispose);
    await settings.load();
    await settings.setProfileName('Before');
    final inside = Completer<void>(), release = Completer<void>();
    final applying = serverWrite(
      'settings',
      {'profile_name': 'From the server'},
      inside: inside,
      release: release.future,
    );
    await inside.future;
    final saving = settings.setProfileName('Mine');
    release.complete();
    await applying;
    await saving;
    expect(await row('settings'), containsPair('profile_name', 'Mine'));
    expect(settings.profileName, 'Mine');
    expect((await history()).last, ('profile_name', '"Mine"', 'local'));
  });

  test('the units row: a save during a server write succeeds', () async {
    final units = UnitService.local(store);
    addTearDown(units.dispose);
    await units.load();
    await units.setUnit(Unit.kg);
    final inside = Completer<void>(), release = Completer<void>();
    final applying = serverWrite(
      'units',
      {'unit': 'lb'},
      inside: inside,
      release: release.future,
    );
    await inside.future;
    // Made over kg; the server's lb lands first.
    final saving = units.setUnit(Unit.lb);
    release.complete();
    await applying;
    await saving;
    expect(await row('units'), {'unit': 'lb'});
    expect(units.unit, Unit.lb);
    expect(units.saveOwed, isFalse);
    await units.setUnit(Unit.kg);
    expect(await row('units'), {'unit': 'kg'});
    expect((await history()).last, ('unit', '"kg"', 'local'));
  });

  test('a row another writer changed outside sync stays a conflict', () async {
    final settings = SettingsService.local(store);
    addTearDown(settings.dispose);
    await settings.load();
    await settings.setMode('dark');
    await store.writeTransaction((tx) async {
      final current = await tx.localState(
        LocalStateKind.semanticSetting,
        'settings',
      );
      await tx.putLocalState(
        LocalStateKind.semanticSetting,
        'settings',
        localBytes({'synthetic': 'conflict'}),
        expectedRevision: current!['revision'] as int,
      );
    });
    await expectLater(
      settings.setProfileName('Owed'),
      throwsA(
        isA<StoreException>().having(
          (e) => e.category,
          'category',
          'stale_local_state',
        ),
      ),
    );
    expect(await row('settings'), {'synthetic': 'conflict'});
  });
}
