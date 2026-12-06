import 'dart:io';

import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/main.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'recording_notification.dart';

/// Runs [body] while a real [AlkionRuntime] over disposable storage observes
/// the app lifecycle, as the app's runtime does.
Future<void> withLifecycleRuntime(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  final temp = Directory.systemTemp.createTempSync('alkion-lifecycle-');
  AlkionRuntime? runtime;
  try {
    await tester.runAsync(() async {
      runtime = await AlkionRuntime.open(
        Directory('${temp.path}/${AlkionIdentity.applicationId}'),
        notifications: RecordingNotification(),
      );
    });
    await body();
  } finally {
    final opened = runtime;
    // The lifecycle flushes ran in the test's fake zone, so the close that
    // joins them runs there too, pumped while the store answers.
    if (opened != null) await _drive(tester, opened.close);
    temp.deleteSync(recursive: true);
  }
}

Future<void> _drive(WidgetTester tester, Future<void> Function() action) async {
  var done = false;
  Object? failure;
  action()
      .catchError((Object error) => failure = error)
      .whenComplete(() => done = true);
  for (var i = 0; i < 2000 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(done, isTrue, reason: 'the runtime closed');
  expect(failure, isNull);
}

/// The app moving to the background and back, one state at a time, as when a
/// password manager's picker or another app takes the screen.
const lifecycleRoundTrip = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];
