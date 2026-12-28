import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/typography.dart';
import 'package:alkion/ui/licenses_page.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

// LICENSES_CAPTURE_DIR=/absolute/dir keeps pictures of the page.
final _captureDir = Platform.environment['LICENSES_CAPTURE_DIR'];
const _captureKey = ValueKey('licenses-capture');

Future<void> _capture(WidgetTester tester, String name) async {
  if (_captureDir == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await Directory(_captureDir!).create(recursive: true);
    await File(
      '$_captureDir/$name.png',
    ).writeAsBytes(png!.buffer.asUint8List());
  });
}

Future<void> _loadFonts() async {
  for (final face in [
    (WorkoutType.body().fontFamily!, 'SpaceGrotesk-Regular.ttf'),
    (
      WorkoutType.body(weight: FontWeight.w500).fontFamily!,
      'SpaceGrotesk-Medium.ttf',
    ),
  ]) {
    await (FontLoader(
      face.$1,
    )..addFont(rootBundle.load('assets/google_fonts/${face.$2}'))).load();
  }
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('a quiet link at the foot of Profile opens the page', (
    tester,
  ) async {
    await harness.open(tester, seed: (_) async {});
    await tester.runAsync(_loadFonts);
    setPhone(tester, width: 412, textScale: 1);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _captureKey,
        child: harness.wrap(ProfileScreen(onClose: () {})),
      ),
    );
    await settleReal(tester, ticks: 10);
    final link = find.byKey(const Key('profile-licenses'));
    await scrollIntoView(tester, find.byType(ProfileScreen), link);
    expect(tester.getSize(link).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(link).width, greaterThanOrEqualTo(48));
    await _capture(tester, 'profile-foot');
    await tester.tap(link);
    await settleReal(tester, ticks: 20);
    expect(find.byType(AlkionLicensesPage), findsOneWidget);
    expect(find.textContaining('github.com/animusstudio/Alkion'), findsOne);
    await _capture(tester, 'page');
    await harness.unmount(tester);
  });

  testWidgets('every credit is shown whole, at every size and language', (
    tester,
  ) async {
    await harness.open(tester, seed: (_) async {});
    await tester.runAsync(_loadFonts);
    for (final condition in [
      ...layoutConditions,
      (width: 320.0, textScale: 2.0, locale: const Locale('es')),
    ]) {
      setPhone(tester, width: condition.width, textScale: condition.textScale);
      await tester.pumpWidget(
        harness.wrap(
          AlkionLicensesPage(key: ValueKey(condition)),
          locale: condition.locale,
        ),
      );
      await settleReal(tester, ticks: 3);
      final where = describeCondition(condition);
      // Both rows that use the BodyParts3D muscles carry its credit.
      for (final row in const ['licenses-body', 'licenses-artwork']) {
        final credit = find.descendant(
          of: find.byKey(Key(row)),
          matching: find.textContaining(
            'BodyParts3D, © The Database Center for Life Science licensed '
            'under CC Attribution 4.0 International',
          ),
        );
        await scrollIntoView(tester, find.byType(AlkionLicensesPage), credit);
        expect(
          tester.renderObject<RenderParagraph>(credit).didExceedMaxLines,
          isFalse,
          reason: '$where, $row',
        );
      }
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(AlkionLicensesPage),
        where,
      );
    }
    await harness.unmount(tester);
  });

  testWidgets('the body row opens its notice and the license text', (
    tester,
  ) async {
    await harness.open(tester, seed: (_) async {});
    await tester.runAsync(_loadFonts);
    setPhone(tester, width: 412, textScale: 1);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _captureKey,
        child: harness.wrap(const AlkionLicensesPage()),
      ),
    );
    await settleReal(tester, ticks: 3);
    await tester.tap(find.byKey(const Key('licenses-body')));
    await settleUntilFound(
      tester,
      find.textContaining('Statens Museum for Kunst'),
      where: 'body notice',
    );
    await settleReal(tester, ticks: 20);
    await _capture(tester, 'body-notice');
    await scrollIntoView(
      tester,
      find.byType(LicenseTextPage),
      find.textContaining('Creative Commons Corporation'),
    );
    expect(tester.takeException(), isNull);
    await harness.unmount(tester);
  });

  testWidgets(
    'every row opens a text that ships with the app',
    (tester) async {
      await harness.open(tester, seed: (_) async {});
      final l = lookupAppLocalizations(const Locale('en'));
      final ios = defaultTargetPlatform == TargetPlatform.iOS;
      for (final title in [
        'Alkion',
        l.licensesArtwork,
        l.licensesCatalog,
        l.licensesIcons,
        ios ? l.licensesIos : l.licensesAndroid,
        l.licensesBackground,
        l.licensesFonts,
      ]) {
        await tester.pumpWidget(
          harness.wrap(AlkionLicensesPage(key: ValueKey(title))),
        );
        await settleReal(tester, ticks: 3);
        await scrollIntoView(
          tester,
          find.byType(AlkionLicensesPage),
          find.text(title),
        );
        if (ios) expect(find.textContaining('Android'), findsNothing);
        await tester.tap(find.text(title));
        await settleUntilFound(
          tester,
          find.descendant(
            of: find.byType(LicenseTextPage),
            matching: find.byType(SelectionArea),
          ),
          where: title,
        );
        await settleUntilFound(
          tester,
          find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Text),
          ),
          where: title,
        );
        expect(tester.takeException(), isNull, reason: title);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      await harness.unmount(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  test('the bundled license copies equal the repository files', () {
    for (final (copy, original) in const [
      ('NOTICE.md', '../NOTICE.md'),
      ('AGPL-3.0.txt', '../LICENSE'),
      ('MIT-legacy.txt', '../LICENSES/MIT-legacy.txt'),
      ('CC-BY-NC-ND-4.0.txt', '../LICENSES/CC-BY-NC-ND-4.0.txt'),
    ]) {
      expect(
        File('assets/licenses/$copy').readAsBytesSync(),
        File(original).readAsBytesSync(),
        reason: copy,
      );
    }
  });

  test('fixed line breaks are joined; no word of a notice is lost', () {
    expect(
      licenseParagraphs(
        '# Title\n\nOne **bold**\nline.\n\n- a\n  b\n- c\n\n'
        '| A | B |\n| --- | ---: |\n| 1 | 2 |\n',
      ),
      ['Title', 'One bold line.', '- a b\n- c', 'A · B\n1 · 2'],
    );
    String words(String text) => text.replaceAll(RegExp(r'[\s*`#>|=·:-]'), '');
    for (final path in const [
      'assets/licenses/NOTICE.md',
      'assets/licenses/webgl-noise.txt',
      'assets/licenses/android-libraries.md',
      'assets/licenses/ios-libraries.md',
      'assets/licenses/Apache-2.0.txt',
      'assets/licenses/GPL-2.0-Classpath.txt',
      'assets/licenses/AGPL-3.0.txt',
      'assets/licenses/MIT-legacy.txt',
      'assets/licenses/CC-BY-NC-ND-4.0.txt',
      'assets/catalog/LICENSE.txt',
      'assets/catalog/NOTICE.md',
      'assets/exercise_media/NOTICE.md',
      'assets/icons/NOTICE',
      'assets/google_fonts/OFL.txt',
      'assets/google_fonts/SpaceMono-OFL.txt',
      'android/app/src/main/assets/body_models/NOTICE.md',
    ]) {
      final text = File(path).readAsStringSync();
      expect(words(licenseParagraphs(text).join()), words(text), reason: path);
    }
  });
}
