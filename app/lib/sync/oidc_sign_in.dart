import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:oidc/oidc.dart';

import 'signin/auth_browser.dart';
import 'signin/browser_port.dart';
import 'signin/composite_browser.dart';
import 'signin/native_sign_in.dart';
import 'signin/sign_in_presenter.dart';
import 'signin/platform.dart';
import '../identity/alkion_identity.dart';
import 'core/discovery.dart';
import 'core/json_fields.dart';
import 'core/server_address.dart';
import 'core/tokens.dart';
import 'core/transport.dart';

/// `oidc` and `oidc_code` sign-in (sync protocol sections 4.3 and 4.6): the
/// authorization code flow with PKCE S256 against the issuer, client and scopes
/// from discovery, with the app's published redirect addresses. An `oidc` code
/// is exchanged at the issuer, an `oidc_code` one at the sync server itself. The
/// existing in-app screens for one provider run first when the UI registered
/// them; anything they cannot show falls back to the system browser.
///
/// Every request goes through a [SyncTransport] bound to the origin it is for
/// (the issuer's metadata, then the token endpoint), which follows no redirect.
/// The account is the server's session, so the ID token is not used.
final class OidcSyncSignIn implements SyncOidcPort {
  OidcSyncSignIn({
    AnimusBrowserPort Function(Uri issuer)? browserFor,
    Future<Uri> Function()? redirectUri,
    SyncTransport Function(ServerAddress origin)? transportFor,
    AnimusSignInPresenter? Function()? presenter,
    DateTime Function()? now,
    @visibleForTesting bool? isIOS,
  }) : _browserFor = browserFor,
       _isIOS = isIOS ?? Platform.isIOS,
       _redirectUri = redirectUri ?? (() => publishedRedirectUri(isIOS: isIOS)),
       _transportFor = transportFor ?? SyncTransport.new,
       _presenter = presenter ?? (() => animusSignInPresenters.current),
       _now = now ?? DateTime.now;

  final AnimusBrowserPort Function(Uri issuer)? _browserFor;
  final bool _isIOS;
  final Future<Uri> Function() _redirectUri;
  final SyncTransport Function(ServerAddress origin) _transportFor;
  final AnimusSignInPresenter? Function() _presenter;
  final DateTime Function() _now;
  AnimusBrowserPort? _browser;
  _InAppScreens? _screens;
  final _transports = <SyncTransport>{};
  int _epoch = 0;

  /// Sync protocol section 4.3: the release and development Android builds
  /// have their own scheme, and iOS development builds use the latter; Linux
  /// uses an RFC 8252 loopback port.
  static Future<Uri> publishedRedirectUri({
    @visibleForTesting bool? isIOS,
  }) async {
    if (Platform.isAndroid || (isIOS ?? Platform.isIOS)) {
      return androidRedirectUri(AlkionIdentity.current);
    }
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return Uri.parse('http://127.0.0.1:$port/callback');
  }

  static Uri androidRedirectUri(AlkionVariant variant) =>
      Uri.parse('${variant.applicationId}:/oauth2redirect');

  @override
  Future<SyncTokens?> signIn(OidcSignIn oidc) async {
    await cancel();
    final epoch = _epoch;
    bool current() => epoch == _epoch;
    try {
      return await _signIn(oidc, current);
    } on SyncOidcFailure {
      // A cancel closes the transports; what fails after it is a cancel.
      if (!current()) return null;
      rethrow;
    }
  }

  Future<SyncTokens?> _signIn(OidcSignIn oidc, bool Function() current) async {
    final exchange = oidc.exchange;
    final metadata = await _metadata(oidc);
    if (!current()) return null;
    final redirect = await _redirectUri();
    if (!current()) return null;
    final custom = _browserFor;
    final presenter = custom == null ? _presenter() : null;
    final screens = _screens = presenter == null
        ? null
        : _InAppScreens(presenter, cancel);
    final browser = _browser =
        custom?.call(oidc.issuer) ??
        CompositeAnimusBrowser(
          browser: SystemAnimusBrowser(
            platform: _isIOS
                ? AnimusPlatform.ios
                : Platform.isAndroid
                ? AnimusPlatform.android
                : AnimusPlatform.linux,
          ),
          native: NativeAnimusSignIn(
            issuer: oidc.issuer,
            presenter: () => screens,
          ),
        );
    try {
      var attempt = _Attempt(oidc, metadata.authorization, redirect);
      Uri? callback;
      try {
        callback = await _authorize(browser, attempt, native: true);
      } on AnimusSignInUnsupported {
        // The in-app screens cannot show this provider: the system browser,
        // with a fresh request.
        if (!current()) return null;
        attempt = _Attempt(oidc, metadata.authorization, redirect);
        callback = await _authorize(browser, attempt, native: false);
      }
      if (!current() || callback == null) return null;
      final code = attempt.code(callback, oidc.issuer);
      final endpoint = exchange?.tokenEndpoint ?? metadata.token!;
      final tokens = await _withTransport(
        exchange?.server ?? ServerAddress.parse(endpoint.origin),
        (transport) => requestSyncTokens(
          transport,
          endpoint: endpoint,
          form: {
            'grant_type': 'authorization_code',
            'code': code,
            'redirect_uri': redirect.toString(),
            'client_id': oidc.clientId,
            'code_verifier': attempt.pkce.codeVerifier,
          },
          method: oidc.method,
          clientId: oidc.clientId,
          revocationEndpoint: exchange?.revocationEndpoint,
          now: _now,
        ),
      );
      if (!current()) {
        // Cancelled when the tokens were already here: nobody will use them.
        if (exchange != null) {
          unawaited(
            revokeSyncTokens(
              tokens,
              exchange.server,
              transportFor: _transportFor,
            ),
          );
        }
        return null;
      }
      screens?.succeeded();
      return tokens;
    } on SyncTokenFailure catch (failure) {
      if (!current()) return null;
      throw SyncOidcFailure(switch (failure.kind) {
        SyncTokenFailureKind.unreachable ||
        SyncTokenFailureKind.retryLater => SyncOidcFailureKind.unreachable,
        SyncTokenFailureKind.rejected => SyncOidcFailureKind.refused,
        SyncTokenFailureKind.invalid => switch (failure.refusal) {
          'forbidden' when exchange != null => SyncOidcFailureKind.forbidden,
          'account_unavailable' when exchange != null =>
            SyncOidcFailureKind.accountUnavailable,
          _ => SyncOidcFailureKind.invalid,
        },
      });
    } finally {
      // Whatever went wrong after the callback; the thrown failure says what.
      screens?.finish(AnimusSignInEnd.refused);
      if (identical(_screens, screens)) _screens = null;
      if (identical(_browser, browser)) _browser = null;
      if (custom == null) await browser.close();
    }
  }

  Future<Uri?> _authorize(
    AnimusBrowserPort browser,
    _Attempt attempt, {
    required bool native,
  }) async {
    try {
      return await browser.authorize(
        authorizationUri: attempt.uri,
        redirectUri: attempt.redirect,
        native: native,
      );
    } on AnimusSignInUnsupported {
      if (native) rethrow;
      throw const SyncOidcFailure(SyncOidcFailureKind.invalid);
    } on AnimusBrowserTimedOut {
      throw const SyncOidcFailure(SyncOidcFailureKind.timedOut);
    } on AnimusSignInRefused {
      throw const SyncOidcFailure(SyncOidcFailureKind.refused);
    } on AnimusSignInUnavailable {
      throw const SyncOidcFailure(SyncOidcFailureKind.unreachable);
    } on SyncOidcFailure {
      rethrow;
    } on Object {
      // Platform messages can hold the callback; none is kept.
      throw const SyncOidcFailure(SyncOidcFailureKind.unreachable);
    }
  }

  /// `<issuer>/.well-known/openid-configuration`, whose `issuer` must be the
  /// one discovery named, with PKCE S256 and endpoints no weaker than it.
  ///
  /// The sign-in page must be on the issuer's own origin. Otherwise a server
  /// could name another login's sign-in page as its own login's. This does not
  /// notice a page that redirects there; only `iss` in the callback does (sync
  /// protocol section 4.7).
  /// For `oidc_code` its address has no query either, so nothing is added to
  /// the request, and the issuer's token endpoint is not read.
  Future<({Uri authorization, Uri? token})> _metadata(OidcSignIn oidc) async {
    final issuer = oidc.issuer;
    final uri = OidcUtils.getOpenIdConfigWellKnownUri(issuer);
    final SyncHttpResponse response;
    try {
      response = await _withTransport(
        ServerAddress.parse(uri.origin),
        (transport) => transport.get(
          uri,
          maxResponseBytes: 256 * 1024,
          timeout: const Duration(seconds: 20),
        ),
      );
    } on SyncHttpFailure {
      throw const SyncOidcFailure(SyncOidcFailureKind.unreachable);
    }
    if (response.statusCode != 200) {
      throw SyncOidcFailure(
        response.statusCode == 429 || response.statusCode >= 500
            ? SyncOidcFailureKind.unreachable
            : SyncOidcFailureKind.invalid,
      );
    }
    try {
      final json = decodeSyncObject(response.body);
      final metadata = OidcProviderMetadata.fromJson(json);
      final authorization = metadata.authorizationEndpoint;
      final readsToken = oidc.method == SyncSignInMethod.oidc;
      final token = readsToken ? metadata.tokenEndpoint : null;
      final methods = metadata.codeChallengeMethodsSupported;
      if (json['issuer'] != issuer.toString() ||
          authorization == null ||
          !_endpoint(authorization, issuer) ||
          authorization.origin != issuer.origin ||
          (readsToken
              ? token == null || !_endpoint(token, issuer) || token.hasQuery
              : authorization.hasQuery) ||
          (methods != null && !methods.contains('S256'))) {
        throw const FormatException('Invalid issuer metadata');
      }
      return (authorization: authorization, token: token);
    } on SyncOidcFailure {
      rethrow;
    } on Object {
      throw const SyncOidcFailure(SyncOidcFailureKind.invalid);
    }
  }

  /// HTTPS, or plain HTTP only when the issuer itself is plain HTTP.
  static bool _endpoint(Uri uri, Uri issuer) =>
      (uri.isScheme('https') ||
          (uri.isScheme('http') && issuer.isScheme('http'))) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;

  Future<T> _withTransport<T>(
    ServerAddress server,
    Future<T> Function(SyncTransport) call,
  ) async {
    final transport = _transportFor(server);
    _transports.add(transport);
    try {
      return await call(transport);
    } finally {
      _transports.remove(transport);
      await transport.close();
    }
  }

  @override
  Future<void> cancel() async {
    _epoch++;
    final browser = _browser, screens = _screens;
    _browser = null;
    _screens = null;
    // Before anything is awaited: a newer sign-in may show the same screens.
    screens?.finish(AnimusSignInEnd.cancelled);
    for (final transport in _transports.toList()) {
      await transport.close();
    }
    if (browser != null) await browser.cancel();
  }
}

/// The in-app screens of one sign-in. They stay open after the callback, while
/// the code is exchanged: Back cancels the whole sign-in, not only the ceremony,
/// and the first ending, from either of them, is the only one they hear.
final class _InAppScreens implements AnimusSignInPresenter {
  _InAppScreens(this._presenter, this._cancel);
  final AnimusSignInPresenter _presenter;
  final Future<void> Function() _cancel;
  bool _ended = false;

  @override
  Future<AnimusSignInAnswer> ask(AnimusSignInStep step) => _presenter.ask(step);

  @override
  void progress(void Function() abort) => _presenter.progress(() {
    if (!_ended) unawaited(_cancel().catchError((Object _) {}));
  });

  @override
  void finish(AnimusSignInEnd end) => _end(() => _presenter.finish(end));

  @override
  void succeeded() => _end(_presenter.succeeded);

  void _end(void Function() tell) {
    if (_ended) return;
    _ended = true;
    try {
      tell();
    } on Object {
      // Display only: it never changes how the sign-in ended.
    }
  }
}

/// One authorization request: its PKCE pair, state and exact callback.
final class _Attempt {
  _Attempt(OidcSignIn oidc, Uri endpoint, this.redirect)
    : pkce = OidcPkcePair.generate(),
      state = base64Url
          .encode(List.generate(32, (_) => Random.secure().nextInt(256)))
          .replaceAll('=', '') {
    final server = oidc.exchange?.server;
    uri = OidcAuthorizeRequest(
      responseType: const ['code'],
      clientId: oidc.clientId,
      redirectUri: redirect,
      scope: oidc.scopes,
      codeChallenge: pkce.codeChallenge,
      codeChallengeMethod: 'S256',
      state: state,
      // `oidc_code`: bound to the one server, and always a fresh sign-in.
      nonce: server == null ? null : oidcCodeNonce(server, pkce.codeVerifier),
      prompt: server == null ? null : const ['login'],
      maxAge: server == null ? null : const Duration(seconds: 60),
    ).generateUri(endpoint);
  }

  final Uri redirect;
  final OidcPkcePair pkce;
  final String state;
  late final Uri uri;

  /// The code of a callback for this request, or a failure.
  String code(Uri callback, Uri issuer) {
    final parameters = callback.queryParametersAll;
    final text = callback.toString();
    if (text.length > 16384 ||
        callback.hasFragment ||
        text.split('?').first != redirect.toString() ||
        parameters.values.any((values) => values.length != 1) ||
        parameters['state']?.single != state ||
        (parameters.containsKey('iss') &&
            parameters['iss']!.single != issuer.toString())) {
      throw const SyncOidcFailure(SyncOidcFailureKind.invalid);
    }
    if (parameters.containsKey('error')) {
      throw const SyncOidcFailure(SyncOidcFailureKind.refused);
    }
    final code = parameters['code']?.single;
    if (code == null || code.isEmpty || code.length > 4096) {
      throw const SyncOidcFailure(SyncOidcFailureKind.invalid);
    }
    return code;
  }
}
