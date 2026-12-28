import 'dart:async';
import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'ios_notifications.dart';
import 'notification_background.dart';
import 'notification_envelope.dart';
import 'notification_journal.dart';
import 'workout_activity.dart';
import 'workout_notification_render.dart';

/// +30s and Skip rest on the Live Activity of iOS 17 and later. A tap takes the
/// path of Android's background actions ([deliverNotificationResponse]): it is
/// journaled first, and never touches the profile.
///
/// `ios/Runner/IosRestButtons.swift` hands each tap to one engine: the app's
/// own once its owner answers wake-ups at once ([listenForRestButtons]), else
/// one without a screen, which starts at [restButtonsMain].

const _channel = MethodChannel('dev.animusstudio.alkion/rest-buttons');

/// How long a tap waits for the owner. The tap is safe in the journal by then.
const _ownerTimeout = Duration(seconds: 5);

/// Takes the taps that iOS hands to this engine, and tells iOS so. A later call
/// replaces the earlier one.
///
/// iOS can stop the app as soon as a tap is answered, so an owner in this
/// engine gets the time to apply and show it: [ownerIdle] ends when it did.
Future<void> listenForRestButtons({
  required NotificationBackground background,
  Future<void> Function()? ownerIdle,
}) async {
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'tap') throw MissingPluginException();
    final outcome = await _deliver(call.arguments, background);
    if (outcome == NotificationBackgroundOutcome.handedOff) {
      await ownerIdle?.call().timeout(_ownerTimeout, onTimeout: () {});
    }
    return outcome.name;
  });
  try {
    await _channel.invokeMethod<void>('listening');
  } on PlatformException {
    // Without an answer the taps go to the engine without a screen.
  } on MissingPluginException {
    // The same.
  }
}

/// The ID and the time come with the tap: handed over twice, it is still one
/// journal entry, and the start of an engine does not make it late.
Future<NotificationBackgroundOutcome> _deliver(
  Object? tap,
  NotificationBackground background,
) async {
  if (tap case {
    'id': final String id,
    'tapped_at': final int tappedAt,
    'button': final String button,
    'payload': final String payload,
  }) {
    final kind = NotificationIntentKind.fromWire(button);
    if (kind != null) {
      return deliverNotificationResponse(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          id: workoutNotificationId,
          actionId: notificationActionIdFor(kind),
          payload: payload,
        ),
        background: background,
        tappedAt: DateTime.fromMicrosecondsSinceEpoch(tappedAt, isUtc: true),
        intentId: id,
      );
    }
  }
  return NotificationBackgroundOutcome.ignored;
}

/// [NotificationBackground.platform] with [renderIosRestMirror]. [activity] and
/// [supportDirectory] are injectable for channel tests.
NotificationBackground iosNotificationBackground({
  bool renderFirst = false,
  WorkoutActivity? activity,
  Future<Directory> Function()? supportDirectory,
}) {
  final plugin = FlutterLocalNotificationsPlugin();
  final live = activity ?? WorkoutActivity();
  return NotificationBackground.platform(
    plugin: plugin,
    supportDirectory: supportDirectory,
    render: (mirror) => renderIosRestMirror(plugin, live, mirror),
    renderFirst: renderFirst,
  );
}

/// [renderRestMirror] for iOS: moves the planned alert to the new end of the
/// rest, or takes it away with the rest, and brings the Live Activity up to
/// date. It asks for nothing and stores nothing. The Live Activity does not
/// wait for the alert, which may not be allowed.
Future<void> renderIosRestMirror(
  FlutterLocalNotificationsPlugin plugin,
  WorkoutActivity activity,
  RestMirror state,
) async {
  final envelope = NotificationEnvelope.decode(state.payload);
  await Future.wait([
    _moveRestAlert(plugin, state),
    activity.show(
      state.view,
      action: envelope?.action,
      step: envelope?.step ?? 1,
    ),
  ]);
}

Future<void> _moveRestAlert(
  FlutterLocalNotificationsPlugin plugin,
  RestMirror state,
) async {
  // Only what is planned: a tap that comes after the end extends nothing, and
  // the alert of that rest stays on the lock screen.
  if (!state.mode.countdown) return plugin.cancelAllPendingNotifications();
  await IosNotifications.removeDelivered(workoutNotificationId);
  try {
    await planIosRestAlert(plugin, state);
  } catch (_) {
    // An alert at the old time would be wrong; none is better.
    await plugin.cancel(id: workoutNotificationId);
    rethrow;
  }
}

/// Channels need a binding; this one has no widgets and draws nothing.
class _ScreenlessBinding extends BindingBase
    with SchedulerBinding, ServicesBinding {}

/// Where iOS starts an engine without a screen for a tap. It runs only while
/// the app's own Dart does not listen, so it renders first: that owner is gone
/// or still opening.
@pragma('vm:entry-point')
void restButtonsMain() {
  DartPluginRegistrant.ensureInitialized();
  _ScreenlessBinding();
  unawaited(
    listenForRestButtons(
      background: iosNotificationBackground(renderFirst: true),
    ),
  );
}
