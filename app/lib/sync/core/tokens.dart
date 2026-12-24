// Flutter-free: dart: libraries and package:crypto only.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'discovery.dart';
import 'json_fields.dart';
import 'server_address.dart';
import 'transport.dart';

/// The sign-in methods this app knows (sync protocol section 4). The names are
/// the protocol's own: discovery is matched against them, and the connection
/// record and the secret store keep them.
enum SyncSignInMethod {
  none,
  steps,
  oidc,
  // ignore: constant_identifier_names
  oidc_code;

  /// `oidc` tokens come from the issuer. Every other method's are the server's
  /// own, and its codes and tokens go only to the server's own origin.
  bool get tokensFromServer => this != oidc;
}

extension OidcSignInMethod on OidcSignIn {
  SyncSignInMethod get method =>
      exchange == null ? SyncSignInMethod.oidc : SyncSignInMethod.oidc_code;
}

/// Binds an `oidc_code` sign-in to the one server it is for (sync protocol
/// section 4.6). The issuer returns it signed, in the ID token, and the server
/// computes it again from its own address: a code the app asked for at one
/// server is refused at every other. It says nothing about a code that a
/// dishonest login asked for with a nonce of its own (section 4.7).
String oidcCodeNonce(ServerAddress server, String codeVerifier) => base64Url
    .encode(
      sha256
          .convert(
            utf8.encode('alkion-sync-oidc-code/1\n$server\n$codeVerifier'),
          )
          .bytes,
    )
    .replaceAll('=', '');

enum SyncTokenFailureKind {
  /// The endpoint refused the code or the refresh token (an OAuth error such
  /// as `invalid_grant`): sign in again.
  rejected,

  /// No answer: offline, timed out, or the transport was closed.
  unreachable,

  /// 429 or 5xx: try again later.
  retryLater,

  /// A redirect, another status, or a token response that is invalid.
  invalid,
}

final class SyncTokenFailure implements Exception {
  const SyncTokenFailure(this.kind, {this.refusal});
  final SyncTokenFailureKind kind;

  /// The `error` code of a 403 answer. At an `oidc_code` exchange it can say
  /// that the account may not be used here (sync protocol section 4.6).
  final String? refusal;

  @override
  String toString() => 'Sync token failure: ${kind.name}';
}

/// What a `steps`, `oidc` or `oidc_code` sign-in ends with (sync protocol section 4.4).
/// Held in memory until sign-in succeeds, then only in the secret store
/// (plan D4, D6). [toString] never shows a token.
final class SyncTokens {
  SyncTokens({
    required this.method,
    required this.accessToken,
    required this.tokenEndpoint,
    required this.clientId,
    this.refreshToken,
    this.expiresAt,
    this.revocationEndpoint,
  }) {
    if (method == SyncSignInMethod.none ||
        !_isToken(accessToken) ||
        (refreshToken != null && !_isToken(refreshToken!)) ||
        clientId.isEmpty ||
        clientId.length > 256 ||
        !_isEndpoint(tokenEndpoint) ||
        (revocationEndpoint != null && !_isEndpoint(revocationEndpoint!))) {
      throw ArgumentError('Invalid sync tokens');
    }
  }

  static const maxTokenLength = 8192;

  final SyncSignInMethod method;
  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;

  /// Where [refreshToken] may go to be renewed: the server's own token endpoint
  /// (`steps`, `oidc_code`), or the one the issuer's metadata named at sign-in
  /// (`oidc`; sync protocol section 4.5).
  final Uri tokenEndpoint;

  /// Where an `oidc_code` server is told that this sign-in ended.
  final Uri? revocationEndpoint;
  final String clientId;

  bool expired(DateTime now) => expiresAt != null && !expiresAt!.isAfter(now);

  static bool _isEndpoint(Uri uri) =>
      (uri.isScheme('http') || uri.isScheme('https')) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;

  /// Sendable as a bearer header value by [SyncTransport].
  static bool _isToken(String value) =>
      value.isNotEmpty &&
      value.length <= maxTokenLength &&
      value.codeUnits.every((c) => c > 32 && c < 127);

  /// The one value kept in the secret store.
  String toSecret() => jsonEncode({
    'format': 'alkion-sync-tokens/1',
    'method': method.name,
    'access_token': accessToken,
    'refresh_token': ?refreshToken,
    'expires_at': ?expiresAt?.toUtc().toIso8601String(),
    'token_endpoint': tokenEndpoint.toString(),
    'revocation_endpoint': ?revocationEndpoint?.toString(),
    'client_id': clientId,
  });

  /// Null when [secret] is not a value [toSecret] wrote.
  static SyncTokens? fromSecret(String secret) {
    try {
      final json = decodeSyncObject(utf8.encode(secret));
      if (json['format'] != 'alkion-sync-tokens/1') return null;
      final method = SyncSignInMethod.values
          .where((m) => m.name == json['method'])
          .firstOrNull;
      final refresh = json['refresh_token'];
      final expires = json['expires_at'];
      final revocation = json['revocation_endpoint'];
      return SyncTokens(
        method: method ?? SyncSignInMethod.none,
        accessToken: jsonString(json, 'access_token', maxLength: 8192),
        refreshToken: refresh == null
            ? null
            : jsonString(json, 'refresh_token', maxLength: 8192),
        expiresAt: expires == null
            ? null
            : DateTime.parse(jsonString(json, 'expires_at', maxLength: 64)),
        tokenEndpoint: Uri.parse(
          jsonString(json, 'token_endpoint', maxLength: 2048),
        ),
        revocationEndpoint: revocation == null
            ? null
            : Uri.parse(
                jsonString(json, 'revocation_endpoint', maxLength: 2048),
              ),
        clientId: jsonString(json, 'client_id', maxLength: 256),
      );
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  @override
  String toString() => 'SyncTokens(${method.name}, redacted)';
}

/// The OAuth 2.0 token endpoint call of `steps`, `oidc` and `oidc_code` (sync
/// protocol sections 4.2, 4.4 and 4.6), checked against `token-response.schema.json`. The
/// [transport] refuses any other origin and follows no redirect.
Future<SyncTokens> requestSyncTokens(
  SyncTransport transport, {
  required Uri endpoint,
  required Map<String, String> form,
  required SyncSignInMethod method,
  required String clientId,
  Uri? revocationEndpoint,
  String? previousRefreshToken,
  DateTime Function() now = DateTime.now,
}) async {
  final SyncHttpResponse response;
  try {
    response = await transport.post(
      endpoint,
      body: utf8.encode(Uri(queryParameters: form).query),
      contentType: SyncContentType.form,
      maxResponseBytes: 64 * 1024,
      timeout: const Duration(seconds: 20),
    );
  } on SyncHttpFailure catch (failure) {
    throw SyncTokenFailure(switch (failure.kind) {
      SyncHttpFailureKind.offline ||
      SyncHttpFailureKind.timeout ||
      SyncHttpFailureKind.closed => SyncTokenFailureKind.unreachable,
      _ => SyncTokenFailureKind.invalid,
    });
  }
  final status = response.statusCode;
  if (status == 400 || status == 401) {
    throw const SyncTokenFailure(SyncTokenFailureKind.rejected);
  }
  if (status == 429 || (status >= 500 && status <= 599)) {
    throw const SyncTokenFailure(SyncTokenFailureKind.retryLater);
  }
  if (status != 200) {
    throw SyncTokenFailure(
      SyncTokenFailureKind.invalid,
      refusal: status == 403 ? _errorCode(response.body) : null,
    );
  }
  try {
    final json = decodeSyncObject(response.body);
    final type = jsonString(json, 'token_type', maxLength: 6);
    final expiresIn = json['expires_in'];
    final refresh = json['refresh_token'];
    if (type.toLowerCase() != 'bearer' ||
        (expiresIn != null && (expiresIn is! int || expiresIn < 1))) {
      throw const FormatException('Invalid token response');
    }
    return SyncTokens(
      method: method,
      accessToken: jsonString(
        json,
        'access_token',
        maxLength: SyncTokens.maxTokenLength,
      ),
      refreshToken: refresh == null
          ? previousRefreshToken
          : jsonString(
              json,
              'refresh_token',
              maxLength: SyncTokens.maxTokenLength,
            ),
      expiresAt: expiresIn is int
          ? now().toUtc().add(Duration(seconds: expiresIn))
          : null,
      tokenEndpoint: endpoint,
      revocationEndpoint: revocationEndpoint,
      clientId: clientId,
    );
  } on FormatException {
    throw const SyncTokenFailure(SyncTokenFailureKind.invalid);
  } on ArgumentError {
    throw const SyncTokenFailure(SyncTokenFailureKind.invalid);
  }
}

String? _errorCode(List<int> body) {
  try {
    return jsonString(decodeSyncObject(body), 'error', maxLength: 64);
  } on FormatException {
    return null;
  }
}

/// The refresh call for the sync engine (sync protocol section 4.4). The
/// refresh token goes only to [SyncTokens.tokenEndpoint], through a transport
/// bound to that endpoint's origin; nothing refreshes on a timer.
Future<SyncTokens> refreshSyncTokens(
  SyncTokens tokens, {
  SyncTransport Function(ServerAddress origin)? transportFor,
  DateTime Function() now = DateTime.now,
}) async {
  final refresh = tokens.refreshToken;
  if (refresh == null) {
    throw const SyncTokenFailure(SyncTokenFailureKind.rejected);
  }
  final transport = (transportFor ?? SyncTransport.new)(
    ServerAddress.parse(tokens.tokenEndpoint.origin),
  );
  try {
    return await requestSyncTokens(
      transport,
      endpoint: tokens.tokenEndpoint,
      form: {
        'grant_type': 'refresh_token',
        'refresh_token': refresh,
        'client_id': tokens.clientId,
      },
      method: tokens.method,
      clientId: tokens.clientId,
      revocationEndpoint: tokens.revocationEndpoint,
      previousRefreshToken: refresh,
      now: now,
    );
  } finally {
    await transport.close();
  }
}

/// Tells an `oidc_code` [server] that the sign-in of [tokens] ended (sync
/// protocol section 4.6). One try, through a transport bound to that server's
/// origin; whether it arrived changes nothing here, so nothing is thrown.
Future<void> revokeSyncTokens(
  SyncTokens tokens,
  ServerAddress server, {
  SyncTransport Function(ServerAddress server)? transportFor,
}) async {
  final endpoint = tokens.revocationEndpoint, refresh = tokens.refreshToken;
  if (tokens.method != SyncSignInMethod.oidc_code ||
      endpoint == null ||
      refresh == null) {
    return;
  }
  final transport = (transportFor ?? SyncTransport.new)(server);
  try {
    await transport.post(
      endpoint,
      body: utf8.encode(
        Uri(
          queryParameters: {'token': refresh, 'client_id': tokens.clientId},
        ).query,
      ),
      contentType: SyncContentType.form,
      maxResponseBytes: 64 * 1024,
      timeout: const Duration(seconds: 20),
    );
  } on SyncHttpFailure {
    // The user is told nothing: the phone is disconnected either way.
  } finally {
    await transport.close();
  }
}

enum SyncOidcFailureKind {
  refused,
  timedOut,
  unreachable,
  forbidden,
  accountUnavailable,
  invalid,
}

final class SyncOidcFailure implements Exception {
  const SyncOidcFailure(this.kind);
  final SyncOidcFailureKind kind;

  @override
  String toString() => 'Sync OIDC failure: ${kind.name}';
}

/// Browser sign-in at the issuer a server names (sync protocol sections 4.3 and
/// 4.6).
/// Implemented outside the core, where the browser and the `oidc` package
/// live.
abstract interface class SyncOidcPort {
  /// Null when the user cancelled. Throws [SyncOidcFailure] otherwise.
  Future<SyncTokens?> signIn(OidcSignIn oidc);

  /// Drops a running sign-in; its [signIn] returns null.
  Future<void> cancel();
}
