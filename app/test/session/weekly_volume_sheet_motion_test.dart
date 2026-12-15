import 'package:alkion/data/muscle_target_repository.dart';
import 'package:alkion/data/stats_repository.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/weekly_volume_sheet.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/util/calendar_keys.dart';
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

  Future<void> seed(WidgetTester tester) async {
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
  }

  ActiveSessionController live() {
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
    return controller;
  }

  Future<void> host(
    WidgetTester tester,
    void Function(BuildContext context) open,
  ) async {
    await tester.pumpWidget(
      harness.wrap(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => open(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await settleReal(tester, ticks: 2);
  }

  testWidgets('opens with this week\'s counts and keeps its height', (
    tester,
  ) async {
    await seed(tester);
    final controller = live();
    await host(
      tester,
      (context) => showWeeklyVolumeSheet(
        context,
        controller: controller,
        database: context.read<LocalDatabase>(),
      ),
    );

    await expectSheetMotion(
      tester,
      name: 'weekly volume',
      tall: true,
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

  testWidgets('reads the week and the targets from the store once', (
    tester,
  ) async {
    await seed(tester);
    final controller = live();
    var volumeReads = 0, targetsReads = 0, open = 0;
    // Counts each listen on the store's streams: each one is a read.
    Stream<T> counted<T>(Stream<T> source, void Function() onRead) =>
        Stream.multi((sink) {
          onRead();
          open++;
          final sub = source.listen(
            sink.add,
            onError: sink.addError,
            onDone: sink.close,
          );
          sink.onCancel = () {
            open--;
            return sub.cancel();
          };
        });
    await host(tester, (context) {
      final db = context.read<LocalDatabase>();
      final week = weekStart(DateTime.now());
      showWeeklyVolumeSheetFor(
        context,
        controller: controller,
        weekStart: week,
        volume: counted(
          StatsRepository.local(db).watchWeeklyVolumeByMuscle(weekStart: week),
          () => volumeReads++,
        ),
        targets: counted(
          MuscleTargetRepository.local(db).watchTargets(),
          () => targetsReads++,
        ),
      );
    });
    await tester.tap(find.text('open'));
    await pumpUntilSheet(tester);
    await settleReal(tester, ticks: 6);
    expect(find.byKey(const Key('weekly-volume-sheet')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(GlyphSkeleton),
      ),
      findsNothing,
    );
    expect((volumeReads, targetsReads), (1, 1));
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await settleReal(tester, ticks: 6);
    expect(find.byType(BottomSheet), findsNothing);
    expect(open, 0, reason: 'a listener outlived the sheet');
    expect((volumeReads, targetsReads), (1, 1));
    await harness.unmount(tester);
  });
}
