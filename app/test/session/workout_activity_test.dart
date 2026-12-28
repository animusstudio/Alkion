import 'dart:convert';
import 'dart:io';

import 'package:alkion/session/notification_envelope.dart';
import 'package:alkion/session/workout_activity.dart';
import 'package:alkion/session/workout_notification_render.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'notification_import_guard_test.dart' show importClosure, violations;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.animusstudio.alkion/workout-activity');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final started = DateTime.utc(2026, 6, 3, 10);
  final restStart = DateTime.utc(2026, 6, 3, 10, 30);

  final calls = <MethodCall>[];
  late Object? Function(MethodCall call) answer;
  setUp(() {
    calls.clear();
    answer = (call) => call.method == 'show' ? 'shown' : null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return answer(call);
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  NotificationView view({
    String name = 'Push',
    String? next = 'Bench press',
    bool rest = true,
    String locale = 'en',
  }) => workoutNotificationView(
    name: name,
    startedAt: started,
    restStart: rest ? restStart : null,
    restTotal: rest ? 90 : 0,
    nextName: next,
    locale: locale,
  );

  NotificationAction action({String? token}) => NotificationAction(
    applicationId: 'dev.animusstudio.alkion.dev',
    profileId: '00000000-0000-4000-8000-000000000001',
    generation: 1,
    draftId: '00000000-0000-4000-8000-000000000002',
    restStart: restStart.toIso8601String(),
    timerRevision: 7,
    token: token ?? '00000000-0000-4000-8000-000000000003',
  );

  /// The tap as `IosWorkoutActivity.swift` reports it.
  Future<void> tap() => messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(const MethodCall('opened')),
    (_) {},
  );

  test('a rest sends its start, its end and every text', () async {
    final outcome = await WorkoutActivity(
      isIOS: true,
    ).show(view(), action: action(), step: 3);
    expect(outcome, WorkoutActivityOutcome.shown);
    expect(calls.single.method, 'show');
    final values = calls.single.arguments as Map;
    final payload = values.remove('action') as String;
    expect(values, {
      'started_at': started.millisecondsSinceEpoch,
      'name': 'Push',
      'next': 'Next · Bench press',
      'rest_start': restStart.millisecondsSinceEpoch,
      'rest_end': restStart
          .add(const Duration(seconds: 90))
          .millisecondsSinceEpoch,
      'rest_label': 'Rest',
      'rest_end_label': 'Rest finished',
      'add_rest_label': '+30s',
      'skip_rest_label': 'Skip rest',
    });
    final envelope = NotificationEnvelope.decode(payload)!;
    expect(envelope.step, 3);
    expect(envelope.action.toJson(), action().toJson());
    expect(envelope.view!.toJson(), view().toJson());
  });

  test('between rests, with nothing left and without a token', () {
    final values = workoutActivityValues(view(rest: false, next: null));
    for (final key in ['rest_start', 'rest_end', 'next', 'action']) {
      expect(values, containsPair(key, null));
    }
    // A workout called like the label is not a next exercise.
    expect(workoutActivityValues(view(name: 'Rest', next: null))['next'], null);
  });

  test('the texts follow the language', () {
    for (final (locale, rest, over) in [
      ('en', 'Rest', 'Rest finished'),
      ('it', 'Recupero', 'Recupero finito'),
      ('de', 'Pause', 'Pause vorbei'),
      ('es', 'Descanso', 'Descanso terminado'),
    ]) {
      final values = workoutActivityValues(view(locale: locale));
      expect(values['rest_label'], rest);
      expect(values['rest_end_label'], over);
    }
  });

  group('size', () {
    test('usual names stay whole', () {
      final values = workoutActivityValues(
        view(name: 'Brust & Schultern', next: 'Schrägbankdrücken'),
        action: action(),
      );
      expect(values['name'], 'Brust & Schultern');
      expect(values['next'], 'Next · Schrägbankdrücken');
      expect(workoutActivityBytes(values), lessThan(2000));
    });

    test('nothing goes past the limit, and the payload is always whole', () {
      final long = {
        'letters': 'a' * 9000,
        'characters of four bytes': '🏋' * 3000,
        'quotes': '"' * 9000,
        'slashes': '/' * 9000,
        'control characters': '\u0001' * 9000,
      };
      for (final MapEntry(key: reason, value: text) in long.entries) {
        final values = workoutActivityValues(
          view(name: text, next: text),
          action: action(),
          step: 2,
        );
        expect(
          workoutActivityBytes(values),
          lessThanOrEqualTo(workoutActivityByteLimit),
          reason: reason,
        );
        for (final key in ['name', 'next']) {
          final shown = values[key]! as String;
          expect(
            utf8Length(shown),
            lessThanOrEqualTo(workoutActivityTextByteLimit),
            reason: reason,
          );
          expect(shown, endsWith('…'), reason: reason);
          // No character was cut in half.
          expect(utf8.decode(utf8.encode(shown)), shown, reason: reason);
        }
        final envelope = NotificationEnvelope.decode(
          values['action']! as String,
        )!;
        expect(envelope.step, 2, reason: reason);
        expect(envelope.view!.title, values['name'], reason: reason);
        expect(envelope.view!.restBody, values['next'], reason: reason);
      }
    });

    test('a token that is too large goes, the clock stays', () {
      final values = workoutActivityValues(
        view(name: 'a' * 9000),
        action: action(token: '"' * 4000),
      );
      expect(values['action'], isNull);
      expect(values['rest_end'], isNotNull);
      expect(
        workoutActivityBytes(values),
        lessThanOrEqualTo(workoutActivityByteLimit),
      );
    });
  });

  test('each answer of iOS is told apart, and no error comes out', () async {
    final activity = WorkoutActivity(isIOS: true);
    for (final (reply, outcome) in [
      ('shown', WorkoutActivityOutcome.shown),
      ('waiting', WorkoutActivityOutcome.waiting),
      ('off', WorkoutActivityOutcome.off),
      ('unsupported', WorkoutActivityOutcome.unsupported),
      ('failed', WorkoutActivityOutcome.failed),
      (null, WorkoutActivityOutcome.failed),
    ]) {
      answer = (_) => reply;
      expect(await activity.show(view()), outcome);
    }
    answer = (_) => throw PlatformException(code: 'any');
    expect(await activity.show(view()), WorkoutActivityOutcome.failed);
    expect(await activity.end(), isFalse);
    await activity.listen((_) => fail('nothing was tapped'));
  });

  test('another system is never called', () async {
    final activity = WorkoutActivity(isIOS: false);
    await activity.listen((_) => fail('nothing was tapped'));
    expect(await activity.show(view()), WorkoutActivityOutcome.unsupported);
    expect(await activity.end(), isTrue);
    expect(await activity.state(), {'supported': false});
    expect(calls, isEmpty);
  });

  group('a tap', () {
    test('that opened the app is reported once', () async {
      Object? waiting = {'payload': 'p'};
      answer = (call) {
        if (call.method != 'takeOpened') return null;
        final value = waiting;
        waiting = null;
        return value;
      };
      final opened = <String>[];
      final activity = WorkoutActivity(isIOS: true);
      await activity.listen(opened.add);
      expect(opened, ['p']);
      await tap();
      expect(opened, ['p']);
      waiting = {'payload': 'q'};
      await tap();
      expect(opened, ['p', 'q']);
    });

    test('without a payload takes the next one shown', () async {
      answer = (call) => switch (call.method) {
        'takeOpened' => {'payload': null},
        'show' => 'shown',
        _ => null,
      };
      final opened = <String>[];
      final activity = WorkoutActivity(isIOS: true);
      await activity.listen(opened.add);
      expect(opened, isEmpty);
      await activity.show(view(), action: action());
      await activity.show(view(), action: action());
      expect(opened, [
        workoutActivityValues(view(), action: action())['action'],
      ]);

      await tap();
      await activity.end();
      await activity.show(view(), action: action());
      expect(opened, hasLength(1));
    });
  });

  test('Dart and Swift use the same names', () {
    final swift = File(
      'ios/Runner/IosWorkoutActivity.swift',
    ).readAsStringSync();
    expect(swift, contains('name: "${channel.name}"'));
    for (final key in workoutActivityValues(view()).keys) {
      expect(swift, contains('values["$key"]'));
    }
    for (final outcome in WorkoutActivityOutcome.values) {
      expect(swift, contains('"${outcome.name}"'));
    }
    for (final method in ['show', 'end', 'state', 'takeOpened', 'opened']) {
      expect(swift, contains('"$method"'));
    }
  });

  test('it reaches no store, SQL or Flutter UI code', () {
    final closure = importClosure([
      'session/workout_activity.dart',
    ], (path) => File('lib/$path').readAsStringSync());
    expect(violations(closure), isEmpty);
  });
}
