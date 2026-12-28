import 'package:alkion/util/keep_screen_on.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('dev.animusstudio.alkion/keep-screen-on');

/// Records what reaches the host channel; [fail] is thrown for each call.
List<String> _fakeHost(WidgetTester tester, {Exception? fail}) {
  final calls = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, (call) async {
    calls.add('${call.method}:${call.arguments}');
    if (fail != null) throw fail;
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  return calls;
}

void main() {
  testWidgets(
    'sends only changes, and off on dispose',
    (tester) async {
      final calls = _fakeHost(tester);
      final wanted = ValueNotifier(0);
      final keep = KeepScreenOn(wanted, () => wanted.value > 0);
      await tester.pump();
      expect(calls, isEmpty, reason: 'the host starts off');
      wanted.value = 1;
      wanted.value = 2;
      await tester.pump();
      expect(calls, ['setOn:true']);
      keep.dispose();
      await tester.pump();
      expect(calls, ['setOn:true', 'setOn:false']);
      wanted.value = 3;
      await tester.pump();
      expect(calls, hasLength(2));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  for (final fail in <Exception>[
    PlatformException(code: 'no'),
    MissingPluginException(),
  ]) {
    testWidgets('a host that fails with ${fail.runtimeType} is no error', (
      tester,
    ) async {
      final calls = _fakeHost(tester, fail: fail);
      KeepScreenOn(ValueNotifier(0), () => true).dispose();
      await tester.pump();
      expect(calls, ['setOn:true', 'setOn:false']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'another platform sends nothing',
    (tester) async {
      final calls = _fakeHost(tester);
      KeepScreenOn(ValueNotifier(0), () => true).dispose();
      await tester.pump();
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
