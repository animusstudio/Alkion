import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:alkion/util/browser_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

const _address = 'https://animusbase.com/alkion/privacy';
const _names = {
  'en': 'Privacy policy',
  'de': 'Datenschutzerklärung',
  'es': 'Política de privacidad',
  'it': 'Informativa sulla privacy',
};

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  final link = find.byKey(const Key('profile-privacy-policy'));

  Future<List<Uri>> openProfile(
    WidgetTester tester, {
    required Future<bool> Function() answer,
    Locale locale = const Locale('en'),
    double width = 412,
    double textScale = 1,
  }) async {
    final opened = <Uri>[];
    await harness.open(tester, seed: (_) async {});
    setPhone(tester, width: width, textScale: textScale);
    await tester.pumpWidget(
      harness.wrap(
        ProfileScreen(
          onClose: () {},
          openInBrowser: (url) {
            opened.add(url);
            return answer();
          },
        ),
        locale: locale,
      ),
    );
    await settleReal(tester, ticks: 10);
    await scrollIntoView(tester, find.byType(ProfileScreen), link);
    return opened;
  }

  test('the system browser opens it', () {
    expect(ProfileScreen(onClose: () {}).openInBrowser, launchInBrowser);
  });

  for (final MapEntry(key: code, value: name) in _names.entries) {
    testWidgets('a quiet link opens exactly the privacy policy ($code)', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final opened = await openProfile(
        tester,
        answer: () async => true,
        locale: Locale(code),
      );
      final licenses = find.byKey(const Key('profile-licenses'));
      expect(find.descendant(of: link, matching: find.text(name)), findsOne);
      expect(tester.getSize(link).height, tester.getSize(licenses).height);
      expect(tester.getSize(link).height, greaterThanOrEqualTo(48));
      expect(
        tester.getSemantics(link),
        isSemantics(label: name, isButton: true, hasTapAction: true),
      );
      expect(opened, isEmpty);

      await tester.tap(link);
      await settleReal(tester);
      expect(opened.map((url) => '$url'), [_address]);
      expect(find.textContaining(_address), findsNothing);
      semantics.dispose();
      await harness.unmount(tester);
    });
  }

  for (final (failure, answer) in [
    ('no browser', () async => false),
    (
      'an error of the platform',
      () async => throw PlatformException(code: 'ACTIVITY_NOT_FOUND'),
    ),
  ]) {
    testWidgets('$failure shows the address', (tester) async {
      final l = lookupAppLocalizations(const Locale('de'));
      final opened = await openProfile(
        tester,
        answer: answer,
        locale: const Locale('de'),
        width: 320,
        textScale: 2,
      );
      await tester.tap(link);
      await settleReal(tester);
      expect(opened, hasLength(1));
      expect(find.text(l.privacyPolicyFailedTitle), findsOne);
      expect(find.textContaining(_address), findsOne);
      expect(find.textContaining('ACTIVITY_NOT_FOUND'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text(l.commonOk));
      await settleReal(tester);
      expect(find.textContaining(_address), findsNothing);
      await harness.unmount(tester);
    });
  }
}
