import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:oidc_platform_interface/oidc_platform_interface.dart';
import 'package:url_launcher/url_launcher.dart';

import 'platform.dart';
import 'browser_port.dart';
import 'sign_in_window.dart';

/// System browser only; no password view, embedded browser, cookies or logging.
final class SystemAnimusBrowser implements AnimusBrowserPort {
  SystemAnimusBrowser({
    required this.platform,
    OidcAndroidHostApi? android,
    OidcAppleHostApi? apple,
    Future<bool> Function(Uri)? launch,
    this.flowTimeout = maxFlowTimeout,
    @visibleForTesting DateTime Function()? wallClock,
    @visibleForTesting Duration Function()? monotonicClock,
  }) : assert(flowTimeout > Duration.zero && flowTimeout <= maxFlowTimeout),
       _android = android ?? OidcAndroidHostApi(),
       _apple = apple ?? OidcAppleHostApi(),
       _launch = launch,
       _wallClock = wallClock ?? DateTime.now,
       _monotonicClock = monotonicClock ?? animusMonotonicNow;

  /// Matches the provider's 300 s ceremony age bound: a password plus a TOTP
  /// fetched from another app must fit, and a longer wait could never succeed.
  static const maxFlowTimeout = AnimusSignInWindow.maxLength;

  final AnimusPlatform platform;
  final OidcAndroidHostApi _android;
  final OidcAppleHostApi _apple;
  final Future<bool> Function(Uri)? _launch;
  final Duration flowTimeout;
  final DateTime Function() _wallClock;
  final Duration Function() _monotonicClock;
  AnimusSignInWindow? _window;
  HttpServer? _server;
  Completer<Uri?>? _result;
  int _epoch = 0;
  bool _closed = false;

  @override
  bool get authorizePending => _window != null;

  @override
  bool get windowElapsed => _expired(_window);

  bool _expired(AnimusSignInWindow? window) => window?.elapsed ?? false;

  @override
  Future<Uri?> authorize({
    required Uri authorizationUri,
    required Uri redirectUri,
    bool native = false,
  }) async {
    if (_closed) return null;
    await cancel();
    final epoch = _epoch;
    final window = _window = AnimusSignInWindow.start(
      length: flowTimeout,
      wallClock: _wallClock,
      monotonicClock: _monotonicClock,
    );
    try {
      return await _authorize(authorizationUri, redirectUri, epoch, window);
    } finally {
      if (identical(_window, window)) _window = null;
    }
  }

  Future<Uri?> _authorize(
    Uri authorizationUri,
    Uri redirectUri,
    int epoch,
    AnimusSignInWindow window,
  ) async {
    if (_nativeWindow) {
      // The plugin reports its own flow timeout as USER_CANCELLED. Alkion owns
      // the bound: this timer fires first (the plugin arms its copy only after
      // opening the tab), and the elapsed check covers a plugin-first race.
      final timer = Timer(flowTimeout, () {
        window.timerFired = true;
        unawaited(_closeNative().catchError((Object _) {}));
      });
      bool expired() => _expired(window);
      try {
        final value = await _openNative(authorizationUri, redirectUri);
        if (_closed || epoch != _epoch) return null;
        // A callback after the bound is never exchanged.
        if (expired()) throw const AnimusBrowserTimedOut();
        if (value == null) return null;
        if (value.split('?').first != redirectUri.toString()) {
          throw const FormatException('Invalid authentication callback');
        }
        final callback = Uri.tryParse(value);
        if (callback == null) {
          throw const FormatException('Invalid authentication callback');
        }
        return callback;
      } on PlatformException catch (error) {
        if (error.code == OidcNativeErrorCodes.userCancelled) {
          if (_closed || epoch != _epoch) return null;
          if (expired()) throw const AnimusBrowserTimedOut();
          return null;
        }
        rethrow;
      } finally {
        timer.cancel();
      }
    }
    final result = Completer<Uri?>();
    _result = result;
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      redirectUri.port,
    );
    if (_closed || epoch != _epoch) {
      await server.close(force: true);
      return null;
    }
    _server = server;
    final timer = Timer(flowTimeout, () {
      if (!result.isCompleted) {
        window.timerFired = true;
        result.complete(null);
      }
      unawaited(server.close(force: true));
    });
    final subscription = server.listen(
      (request) async {
        // Preserve the exact request target and authority before URI parsing.
        final relative = request.uri;
        final host = request.headers.value(HttpHeaders.hostHeader);
        final valid =
            request.method == 'GET' &&
            host == redirectUri.authority &&
            relative.toString().length <= 16384 &&
            !relative.hasAuthority &&
            relative.scheme.isEmpty &&
            relative.toString().split('?').first == redirectUri.path;
        request.response.headers.contentType = ContentType.html;
        request.response.headers.set('Cache-Control', 'no-store');
        request.response.headers.set(
          'Content-Security-Policy',
          "default-src 'none'",
        );
        request.response.statusCode = valid
            ? HttpStatus.ok
            : HttpStatus.badRequest;
        request.response.write(
          '<!doctype html><title>Alkion</title>Please return to Alkion.',
        );
        await request.response.close();
        if (valid && !result.isCompleted) {
          result.complete(redirectUri.replace(query: relative.query));
        }
      },
      onError: (Object _) {
        if (!result.isCompleted) result.complete(null);
      },
      onDone: () {
        if (!result.isCompleted) result.complete(null);
      },
    );
    try {
      final launched =
          await (_launch?.call(authorizationUri) ??
              launchUrl(
                authorizationUri,
                mode: LaunchMode.externalApplication,
              ));
      if (!launched && !result.isCompleted) result.complete(null);
      final callback = await result.future;
      if (_expired(window) && !_closed && epoch == _epoch) {
        throw const AnimusBrowserTimedOut();
      }
      return callback;
    } finally {
      timer.cancel();
      await server.close(force: true);
      await subscription.cancel();
      if (identical(_server, server)) _server = null;
      if (identical(_result, result)) _result = null;
    }
  }

  bool get _nativeWindow => platform != AnimusPlatform.linux;

  /// The plugin's own window: a browser tab on Android, the system's sign-in
  /// window on iOS. The latter is private: it keeps and reuses no cookies.
  /// Closing either ends in USER_CANCELLED.
  Future<String?> _openNative(Uri authorizationUri, Uri redirectUri) {
    final uri = authorizationUri.toString(), redirect = redirectUri.toString();
    final options = {'flowTimeoutSeconds': flowTimeout.inSeconds};
    return platform == AnimusPlatform.ios
        ? _apple.authorizeApple(
            uri,
            redirect,
            redirectUri.scheme,
            true,
            options,
          )
        : _android.authorize(uri, redirect, redirectUri.scheme, options);
  }

  Future<void> _closeNative() =>
      platform == AnimusPlatform.ios ? _apple.cancelApple() : _android.cancel();

  @override
  Future<void> cancel() async {
    _epoch++;
    final result = _result;
    if (result != null && !result.isCompleted) result.complete(null);
    final server = _server;
    _server = null;
    if (server != null) await server.close(force: true);
    if (_nativeWindow) await _closeNative();
  }

  @override
  Future<void> close() async {
    _closed = true;
    await cancel();
  }
}
