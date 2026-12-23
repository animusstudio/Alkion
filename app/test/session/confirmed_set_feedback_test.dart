import 'dart:async';

import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/confirmed_set_feedback.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/store/local_store.dart' show StoreException;
import 'package:alkion/widgets/state_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class ObservedController extends ActiveSessionController {
  bool owed = true;
  @override
  bool get immediateChangeOwed => owed;
}

/// A draft store whose every write takes [latency] of test time; the next
/// write can be held until the test releases it, and writes can be refused.
class TimedDrafts extends DraftStore {
  Duration latency = const Duration(milliseconds: 20);
  Completer<void>? hold;
  bool refuse = false;

  @override
  Future<void> save(SessionDraft draft) async {
    final held = hold;
    hold = null;
    await Future<void>.delayed(latency);
    if (held != null) await held.future;
    if (refuse) throw const StoreException('synthetic_write_refused');
  }
}

const exercise = Exercise(
  id: 'synthetic',
  name: 'Synthetic curl',
  slug: 'synthetic',
  compound: false,
  isTemplate: false,
);

void main() {
  testWidgets(
    'set cue waits for confirmed persistence and rejects changed, undone or failed evidence',
    (tester) async {
      final controller = ObservedController();
      final set = SetState(
        id: 'set',
        weightKg: 20,
        reps: 8,
        rir: null,
        isWarmup: false,
        done: true,
      );
      final block = BlockState(
        exercise: exercise,
        resolved: const ResolvedSlot(
          exercise: exercise,
          workSets: 1,
          warmupSets: 0,
          repLow: 8,
          repHigh: 8,
          rirLow: 1,
          rirHigh: 1,
        ),
        warmupSets: [],
        workingSets: [set],
        expanded: true,
      );
      controller.seedForTest(
        SessionDraft(
          templateId: 'synthetic',
          name: 'Synthetic',
          focus: '',
          startedAt: DateTime(2026),
          blocks: [block],
        ),
      );
      var event = 0;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (_, state) {
              update = state;
              return ConfirmedSetFeedback(
                controller: controller,
                event: event,
                loggedSet: set,
                child: const Text('Inputs remain available'),
              );
            },
          ),
        ),
      );
      Object? cue() =>
          tester.widget<SuccessLine>(find.byType(SuccessLine)).event;
      update(() => event++);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(cue(), isNull);
      controller.owed = false;
      await tester.pump(const Duration(milliseconds: 120));
      expect(cue(), 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final motion =
          tester
                  .widget<AnimatedBuilder>(
                    find
                        .descendant(
                          of: find.byType(EventProgress),
                          matching: find.byType(AnimatedBuilder),
                        )
                        .first,
                  )
                  .animation
              as AnimationController;
      expect(motion.value, 1);
      await tester.pump(
        const Duration(milliseconds: 16),
      ); // Retire the final frame.
      expect(motion.isAnimating, isFalse);

      update(() => set.done = false);
      await tester.pump();
      expect(cue(), isNull); // Undo removes the old confirmation immediately.
      set.done = true;

      // A correction while waiting belongs to a different evidence snapshot.
      controller.owed = true;
      update(() => event++);
      await tester.pump();
      set.reps = 9;
      controller.owed = false;
      await tester.pump(const Duration(milliseconds: 120));
      expect(cue(), isNull);
      await tester.pump(const Duration(milliseconds: 240));
      expect(cue(), isNull);

      controller.persistenceError = StateError('synthetic uncertain save');
      update(() => event++);
      await tester.pump();
      controller.persistenceError = null;
      await tester.pump(const Duration(milliseconds: 240));
      expect(cue(), isNull); // Clearing an error cannot replay success.

      controller.owed = true;
      update(() => event++);
      await tester.pump();
      set.done = false;
      controller.owed = false;
      await tester.pump(const Duration(milliseconds: 120));
      expect(cue(), isNull);

      set.done = true;
      controller.owed = true;
      update(() => event++);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      controller.owed = false;
      await tester.pump(const Duration(milliseconds: 120));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 240));
      expect(cue(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  // The cue with the live controller and its owning manager: a set logged at
  // t=0 is flushed at once and its write takes 20 ms; the cue polls every
  // 120 ms. A value moved on the next set afterwards waits for its own timed
  // save and must not hold the cue back.
  group('the cue follows the write of the logged set', () {
    late TimedDrafts drafts;
    late ActiveSessionController controller;
    late SessionManager manager;
    late SetState logged, moving;
    late List<Object> errors;
    var event = 0;
    late StateSetter update;

    Future<void> mount(WidgetTester tester) async {
      drafts = TimedDrafts();
      controller = ActiveSessionController(draftStore: drafts);
      SetState set(String id) => SetState(
        id: id,
        weightKg: 20,
        reps: 8,
        rir: null,
        isWarmup: false,
        done: false,
      );
      logged = set('logged');
      moving = set('moving');
      controller.seedForTest(
        SessionDraft(
          templateId: 'synthetic',
          name: 'Synthetic',
          focus: '',
          startedAt: DateTime(2026),
          blocks: [
            BlockState(
              exercise: exercise,
              resolved: const ResolvedSlot(
                exercise: exercise,
                workSets: 2,
                warmupSets: 0,
                repLow: 8,
                repHigh: 8,
                rirLow: 1,
                rirHigh: 1,
              ),
              warmupSets: [],
              workingSets: [logged, moving],
              expanded: true,
            ),
          ],
        ),
      );
      errors = [];
      manager = SessionManager(draftStore: drafts)
        ..onPersistenceError = errors.add
        ..register(controller);
      event = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (_, state) {
              update = state;
              return ConfirmedSetFeedback(
                controller: controller,
                event: event,
                loggedSet: logged,
                child: const Text('Inputs remain available'),
              );
            },
          ),
        ),
      );
      // The seeded workout's own write lands.
      await tester.pump(const Duration(milliseconds: 100));
    }

    Object? cue(WidgetTester tester) =>
        tester.widget<SuccessLine>(find.byType(SuccessLine)).event;

    /// Logs the first set at t=0 and hands the cue its event.
    Future<void> log(WidgetTester tester) async {
      controller.logLivePart();
      update(() => event++);
      await tester.pump();
    }

    /// One ruler tick on the set after the logged one.
    void tick() {
      moving.weightKg += 1;
      controller.valueChanged(moving);
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox());
      manager.dispose();
      controller.dispose();
    }

    testWidgets('a tick 60 ms after the log: the cue shows when the log is '
        'written, at the first poll after it', (tester) async {
      await mount(tester);
      await log(tester);
      await tester.pump(const Duration(milliseconds: 60));
      tick();
      expect(controller.persistenceOwed, isTrue);
      await tester.pump(const Duration(milliseconds: 50));
      expect(cue(tester), isNull, reason: 'before the first poll');
      await tester.pump(const Duration(milliseconds: 20));
      expect(cue(tester), 1, reason: '130 ms after the log');
      expect(controller.persistenceOwed, isTrue, reason: 'the tick waits');
      await unmount(tester);
    });

    testWidgets('a six second drag after the log does not hold the cue '
        'back', (tester) async {
      await mount(tester);
      await log(tester);
      await tester.pump(const Duration(milliseconds: 60));
      for (var t = 60; t <= 6000; t += 100) {
        tick();
        if (t == 160) expect(cue(tester), 1, reason: 'shown by then');
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(cue(tester), 1);
      await unmount(tester);
    });

    testWidgets('a held write of the log: no cue until it lands', (
      tester,
    ) async {
      await mount(tester);
      final hold = drafts.hold = Completer<void>();
      await log(tester);
      await tester.pump(const Duration(milliseconds: 60));
      tick();
      await tester.pump(const Duration(milliseconds: 940));
      expect(cue(tester), isNull, reason: 'one second, still held');
      hold.complete();
      await tester.pump(const Duration(milliseconds: 120));
      expect(cue(tester), 1);
      await unmount(tester);
    });

    testWidgets('a failed write of the log: no cue', (tester) async {
      await mount(tester);
      drafts.refuse = true;
      await log(tester);
      await tester.pump(const Duration(milliseconds: 60));
      tick();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(errors, isNotEmpty);
      expect(controller.persistenceError, isNotNull);
      expect(cue(tester), isNull);
      await unmount(tester);
    });
  });
}
