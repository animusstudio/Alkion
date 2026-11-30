// Flutter-free: dart: libraries and package:meta only.
import 'browser_port.dart';
import 'native_sign_in.dart';

/// The one `_browser` of the auth adapter. A `native` call goes to the in-app
/// ceremony when a presenter is registered; every other call (the browser
/// fallback, enrollment, a missing presenter) goes to the system browser.
/// Pending state and the window are read from the port of the active call,
/// so the outer sign-in bound, cancel, Disconnect, sign-out and close reach
/// native calls exactly as they reach browser calls.
final class CompositeAnimusBrowser implements AnimusBrowserPort {
  CompositeAnimusBrowser({
    required AnimusBrowserPort browser,
    required NativeAnimusSignIn native,
  }) : _browser = browser,
       _native = native;

  final AnimusBrowserPort _browser;
  final NativeAnimusSignIn _native;
  AnimusBrowserPort? _active;
  Object? _call;

  @override
  Future<Uri?> authorize({
    required Uri authorizationUri,
    required Uri redirectUri,
    bool native = false,
  }) async {
    final port = native && _native.available ? _native : _browser;
    // A per-call token: an earlier call that unwinds late never clears the
    // active port of a newer call, even when both use the same port.
    final call = Object();
    _call = call;
    _active = port;
    try {
      return await port.authorize(
        authorizationUri: authorizationUri,
        redirectUri: redirectUri,
      );
    } finally {
      if (identical(_call, call)) {
        _call = null;
        _active = null;
      }
    }
  }

  @override
  bool get authorizePending => _active?.authorizePending ?? false;

  @override
  bool get windowElapsed => _active?.windowElapsed ?? false;

  @override
  Future<void> cancel() async {
    await Future.wait([_browser.cancel(), _native.cancel()]);
  }

  @override
  Future<void> close() async {
    await Future.wait([_browser.close(), _native.close()]);
  }
}
