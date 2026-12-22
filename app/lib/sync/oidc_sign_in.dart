import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:oidc/oidc.dart';

import '../animus/adapters/auth_browser.dart';
import '../animus/adapters/browser_port.dart';
import '../animus/adapters/composite_browser.dart';
import '../animus/adapters/native_sign_in.dart';
import '../animus/adapters/sign_in_presenter.dart';
import '../animus/config.dart' show AnimusPlatform;
import '../identity/alkion_identity.dart';
import 'core/discovery.dart';
import 'core/json_fields.dart';
import 'core/server_address.dart';
import 'core/tokens.dart';
import 'core/transport.dart';

/// `oidc` sign-in (sync protocol section 4.3): the authorization code flow with
/// PKCE S256 against the issuer, client and scopes from discovery, with the
/// app's published redirect addresses. The existing in-app screens for one
/// provider run first when the UI registered them; anything they cannot show
/// falls back to the system browser.
///
/// Every request goes through a [SyncTransport] bound to the origin it is for
/// (the issuer's metadata, then its token endpoint), which follows no redirect.
/// The account is the server's session, so the ID token is not used.
final class OidcSyncSignIn implements SyncOidcPort {
  OidcSyncSignIn({
    AnimusBrowserPort Function(Uri issuer)? browserFor,
    Future<Uri> Function()? redirectUri,
    SyncTransport Function(ServerAddress origin)? transportFor,
    AnimusSignInPresenter? Function()? presenter,
    DateTime Function()? now,
  }) : _browserFor = browserFor,
       _redirectUri = redirectUri ?? publishedRedirectUri,
       _transportFor = transportFor ?? SyncTransport.new,
       _presenter = presenter ?? (() => animusSignInPresenters.current),
       _now = now ?? DateTime.now;

  final AnimusBrowserPort Function(Uri issuer)? _browserFor;
  final Future<Uri> Function() _redirectUri;
  final SyncTransport Function(ServerAddress origin) _transportFor;
  final AnimusSignInPresenter? Function() _presenter;
  final DateTime Function() _now;
  AnimusBrowserPort? _browser;
  final _transports = <SyncTransport>{};
  int _epoch = 0;

  /// Sync protocol section 4.3: the release and development Android builds
  /// have their own scheme; Linux uses an RFC 8252 loopback port.
  static Future<Uri> publishedRedirectUri() async {
    if (Platform.isAndroid) {
      return Uri.parse('${AlkionIdentity.applicationId}:/oauth2redirect');
    }
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return Uri.parse('http://127.0.0.1:$port/callback');
  }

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
    final metadata = await _metadata(oidc.issuer);
    if (!current()) return null;
    final redirect = await _redirectUri();
    if (!current()) return null;
    final custom = _browserFor;
    final presenter = _presenter;
    final native = custom == null
        ? NativeAnimusSignIn(issuer: oidc.issuer, presenter: presenter)
        : null;
    final browser = _browser =
        custom?.call(oidc.issuer) ??
        CompositeAnimusBrowser(
          browser: SystemAnimusBrowser(
            platform: Platform.isAndroid
                ? AnimusPlatform.android
                : AnimusPlatform.linux,
          ),
          native: native!,
        );
    try {
      var inApp = native?.available ?? false;
      var attempt = _Attempt(oidc, metadata.authorization, redirect);
      Uri? callback;
      try {
        callback = await _authorize(browser, attempt, native: true);
      } on AnimusSignInUnsupported {
        // The in-app screens cannot show this provider: the system browser,
        // with a fresh request.
        if (!current()) return null;
        inApp = false;
        attempt = _Attempt(oidc, metadata.authorization, redirect);
        callback = await _authorize(browser, attempt, native: false);
      }
      if (!current() || callback == null) return null;
      final code = attempt.code(callback, oidc.issuer);
      final tokens = await _withTransport(
        metadata.token,
        (transport) => requestSyncTokens(
          transport,
          endpoint: metadata.token,
          form: {
            'grant_type': 'authorization_code',
            'code': code,
            'redirect_uri': redirect.toString(),
            'client_id': oidc.clientId,
            'code_verifier': attempt.pkce.codeVerifier,
          },
          method: SyncSignInMethod.oidc,
          clientId: oidc.clientId,
          now: _now,
        ),
      );
      if (!current()) return null;
      if (inApp) {
        try {
          presenter()?.succeeded();
        } on Object {
          // Display only.
        }
      }
      return tokens;
    } on SyncTokenFailure catch (failure) {
      if (!current()) return null;
      throw SyncOidcFailure(switch (failure.kind) {
        SyncTokenFailureKind.unreachable ||
        SyncTokenFailureKind.retryLater => SyncOidcFailureKind.unreachable,
        SyncTokenFailureKind.rejected => SyncOidcFailureKind.refused,
        SyncTokenFailureKind.invalid => SyncOidcFailureKind.invalid,
      });
    } finally {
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
  Future<({Uri authorization, Uri token})> _metadata(Uri issuer) async {
    final uri = OidcUtils.getOpenIdConfigWellKnownUri(issuer);
    final SyncHttpResponse response;
    try {
      response = await _withTransport(
        uri,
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
      final token = metadata.tokenEndpoint;
      final methods = metadata.codeChallengeMethodsSupported;
      if (json['issuer'] != issuer.toString() ||
          authorization == null ||
          token == null ||
          !_endpoint(authorization, issuer) ||
          !_endpoint(token, issuer) ||
          token.hasQuery ||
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
    Uri uri,
    Future<T> Function(SyncTransport) call,
  ) async {
    final transport = _transportFor(ServerAddress.parse(uri.origin));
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
    final browser = _browser;
    _browser = null;
    for (final transport in _transports.toList()) {
      await transport.close();
    }
    if (browser != null) await browser.cancel();
  }
}

/// One authorization request: its PKCE pair, state and exact callback.
final class _Attempt {
  _Attempt(OidcSignIn oidc, Uri endpoint, this.redirect)
    : pkce = OidcPkcePair.generate(),
      state = base64Url
          .encode(List.generate(32, (_) => Random.secure().nextInt(256)))
          .replaceAll('=', '') {
    uri = OidcAuthorizeRequest(
      responseType: const ['code'],
      clientId: oidc.clientId,
      redirectUri: redirect,
      scope: oidc.scopes,
      codeChallenge: pkce.codeChallenge,
      codeChallengeMethod: 'S256',
      state: state,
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
