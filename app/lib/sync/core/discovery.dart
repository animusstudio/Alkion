// Flutter-free: dart: libraries only.

import 'dart:io' show InternetAddress;

import 'json_fields.dart';
import 'server_address.dart';
import 'server_identity.dart';
import 'transport.dart';

/// The protocol versions this app speaks (sync protocol section 2).
const supportedSyncVersions = {1};

enum DiscoveryFailureKind {
  /// No answer: offline, timed out, or the transport was closed.
  unreachable,

  /// The server answered 429 or 5xx: try again later.
  unavailable,

  /// Any other answer: a redirect, another status, or a document that is
  /// missing, oversized or invalid. "This is not an Alkion server."
  notAlkionServer,

  /// A valid document that names no version this app speaks.
  unsupportedVersion,
}

/// Nothing is stored or changed when discovery fails (protocol section 3).
final class DiscoveryFailure implements Exception {
  const DiscoveryFailure(this.kind);
  final DiscoveryFailureKind kind;

  @override
  String toString() => 'Sync discovery failure: ${kind.name}';
}

final class StepsSignIn {
  const StepsSignIn({
    required this.challengeEndpoint,
    required this.tokenEndpoint,
    required this.clientId,
    required this.scopes,
  });

  /// Both under the server address, so they share its origin.
  final Uri challengeEndpoint;
  final Uri tokenEndpoint;
  final String clientId;
  final List<String> scopes;
}

/// A sign-in at an OpenID Connect issuer: `oidc` (sync protocol section 4.3),
/// or `oidc_code` (section 4.6) when [exchange] is set.
final class OidcSignIn {
  const OidcSignIn({
    required this.issuer,
    required this.clientId,
    required this.scopes,
  }) : exchange = null;

  /// `oidc_code` asks for exactly `openid`, whatever the server says.
  const OidcSignIn.code({
    required this.issuer,
    required this.clientId,
    required OidcCodeExchange this.exchange,
  }) : scopes = const ['openid'];

  final Uri issuer;
  final String clientId;
  final List<String> scopes;

  /// Where an `oidc_code` server takes the code; null for `oidc`.
  final OidcCodeExchange? exchange;
}

/// The sync server's own endpoints for `oidc_code`, both under [server].
final class OidcCodeExchange {
  const OidcCodeExchange({
    required this.server,
    required this.tokenEndpoint,
    this.revocationEndpoint,
  });

  /// The address the user typed: the sign-in is bound to it.
  final ServerAddress server;
  final Uri tokenEndpoint;
  final Uri? revocationEndpoint;
}

/// A server's well-known document, checked against `discovery.schema.json`.
final class Discovery {
  const Discovery({
    required this.identity,
    required this.serverName,
    required this.version,
    required this.apiBase,
    required this.methods,
    this.steps,
    this.oidc,
  });

  static const maxBytes = 64 * 1024;
  static const timeout = Duration(seconds: 15);

  final ServerIdentity identity;
  final String serverName;

  /// The highest version both sides speak.
  final int version;

  /// The server address plus that version's API path prefix.
  final Uri apiBase;

  /// As the server lists them, including methods a later version adds.
  final List<String> methods;
  final StepsSignIn? steps;

  /// The one browser sign-in this app uses here: `oidc_code` when the server
  /// lists it and it may be used at this address, else `oidc`.
  final OidcSignIn? oidc;

  ServerAddress get address => identity.address;

  /// Reads `<address>/.well-known/alkion-sync` through [transport].
  static Future<Discovery> fetch(SyncTransport transport) async {
    final SyncHttpResponse response;
    try {
      response = await transport.get(
        transport.server.discoveryUri,
        maxResponseBytes: maxBytes,
        timeout: timeout,
      );
    } on SyncHttpFailure catch (failure) {
      throw DiscoveryFailure(
        failure.kind == SyncHttpFailureKind.responseTooLarge
            ? DiscoveryFailureKind.notAlkionServer
            : DiscoveryFailureKind.unreachable,
      );
    }
    final status = response.statusCode;
    if (status == 429 || (status >= 500 && status <= 599)) {
      throw const DiscoveryFailure(DiscoveryFailureKind.unavailable);
    }
    if (status != 200) {
      throw const DiscoveryFailure(DiscoveryFailureKind.notAlkionServer);
    }
    return parse(transport.server, response.body);
  }

  static Discovery parse(ServerAddress address, List<int> bytes) {
    final Discovery discovery;
    try {
      discovery = _parse(address, decodeSyncObject(bytes));
    } on FormatException {
      throw const DiscoveryFailure(DiscoveryFailureKind.notAlkionServer);
    } on ArgumentError {
      throw const DiscoveryFailure(DiscoveryFailureKind.notAlkionServer);
    }
    return discovery;
  }

  static Discovery _parse(ServerAddress address, Map<String, Object?> json) {
    if (json['protocol'] != 'alkion-sync' || json.containsKey('epoch')) {
      throw const FormatException('Not an Alkion sync discovery document');
    }
    final versions = jsonList(json, 'versions', minLength: 1);
    if (versions.any((v) => v is! int || v < 1) ||
        versions.toSet().length != versions.length) {
      throw const FormatException('Invalid versions');
    }
    final api = jsonObject(json['api']);
    if (api.isEmpty ||
        api.entries.any(
          (e) =>
              !RegExp(r'^[1-9][0-9]*$').hasMatch(e.key) ||
              e.value is! String ||
              !ServerAddress.isRelativePath(e.value! as String),
        )) {
      throw const FormatException('Invalid api');
    }
    final server = jsonObject(json['server']);
    final identity = ServerIdentity(
      address,
      jsonString(server, 'id', maxLength: 128),
    );
    final name = jsonString(server, 'name', maxLength: 200);

    final signIn = jsonObject(json['sign_in']);
    final methods = _strings(signIn, 'methods', minLength: 1);
    if (methods.toSet().length != methods.length ||
        (methods.contains('none') && methods.length != 1) ||
        (methods.contains('steps') && !signIn.containsKey('steps')) ||
        (methods.contains('oidc') && !signIn.containsKey('oidc'))) {
      throw const FormatException('Invalid sign-in methods');
    }
    StepsSignIn? steps;
    if (signIn.containsKey('steps')) {
      final object = jsonObject(signIn['steps']);
      steps = StepsSignIn(
        challengeEndpoint: _endpoint(address, object, 'challenge_endpoint'),
        tokenEndpoint: _endpoint(address, object, 'token_endpoint'),
        clientId: jsonString(object, 'client_id', maxLength: 256),
        scopes: object.containsKey('scopes')
            ? _scopes(object, minLength: 0)
            : const [],
      );
    }
    OidcSignIn? oidc;
    if (signIn.containsKey('oidc')) {
      final object = jsonObject(signIn['oidc']);
      oidc = OidcSignIn(
        issuer: _issuer(address, object),
        clientId: jsonString(object, 'client_id', maxLength: 256),
        scopes: _scopes(object, minLength: 1),
      );
    }
    // Over plain HTTP to another machine `oidc_code` is a method this app
    // does not know, so its object is not read either.
    if (!address.plainHttp || _onThisDevice(address)) {
      final listed = methods.contains('oidc_code');
      if (listed && !signIn.containsKey('oidc_code')) {
        throw const FormatException('Invalid sign-in methods');
      }
      if (signIn.containsKey('oidc_code')) {
        final object = jsonObject(signIn['oidc_code']);
        final code = OidcSignIn.code(
          issuer: _issuer(address, object),
          clientId: jsonString(object, 'client_id', maxLength: 256),
          exchange: OidcCodeExchange(
            server: address,
            tokenEndpoint: _endpoint(address, object, 'token_endpoint'),
            revocationEndpoint: object.containsKey('revocation_endpoint')
                ? _endpoint(address, object, 'revocation_endpoint')
                : null,
          ),
        );
        if (listed) oidc = code;
      }
    }

    final common = versions.cast<int>().where(supportedSyncVersions.contains);
    if (common.isEmpty) {
      throw const DiscoveryFailure(DiscoveryFailureKind.unsupportedVersion);
    }
    final version = common.reduce((a, b) => a > b ? a : b);
    final prefix = api['$version'];
    if (prefix is! String) throw const FormatException('No API prefix');
    return Discovery(
      identity: identity,
      serverName: name,
      version: version,
      apiBase: address.resolve(prefix),
      methods: List.unmodifiable(methods),
      steps: steps,
      oidc: oidc,
    );
  }

  /// `localhost` or a loopback IP address: no network is crossed.
  static bool _onThisDevice(ServerAddress address) {
    final host = Uri.parse(address.origin).host;
    return host == 'localhost' ||
        (InternetAddress.tryParse(host)?.isLoopback ?? false);
  }

  static Uri _issuer(ServerAddress address, Map<String, Object?> object) {
    final text = jsonString(object, 'issuer', maxLength: 2048);
    final issuer = Uri.tryParse(text);
    if (issuer == null ||
        issuer.toString() != text ||
        !(issuer.isScheme('http') || issuer.isScheme('https')) ||
        issuer.host.isEmpty ||
        issuer.userInfo.isNotEmpty ||
        issuer.hasQuery ||
        issuer.hasFragment ||
        // No downgrade: an HTTPS server cannot name a plain-HTTP issuer.
        (!address.plainHttp && issuer.isScheme('http'))) {
      throw const FormatException('Invalid issuer');
    }
    return issuer;
  }

  static List<String> _strings(
    Map<String, Object?> object,
    String name, {
    required int minLength,
  }) {
    final list = jsonList(object, name, minLength: minLength);
    if (list.any((item) => item is! String || item.isEmpty)) {
      throw FormatException('Invalid member $name');
    }
    return List.unmodifiable(list.cast<String>());
  }

  /// An OAuth scope token has no space or control character (RFC 6749 3.3).
  static List<String> _scopes(
    Map<String, Object?> object, {
    required int minLength,
  }) {
    final scopes = _strings(object, 'scopes', minLength: minLength);
    if (scopes.any((s) => s.codeUnits.any((c) => c <= 32 || c >= 127))) {
      throw const FormatException('Invalid scope');
    }
    return scopes;
  }

  static Uri _endpoint(
    ServerAddress address,
    Map<String, Object?> object,
    String name,
  ) {
    final path = jsonString(object, name, minLength: 0, maxLength: 512);
    if (!ServerAddress.isRelativePath(path)) {
      throw FormatException('Invalid member $name');
    }
    return address.resolve(path);
  }
}
