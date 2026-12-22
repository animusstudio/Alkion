import 'package:alkion/shell/app_shell.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/theme/workout_canvas.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/screen_harness.dart';

void main() {
  testWidgets('Today and Plan have the strongest waves', (tester) async {
    final harness = ScreenHarness();
    await harness.open(tester);
    addTearDown(harness.close);
    await tester.pumpWidget(harness.wrap(const AppShell()));
    await settleReal(tester);
    WaveLevel level() =>
        tester.widget<WorkoutCanvas>(find.byType(WorkoutCanvas)).level;
    expect(level(), WaveLevel.home);
    for (final (tab, expected) in [
      (AlkionGlyph.progress, WaveLevel.page),
      (AlkionGlyph.history, WaveLevel.page),
      (AlkionGlyph.plan, WaveLevel.home),
      (AlkionGlyph.profile, WaveLevel.page),
      (AlkionGlyph.home, WaveLevel.home),
    ]) {
      await openTab(tester, tab);
      expect(level(), expected, reason: tab.name);
    }
    await harness.unmount(tester);
    expect(tester.takeException(), isNull);
  });
}
