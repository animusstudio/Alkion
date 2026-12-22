// Static checks of the Android network rules around the ALKION_SYNC=1 build
// flag (plan 2026-12-21-sync-connection, D2/D7). No APK is built.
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
  final syncManifest = _read(
    'android/app/src/syncConnection/AndroidManifest.xml',
  );
  final syncConfig = _read(
    'android/app/src/syncConnection/res/xml/sync_network_security_config.xml',
  );

  group('flag off keeps today\'s network rules', () {
    test('main manifest and default config stay closed', () {
      expect(mainManifest, contains('android:usesCleartextTraffic="false"'));
      expect(mainManifest, isNot(contains('android.permission.INTERNET')));
      expect(
        mainManifest,
        contains(
          'android:networkSecurityConfig="\${alkionNetworkSecurityConfig}"',
        ),
      );
      expect(
        mainConfig,
        contains('<base-config cleartextTrafficPermitted="false"/>'),
      );
      expect(mainConfig, isNot(contains('true')));
    });

    test('the overlay is only a source set behind the sync switch', () {
      expect(
        'src/syncConnection/AndroidManifest.xml'.allMatches(gradle).length,
        1,
      );
      expect('src/syncConnection/res'.allMatches(gradle).length, 1);
      final block = RegExp(
        r'if \(syncEnabled\) \{(.*?)\n    \}',
        dotAll: true,
      ).firstMatch(gradle)!.group(1)!;
      expect(block, contains('src/syncConnection/AndroidManifest.xml'));
      expect(block, contains('src/syncConnection/res'));
      // The placeholder keeps its old default.
      expect(gradle, contains('else -> "@xml/network_security_config"'));
      // The release/profile guards are untouched.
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

    test('the sync switch is the one environment variable ALKION_SYNC=1', () {
      expect(
        gradle,
        contains('providers.environmentVariable("ALKION_SYNC").orNull == "1"'),
      );
    });

    test('Makefile adds no define without the flag', () {
      final make = _read('Makefile');
      expect(
        make,
        contains(r'SYNC_DEFINES = $(if $(filter 1,$(ALKION_SYNC)),'),
      );
    });
  });

  group('flag on selects the overlay, release mode included', () {
    test('overlay adds INTERNET and cleartext', () {
      expect(syncManifest, contains('android.permission.INTERNET'));
      expect(syncManifest, contains('android:usesCleartextTraffic="true"'));
      expect(
        syncManifest,
        contains('tools:replace="android:usesCleartextTraffic"'),
      );
      expect(
        syncConfig,
        contains('<base-config cleartextTrafficPermitted="true"/>'),
      );
    });

    test('the overlay is not build-type specific and covers both flavors', () {
      expect(gradle, contains('for (flavor in listOf("dev", "supported"))'));
      expect(gradle, isNot(contains('getByName("release").manifest')));
      expect(
        gradle,
        contains('syncEnabled -> "@xml/sync_network_security_config"'),
      );
    });

    test('the OIDC redirect activity is enabled for the flag', () {
      expect(
        gradle,
        contains(
          'manifestPlaceholders["alkionAnimusEnabled"] = syncEnabled.toString()',
        ),
      );
    });

    test('every APK route passes the same defines', () {
      final make = _read('Makefile');
      expect(
        RegExp(
          r'build apk --(debug|release|profile)[^\n]*\$\(SYNC_DEFINES\)',
        ).allMatches(make).map((m) => m.group(1)).toSet(),
        {'debug', 'release', 'profile'},
      );
      expect(RegExp(r'build apk[^\n]*SYNC_DEFINES').allMatches(make).length, 3);
    });
  });

  group('the Makefile guards its inputs', () {
    test('build-apk reports bad values clearly', () {
      var r = _make('build-apk', {'ALKION_SYNC': '2'});
      expect(r.exitCode, 2);
      expect(r.stderr, contains('ALKION_SYNC must be 0 or 1'));
      r = _make('build-apk', {'ALKION_SYNC_DEFAULT_SERVER': 'http://a'});
      expect(r.exitCode, 2);
      expect(r.stderr, contains('needs ALKION_SYNC=1'));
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
          'ALKION_SYNC': '1',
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
