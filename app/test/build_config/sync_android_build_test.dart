// Static checks of the Android network rules of the default build: the sync
// connection is in every build (sync engine plan E13), so INTERNET and
// cleartext are in the main manifest. No APK is built.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

/// Runs a Makefile target that must stop at its own guard, before any build.
ProcessResult _make(String target, Map<String, String> env) {
  final clean = Map<String, String>.of(Platform.environment)
    ..removeWhere((k, _) => k.startsWith('ALKION_'));
  return Process.runSync(
    'make',
    ['-s', target],
    environment: {...clean, ...env},
    includeParentEnvironment: false,
  );
}

void main() {
  final gradle = _read('android/app/build.gradle.kts');
  final mainManifest = _read('android/app/src/main/AndroidManifest.xml');
  final mainConfig = _read(
    'android/app/src/main/res/xml/network_security_config.xml',
  );
  final previewManifest = _read(
    'android/app/src/bodyPreview/AndroidManifest.xml',
  );
  final make = _read('Makefile');

  group('the default build reaches a server the user types', () {
    test('main manifest holds INTERNET, cleartext and the config', () {
      expect(mainManifest, contains('android.permission.INTERNET'));
      expect(mainManifest, contains('android:usesCleartextTraffic="true"'));
      expect(
        mainManifest,
        contains(
          'android:networkSecurityConfig="@xml/network_security_config"',
        ),
      );
      expect(
        mainConfig,
        contains('<base-config cleartextTrafficPermitted="true"/>'),
      );
    });

    test('the OIDC redirect activity is left enabled for the sign-in', () {
      expect(mainManifest, isNot(contains('OidcRedirectActivity')));
      expect(mainManifest, isNot(contains('alkionAnimusEnabled')));
      expect(gradle, isNot(contains('alkionAnimusEnabled')));
      expect(gradle, contains('manifestPlaceholders["oidcRedirectScheme"]'));
    });

    test('there is no flag, overlay or placeholder left', () {
      expect(gradle, isNot(contains('syncEnabled')));
      expect(gradle, isNot(contains('syncConnection')));
      expect(gradle, isNot(contains('alkionNetworkSecurityConfig')));
      expect(mainManifest, isNot(contains('alkionNetworkSecurityConfig')));
      expect(Directory('android/app/src/syncConnection').existsSync(), isFalse);
      expect(make, isNot(contains(r'$(ALKION_SYNC)')));
      expect(make, isNot(contains('--dart-define=ALKION_SYNC=1')));
    });

    // What each route lets run is checked with Gradle itself:
    // tool/check_release_guards.py.
    test('the release and profile guards are untouched', () {
      expect(
        gradle,
        contains('Release tasks require the opt-in local dev APK test route'),
      );
      expect(
        gradle,
        contains(
          'Profile tasks require the opt-in local dev APK profile route',
        ),
      );
      expect(gradle, contains('"assembleDevDebug", ":app:assembleDevDebug"'));
    });

    test('the offline body preview removes INTERNET again', () {
      expect(
        previewManifest,
        contains(
          '<uses-permission android:name="android.permission.INTERNET" '
          'tools:node="remove"/>',
        ),
      );
      expect(previewManifest, contains('xmlns:tools='));
      expect(
        previewManifest,
        contains('android:name="com.bdayadev.oidc.OidcRedirectActivity"'),
      );
    });

    test('every APK route passes the same defines', () {
      expect(
        RegExp(
          r'build apk --(debug|release|profile)[^\n]*\$\(SYNC_DEFINES\)',
        ).allMatches(make).map((m) => m.group(1)).toSet(),
        {'debug', 'release', 'profile'},
      );
      expect(RegExp(r'build apk[^\n]*SYNC_DEFINES').allMatches(make).length, 3);
      // The store build takes none: its server address stays empty.
      final store = RegExp(
        r'ALKION_STORE_BUILD=[^\n]*',
      ).allMatches(make).map((m) => m[0]!).toList();
      expect(store, hasLength(2));
      for (final line in store) {
        expect(line, isNot(contains('DEFINE')));
        expect(line, isNot(contains('--dart-define')));
      }
      expect(
        make,
        contains(
          r'SYNC_DEFINES = $(if $(ALKION_SYNC_DEFAULT_SERVER), '
          r'--dart-define=ALKION_SYNC_DEFAULT_SERVER=',
        ),
      );
    });
  });

  test('the main manifest drops the permissions of the video player', () {
    expect(mainManifest, contains('xmlns:tools='));
    for (final permission in ['ACCESS_NETWORK_STATE', 'WAKE_LOCK']) {
      expect(
        mainManifest,
        contains(
          '<uses-permission android:name="android.permission.$permission" '
          'tools:node="remove"/>',
        ),
      );
    }
  });

  group('the Makefile guards its inputs', () {
    test('a store build stops without a signing file, with a server address '
        'and in a home folder', () {
      final dir = Directory.systemTemp.createTempSync('alkion-store-guard');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/signing.properties')..createSync();
      for (final target in ['build-store-bundle', 'build-store-apk']) {
        for (final (env, message) in [
          (<String, String>{}, 'Set ALKION_SIGNING_PROPERTIES'),
          (
            {'ALKION_SIGNING_PROPERTIES': '${dir.path}/none'},
            'Set ALKION_SIGNING_PROPERTIES',
          ),
          (
            {
              'ALKION_SIGNING_PROPERTIES': file.path,
              'ALKION_SYNC_DEFAULT_SERVER': 'https://sync.example.org',
            },
            'Unset ALKION_SYNC_DEFAULT_SERVER',
          ),
          (
            {
              'ALKION_SIGNING_PROPERTIES': file.path,
              'HOME': Directory.current.parent.path,
            },
            'this checkout lies in a personal folder',
          ),
        ]) {
          final r = _make(target, env);
          expect(r.exitCode, 2, reason: '$target $env');
          expect(r.stderr, contains(message), reason: '$target $env');
        }
      }
    });

    test('a hostile ALKION_SYNC_DEFAULT_SERVER stops at the guard and runs '
        'nothing', () {
      final dir = Directory.systemTemp.createTempSync('alkion-sync-hostile');
      addTearDown(() => dir.deleteSync(recursive: true));
      final marker = '${dir.path}/ran';
      for (final hostile in [
        'http://a" in *) ;; esac; touch $marker; case "',
        'http://a\$(touch $marker)"',
        'http://a`touch $marker`',
      ]) {
        final r = _make('build-apk', {
          'ALKION_FLAVOR': 'dev',
          'ALKION_SYNC_DEFAULT_SERVER': hostile,
        });
        expect(r.exitCode, 2, reason: hostile);
        expect(
          r.stderr,
          contains('ALKION_SYNC_DEFAULT_SERVER holds characters outside'),
          reason: hostile,
        );
        expect(File(marker).existsSync(), isFalse, reason: hostile);
      }
    });
  });
}
