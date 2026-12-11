import 'dart:async';

import 'package:alkion/ui/progress_screen.dart';
import 'package:flutter_test/flutter_test.dart';

/// A re-listenable source that records every upstream listen and cancel and
/// lets the test drive the newest one.
final class _Source {
  final controllers = <MultiStreamController<int>>[];
  var cancels = 0;

  late final Stream<int> stream = Stream.multi((controller) {
    controllers.add(controller);
    controller.onCancel = () => cancels++;
  });

  int get listens => controllers.length;
  MultiStreamController<int> get current => controllers.last;
}

void main() {
  test('no listener starts no upstream subscription', () async {
    final source = _Source();
    final shared = SharedLatest(source.stream);
    expect(shared.stream, isNotNull);
    await pumpEventQueue();
    expect(source.listens, 0);
    expect(shared.latest, isNull);
  });

  test('a late listener gets the latest value replayed', () async {
    final source = _Source();
    final shared = SharedLatest(source.stream);
    final first = <int>[];
    final sub = shared.stream.listen(first.add);
    source.current
      ..add(1)
      ..add(2);
    await pumpEventQueue();

    final joined = <int>[];
    final lateSub = shared.stream.listen(joined.add);
    await pumpEventQueue();
    expect(joined, [2]);
    expect(first, [1, 2]);
    expect(source.listens, 1, reason: 'one shared upstream');
    await sub.cancel();
    await lateSub.cancel();
  });

  test('a second listener joining mid-stream gets the replay, then every '
      'later value', () async {
    final source = _Source();
    final shared = SharedLatest(source.stream);
    final first = <int>[], second = <int>[];
    final a = shared.stream.listen(first.add);
    source.current.add(1);
    await pumpEventQueue();
    final b = shared.stream.listen(second.add);
    await pumpEventQueue();
    source.current
      ..add(2)
      ..add(3);
    await pumpEventQueue();
    expect(first, [1, 2, 3]);
    expect(second, [1, 2, 3]);
    expect(source.listens, 1);
    await a.cancel();
    await b.cancel();
  });

  test(
    'the upstream is cancelled only when the last listener leaves',
    () async {
      final source = _Source();
      final shared = SharedLatest(source.stream);
      final a = shared.stream.listen((_) {});
      final b = shared.stream.listen((_) {});
      await pumpEventQueue();
      expect(source.listens, 1);

      await a.cancel();
      expect(source.cancels, 0, reason: 'one listener remains');
      await b.cancel();
      expect(source.cancels, 1);
      expect(shared.ended, isFalse, reason: 'cancelled, not ended');

      // A later listener starts the upstream again, after the replay.
      final again = <int>[];
      final c = shared.stream.listen(again.add);
      await pumpEventQueue();
      expect(source.listens, 2);
      source.current.add(4);
      await pumpEventQueue();
      expect(again, [4], reason: 'nothing was sent before');
      await c.cancel();
      expect(source.cancels, 2);
    },
  );

  test('the upstream ending closes every listener; a later listen starts it '
      'again', () async {
    final source = _Source();
    final shared = SharedLatest(source.stream);
    final firstDone = Completer<void>(), secondDone = Completer<void>();
    final first = <int>[];
    shared.stream.listen(first.add, onDone: firstDone.complete);
    shared.stream.listen((_) {}, onDone: secondDone.complete);
    source.current.add(1);
    await pumpEventQueue();
    expect(shared.ended, isFalse);

    unawaited(source.current.close());
    await firstDone.future;
    await secondDone.future;
    expect(shared.ended, isTrue);
    expect(shared.latest, 1);
    expect(source.listens, 1);

    final again = <int>[];
    final sub = shared.stream.listen(again.add);
    await pumpEventQueue();
    expect(source.listens, 2, reason: 'a fresh upstream');
    expect(shared.ended, isFalse);
    source.current.add(2);
    await pumpEventQueue();
    expect(again, [1, 2], reason: 'the kept value, then the new upstream');
    await sub.cancel();
  });

  test('an upstream error reaches every listener and marks the stream as '
      'errored until the next value', () async {
    final source = _Source();
    final shared = SharedLatest(source.stream);
    final errors = <Object>[];
    final sub = shared.stream.listen((_) {}, onError: errors.add);
    source.current.addError(StateError('read failed'));
    await pumpEventQueue();
    expect(errors, hasLength(1));
    expect(shared.errored, isTrue);
    source.current.add(1);
    await pumpEventQueue();
    expect(shared.errored, isFalse);
    await sub.cancel();
  });

  test('replace swaps the upstream under the same listeners and keeps the '
      'latest value until the new one sends', () async {
    final narrow = _Source(), wide = _Source();
    final shared = SharedLatest(narrow.stream);
    final seen = <int>[];
    final sub = shared.stream.listen(seen.add);
    narrow.current.add(26);
    await pumpEventQueue();

    shared.replace(wide.stream);
    await pumpEventQueue();
    expect(narrow.cancels, 1, reason: 'the old read is cancelled');
    expect(wide.listens, 1, reason: 'the new read starts at once');
    expect(shared.latest, 26, reason: 'kept until the new read sends');
    // A listener joining now still gets what is on screen.
    final joined = <int>[];
    final joining = shared.stream.listen(joined.add);
    await pumpEventQueue();
    expect(joined, [26]);
    expect(wide.listens, 1, reason: 'still one shared upstream');

    wide.current.add(52);
    await pumpEventQueue();
    expect(seen, [26, 52]);
    expect(joined, [26, 52]);
    expect(shared.latest, 52);
    await sub.cancel();
    await joining.cancel();
    expect(wide.cancels, 1);
  });

  test('replace without listeners starts the new upstream with the next '
      'one, and clears an error', () async {
    final first = _Source(), second = _Source();
    final shared = SharedLatest(first.stream);
    final errors = <Object>[];
    final sub = shared.stream.listen((_) {}, onError: errors.add);
    first.current.addError(StateError('read failed'));
    await pumpEventQueue();
    expect(shared.errored, isTrue);
    await sub.cancel();

    shared.replace(second.stream);
    expect(shared.errored, isFalse);
    expect(second.listens, 0, reason: 'nothing listens yet');
    final again = <int>[];
    final next = shared.stream.listen(again.add);
    await pumpEventQueue();
    expect(second.listens, 1);
    expect(first.listens, 1, reason: 'the old source is not read again');
    second.current.add(7);
    await pumpEventQueue();
    expect(again, [7]);
    await next.cancel();
  });
}
