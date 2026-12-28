import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/session/workout_notification.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:flutter/widgets.dart';

import '../support/screen_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'notification limitations are localized for all four supported languages',
    () async {
      final denied = <String>{}, unavailable = <String>{};
      for (final language in ['en', 'de', 'es', 'it']) {
        final l = await AppLocalizations.delegate.load(Locale(language));
        denied.add(l.alkionNotificationsDenied);
        // An iPhone's text names no Android, and only one that helps there.
        expect(l.alkionNotificationsDeniedIos, contains('iPhone'));
        expect(l.alkionNotificationsDeniedIos, isNot(contains('Android')));
        expect(
          l.alkionNotificationsDeniedIos,
          startsWith(l.alkionNotificationsNotAsked),
        );
        unavailable.add(l.alkionNotificationsUnavailable);
        expect(notifString(language, 'channel'), isNotEmpty);
      }
      for (final key in [
        'next',
        'restEnd',
        'restEndChannel',
        'restEndChannelDescription',
      ]) {
        final values = {
          for (final language in ['en', 'de', 'es', 'it'])
            notifString(language, key),
        };
        expect(values.length, 4, reason: '$key is translated in each language');
      }
      for (final language in ['en', 'de', 'es', 'it']) {
        expect(notifString(language, 'next'), contains('{name}'));
      }
      expect(denied.length, 4);
      expect(unavailable.length, 4);
    },
  );
  test(
    'notifString resolves the persisted local locale, falls back to en',
    () async {
      final dir = await Directory.systemTemp.createTemp('alkion-notif-');
      final db = await FixtureDatabase.open(dir);
      try {
        final settings = SettingsService.local(db);
        await settings.load();
        await settings.setLocaleOverride('it');
        await settings.flushPersistence();
        final reloaded = SettingsService.local(db);
        await reloaded.load();
        expect(notifString(reloaded.locale?.languageCode, 'rest'), 'Recupero');
        expect(
          notifString(reloaded.locale?.languageCode, 'inProgress'),
          'Allenamento in corso',
        );
        expect(notifString('zz', 'rest'), 'Rest');
        expect(notifString('zz', 'inProgress'), 'Workout in progress');
        expect(notifString(null, 'rest'), 'Rest');
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
