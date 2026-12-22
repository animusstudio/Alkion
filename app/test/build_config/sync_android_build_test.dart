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
      expect(
        make,
        contains(
          r'SYNC_DEFINES = $(if $(ALKION_SYNC_DEFAULT_SERVER), '
          r'--dart-define=ALKION_SYNC_DEFAULT_SERVER=',
        ),
      );
    });
  });

  group('the Makefile guards its inputs', () {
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

    test('a background setting outside its values stops the local test '
        'routes', () {
      const values = {
        'ALKION_WAVE_STEPS': ('0 2 5 10', ['3', '2 5', '10'], 2),
        'ALKION_FIGURE_FADE': ('0 1', ['yes', '2', '0'], 2),
      };
      for (final MapEntry(key: name, value: (allowed, tried, wrong))
          in values.entries) {
        for (final (i, value) in tried.indexed) {
          for (final route in ['release', 'profile']) {
            // An allowed value goes on to the route's own first guard.
            final r = _make('build-apk-local-test-$route', {name: value});
            expect(r.exitCode, 2, reason: '$name=$value');
            expect(
              r.stderr,
              i < wrong
                  ? contains('Set $name to one of: $allowed.')
                  : contains('Set ALKION_LOCAL_${route.toUpperCase()}_TEST=1'),
              reason: '$name=$value',
            );
          }
        }
      }
    });
  });
}
