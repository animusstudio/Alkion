import 'dart:async';

import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';
import '../session/ios_notifications.dart';
import '../session/workout_notification.dart';
import '../settings/settings_service.dart';
import '../widgets/w_dialog.dart';

/// Before the first workout start, explains in one line why Alkion notifies,
/// then asks the system for permission only if the user continues. Shown once:
/// the answer is remembered in the profile's settings, and declining never
/// nags (the existing "notifications are off" toast follows later). Nothing
/// appears when notifications are already allowed or the state is unknown.
///
/// iOS asks once per installation and tells whether it has, so there that
/// decides, not the settings, which come back with a backup on a phone that has
/// never asked. Only "Not now" is remembered, for this installation.
Future<void> explainNotificationsOnce(
  BuildContext context, {
  required WorkoutNotification? notifier,
  required SettingsService? settings,
}) async {
  if (notifier == null || settings == null || !notifier.supported) return;
  final wanted = notifier.isIOS
      ? await IosNotifications.notAskedYet() &&
            !await IosNotifications.saidNotNow()
      : !settings.notificationsExplained &&
            await notifier.notificationsEnabled() == false;
  if (!wanted || !context.mounted) return;
  final l = AppLocalizations.of(context);
  final allow = await showWDialog<bool>(
    context,
    title: l.alkionNotificationsExplainTitle,
    message: notifier.isIOS
        ? l.alkionNotificationsExplainBodyIos
        : l.alkionNotificationsExplainBody,
    actions: [
      WDialogAction(label: l.alkionNotificationsExplainLater, value: false),
      WDialogAction(label: l.alkionNotificationsExplainContinue, value: true),
    ],
  );
  // Remembered whatever the answer. A failed write only means the explainer
  // may appear once more; it must not block the workout start.
  if (!notifier.isIOS) {
    unawaited(settings.setNotificationsExplained().catchError((Object _) {}));
  } else if (allow != true) {
    unawaited(IosNotifications.rememberNotNow());
  }
  if (allow == true) await notifier.requestPermission();
}
