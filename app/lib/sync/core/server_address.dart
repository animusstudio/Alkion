// Flutter-free: dart: libraries only.

/// Why a typed server address was refused. The UI turns each into its copy.
enum ServerAddressError {
  empty,
  malformed,
  scheme,
  userInfo,
  queryOrFragment,
  path,
}

final class ServerAddressException implements Exception {
  const ServerAddressException(this.error);
  final ServerAddressError error;

  @override
  String toString() => 'Invalid server address: ${error.name}';
}

/// A server address in its one canonical form (sync protocol sections 1 and
/// 3): lowercase scheme and host, no default port, no trailing slash.
/// Discovery and the API base are appended to it, so every call it makes has
/// its origin.
final class ServerAddress {
  ServerAddress._(this.origin, this.basePath);

  static const maxLength = 2048;
  static final _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*://');
  static final _host = RegExp(r'^[a-z0-9_-]+(?:\.[a-z0-9_-]+)*$');
  static final _path = RegExp(r'^(?:/[A-Za-z0-9._~-]+)*/?$');
  static final _dotSegment = RegExp(r'(^|/)\.\.?(/|$)');
  static final _relativePath = RegExp(r'^/?(?!/)[A-Za-z0-9._~/-]*$');

  /// `scheme://host[:port]`, never with a path.
  final String origin;

  /// Empty, or the path the user typed without its trailing slash.
  final String basePath;

  /// Normalizes what the user typed. With no scheme, `https://` is assumed.
  factory ServerAddress.parse(String typed) {
    final text = typed.trim();
    if (text.isEmpty) {
      throw const ServerAddressException(ServerAddressError.empty);
    }
    if (text.length > maxLength ||
        text.codeUnits.any((c) => c <= 32 || c == 127) ||
        text.contains('\\')) {
      throw const ServerAddressException(ServerAddressError.malformed);
    }
    final full = _scheme.hasMatch(text) ? text : 'https://$text';
    final uri = Uri.tryParse(full);
    if (uri == null) {
      throw const ServerAddressException(ServerAddressError.malformed);
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw const ServerAddressException(ServerAddressError.scheme);
    }
    if (!uri.hasAuthority || uri.host.isEmpty) {
      throw const ServerAddressException(ServerAddressError.malformed);
    }
    if (uri.userInfo.isNotEmpty) {
      throw const ServerAddressException(ServerAddressError.userInfo);
    }
    if (uri.hasQuery || uri.hasFragment) {
      throw const ServerAddressException(ServerAddressError.queryOrFragment);
    }
    final host = uri.host.toLowerCase();
    // An IPv6 literal (with a colon) was already checked by Uri.
    if ((!host.contains(':') && !_host.hasMatch(host)) ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      throw const ServerAddressException(ServerAddressError.malformed);
    }
    // The raw text, before Uri removes dot segments or decodes escapes.
    final authorityStart = full.indexOf('://') + 3;
    final pathStart = full.indexOf('/', authorityStart);
    final path = pathStart < 0 ? '' : full.substring(pathStart);
    if (full
        .substring(authorityStart, pathStart < 0 ? full.length : pathStart)
        .contains('%')) {
      throw const ServerAddressException(ServerAddressError.malformed);
    }
    if (!_path.hasMatch(path) || _dotSegment.hasMatch(path)) {
      throw const ServerAddressException(ServerAddressError.path);
    }
    final origin = Uri(
      scheme: uri.scheme,
      host: host,
      port: uri.hasPort ? uri.port : null,
    ).toString();
    return ServerAddress._(
      origin,
      path.endsWith('/') ? path.substring(0, path.length - 1) : path,
    );
  }

  /// Plain HTTP is allowed (plan D7); the UI warns once per server.
  bool get plainHttp => origin.startsWith('http://');

  Uri get discoveryUri => Uri.parse('$this/.well-known/alkion-sync');

  /// A path from discovery, under this address (protocol section 1): a leading
  /// slash does not make it absolute; no scheme, host, query or dot segment.
  static bool isRelativePath(String value) =>
      value.length <= 512 &&
      _relativePath.hasMatch(value) &&
      !_dotSegment.hasMatch(value);

  /// Appends a path that [isRelativePath] accepted. One leading and one
  /// trailing slash are dropped, so `a/` gives `.../a` and `a//` `.../a/`.
  Uri resolve(String relativePath) {
    if (!isRelativePath(relativePath)) {
      throw ArgumentError('Not a relative path');
    }
    var path = relativePath.startsWith('/')
        ? relativePath.substring(1)
        : relativePath;
    if (path.endsWith('/')) path = path.substring(0, path.length - 1);
    return Uri.parse(path.isEmpty ? '$this' : '$this/$path');
  }

  bool sameOrigin(Uri uri) =>
      (uri.isScheme('http') || uri.isScheme('https')) &&
      uri.host.isNotEmpty &&
      uri.origin == Uri.parse(origin).origin;

  @override
  bool operator ==(Object other) =>
      other is ServerAddress && other.toString() == toString();

  @override
  int get hashCode => toString().hashCode;

  @override
  String toString() => '$origin$basePath';
}
