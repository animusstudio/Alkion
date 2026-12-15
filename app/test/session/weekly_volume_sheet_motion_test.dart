import 'package:alkion/data/models.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/weekly_volume_sheet.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/widgets/glyph_loading.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/screen_harness.dart';
import '../support/sheet_motion_expect.dart';

/// The weekly volume sheet's height follows its rows, which come from the
/// store. It opens once they are read, so it slides in at its final height.
void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  testWidgets('opens with this week\'s counts and keeps its height', (
    tester,
  ) async {
    await harness.open(
      tester,
      seed: (d) async {
        await seedLong(d);
        await seedSession(
          d,
          'this-week',
          date: DateTime.now(),
          label: 'Push',
          sets: [
            ('ex1', 20, 10, 1, false),
            ('ex2', 60, 8, 1, false),
            ('ex3', 80, 5, 1, false),
          ],
        );
      },
    );
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = ActiveSessionController()
      ..seedForTest(
        SessionDraft(
          templateId: null,
          name: 'W',
          focus: '',
          startedAt: DateTime.now(),
          blocks: const [],
        ),
      );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      harness.wrap(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showWeeklyVolumeSheet(
                  context,
                  controller: controller,
                  database: context.read<LocalDatabase>(),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await settleReal(tester, ticks: 2);

    await expectSheetMotion(
      tester,
      name: 'weekly volume',
      tall: false,
      open: () async {
        await tester.tap(find.text('open'));
        await pumpUntilSheet(tester);
        // The first frame already shows the counts, not the loading lines.
        expect(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(GlyphSkeleton),
          ),
          findsNothing,
        );
        expect(find.byKey(const Key('weekly-volume-sheet')), findsOneWidget);
      },
    );
    await harness.unmount(tester);
  });
}
