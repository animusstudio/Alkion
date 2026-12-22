import 'package:alkion/theme/tokens.dart';
import 'package:alkion/theme/workout_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the background's shader for one test; no canvas moves without it.
Future<void> installWaves(WidgetTester tester) async {
  addTearDown(WaveField.debugUninstall);
  WaveField.position = 3;
  await tester.runAsync(WaveField.install);
}

WorkoutTokens tokensOf(Brightness brightness) => brightness == Brightness.dark
    ? WorkoutTokens.dark(accents[0])
    : WorkoutTokens.light(accents[0]);

/// How many images of the field are made while [run] runs.
Future<int> imagesDuring(Future<void> Function() run) async {
  final before = WaveField.debugImages;
  await run();
  return WaveField.debugImages - before;
}

/// Lets [time] pass in frames of a tenth of a second.
Future<void> pumpSteps(WidgetTester tester, Duration time) async {
  const frame = Duration(milliseconds: 100);
  for (var passed = Duration.zero; passed < time; passed += frame) {
    await tester.pump(frame);
  }
}
