import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/animus/connection.dart';
import 'package:alkion/theme/typography.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../animus/support.dart';
import '../support/screen_harness.dart';

// Optional retained visual evidence of Profile over the synthetic layout
// store, as `progress_capture_test.dart` captures Progress. Skipped unless an
// explicit absolute directory is named:
// PROFILE_CAPTURE_DIR=/tmp/alkion-profile make -C app test
//   TEST='test/ui/profile_capture_test.dart'
const _captureKey = ValueKey('profile-capture');
final _destination = Platform.environment['PROFILE_CAPTURE_DIR'];

typedef _Shot = ({
  String name,
  double width,
  double textScale,
  Locale locale,
  bool end,
  bool animus,
  bool sheet,
});

const List<_Shot> _shots = [
  (
    name: 'top-412',
    width: 412,
    textScale: 1,
    locale: Locale('en'),
    end: false,
    animus: false,
    sheet: false,
  ),
  (
    name: 'end-412',
    width: 412,
    textScale: 1,
    locale: Locale('en'),
    end: true,
    animus: false,
    sheet: false,
  ),
  (
    name: 'top-320-2x-de',
    width: 320,
    textScale: 2,
    locale: Locale('de'),
    end: false,
    animus: false,
    sheet: false,
  ),
  // The optional Animus section, configured and not connected.
  (
    name: 'end-412-animus',
    width: 412,
    textScale: 1,
    locale: Locale('en'),
    end: true,
    animus: true,
    sheet: false,
  ),
  // The training preferences sheet, open.
  (
    name: 'sheet-320-2x-de',
    width: 320,
    textScale: 2,
    locale: Locale('de'),
    end: false,
    animus: false,
    sheet: true,
  ),
];

Future<void> _loadCaptureFonts() async {
  // Explicit registration keeps the test-only Ahem face out of the capture.
  for (final face in [
    (WorkoutType.body().fontFamily!, 'SpaceGrotesk-Regular.ttf'),
    (
      WorkoutType.body(weight: FontWeight.w500).fontFamily!,
      'SpaceGrotesk-Medium.ttf',
    ),
    (WorkoutType.mono().fontFamily!, 'SpaceMono-Regular.ttf'),
  ]) {
    await (FontLoader(
      face.$1,
    )..addFont(rootBundle.load('assets/google_fonts/${face.$2}'))).load();
  }
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets(
    'captures Profile',
    (tester) async {
      final directory = Directory(_destination!);
      await harness.open(
        tester,
        prefs: const {'settings.profile_name': 'Sam Rivera'},
      );
      await tester.runAsync(_loadCaptureFonts);
      final connection = AnimusConnectionController(
        config: syntheticAnimusConfig(),
      );
      addTearDown(connection.dispose);
      for (final shot in _shots) {
        await tester.pumpWidget(const SizedBox.shrink());
        await settleReal(tester, ticks: 2);
        setPhone(tester, width: shot.width, textScale: shot.textScale);
        await tester.pumpWidget(
          RepaintBoundary(
            key: _captureKey,
            child: harness.wrap(
              ProfileScreen(key: ValueKey(shot.name), onClose: () {}),
              locale: shot.locale,
              extra: [
                if (shot.animus)
                  ChangeNotifierProvider<AnimusConnectionController?>.value(
                    value: connection,
                  ),
              ],
            ),
          ),
        );
        await settleUntilFound(
          tester,
          find.byKey(const Key('profile-training-line')),
          where: shot.name,
        );
        if (shot.sheet) {
          final row = find.byKey(const Key('profile-training-preferences'));
          await scrollIntoView(tester, find.byType(ProfileScreen), row);
          await tester.tap(row);
          await settleReal(tester, ticks: 10);
        }
        if (shot.end) {
          final position = tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position;
          position.jumpTo(position.maxScrollExtent);
          await settleReal(tester, ticks: 5);
        }
        expect(tester.takeException(), isNull);
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(_captureKey),
        );
        final image = (await tester.runAsync(
          () => boundary.toImage(pixelRatio: 2),
        ))!;
        try {
          await tester.runAsync(() async {
            await directory.create(recursive: true);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(
              '${directory.path}/${shot.name}.png',
            ).writeAsBytes(png!.buffer.asUint8List());
          });
        } finally {
          image.dispose();
        }
      }
      await harness.unmount(tester);
    },
    skip: _destination == null || !Directory(_destination!).isAbsolute,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
