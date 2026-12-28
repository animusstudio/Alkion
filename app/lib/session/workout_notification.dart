import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../identity/alkion_identity.dart';
import 'ios_notifications.dart';
import 'notification_background.dart';
import 'notification_envelope.dart';
import 'workout_activity.dart';
import 'workout_notification_render.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

export 'workout_notification_render.dart';

const _kNotifId = workoutNotificationId;
final _kChannelId = AlkionIdentity.notificationChannel;
final _kRestEndChannelId = AlkionIdentity.restEndChannel;

/// The status-bar glyph: a monochrome vector in the Android drawables.
const kNotificationSmallIcon = '@drawable/ic_stat_alkion';

/// [notAsked], on iOS only: the person said "Not now" to the explanation, so iOS
/// has not asked and has no switch in its settings to point to.
enum NotificationLimitation { denied, notAsked, unavailable }

/// The owner's OS mirror. iOS gets the alert at the end of a rest
/// ([_renderIos]) and the workout as a Live Activity ([WorkoutActivity]); the
/// rest describes Android. It posts the payload envelope
/// (token, next step and view) and registers the background handler; it never
/// writes SQL.
/// +30s and Skip rest are background actions: the plugin hands them to
/// [onBackgroundNotificationResponse] in its secondary engine, a headless
/// messenger that only journals the tap. The `SessionManager` that owns this
/// mirror is the only SQL writer and applies journaled taps.
class WorkoutNotification extends ChangeNotifier {
  WorkoutNotification({
    @visibleForTesting FlutterLocalNotificationsPlugin? plugin,
    @visibleForTesting bool? isAndroid,
    @visibleForTesting bool? isIOS,
    @visibleForTesting WorkoutActivity? activity,
    @visibleForTesting void Function(String marker)? trace,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _activity = activity ?? WorkoutActivity(isIOS: isIOS),
       _isAndroid = isAndroid ?? Platform.isAndroid,
       isIOS = isIOS ?? Platform.isIOS,
       _trace = trace ?? (notificationTraceEnabled ? _print : null);

  // ignore: avoid_print
  static void _print(String marker) => print(marker);
  final void Function(String marker)? _trace;

  final FlutterLocalNotificationsPlugin _plugin;
  final WorkoutActivity _activity;
  final bool _isAndroid;
  final bool isIOS;
  bool get supported => _isAndroid || isIOS;
  String? locale;
  bool _ready = false, _closed = false;
  String? _lastShown;
  Future<void> _tail = Future.value();
  NotificationLimitation? _limitation;
  NotificationLimitation? get limitation => _limitation;
  void _status(NotificationLimitation? value) {
    if (_limitation == value) return;
    _limitation = value;
    notifyListeners();
  }

  Future<NotificationResponse?> init({
    required void Function(NotificationResponse) onResponse,
  }) async {
    if (!supported || _closed) return null;
    final launch = await _initPlugin(onResponse);
    // A tap on the Live Activity opens the workout as one on the notification.
    await _activity.listen(
      (payload) => onResponse(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: payload,
        ),
      ),
    );
    return launch;
  }

  Future<NotificationResponse?> _initPlugin(
    void Function(NotificationResponse) onResponse,
  ) async {
    try {
      final initialized = await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings(kNotificationSmallIcon),
          // Never asks by itself: the explanation comes first.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestSoundPermission: false,
            requestBadgePermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: onResponse,
        // +30s and Skip rest arrive here, in the plugin's secondary engine.
        // The alert of iOS has no actions.
        onDidReceiveBackgroundNotificationResponse: isIOS
            ? null
            : onBackgroundNotificationResponse,
      );
      // On iOS the answer is that of a permission question, and none is asked.
      if (isIOS ? initialized == null : initialized != true) {
        _status(NotificationLimitation.unavailable);
        return null;
      }
      await _android?.createNotificationChannel(
        AndroidNotificationChannel(
          _kChannelId,
          notifString(locale, 'channel'),
          importance: Importance.low,
          playSound: false,
        ),
      );
      await _android?.createNotificationChannel(
        AndroidNotificationChannel(
          _kRestEndChannelId,
          notifString(locale, 'restEndChannel'),
          description: notifString(locale, 'restEndChannelDescription'),
          importance: Importance.high,
          playSound: false,
          enableVibration: true,
        ),
      );
      tzdata.initializeTimeZones();
      _ready = true;
      final launch = await _plugin.getNotificationAppLaunchDetails();
      return launch?.didNotificationLaunchApp == true
          ? launch?.notificationResponse
          : null;
    } catch (_) {
      _status(NotificationLimitation.unavailable);
      return null;
    }
  }

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();

  Future<bool?> _enabled() async => isIOS
      ? (await _ios?.checkPermissions())?.isEnabled
      : await _android?.areNotificationsEnabled();

  Future<void> _serialize(Future<void> Function() operation) {
    final work = _tail.then((_) => operation());
    _tail = work.then<void>((_) {}, onError: (Object error) {});
    return work;
  }

  /// Whether the system currently allows notifications; null when that is
  /// unknown (not supported, not initialized, closed, or the query failed).
  Future<bool?> notificationsEnabled() async {
    if (!_ready || _closed) return null;
    try {
      return await _enabled();
    } catch (_) {
      return null;
    }
  }

  /// Asks the system for permission to notify (the prompt of Android 13 and
  /// later, or of iOS, which shows it once). Only the first-start explainer and
  /// a tap on the toast that offers it call this; [showFor] never prompts, so
  /// the dialog cannot appear mid-workout by itself.
  Future<bool> requestPermission() async {
    if (!_ready || _closed) return false;
    try {
      if (isIOS) {
        // The silent sound is what makes the alert vibrate.
        return await _ios?.requestPermissions(alert: true, sound: true) == true;
      }
      return await _android?.requestNotificationsPermission() == true;
    } catch (_) {
      return false;
    }
  }

  /// Whether Android lets the app set exact alarms; null when that is unknown.
  /// Android 14 and later refuse it to a new installation until the user turns
  /// the switch on, and an inexact rest-end alert comes late while the screen
  /// is off.
  Future<bool?> exactAlarmsAllowed() async {
    if (!_ready || _closed) return null;
    try {
      return await _android?.canScheduleExactNotifications();
    } catch (_) {
      return null;
    }
  }

  /// Opens Android's page with this app's switch for exact alarms. Completes
  /// when the user comes back, or at once when there is no such page. The next
  /// [showFor] reads the new state. Only the one-time offer calls this.
  Future<void> openExactAlarmPage() async {
    if (!_ready || _closed) return;
    try {
      await _android?.requestExactAlarmsPermission();
    } catch (_) {}
  }

  /// Mirrors the workout. During a rest it counts down and schedules the
  /// rest-end post: the alert variant ([buildRestEndAndroidDetails]) when
  /// [alertAtRestEnd], otherwise the quiet elapsed mirror. [nextName] names
  /// the next pending exercise (null when the plan is done).
  ///
  /// The payload is the envelope for [action]'s token with [step], the step
  /// its next tap carries, and the mirror's view ([workoutNotificationPayload]).
  /// An unchanged mirror is not posted again unless [force]: the owner forces
  /// a render after every decided intent and at open, so a provisional
  /// mirror the background posted is always replaced.
  ///
  /// The Live Activity needs no permission to notify, so it comes first. How
  /// that ends is never a [limitation]: the settings of iOS decide about it.
  Future<void> showFor({
    required String name,
    required DateTime startedAt,
    DateTime? restStart,
    int restTotal = 0,
    NotificationAction? action,
    int step = 1,
    String? nextName,
    bool alertAtRestEnd = false,
    bool force = false,
  }) => _serialize(() async {
    if (force) _lastShown = null;
    if (_closed) return;
    final view = workoutNotificationView(
      name: name,
      startedAt: startedAt,
      restStart: restStart,
      restTotal: restTotal,
      nextName: nextName,
      locale: locale,
    );
    await _activity.show(view, action: action, step: step);
    if (!_ready || _closed) return;
    try {
      final enabled = await _enabled() == true;
      if (!enabled) {
        await _plugin.cancel(id: _kNotifId);
        _lastShown = null;
        _status(
          isIOS && await IosNotifications.notAskedYet()
              ? NotificationLimitation.notAsked
              : NotificationLimitation.denied,
        );
        return;
      }
      final now = DateTime.now();
      final posted = workoutNotificationPayload(action, step, view);
      final mirror = RestMirror(
        view: view,
        payload: posted,
        actionable: action?.restStart != null,
        alertAtRestEnd: alertAtRestEnd,
        exact: await _android?.canScheduleExactNotifications() == true,
        now: now,
      );
      final payload = mirror.mode;
      final exact = mirror.exact;
      // On iOS it also says whether the workout came back on screen.
      final alert = alertAtRestEnd && (payload.countdown || isIOS);
      final key =
          '$name|${payload.countdown}|${payload.when.toIso8601String()}|$posted|$exact|$locale|$alert|$nextName';
      if (key == _lastShown) return;
      _status(null);
      // The renderer cancels only the pending alarm; the mirror updates in place.
      await (isIOS ? _renderIos(mirror) : renderRestMirror(_plugin, mirror));
      _lastShown = key;
      if (action != null) {
        _trace?.call(
          'alkion-notif re-rendered ${action.token.length < 8 ? action.token : action.token.substring(0, 8)} $step',
        );
      }
    } catch (_) {
      _lastShown = null;
      _status(NotificationLimitation.unavailable);
      // A failed alarm must not leave a countdown running below zero forever.
      try {
        if (isIOS) {
          // An alert at the old time would be wrong; none is better.
          await _plugin.cancel(id: _kNotifId);
          return;
        }
        await postWorkoutMirror(
          _plugin,
          workoutNotificationView(
            name: name,
            startedAt: startedAt,
            nextName: nextName,
            locale: locale,
          ),
          countdown: false,
          when: startedAt,
          payload: action == null
              ? null
              : workoutNotificationPayload(action, step, null),
          actionable: action?.restStart != null,
        );
      } catch (_) {}
    }
  });

  /// The end of the rest whose alert was planned last on iOS.
  DateTime? _iosRestEnd;

  /// iOS: while a rest counts down its alert is planned, also with the workout
  /// on screen, so nothing has to happen as the app leaves the screen. One
  /// already shown goes with the next rest and on return to the workout.
  Future<void> _renderIos(RestMirror mirror) async {
    final resting = mirror.mode.countdown;
    if (resting || !mirror.alertAtRestEnd) {
      await IosNotifications.removeDelivered(_kNotifId);
    }
    if (resting) {
      _iosRestEnd = mirror.mode.when;
      return planIosRestAlert(_plugin, mirror);
    }
    // A rest that ran out leaves its alert, which can still be up to a second
    // away; a skipped one takes it along, also in its last second.
    final end = _iosRestEnd;
    if (mirror.alertAtRestEnd && end != null && !mirror.now.isBefore(end)) {
      return;
    }
    await _plugin.cancelAllPendingNotifications();
  }

  /// The last [cancel] left something on the phone: the notification or the
  /// Live Activity.
  bool get cancelOwed => _cancelOwed;
  bool _cancelOwed = false;
  Future<void> cancel() => _serialize(() async {
    _lastShown = null;
    final ended = await _activity.end();
    if (!ended) _cancelOwed = true;
    if (!_ready) return;
    try {
      await _plugin.cancel(id: _kNotifId);
      if (ended) _cancelOwed = false;
    } catch (_) {
      _cancelOwed = true;
      _status(NotificationLimitation.unavailable);
    }
  });

  Future<void> close() {
    _closed = true;
    return cancel();
  }
}

/// The payload the owner posts for [action]'s token: the envelope with the
/// next [step] and [view], fitted to [notificationPayloadByteLimit] UTF-8
/// bytes. Null without a token.
String? workoutNotificationPayload(
  NotificationAction? action,
  int step,
  NotificationView? view,
) => action == null
    ? null
    : NotificationEnvelope(
        action: action,
        step: step,
        view: view,
      ).encodeWithinBudget();
