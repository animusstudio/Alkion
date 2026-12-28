import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'notification_envelope.dart';
import 'workout_notification_render.dart';

/// Attributes and state of the Live Activity together, in UTF-8 bytes. iOS
/// takes 4096; the rest is for what it writes around them.
const workoutActivityByteLimit = 3584;

/// The longest name or next-exercise line, in UTF-8 bytes. One line of the
/// lock screen shows less.
const workoutActivityTextByteLimit = 160;

enum WorkoutActivityOutcome {
  /// It is there and up to date.
  shown,

  /// The app was not in front, so iOS lets nothing start. It starts by itself
  /// when the app is back.
  waiting,

  /// Live Activities are switched off in the settings.
  off,

  /// Older iOS, or another system.
  unsupported,
  failed,
}

/// The running workout as a Live Activity on the lock screen and in the Dynamic
/// Island (`ios/Runner/IosWorkoutActivity.swift`). It never throws: without it
/// everything else works.
///
/// It imports no store, SQL or Flutter UI code, so the notification's
/// background handler can use it too.
class WorkoutActivity {
  WorkoutActivity({MethodChannel? channel, bool? isIOS})
    : _channel =
          channel ??
          const MethodChannel('dev.animusstudio.alkion/workout-activity'),
      supported = isIOS ?? Platform.isIOS;

  final MethodChannel _channel;
  final bool supported;
  void Function(String payload)? _onOpened;

  /// A tap whose payload iOS did not know yet; the next [show] knows it.
  bool _openOwed = false;

  /// Reports taps on the Live Activity, the one that opened the app included,
  /// with the payload it carries.
  Future<void> listen(void Function(String payload) onOpened) async {
    if (!supported) return;
    _onOpened = onOpened;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'opened') await _takeOpened();
    });
    await _takeOpened();
  }

  Future<void> _takeOpened() async {
    try {
      final opened = await _channel.invokeMapMethod<String, Object?>(
        'takeOpened',
      );
      if (opened == null) return;
      final payload = opened['payload'];
      if (payload is String) {
        _onOpened?.call(payload);
      } else {
        _openOwed = true;
      }
    } catch (_) {
      // The tap still opened the app.
    }
  }

  /// Starts the Live Activity or brings it up to date; the same call again
  /// changes nothing. [step] is the one the next button tap on [action]'s token
  /// carries. iOS gets the end of the rest too, so it counts down, and says
  /// that the rest is over, without the app.
  Future<WorkoutActivityOutcome> show(
    NotificationView view, {
    NotificationAction? action,
    int step = 1,
  }) async {
    if (!supported) return WorkoutActivityOutcome.unsupported;
    final values = workoutActivityValues(view, action: action, step: step);
    if (_openOwed && values['action'] is String) {
      _openOwed = false;
      _onOpened?.call(values['action']! as String);
    }
    try {
      final outcome = await _channel.invokeMethod<String>('show', values);
      return WorkoutActivityOutcome.values.asNameMap()[outcome] ??
          WorkoutActivityOutcome.failed;
    } catch (_) {
      return WorkoutActivityOutcome.failed;
    }
  }

  /// Removes the Live Activity at once, one left by an earlier run of the app
  /// included. False when that failed.
  Future<bool> end() async {
    _openOwed = false;
    if (!supported) return true;
    try {
      await _channel.invokeMethod<void>('end');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// What iOS holds, for the check on the simulator.
  Future<Map<String, Object?>> state() async => supported
      ? await _channel.invokeMapMethod<String, Object?>('state') ?? const {}
      : const {'supported': false};
}

/// What `show` sends, within [workoutActivityByteLimit]: first with the texts
/// cut to [workoutActivityTextByteLimit], then shorter and shorter, then without
/// the view in the payload, then without the payload. Without it the buttons
/// and the way to the workout are missing, but the clock is there.
Map<String, Object?> workoutActivityValues(
  NotificationView view, {
  NotificationAction? action,
  int step = 1,
}) {
  for (var bytes = workoutActivityTextByteLimit; bytes >= 20; bytes ~/= 2) {
    final cut = _cut(view, bytes);
    final payload = action == null
        ? null
        : NotificationEnvelope(action: action, step: step, view: cut).encode();
    if (action != null && payload == null) continue;
    final values = _values(cut, payload);
    if (workoutActivityBytes(values) <= workoutActivityByteLimit) return values;
  }
  final cut = _cut(view, 20);
  final values = _values(
    cut,
    action == null
        ? null
        : NotificationEnvelope(action: action, step: step).encode(),
  );
  return workoutActivityBytes(values) <= workoutActivityByteLimit
      ? values
      : _values(cut, null);
}

/// The size of [values] as iOS stores them: JSON, in which Swift also writes a
/// backslash before every slash.
int workoutActivityBytes(Map<String, Object?> values) {
  final json = jsonEncode(values);
  return utf8Length(json) + '/'.allMatches(json).length;
}

Map<String, Object?> _values(NotificationView view, String? payload) {
  final locale = view.locale, restStart = view.restStart;
  final buttons = workoutNotificationActions(locale);
  return {
    'started_at': view.startedAt.millisecondsSinceEpoch,
    'name': view.title,
    'next': _next(view),
    'rest_start': restStart?.millisecondsSinceEpoch,
    'rest_end': restStart == null
        ? null
        : restRevertAt(restStart, view.restTotal).millisecondsSinceEpoch,
    'rest_label': notifString(locale, 'rest'),
    'rest_end_label': notifString(locale, 'restEnd'),
    'add_rest_label': buttons[addRestActionIndex].title,
    'skip_rest_label': buttons[skipRestActionIndex].title,
    'action': payload,
  };
}

/// The next-exercise line. Without one [workoutNotificationView] fills the two
/// bodies with "Rest" and the workout's name.
String? _next(NotificationView view) =>
    view.restBody == view.elapsedBody &&
        view.restBody != notifString(view.locale, 'rest')
    ? view.restBody
    : null;

NotificationView _cut(NotificationView view, int bytes) => NotificationView(
  title: _cutText(view.title, bytes),
  restBody: _cutText(view.restBody, bytes),
  elapsedBody: _cutText(view.elapsedBody, bytes),
  startedAt: view.startedAt,
  restStart: view.restStart,
  restTotal: view.restTotal,
  locale: view.locale,
);

/// [text] in at most [bytes] UTF-8 bytes, between two characters.
String _cutText(String text, int bytes) {
  if (utf8Length(text) <= bytes) return text;
  const mark = '…';
  var left = bytes - utf8Length(mark);
  final kept = StringBuffer();
  for (final rune in text.runes) {
    final character = String.fromCharCode(rune);
    left -= utf8Length(character);
    if (left < 0) break;
    kept.write(character);
  }
  return '${kept.toString().trimRight()}$mark';
}
