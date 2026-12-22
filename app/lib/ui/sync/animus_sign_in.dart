import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../sync/signin/sign_in_presenter.dart';
import '../../animus/connection.dart';
import '../../animus/contracts.dart';
import 'animus_sign_in_screen.dart';

/// Turns screenshots and the recent-apps snapshot off while the sign-in route
/// is visible (Android `FLAG_SECURE`, held by the native runtime).
abstract interface class AnimusSecureWindow {
  Future<void> setSecure(bool secure);
}

final class AnimusPlatformSecureWindow implements AnimusSecureWindow {
  const AnimusPlatformSecureWindow();

  static const _channel = MethodChannel(
    'dev.animusstudio.alkion/secure-window',
  );

  @override
  Future<void> setSecure(bool secure) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('setSecure', secure);
    } on Object {
      // Display only: a missing flag never changes how sign-in ends.
    }
  }
}

/// A field controller whose diagnostics never show what was typed:
/// `TextEditingController.toString` prints its value, and a field's
/// `toStringDeep` includes its controller.
final class _SecretController extends TextEditingController {
  @override
  String toString() => 'AnimusSignInField(redacted)';
}

/// What the sign-in route shows. Created per route; the route disposes it.
/// Its controllers, and the code being checked, are the only place typed
/// values live in the UI.
final class AnimusSignInSession extends ChangeNotifier {
  final TextEditingController username = _SecretController();
  final TextEditingController password = _SecretController();
  final TextEditingController code = _SecretController();

  /// The submitted code, shown in its disabled field while it is checked,
  /// until the next screen or the ending. It is not kept in [code]: the
  /// platform's autofill state learns a field's value only while the field is
  /// connected, so [code] is emptied while it still is and a later save never
  /// carries the code.
  String? get checkingCode => _checkingCode;
  String? _checkingCode;

  AnimusSignInScreen screen = AnimusSignInScreen.credentials;
  AnimusSignInRetry? retry;
  DateTime? windowEndsAt;

  /// Set while an end screen shows.
  AnimusSignInEnd? end;

  /// A request runs: every control is disabled.
  bool busy = false;
  bool passwordVisible = false;

  /// Changes each time a screen is asked for, so the route moves focus.
  int step = 0;
  bool _disposed = false;

  void _showStep(AnimusSignInStep next) {
    end = null;
    busy = false;
    screen = next.screen;
    retry = next.retry;
    windowEndsAt = next.windowEndsAt;
    if (next.screen == AnimusSignInScreen.credentials) {
      // Hidden again whenever screen 1 appears.
      passwordVisible = false;
      // A wrong password keeps the username and clears only the password.
      if (next.retry != null) password.clear();
    }
    code.clear();
    _checkingCode = null;
    step++;
    _changed();
  }

  void _showBusy() {
    busy = true;
    // The retry message leaves while a request runs, so the same message is
    // a new live region, and announced again, when the next answer fails too.
    retry = null;
    _changed();
  }

  void _showStarting() {
    end = null;
    retry = null;
    windowEndsAt = null;
    screen = AnimusSignInScreen.credentials;
    busy = true;
    _changed();
  }

  void _showEnd(AnimusSignInEnd value) {
    end = value;
    busy = false;
    _changed();
  }

  void togglePassword() {
    if (busy || end != null) return;
    passwordVisible = !passwordVisible;
    _changed();
  }

  void _clear() {
    username.clear();
    password.clear();
    code.clear();
    _checkingCode = null;
    passwordVisible = false;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _clear();
    username.dispose();
    password.dispose();
    code.dispose();
    super.dispose();
  }
}

/// Actions of the sign-in route, answered by its host.
abstract interface class AnimusSignInActions {
  void submitCredentials();
  void submitCode();

  /// Back or the system back gesture: cancels the step, aborts a request in
  /// flight, or closes an end screen.
  void back();
  void tryAgain();
  void continueInBrowser();
}

/// The app's in-app sign-in screens. While mounted it is the registered
/// [AnimusSignInPresenter]: the native port asks it for each screen and the
/// connection controller reports the outcome of the code exchange. It owns the
/// one route it pushes on the root navigator and every value typed there.
class AnimusSignInHost extends StatefulWidget {
  const AnimusSignInHost({
    super.key,
    required this.connection,
    required this.child,
    this.presenters,
    this.secureWindow = const AnimusPlatformSecureWindow(),
    @visibleForTesting this.finishAutofillContext,
    @visibleForTesting this.now,
  });

  /// The controller Try again and Continue in browser start a new Connect on.
  final AnimusConnectionController? Function() connection;
  final Widget child;
  final AnimusSignInPresenters? presenters;
  final AnimusSecureWindow secureWindow;
  final void Function({required bool shouldSave})? finishAutofillContext;
  final DateTime Function()? now;

  @override
  State<AnimusSignInHost> createState() => _AnimusSignInHostState();
}

class _AnimusSignInHostState extends State<AnimusSignInHost>
    with AutomaticKeepAliveClientMixin
    implements AnimusSignInPresenter, AnimusSignInActions {
  late final AnimusSignInPresenters _presenters =
      widget.presenters ?? animusSignInPresenters;
  AnimusSignInSession? _session;
  Route<void>? _route;
  Completer<AnimusSignInAnswer>? _pending;
  void Function()? _abort;

  /// A sign-in runs: from Connect (or Try again) until its ending.
  bool _open = false;

  /// Try again was tapped and Connect has not reached this screen yet.
  bool _starting = false;
  bool _secure = false;
  bool _disposed = false;

  // A Profile list may recycle the panel holding this host; never while a
  // sign-in runs or its route shows.
  @override
  bool get wantKeepAlive => _open || _route != null;

  @override
  void initState() {
    super.initState();
    _presenters.register(this);
  }

  @override
  void dispose() {
    _disposed = true;
    _presenters.unregister(this);
    _resolvePending();
    final abort = _abort;
    _abort = null;
    _open = false;
    _starting = false;
    if (_session != null) _finishAutofill(shouldSave: false);
    // The route is still mounted: its fields are cleared after this frame,
    // when they may rebuild, and the route then leaves.
    _closeRoute(deferred: true);
    abort?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }

  // ── AnimusSignInPresenter ────────────────────────────────────────────────

  @override
  Future<AnimusSignInAnswer> ask(AnimusSignInStep step) {
    if (_disposed) return Future.value(const AnimusSignInCancel());
    _begin();
    _resolvePending();
    final session = _ensureRoute();
    if (session == null) return Future.value(const AnimusSignInCancel());
    session._showStep(step);
    final pending = _pending = Completer<AnimusSignInAnswer>();
    return pending.future;
  }

  @override
  void progress(void Function() abort) {
    if (_disposed) return;
    _begin();
    _abort = abort;
    _session?._showBusy();
  }

  @override
  void finish(AnimusSignInEnd end) {
    if (_disposed || !_open) return;
    _end();
    final session = _session;
    if (session != null) {
      // Never offer to save after a failure, cancel, timeout or Back.
      _finishAutofill(shouldSave: false);
      session._clear();
    }
    if (end == AnimusSignInEnd.cancelled) {
      _closeRoute();
      return;
    }
    _ensureRoute()?._showEnd(end);
  }

  @override
  void succeeded() {
    if (_disposed || !_open) return;
    _end();
    final session = _session;
    // The order is part of the contract: the flag, the save, the values, the
    // route.
    _setSecure(false);
    if (session != null) {
      _finishAutofill(shouldSave: true);
      session._clear();
    }
    _closeRoute();
  }

  // ── AnimusSignInActions ──────────────────────────────────────────────────

  @override
  void submitCredentials() {
    final session = _session, pending = _pending;
    if (session == null ||
        pending == null ||
        session.busy ||
        session.end != null ||
        session.screen != AnimusSignInScreen.credentials) {
      return;
    }
    final username = session.username.text, password = session.password.text;
    if (username.isEmpty || password.isEmpty) return;
    _pending = null;
    // The values stay in their fields until the ending, for the save offer.
    session._showBusy();
    pending.complete(
      AnimusSignInCredentials(username: username, password: password),
    );
  }

  @override
  void submitCode() {
    final session = _session, pending = _pending;
    if (session == null ||
        pending == null ||
        session.busy ||
        session.end != null ||
        session.screen != AnimusSignInScreen.code) {
      return;
    }
    final code = session.code.text;
    if (code.length != animusSignInCodeLength) return;
    _pending = null;
    // The digits stay on screen while they are checked; the field itself is
    // emptied while still connected, so the save never carries the code.
    session._checkingCode = code;
    session.code.clear();
    session._showBusy();
    pending.complete(AnimusSignInCode(code));
  }

  @override
  void back() {
    final session = _session;
    if (session == null) return;
    if (session.end != null) {
      _closeRoute();
      return;
    }
    final pending = _pending;
    if (pending != null) {
      // The port cancels the ceremony and reports it.
      _pending = null;
      pending.complete(const AnimusSignInCancel());
      return;
    }
    // A request in flight.
    final abort = _abort;
    _abort = null;
    abort?.call();
    if (_open) unawaited(widget.connection()?.cancel());
  }

  @override
  Future<void> tryAgain() async {
    final session = _session, connection = widget.connection();
    // In the gap between the port's ending and the end of its Connect, a tap
    // would only rejoin the old run.
    if (session == null ||
        session.end == null ||
        connection == null ||
        connection.busy) {
      return;
    }
    _open = true;
    _starting = true;
    session._showStarting();
    await connection.connect();
    // Connect never reached this screen (nothing could start): close.
    if (!_disposed && _starting && identical(_session, session)) {
      _end();
      _closeRoute();
    }
  }

  @override
  void continueInBrowser() {
    final session = _session, connection = widget.connection();
    if (session == null ||
        session.end != AnimusSignInEnd.unsupported ||
        connection == null ||
        connection.busy) {
      return;
    }
    _closeRoute();
    // A new SDK-built request in the system browser, never a server URL.
    unawaited(connection.connect(intent: AnimusAuthIntent.signInBrowser));
  }

  // ── Internals ────────────────────────────────────────────────────────────

  void _begin() {
    _starting = false;
    if (!_open) {
      _open = true;
      updateKeepAlive();
    }
  }

  void _end() {
    _open = false;
    _starting = false;
    _abort = null;
    _resolvePending();
    if (!_disposed) updateKeepAlive();
  }

  void _resolvePending() {
    final pending = _pending;
    _pending = null;
    pending?.complete(const AnimusSignInCancel());
  }

  void _finishAutofill({required bool shouldSave}) {
    final finish = widget.finishAutofillContext;
    if (finish != null) {
      finish(shouldSave: shouldSave);
    } else {
      TextInput.finishAutofillContext(shouldSave: shouldSave);
    }
  }

  void _setSecure(bool secure) {
    if (_secure == secure) return;
    _secure = secure;
    unawaited(widget.secureWindow.setSecure(secure));
  }

  AnimusSignInSession? _ensureRoute() {
    final existing = _session;
    if (existing != null) return existing;
    if (!mounted) return null;
    final session = AnimusSignInSession();
    final route = MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => AnimusSignInScreenRoute(
        session: session,
        actions: this,
        now: widget.now ?? DateTime.now,
      ),
    );
    _session = session;
    _route = route;
    _setSecure(true);
    unawaited(Navigator.of(context, rootNavigator: true).push(route));
    updateKeepAlive();
    return session;
  }

  /// The route disposes its session when it leaves the navigator.
  void _closeRoute({bool deferred = false}) {
    _setSecure(false);
    final route = _route, session = _session;
    _route = null;
    _session = null;
    if (!_disposed) updateKeepAlive();
    if (route == null) return;
    void remove() {
      if (deferred && session != null && !session._disposed) session._clear();
      final navigator = route.navigator;
      if (navigator == null || !route.isActive) return;
      if (route.isCurrent) {
        navigator.pop();
      } else {
        navigator.removeRoute(route);
      }
    }

    if (deferred) {
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => remove())
        ..ensureVisualUpdate();
    } else {
      remove();
    }
  }
}
