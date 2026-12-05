import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/profile_screen.dart';

import '../support/screen_harness.dart';

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'Alkion',
      packageName: 'alkion',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
    );
  });

  for (final code in ['en', 'it']) {
    final locale = Locale(code);
    testWidgets('the footer shows the plain version, Details hold the build '
        '($code)', (tester) async {
      final l = lookupAppLocalizations(locale);
      await harness.open(tester, seed: (_) async {});
      await tester.pumpWidget(
        harness.wrap(
          ProfileScreen(onClose: () {}, onLogout: () async {}, auth: Object()),
          locale: locale,
        ),
      );
      final version = find.byKey(const Key('profile-version'));
      await settleReal(tester, ticks: 10);
      await scrollIntoView(tester, find.byType(ProfileScreen), version);

      expect(tester.widget<Text>(version).data, 'Alkion v1.2.3');
      expect(tester.widget<Text>(version).data, l.plainProfileVersion('1.2.3'));
      // Never a build type on the front.
      expect(find.textContaining('Dev'), findsNothing);
      expect(
        find.textContaining(RegExp('debug', caseSensitive: false)),
        findsNothing,
      );

      // Details are collapsed by default.
      final build = find.byKey(const Key('profile-build'));
      expect(find.text(l.plainRecoveryDetails), findsOneWidget);
      expect(build, findsNothing);

      await tester.tap(find.text(l.plainRecoveryDetails));
      await tester.pump();
      expect(
        tester.widget<Text>(build).data,
        l.plainProfileBuild(AlkionIdentity.displayName),
      );

      await tester.tap(find.text(l.plainRecoveryDetails));
      await tester.pump();
      expect(build, findsNothing);
      await harness.unmount(tester);
    });
  }

  for (final code in ['en', 'it']) {
    final locale = Locale(code);
    testWidgets('an unreadable bodyweight date shows no raw string ($code)', (
      tester,
    ) async {
      final l = lookupAppLocalizations(locale);
      await harness.open(
        tester,
        seed: (d) => d.execute(
          "INSERT INTO bodyweight_logs (id, user_id, date, weight_kg, created_at) VALUES ('bw-x', 'u1', 'not-a-date', '80.00', '2026-05-01T00:00:00.000Z')",
        ),
      );
      await tester.pumpWidget(
        harness.wrap(
          ProfileScreen(onClose: () {}, onLogout: () async {}, auth: Object()),
          locale: locale,
        ),
      );
      await settleUntilFound(
        tester,
        find.text(l.plainTodayNoDate),
        where: 'Profile bodyweight $code',
      );
      expect(find.textContaining('not-a-date'), findsNothing);
      await harness.unmount(tester);
    });
  }
}
