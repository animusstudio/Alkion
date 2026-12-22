import 'dart:async';
import 'dart:io' show HttpException, SocketException;

import 'package:flutter/foundation.dart';

import 'adapters/auth.dart';
import '../sync/signin/sign_in_presenter.dart';
import 'config.dart';
import 'contracts.dart';
import 'ports.dart';
import 'probe.dart';

enum AnimusConnectionState {
  disabled,
  misconfigured,
  disconnected,
  authenticating,
  awaitingConfirmation,
  verifying,
  verified,
  accessDenied,
  unavailable,
  cancelled,

  /// The browser sign-in was not finished within its bound. Distinct from a
  /// user cancel so the UI can say "timed out, try again".
  timedOut,
}

enum AnimusConnectionIssue {
  authenticationUnavailable,
  secureStorageUnavailable,
  invalidAuthentication,
  sessionExpired,
  accountChanged,
  verificationUnavailable,
  serviceUnavailable,
  offline,
  timeout,
  invalidResponse,

  /// This profile stays attached to another, verified or in-use account.
  differentAccount,

  /// Disconnect cleared this device, but the provider did not confirm the
  /// revocation (unreachable, refused, or no revocation endpoint).
  serverSignOutUnconfirmed,

  /// The in-app sign-in ended without a code (a denial or a flow error).
  signInRefused,

  /// The in-app sign-in met a step it cannot show; the browser still works.
  signInUnsupported,
}

/// Foreground connection state only. It owns no local data, outbox, binding or
/// background task, and its constructor performs no auth/network/keystore I/O.
final class AnimusConnectionController extends ChangeNotifier {
  AnimusConnectionController({
    this.config,
    AnimusAuthPort? auth,
    AnimusProbePort? probe,
    bool misconfigured = false,
    DateTime Function()? now,
    Future<void> Function()? beforeRetain,
    AnimusSignInPresenters? signInPresenters,
  }) : _auth = auth,
       _probe = probe,
       _presenters = signInPresenters ?? animusSignInPresenters,
       _beforeRetain = beforeRetain,
       _now = now ?? DateTime.now,
       _state = misconfigured
           ? AnimusConnectionState.misconfigured
           : config == null
           ? AnimusConnectionState.disabled
           : AnimusConnectionState.disconnected;

  final AnimusConfig? config;
  final AnimusAuthPort? _auth;
  final AnimusProbePort? _probe;
  final Future<void> Function()? _beforeRetain;
  final DateTime Function() _now;
  final AnimusSignInPresenters _presenters;
  AnimusConnectionState _state;
  AnimusConnectionIssue? _issue;
  AnimusAuthSession? _session;
  bool _confirmed = false;
  bool _closed = false;
  bool _disposed = false;
  int _epoch = 0;
  int _foregroundRefreshes = 0;
  Future<void>? _running;
  Future<void>? _apiDrain;
  _InAppSignIn? _inApp;
  bool _browserSignIn = false;

  AnimusConnectionState get state => _state;
  AnimusConnectionIssue? get issue => _issue;
  AnimusIdentity? get identity => _session?.identity;
  String? get dataSpaceId => config?.dataSpaceId;
  bool get busy => _running != null;
  bool get confirmed => _confirmed;

  /// Whether the running Connect signs in through the system browser (the
  /// fallback, enrollment, or no in-app sign-in screen registered). Only then
  /// does the status speak of the browser.
  bool get browserSignIn =>
      _browserSignIn && _state == AnimusConnectionState.authenticating;

  /// A tap-owned upload leases this epoch. Disconnect/cancel/close fence it
  /// synchronously; bearer material never enters the local attachment.
  int get foregroundEpoch => _epoch;
  int get foregroundRefreshes => _foregroundRefreshes;
  bool foregroundCurrent(int epoch, AnimusIdentity identity) =>
      _current(epoch) &&
      _confirmed &&
      _session != null &&
      _session!.identity.sameAccount(identity);

  Future<AnimusAuthSession> sessionForForeground(
    int epoch, {
    bool refresh = false,
  }) async {
    final previous = _session;
    if (previous == null || !_confirmed || !_current(epoch)) {
      throw const AnimusAuthFailure(AnimusAuthFailureKind.cancelled);
    }
    if (refresh || !previous.expiresAt.isAfter(_now().toUtc())) {
      final session = await _refresh(previous, epoch);
      if (!foregroundCurrent(epoch, previous.identity)) {
        throw const AnimusAuthFailure(AnimusAuthFailureKind.cancelled);
      }
      return session;
    }
    return previous;
  }

  bool get _enabled =>
      !_closed &&
      config != null &&
      _auth != null &&
      _probe != null &&
      _state != AnimusConnectionState.misconfigured;
  bool _current(int epoch) => !_closed && epoch == _epoch;
  void _publish(AnimusConnectionState state, [AnimusConnectionIssue? issue]) {
    if (_closed) return;
    _state = state;
    _issue = issue;
    if (!_disposed) notifyListeners();
  }

  Future<void> _run(
    AnimusConnectionState initial,
    Future<void> Function(int) work,
  ) {
    if (!_enabled || _running != null) return _running ?? Future.value();
    final epoch = _epoch;
    final done = Completer<void>();
    _running = done.future;
    _publish(initial);
    () async {
      try {
        await work(epoch);
      } on Object catch (error) {
        if (_current(epoch)) {
          if (error is AnimusAuthFailure &&
              error.kind == AnimusAuthFailureKind.cancelled) {
            _publish(AnimusConnectionState.cancelled);
          } else if (error is AnimusAuthFailure &&
              error.kind == AnimusAuthFailureKind.timedOut) {
            _session = null;
            _confirmed = false;
            _publish(AnimusConnectionState.timedOut);
          } else {
            // Identity from a failed exchange is never usable by a later GET.
            _session = null;
            _confirmed = false;
            _publish(AnimusConnectionState.unavailable, _authIssue(error));
          }
        }
      } finally {
        if (identical(_running, done.future)) {
          _running = null;
          if (!_closed && !_disposed) notifyListeners();
        }
        done.complete();
      }
    }();
    return done.future;
  }

  /// `signIn` runs in the app while a sign-in screen is registered; the
  /// adapter makes the same choice. The in-app screen hears how the attempt
  /// ended after the code exchange: [AnimusSignInPresenter.succeeded] once a
  /// session is returned, or `finish` when the exchange or setup failed.
  Future<void> connect({AnimusAuthIntent intent = AnimusAuthIntent.signIn}) =>
      _run(AnimusConnectionState.authenticating, (epoch) async {
        final presenter = intent == AnimusAuthIntent.signIn
            ? _presenters.current
            : null;
        final inApp = presenter == null ? null : _InAppSignIn(presenter);
        _inApp = inApp;
        _browserSignIn = inApp == null;
        // Back on the sign-in screen before the first request cancels Connect.
        _progressInApp(inApp, () {
          if (inApp != null && identical(_inApp, inApp)) unawaited(cancel());
        });
        _session = null;
        _confirmed = false;
        try {
          // Pre-clear: the previous connection is removed locally before the
          // new sign-in and revoked at the provider in the background. Only
          // the local removal is awaited; the revocation cannot fail, delay or
          // cancel this Connect.
          await _auth!.clearForConnect();
          if (!_current(epoch)) {
            _endInApp(inApp, AnimusSignInEnd.cancelled);
            return;
          }
          final session = await _auth.authorize(intent: intent);
          if (!_current(epoch)) {
            _endInApp(inApp, AnimusSignInEnd.cancelled);
            return;
          }
          _endInApp(inApp, session == null ? AnimusSignInEnd.cancelled : null);
          _session = session;
          _publish(
            session == null
                ? AnimusConnectionState.cancelled
                : AnimusConnectionState.awaitingConfirmation,
          );
        } on Object catch (error) {
          _endInApp(inApp, _signInEnd(error));
          rethrow;
        }
      });

  void _progressInApp(_InAppSignIn? inApp, void Function() abort) {
    if (inApp == null) return;
    try {
      inApp.presenter.progress(abort);
    } on Object {
      // Display only.
    }
  }

  /// Tells the in-app screen of [inApp] how it ended, once: `null` is success.
  /// A newer Connect, cancel, Disconnect or close replaces or drops [inApp]
  /// first, so a late ending never reaches a newer screen.
  void _endInApp(_InAppSignIn? inApp, AnimusSignInEnd? end) {
    if (inApp == null || !identical(_inApp, inApp)) return;
    _inApp = null;
    try {
      if (end == null) {
        inApp.presenter.succeeded();
      } else {
        inApp.presenter.finish(end);
      }
    } on Object {
      // Display only: the connection state already says how it ended.
    }
  }

  /// Explicit foreground restore. Never invoked by normal local app startup.
  Future<void> restore() =>
      _run(AnimusConnectionState.authenticating, (epoch) async {
        _browserSignIn = false;
        _session = null;
        _confirmed = false;
        final session = await _auth!.restore();
        if (!_current(epoch)) return;
        _session = session;
        _confirmed = session != null;
        if (session == null) {
          _publish(AnimusConnectionState.disconnected);
          return;
        }
        await _verify(epoch);
      });

  /// The caller has shown this candidate's verified account + configured space.
  Future<void> confirm() {
    if (_state != AnimusConnectionState.awaitingConfirmation ||
        _session == null) {
      return Future.value();
    }
    return _run(AnimusConnectionState.verifying, (epoch) async {
      final session = _session!;
      if (_beforeRetain != null) await _beforeRetain();
      if (!_current(epoch)) return;
      await _auth!.retain(session);
      if (!_current(epoch)) return;
      _confirmed = true;
      await _verify(epoch);
    });
  }

  Future<void> verify() {
    if (!_confirmed || _session == null) return Future.value();
    return _run(AnimusConnectionState.verifying, _verify);
  }

  Future<void> _verify(int epoch) async {
    if (!_current(epoch) || !_confirmed || _session == null) return;
    _publish(AnimusConnectionState.verifying);
    var session = _session!;
    var refreshed = false;
    if (!session.expiresAt.isAfter(_now().toUtc())) {
      session = await _refresh(session, epoch);
      if (!_current(epoch)) return;
      refreshed = true;
    }
    var result = await _probe!.verify(session);
    if (!_current(epoch)) return;
    if (result == AnimusProbeResult.unauthenticated && !refreshed) {
      session = await _refresh(session, epoch);
      if (!_current(epoch)) return;
      result = await _probe.verify(session);
      if (!_current(epoch)) return;
    }
    switch (result) {
      case AnimusProbeResult.verified:
        _publish(AnimusConnectionState.verified);
      case AnimusProbeResult.accessDenied:
        _publish(AnimusConnectionState.accessDenied);
      case AnimusProbeResult.unauthenticated:
        _session = null;
        _confirmed = false;
        _publish(
          AnimusConnectionState.unavailable,
          AnimusConnectionIssue.sessionExpired,
        );
      case AnimusProbeResult.verificationUnavailable:
        _publish(
          AnimusConnectionState.unavailable,
          AnimusConnectionIssue.verificationUnavailable,
        );
      case AnimusProbeResult.differentAccount:
        _publish(
          AnimusConnectionState.unavailable,
          AnimusConnectionIssue.differentAccount,
        );
      case AnimusProbeResult.serviceUnavailable:
        _publish(
          AnimusConnectionState.unavailable,
          AnimusConnectionIssue.serviceUnavailable,
        );
      case AnimusProbeResult.offline:
        _publish(
          AnimusConnectionState.unavailable,
          AnimusConnectionIssue.offline,
        );
      case AnimusProbeResult.timeout:
        _publish(
          AnimusConnectionState.unavailable,
          AnimusConnectionIssue.timeout,
        );
      case AnimusProbeResult.invalidResponse:
        _publish(
          AnimusConnectionState.unavailable,
          AnimusConnectionIssue.invalidResponse,
        );
      case AnimusProbeResult.cancelled:
      case AnimusProbeResult.closed:
        _publish(AnimusConnectionState.cancelled);
    }
  }

  Future<AnimusAuthSession> _refresh(
    AnimusAuthSession previous,
    int epoch,
  ) async {
    _foregroundRefreshes++;
    final fresh = await _auth!.refresh();
    if (!_current(epoch)) return previous;
    if (fresh == null ||
        identical(fresh, previous) ||
        !fresh.expiresAt.isAfter(_now().toUtc())) {
      throw const AnimusAuthFailure(AnimusAuthFailureKind.sessionExpired);
    }
    if (!fresh.identity.sameAccount(previous.identity)) {
      throw const AnimusAuthFailure(AnimusAuthFailureKind.accountChanged);
    }
    _session = fresh;
    return fresh;
  }

  Future<void> cancel() async {
    if (!_enabled) return;
    _endInApp(_inApp, AnimusSignInEnd.cancelled);
    _epoch++;
    _running = null;
    _session = null;
    _confirmed = false;
    _publish(AnimusConnectionState.cancelled);
    await _localCleanup();
  }

  /// User Disconnect. This device is cleared at once; the provider revocation
  /// is best-effort and only reported when it could not be confirmed.
  Future<void> disconnect() async {
    if (!_enabled) return;
    _endInApp(_inApp, AnimusSignInEnd.cancelled);
    _epoch++;
    _running = null;
    _session = null;
    _confirmed = false;
    _publish(AnimusConnectionState.disconnected);
    final epoch = _epoch;
    try {
      // Above the adapter's own bounds: a 5 s secure read, then the 8 s
      // revocation alongside the 5 s local removal.
      final results = await Future.wait<Object?>([
        _auth!.signOut(),
        _probe!.cancel(),
      ]).timeout(const Duration(seconds: 20));
      // Connect does not advance the epoch, so also require the idle state.
      if (results.first != true &&
          _current(epoch) &&
          _running == null &&
          _state == AnimusConnectionState.disconnected) {
        _publish(
          AnimusConnectionState.disconnected,
          AnimusConnectionIssue.serverSignOutUnconfirmed,
        );
      }
    } on Object catch (error) {
      // Same guard: a slow failure must not overwrite a newer Connect.
      if (_current(epoch) &&
          _running == null &&
          _state == AnimusConnectionState.disconnected) {
        _publish(AnimusConnectionState.unavailable, _authIssue(error));
      }
    }
  }

  Future<void> _localCleanup() async {
    final epoch = _epoch;
    try {
      await Future.wait([
        _auth!.cancel(),
        _probe!.cancel(),
      ]).timeout(const Duration(seconds: 6));
    } on Object catch (error) {
      if (_current(epoch)) {
        _publish(AnimusConnectionState.unavailable, _authIssue(error));
      }
    }
  }

  /// Drain covered API intents/evidence before the local owner closes. Provider
  /// cleanup remains separately bounded and cannot hold a local generation open.
  Future<void> drainApi() =>
      _apiDrain ??= _probe?.close() ?? Future<void>.value();

  /// Normal owner disposal keeps previously confirmed secrets; a replacement
  /// generation gets a different scope and must receive fresh confirmation.
  Future<void> close() async {
    if (_closed) return;
    _endInApp(_inApp, AnimusSignInEnd.cancelled);
    _closed = true;
    _epoch++;
    _running = null;
    _session = null;
    _confirmed = false;
    try {
      await Future.wait([
        if (_auth != null) _auth.close(),
        drainApi(),
      ]).timeout(const Duration(seconds: 6));
    } on Object {
      /* Local workflows must not await a remote teardown. */
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(close());
    super.dispose();
  }
}

AnimusConnectionIssue _authIssue(Object error) {
  if (error is AnimusSecretStoreUnavailable) {
    return AnimusConnectionIssue.secureStorageUnavailable;
  }
  if (error is AnimusAuthFailure) {
    return switch (error.kind) {
      AnimusAuthFailureKind.invalidResponse =>
        AnimusConnectionIssue.invalidAuthentication,
      AnimusAuthFailureKind.sessionExpired =>
        AnimusConnectionIssue.sessionExpired,
      AnimusAuthFailureKind.accountChanged =>
        AnimusConnectionIssue.accountChanged,
      AnimusAuthFailureKind.refused => AnimusConnectionIssue.signInRefused,
      AnimusAuthFailureKind.unsupported =>
        AnimusConnectionIssue.signInUnsupported,
      _ => AnimusConnectionIssue.authenticationUnavailable,
    };
  }
  return AnimusConnectionIssue.authenticationUnavailable;
}

/// The in-app screen of one Connect. Holds no value the user typed.
final class _InAppSignIn {
  _InAppSignIn(this.presenter);
  final AnimusSignInPresenter presenter;
}

/// The end screen for a Connect that failed: the provider's refusal, a step
/// only the browser can show, the window, or an unreachable server. Anything
/// else that stops a sign-in (an invalid reply, storage, an unexpected error)
/// could not be completed.
AnimusSignInEnd _signInEnd(Object error) {
  if (error is SocketException ||
      error is HttpException ||
      error is TimeoutException) {
    return AnimusSignInEnd.unavailable;
  }
  if (error is! AnimusAuthFailure) return AnimusSignInEnd.refused;
  return switch (error.kind) {
    AnimusAuthFailureKind.cancelled ||
    AnimusAuthFailureKind.closed => AnimusSignInEnd.cancelled,
    AnimusAuthFailureKind.timedOut => AnimusSignInEnd.timedOut,
    AnimusAuthFailureKind.unsupported => AnimusSignInEnd.unsupported,
    AnimusAuthFailureKind.unavailable => AnimusSignInEnd.unavailable,
    AnimusAuthFailureKind.refused ||
    AnimusAuthFailureKind.invalidResponse ||
    AnimusAuthFailureKind.sessionExpired ||
    AnimusAuthFailureKind.accountChanged => AnimusSignInEnd.refused,
  };
}
