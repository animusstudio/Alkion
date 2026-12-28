import 'package:alkion/util/power_save.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'iOS is asked at the start and on each return to the front',
    (tester) async {
      const channel = MethodChannel('dev.animusstudio.alkion/power-save');
      final messenger = tester.binding.defaultBinaryMessenger;
      var saving = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'isOn');
        return saving;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        PowerSave.on.value = false;
      });
      PowerSave.install();
      await tester.pump();
      expect(PowerSave.on.value, isTrue);
      saving = false;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(PowerSave.on.value, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
