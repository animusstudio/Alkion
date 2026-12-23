import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pump_until.dart';

Matcher _failsWith(String text) => throwsA(
  isA<TestFailure>().having((e) => e.message, 'message', contains(text)),
);

void main() {
  group('pumpUntil', () {
    testWidgets('returns at once when the condition holds', (tester) async {
      var checks = 0;
      final start = tester.binding.clock.now();
      await pumpUntil(tester, () {
        checks++;
        return true;
      }, reason: 'nothing');
      expect(checks, 1);
      // No tick ran: fake time did not move.
      expect(tester.binding.clock.now(), start);
    });

    testWidgets('pumps until the condition holds', (tester) async {
      var checks = 0;
      await pumpUntil(tester, () => ++checks >= 4, reason: 'four checks');
      expect(checks, 4);
    });

    testWidgets('fails at its deadline with what it waited for', (
      tester,
    ) async {
      await expectLater(
        pumpUntil(
          tester,
          () => false,
          reason: 'the never-built row',
          timeout: const Duration(milliseconds: 300),
        ),
        _failsWith('waiting for the never-built row'),
      );
    });

    testWidgets('pumpUntilGone waits for a widget to leave', (tester) async {
      var shown = true;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            if (shown) {
              Timer(const Duration(milliseconds: 200), () {
                setState(() => shown = false);
              });
            }
            return Directionality(
              textDirection: TextDirection.ltr,
              child: shown ? const Text('editor') : const SizedBox(),
            );
          },
        ),
      );
      await pumpUntilGone(tester, find.text('editor'));
      expect(find.text('editor'), findsNothing);
      await expectLater(
        pumpUntilGone(
          tester,
          find.byType(Directionality),
          timeout: const Duration(milliseconds: 200),
        ),
        _failsWith('to be gone'),
      );
    });
  });

  group('settleTick', () {
    tearDown(() => StoreCalls.patience = StoreCalls.defaultPatience);

    testWidgets('lasts until a store call in flight has landed', (
      tester,
    ) async {
      final before = StoreCalls.inFlight;
      var landed = false;
      late Future<void> call;
      await tester.runAsync(() async {
        call = StoreCalls.track(
          Zone.current,
          'a slow read',
          () => Future<void>.delayed(
            const Duration(milliseconds: 250),
          ).then((_) => landed = true),
        );
      });
      expect(StoreCalls.inFlight, before + 1);
      await settleTick(tester);
      expect(landed, isTrue);
      expect(StoreCalls.inFlight, before);
      await tester.runAsync(() => call);
    });

    testWidgets('counts a call that fails until it has failed', (tester) async {
      final before = StoreCalls.inFlight;
      late Future<void> failed;
      await tester.runAsync(() async {
        final call = StoreCalls.track(
          Zone.current,
          'a failing write',
          () => Future<void>.delayed(
            const Duration(milliseconds: 100),
          ).then((_) => throw StateError('refused')),
        );
        // Listened to at once: the tracked future carries the error, and a
        // failed call nobody listens to is an uncaught error.
        failed = expectLater(call, throwsA(isA<StateError>()));
      });
      expect(StoreCalls.inFlight, before + 1);
      await settleTick(tester);
      expect(StoreCalls.inFlight, before);
      await tester.runAsync(() => failed);
    });

    testWidgets('stops waiting for a held call after its patience, and a '
        'timed-out wait names it', (tester) async {
      // Long enough that a second tick, which no longer waits for the call,
      // stays far under it on a loaded machine.
      StoreCalls.patience = const Duration(seconds: 1);
      final before = StoreCalls.inFlight;
      final release = StoreCalls.begin('a gated apply');
      addTearDown(release);
      final first = Stopwatch()..start();
      await settleTick(tester);
      expect(first.elapsed, greaterThanOrEqualTo(StoreCalls.patience));
      final second = Stopwatch()..start();
      await settleTick(tester);
      expect(second.elapsed, lessThan(StoreCalls.patience));
      await expectLater(
        pumpUntil(
          tester,
          () => false,
          reason: 'the saved row',
          timeout: const Duration(milliseconds: 200),
        ),
        _failsWith('a gated apply'),
      );
      release();
      expect(StoreCalls.inFlight, before);
    });
  });

  group('tapWhenReady', () {
    testWidgets('waits until a tap reaches the target', (tester) async {
      var ignoring = true;
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              if (ignoring) {
                Timer(const Duration(milliseconds: 300), () {
                  setState(() => ignoring = false);
                });
              }
              return IgnorePointer(
                ignoring: ignoring,
                child: TextButton(
                  onPressed: () => taps++,
                  child: const Text('Open'),
                ),
              );
            },
          ),
        ),
      );
      expect(find.text('Open').hitTestable(), findsNothing);
      await tapWhenReady(tester, find.text('Open'));
      await tester.pump();
      expect(taps, 1);
      expect(ignoring, isFalse);
    });

    testWidgets('fails with the target when it never takes a tap', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: IgnorePointer(child: Text('Covered'))),
      );
      await expectLater(
        tapWhenReady(
          tester,
          find.text('Covered'),
          timeout: const Duration(milliseconds: 200),
        ),
        _failsWith('to take a tap'),
      );
    });
  });

  group('waitUntil', () {
    test('returns once the condition holds', () async {
      var checks = 0;
      await waitUntil(() => ++checks >= 3, reason: 'three checks');
      expect(checks, 3);
    });

    test('fails at its deadline with what it waited for', () async {
      await expectLater(
        waitUntil(
          () async => false,
          reason: 'the sync to end',
          timeout: const Duration(milliseconds: 100),
        ),
        _failsWith('waiting for the sync to end'),
      );
    });
  });
}
