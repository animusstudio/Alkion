import 'dart:io';

import 'package:alkion/session/workout_notification.dart';
import 'package:flutter_test/flutter_test.dart';

/// Nothing on this side compiles `ios/Runner/IosSystem.swift`, so what both
/// sides state is read and compared here.
void main() {
  final swift = File('ios/Runner/IosSystem.swift').readAsStringSync();
  final delegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
  final project = File(
    'ios/Runner.xcodeproj/project.pbxproj',
  ).readAsStringSync();

  test('iOS answers each call of the Dart side', () {
    expect(project, contains('/* IosSystem.swift in Sources */,'));
    expect(delegate, contains('IosSystem.register(messenger: '));
    for (final (file, methods) in const [
      ('util/keep_screen_on.dart', ['setOn']),
      ('util/power_save.dart', ['isOn']),
      (
        'session/ios_notifications.dart',
        ['notAskedYet', 'saidNotNow', 'rememberNotNow', 'removeDelivered'],
      ),
    ]) {
      final dart = File('lib/$file').readAsStringSync();
      final channel = RegExp(
        "'dev.animusstudio.alkion/([a-z-]+)'",
      ).allMatches(dart).single[1]!;
      final start = swift.indexOf('answer("$channel", messenger)');
      expect(start, isNot(-1), reason: channel);
      final end = swift.indexOf('answer(', start + 1);
      final answers = swift.substring(start, end == -1 ? null : end);
      for (final method in methods) {
        expect(dart, contains("'$method'"));
        expect(answers, contains('"$method"'), reason: channel);
      }
    }
  });

  test('before Flutter starts the data is marked and alerts have a taker', () {
    final launch = delegate.substring(
      0,
      delegate.indexOf('return super.application('),
    );
    expect(launch, contains('IosSystem.keepDataOutOfBackup()'));
    expect(
      launch,
      contains('UNUserNotificationCenter.current().delegate = self'),
    );
  });

  test('the sound of the alert is in the app, short and silent', () {
    expect(project, contains('/* $iosSilentSound in Resources */,'));
    final bytes = File('ios/Runner/$iosSilentSound').readAsBytesSync();
    expect(String.fromCharCodes(bytes, 0, 4), 'RIFF');
    // The usual 44 bytes of header, then half a second of 8000 samples.
    expect(bytes, hasLength(44 + 8000));
    expect(bytes.skip(44), everyElement(0));
  });
}
