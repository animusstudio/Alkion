import 'package:flutter/services.dart';

/// What the notification package leaves out on iOS, answered by
/// `ios/Runner/IosSystem.swift`. A host that does not answer never leads to a
/// question: iOS then counts as asked already.
abstract final class IosNotifications {
  static const _platform = MethodChannel(
    'dev.animusstudio.alkion/notifications',
  );

  /// Whether iOS has not asked the person about Alkion's notifications yet. It
  /// asks once per installation, and names Alkion in its settings only then.
  static Future<bool> notAskedYet() async =>
      await _call<bool>('notAskedYet') ?? false;

  /// "Not now" to the explanation. Kept beside the profile, not in its
  /// settings: a restored backup must not answer for another phone.
  static Future<bool> saidNotNow() async =>
      await _call<bool>('saidNotNow') ?? false;
  static Future<void> rememberNotNow() => _call<bool>('rememberNotNow');

  /// Takes the shown alert [id] away and leaves a planned one, which the
  /// package can only do for both.
  static Future<void> removeDelivered(int id) =>
      _call<void>('removeDelivered', id);

  static Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _platform.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
