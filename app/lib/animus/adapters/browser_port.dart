// Flutter-free: dart:io, dart:convert, package:http and package:meta only.

/// The sign-in reached its bound before a callback. Distinct from a null
/// result (user cancel); a callback arriving after the bound is discarded.
final class AnimusBrowserTimedOut implements Exception {
  const AnimusBrowserTimedOut();
  @override
  String toString() => 'Animus sign-in timed out';
}

/// The provider ended the ceremony without a code: a denial, a flow error, an
/// HTML or error reply to the second authorize, an `error` callback, or a
/// callback before any ceremony. Carries no provider detail.
final class AnimusSignInRefused implements Exception {
  const AnimusSignInRefused();
  @override
  String toString() => 'Animus sign-in refused';
}

/// The provider asked for something the in-app screens do not support. The
/// ceremony was dropped and nothing more was sent; the browser still works.
final class AnimusSignInUnsupported implements Exception {
  const AnimusSignInUnsupported();
  @override
  String toString() => 'Animus sign-in needs the browser';
}

/// The sign-in server could not be reached or did not answer in time.
final class AnimusSignInUnavailable implements Exception {
  const AnimusSignInUnavailable();
  @override
  String toString() => 'Animus sign-in unavailable';
}

/// Raw callback boundary: the SDK's parsed response omits the actual address.
/// Tests may drive the real SDK exchange by returning a provider-issued code.
/// [authorize] returns null on cancellation and throws [AnimusBrowserTimedOut]
/// once its own window has elapsed.
abstract interface class AnimusBrowserPort {
  /// [native] asks for the in-app ceremony. Only a composite port routes on
  /// it; a single port ignores it.
  Future<Uri?> authorize({
    required Uri authorizationUri,
    required Uri redirectUri,
    bool native = false,
  });
  Future<void> cancel();
  Future<void> close();

  /// Whether an [authorize] call is outstanding (opened and not yet settled).
  bool get authorizePending;

  /// Whether the outstanding call's own window has elapsed by the monotonic
  /// clock or the wall clock. The monotonic clock and Dart timers pause while
  /// a device is suspended, so the wall clock is the second witness. False
  /// when no call is outstanding.
  ///
  /// Trade-off: a forward wall-clock step of the window or more makes an
  /// in-time callback report timed out. That fails closed and the user
  /// retries. A backward step combined with a suspend can understate the
  /// elapsed time, but the provider's own 300 s ceremony bound still rejects
  /// the late sign-in.
  bool get windowElapsed;
}
