import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../sync/signin/platform.dart';

export '../sync/signin/platform.dart';

const _debugBuild =
    !bool.fromEnvironment('dart.vm.product') &&
    !bool.fromEnvironment('dart.vm.profile');

/// Contains a field name only: configuration values never enter diagnostics.
final class AnimusConfigException implements Exception {
  const AnimusConfigException(this.field);
  final String field;

  @override
  String toString() => 'Invalid Animus configuration: $field';
}

bool isCanonicalAnimusUuid(String value) => RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
).hasMatch(value);

/// Setup inputs only. Parsing never constructs an auth client or performs I/O.
final class AnimusConfig {
  const AnimusConfig._({
    required this.platform,
    required this.apiOrigin,
    required this.issuer,
    required this.clientId,
    required this.redirectUri,
    required this.dataSpaceId,
    required this.readAdmission,
    required this.probeRecordId,
    required this.allowLoopbackHttp,
    required this.allowPrivateHttp,
    required this.enrollmentFlow,
  });

  final AnimusPlatform platform;
  final Uri apiOrigin;
  final Uri issuer;
  final String clientId;
  final Uri redirectUri;
  final String dataSpaceId;
  final String readAdmission;
  final String probeRecordId;
  final bool allowLoopbackHttp;
  final bool allowPrivateHttp;

  /// Reviewed Authentik enrollment flow slug, never an arbitrary redirect URL.
  final String? enrollmentFlow;
  bool get supportsAccountCreation => enrollmentFlow != null;

  /// Null means disabled. Partial/invalid opted-in setup fails closed.
  static AnimusConfig? fromEnvironment(
    Map<String, String> values, {
    required AnimusPlatform platform,
    bool isDebugBuild = _debugBuild,
  }) {
    const prefix = 'ALKION_ANIMUS_';
    final enabled = values['${prefix}ENABLED'] ?? '';
    if (enabled.isEmpty || enabled == 'false') return null;
    if (enabled != 'true') throw const AnimusConfigException('ENABLED');
    String requiredValue(String name) {
      final value = values['$prefix$name'];
      if (value == null ||
          value.isEmpty ||
          value.length > 2048 ||
          value.trim() != value ||
          value.codeUnits.any((c) => c <= 32 || c == 127)) {
        throw AnimusConfigException(name);
      }
      return value;
    }

    final loopbackFlag = values['${prefix}ALLOW_LOOPBACK_HTTP'] ?? 'false';
    if (loopbackFlag != 'true' && loopbackFlag != 'false') {
      throw const AnimusConfigException('ALLOW_LOOPBACK_HTTP');
    }
    final loopback = loopbackFlag == 'true';
    final privateFlag = values['${prefix}ALLOW_PRIVATE_HTTP'] ?? 'false';
    if (privateFlag != 'true' && privateFlag != 'false') {
      throw const AnimusConfigException('ALLOW_PRIVATE_HTTP');
    }
    final privateHttp = privateFlag == 'true';
    if (privateHttp && (!isDebugBuild || loopback)) {
      throw const AnimusConfigException('ALLOW_PRIVATE_HTTP');
    }
    Uri endpoint(String name, {required bool originOnly}) {
      final text = requiredValue(name);
      final uri = Uri.tryParse(text);
      if (uri == null ||
          uri.toString() != text ||
          !uri.hasAuthority ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          uri.port < 1 ||
          uri.port > 65535 ||
          text.contains('\\') ||
          (uri.scheme != 'https' &&
              !(loopback && uri.scheme == 'http' && _isLoopback(uri)) &&
              !(privateHttp && uri.scheme == 'http')) ||
          (originOnly && uri.path.isNotEmpty && uri.path != '/') ||
          uri.pathSegments.any((p) => p == '.' || p == '..')) {
        throw AnimusConfigException(name);
      }
      return uri;
    }

    String uuid(String name) {
      final value = requiredValue(name);
      if (!isCanonicalAnimusUuid(value)) throw AnimusConfigException(name);
      return value;
    }

    final api = endpoint('API_ORIGIN', originOnly: true);
    final issuer = endpoint('ISSUER', originOnly: false);
    if (privateHttp &&
        (api.scheme != 'http' ||
            issuer.scheme != 'http' ||
            !RegExp(r'^[a-z0-9]+(?:[.-][a-z0-9-]+)*$').hasMatch(api.host) ||
            !RegExp(r'^[a-z0-9]+(?:[.-][a-z0-9-]+)*$').hasMatch(issuer.host) ||
            !RegExp(
              r'^/application/o/[A-Za-z0-9_-]+/$',
            ).hasMatch(issuer.path) ||
            issuer.path.contains('%'))) {
      throw const AnimusConfigException('ALLOW_PRIVATE_HTTP');
    }
    final enrollment = values['${prefix}ENROLLMENT_FLOW'] ?? '';
    if (enrollment.isNotEmpty &&
        !RegExp(r'^[a-z0-9][a-z0-9-]{0,62}$').hasMatch(enrollment)) {
      throw const AnimusConfigException('ENROLLMENT_FLOW');
    }
    if (privateHttp && enrollment.isNotEmpty) {
      throw const AnimusConfigException('ENROLLMENT_FLOW');
    }
    final client = requiredValue('CLIENT_ID');
    if (client.length > 256) throw const AnimusConfigException('CLIENT_ID');
    final redirectText = requiredValue('REDIRECT_URI');
    final redirect = Uri.tryParse(redirectText);
    if (redirect == null ||
        redirect.toString() != redirectText ||
        redirect.userInfo.isNotEmpty ||
        redirect.hasQuery ||
        redirect.hasFragment ||
        redirectText.contains('\\')) {
      throw const AnimusConfigException('REDIRECT_URI');
    }
    switch (platform) {
      case AnimusPlatform.android:
        if (!const {
              'dev.animusstudio.alkion',
              'dev.animusstudio.alkion.dev',
            }.contains(redirect.scheme) ||
            redirect.hasAuthority ||
            redirect.hasPort ||
            redirect.path != '/oauth2redirect' ||
            (privateHttp && redirect.scheme != 'dev.animusstudio.alkion.dev')) {
          throw const AnimusConfigException('REDIRECT_URI');
        }
      case AnimusPlatform.linux:
        // RFC 8252 native loopback callback; distinct from API/issuer HTTP opt-in.
        if (redirect.scheme != 'http' ||
            redirect.host != '127.0.0.1' ||
            !redirect.hasPort ||
            redirect.port < 1024 ||
            redirect.port > 65535 ||
            !const {'/callback', '/oauth2redirect'}.contains(redirect.path)) {
          throw const AnimusConfigException('REDIRECT_URI');
        }
    }
    return AnimusConfig._(
      platform: platform,
      apiOrigin: api.replace(path: ''),
      issuer: issuer,
      clientId: client,
      redirectUri: redirect,
      dataSpaceId: uuid('DATA_SPACE_ID'),
      readAdmission: uuid('READ_ADMISSION'),
      probeRecordId: uuid('PROBE_RECORD_ID'),
      allowLoopbackHttp: loopback,
      allowPrivateHttp: privateHttp,
      enrollmentFlow: enrollment.isEmpty ? null : enrollment,
    );
  }

  static AnimusConfig? fromCompileTime({required AnimusPlatform platform}) =>
      fromEnvironment(const {
        'ALKION_ANIMUS_ENABLED': String.fromEnvironment(
          'ALKION_ANIMUS_ENABLED',
        ),
        'ALKION_ANIMUS_API_ORIGIN': String.fromEnvironment(
          'ALKION_ANIMUS_API_ORIGIN',
        ),
        'ALKION_ANIMUS_ISSUER': String.fromEnvironment('ALKION_ANIMUS_ISSUER'),
        'ALKION_ANIMUS_CLIENT_ID': String.fromEnvironment(
          'ALKION_ANIMUS_CLIENT_ID',
        ),
        'ALKION_ANIMUS_REDIRECT_URI': String.fromEnvironment(
          'ALKION_ANIMUS_REDIRECT_URI',
        ),
        'ALKION_ANIMUS_DATA_SPACE_ID': String.fromEnvironment(
          'ALKION_ANIMUS_DATA_SPACE_ID',
        ),
        'ALKION_ANIMUS_READ_ADMISSION': String.fromEnvironment(
          'ALKION_ANIMUS_READ_ADMISSION',
        ),
        'ALKION_ANIMUS_PROBE_RECORD_ID': String.fromEnvironment(
          'ALKION_ANIMUS_PROBE_RECORD_ID',
        ),
        'ALKION_ANIMUS_ALLOW_LOOPBACK_HTTP': String.fromEnvironment(
          'ALKION_ANIMUS_ALLOW_LOOPBACK_HTTP',
          defaultValue: 'false',
        ),
        'ALKION_ANIMUS_ALLOW_PRIVATE_HTTP': String.fromEnvironment(
          'ALKION_ANIMUS_ALLOW_PRIVATE_HTTP',
          defaultValue: 'false',
        ),
        'ALKION_ANIMUS_ENROLLMENT_FLOW': String.fromEnvironment(
          'ALKION_ANIMUS_ENROLLMENT_FLOW',
        ),
      }, platform: platform);

  Uri get definitionUri => apiOrigin.replace(
    pathSegments: [
      'v1',
      'data-spaces',
      dataSpaceId,
      'training',
      'definitions',
      probeRecordId,
    ],
  );

  /// Hashing names a namespace; it is neither encryption nor token validation.
  String get fingerprint => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            platform.name,
            apiOrigin.toString(),
            issuer.toString(),
            clientId,
            redirectUri.toString(),
            dataSpaceId,
            readAdmission,
            probeRecordId,
            allowLoopbackHttp,
            if (allowPrivateHttp) 'private-lan-http-v1',
            if (enrollmentFlow != null) enrollmentFlow,
          ]),
        ),
      )
      .toString();

  @override
  String toString() => 'AnimusConfig';
}

bool _isLoopback(Uri uri) => uri.host == '127.0.0.1' || uri.host == '::1';
