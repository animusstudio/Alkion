import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/ui/profile_screen.dart';

import '../support/screen_harness.dart';

/// No label under Profile is cut short with an ellipsis, anywhere down the
/// page: a row value that does not fit at the right moves under its title.
Future<void> expectNothingCutShort(WidgetTester tester, String where) async {
  final page = find.byType(ProfileScreen);
  final position = tester
      .state<ScrollableState>(
        find.descendant(of: page, matching: find.byType(Scrollable)).first,
      )
      .position;
  for (var offset = 0.0; ; offset += position.viewportDimension * 0.8) {
    position.jumpTo(offset.clamp(0, position.maxScrollExtent));
    await tester.pump();
    for (final p in tester.renderObjectList<RenderParagraph>(
      find.descendant(of: page, matching: find.byType(RichText)),
    )) {
      expect(
        p.didExceedMaxLines,
        isFalse,
        reason: '$where: "${p.text.toPlainText()}" is cut short',
      );
    }
    if (offset >= position.maxScrollExtent) break;
  }
  position.jumpTo(0);
  await tester.pump();
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  // The header's training line comes from its own query: wait for it, or the
  // header is checked without its longest line. Never match on ' · ': the
  // sync status and the local-first hint contain it too.
  final trainingLine = find.byKey(const Key('profile-training-line'));

  for (final c in layoutConditions) {
    final name = describeCondition(c);
    testWidgets('Profile holds at $name', (tester) async {
      await harness.open(tester);
      setPhone(tester, width: c.width, textScale: c.textScale);
      await tester.pumpWidget(
        harness.wrap(
          ProfileScreen(onClose: () {}, onLogout: () async {}, auth: Object()),
          locale: c.locale,
        ),
      );
      await settleReal(tester);
      await settleUntilFound(tester, trainingLine, where: 'Profile $name');
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(ProfileScreen),
        'Profile $name',
      );
      await expectNothingCutShort(tester, 'Profile $name');
      await harness.unmount(tester);
    });

    // Signed in with sync on, offline, last synced 3h ago: the longest
    // sync status ("Offline · synchronisiert vor 3 Std").
    testWidgets('Profile signed in holds at $name', (tester) async {
      await harness.open(
        tester,
        prefs: syncOnPrefs,
        lastSyncedAt: DateTime.now().subtract(
          const Duration(hours: 3, minutes: 5),
        ),
      );
      setPhone(tester, width: c.width, textScale: c.textScale);
      final auth = await signedInAuth(tester);
      await tester.pumpWidget(
        harness.wrap(
          ProfileScreen(onClose: () {}, onLogout: () async {}, auth: auth),
          locale: c.locale,
        ),
      );
      await settleReal(tester);
      await settleUntilFound(
        tester,
        trainingLine,
        where: 'Profile signed in $name',
      );
      await expectLayoutHoldsWhileScrolling(
        tester,
        find.byType(ProfileScreen),
        'Profile signed in $name',
      );
      await harness.unmount(tester);
    });
  }

  // Spanish is not in the sweep's locales, and its training line is the
  // longest of the four ("Entrenando desde … · rutina de 3 días").
  testWidgets('Profile holds at 320dp 2.0x es', (tester) async {
    await harness.open(tester);
    setPhone(tester, width: 320, textScale: 2.0);
    await tester.pumpWidget(
      harness.wrap(
        ProfileScreen(onClose: () {}, onLogout: () async {}, auth: Object()),
        locale: const Locale('es'),
      ),
    );
    await settleReal(tester);
    await settleUntilFound(
      tester,
      trainingLine,
      where: 'Profile 320dp 2.0x es',
    );
    await expectLayoutHoldsWhileScrolling(
      tester,
      find.byType(ProfileScreen),
      'Profile 320dp 2.0x es',
    );
    await harness.unmount(tester);
  });
}
