import 'dart:convert';
import 'dart:io';

import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/recovery/backup.dart';
import 'package:alkion/recovery/restore.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/backup_proof.dart' as proof;
import '../../support/link_free_temp.dart';

/// The one-time questions of a workout start (notifications, exact alarms) are
/// asked once per installation: a restore keeps what this installation
/// answered and never brings another one's answers.
void main() {
  late Directory temp, backups;
  setUp(() async {
    temp = await linkFreeTemp('alkion-questions-');
    backups = await Directory('${temp.path}/backups').create();
  });
  tearDown(() async {
    AlkionIdentity.variantForTesting = null;
    await temp.delete(recursive: true);
  });

  Future<Directory> installation(String name) =>
      Directory('${temp.path}/$name').create();

  Future<T> opened<T>(
    Directory target,
    Future<T> Function(LocalStore store) use,
  ) async {
    final store = await proof.openStore(target);
    try {
      return await use(store);
    } finally {
      await store.close();
    }
  }

  Future<SettingsService> settingsOf(LocalStore store) async {
    final settings = SettingsService.local(store);
    await settings.load();
    return settings;
  }

  Future<void> answer(LocalStore store) async {
    final settings = await settingsOf(store);
    await settings.setNotificationsExplained();
    await settings.setExactAlarmsOffered();
  }

  Future<(bool, bool)> answers(Directory target) => opened(target, (s) async {
    final settings = await settingsOf(s);
    return (settings.notificationsExplained, settings.exactAlarmsOffered);
  });

  Future<Map<String, dynamic>> stored(Directory target) =>
      opened(target, (s) async {
        final row = await s.readTransaction(
          (tx) => tx.localState(LocalStateKind.semanticSetting, 'settings'),
        );
        return jsonDecode(utf8.decode((row!['payload_bytes'] as List).cast()))
            as Map<String, dynamic>;
      });

  Future<RestoreOutcome> restore(Directory target, BackupReceipt backup) =>
      RestoreService(proof.supportRootOf(target)).restore(File(backup.path));

  /// The rows the restore set aside as newer than the backup.
  Map<Object?, Object?> newer(RestoreOutcome outcome) =>
      (outcome.intent['reconciliation'] as Map)['counts'] as Map;

  test('an installation that already answered is not asked after the '
      'update', () async {
    final phone = await installation('phone');
    // The row as the version before wrote it.
    await opened(phone, (store) async {
      final settings = await settingsOf(store);
      await settings.setNotificationsExplained();
    });
    expect((await stored(phone))['notifications_explained'], isTrue);
    expect(await answers(phone), (true, false));
  });

  for (final (name, variant) in [
    ('the store version', AlkionVariant.supported),
    ('another phone', AlkionVariant.dev),
  ]) {
    test('a backup restored on $name asks both again and keeps every other '
        'setting', () async {
      final source = await installation('source');
      final backup = await opened(source, (store) async {
        await proof.seedBeforeBackup(store);
        await (await settingsOf(store)).setMode('light');
        await answer(store);
        return createBackup(store, backups);
      });
      final before = await stored(source);
      expect(await answers(source), (true, true));

      AlkionIdentity.variantForTesting = variant;
      final target = await installation('target');
      await restore(target, backup);
      expect(await answers(target), (false, false));
      expect(
        await stored(target),
        {...before}
          ..remove('notifications_explained')
          ..remove('exact_alarms_offered'),
      );

      // The same backup over it, unanswered and then answered: this
      // installation's own answers count, and they are no newer work.
      expect(newer(await restore(target, backup)), isEmpty);
      expect(await answers(target), (false, false));
      await opened(target, answer);
      final again = newer(await restore(target, backup));
      expect(again.keys.where((k) => '$k'.startsWith('local_state')), isEmpty);
      expect(await answers(target), (true, true));
    });
  }

  test('an older backup of the same installation does not ask a second '
      'time', () async {
    final phone = await installation('phone');
    final (bare, light) = await opened(phone, (store) async {
      final bare = await createBackup(store, backups);
      await (await settingsOf(store)).setMode('light');
      final light = await createBackup(store, backups);
      await answer(store);
      await (await settingsOf(store)).setProfileName('Newer');
      return (bare, light);
    });
    final outcome = await restore(phone, light);
    expect(await answers(phone), (true, true));
    expect((await stored(phone))['mode'], 'light');
    expect((await stored(phone))['profile_name'], isNot('Newer'));
    // A changed setting is still kept for review.
    expect(newer(outcome)['local_state.changed_since_backup'], 1);

    // Also from a backup made before any setting was stored.
    await restore(phone, bare);
    expect(await answers(phone), (true, true));
    expect(
      await opened(phone, (s) async => (await settingsOf(s)).mode),
      'dark',
    );
  });

  test('the installation\'s own backup keeps its answers when the current '
      'store cannot be read', () async {
    final phone = await installation('phone');
    final backup = await opened(phone, (store) async {
      await answer(store);
      return createBackup(store, backups);
    });
    final database = File(
      await opened(
        phone,
        (store) async =>
            store.profile.databasePath(expectedProfileId: store.profileId),
      ),
    );
    await database.writeAsString('not a database', flush: true);
    await restore(phone, backup);
    expect(await answers(phone), (true, true));
  });
}
