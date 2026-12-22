import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../tool/sync_reference/reference_server.dart';

/// The address of the server under test; unset means the in-process reference.
final String? externalUrl = () {
  final url = Platform.environment['ALKION_SYNC_WIRE_URL'];
  return url == null || url.isEmpty ? null : url.replaceAll(RegExp(r'/+$'), '');
}();

/// Credentials for an external server that asks for the `credentials` step.
final String? wireUser = Platform.environment['ALKION_SYNC_WIRE_USER'];
final String? wirePassword = Platform.environment['ALKION_SYNC_WIRE_PASSWORD'];

/// A bearer token for an external server whose only sign-in method is `oidc`.
/// The suite sends it as is and never prints it.
final String? wireToken = () {
  final token = Platform.environment['ALKION_SYNC_WIRE_TOKEN'];
  return token == null || token.isEmpty ? null : token;
}();

final bool isExternal = externalUrl != null;

const onlyInProcess =
    'Needs the reference server\'s reset hook or policy; '
    'skipped for an external server (ALKION_SYNC_WIRE_URL).';

class Resp {
  Resp(this.status, this.text);
  final int status;
  final String text;
  Object? get json => jsonDecode(text);
  Map<String, Object?> get map => json! as Map<String, Object?>;
  List<Map<String, Object?>> list(String key) =>
      (map[key]! as List).cast<Map<String, Object?>>();
  Map<String, Object?> result(int i) => list('results')[i];
}

final _random = Random.secure();

String uuid() {
  String hex(int n) =>
      List.generate(n, (_) => _random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-8${hex(3)}-${hex(12)}';
}

/// The namespace of derived record IDs (protocol section 6.7).
const _idNamespace = '80d3ed94-d6dc-4f27-b428-340c9672e323';

/// A derived record ID (protocol section 6.7): UUID version 5 over the
/// published namespace and [name] as UTF-8, in 36 lowercase characters. A goal
/// passes `goal:<muscle>`, a catalog exercise
/// `exercise:<catalog namespace>:<variant ID>`.
String derivedId(String name) {
  final namespace = <int>[
    for (var i = 0; i < 32; i += 2)
      int.parse(
        _idNamespace.replaceAll('-', '').substring(i, i + 2),
        radix: 16,
      ),
  ];
  final bytes = sha1
      .convert([...namespace, ...utf8.encode(name)])
      .bytes
      .sublist(0, 16);
  bytes[6] = (bytes[6] & 0x0f) | 0x50;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// A goal: its muscle and the record ID derived from it (section 6.7).
class Goal {
  Goal(this.muscle) : id = derivedId('goal:$muscle');

  /// A goal for a muscle no earlier run used, so a server that keeps its data
  /// between runs still sees a new record.
  factory Goal.fresh() => Goal('wire-suite-$_runTag-${_goalCount++}');

  final String muscle;
  final String id;

  Map<String, Object?> body(int sets) => {
    'format': 'alkion-goal',
    'version': 1,
    'muscle': muscle,
    'target_sets': sets,
  };
}

final _runTag = uuid().substring(0, 8);
var _goalCount = 0;

/// An edit time `minutes` after a fixed point, as `YYYY-MM-DDThh:mm:ss.sssZ`.
String at(int minutes) => DateTime.utc(
  2026,
  3,
  15,
  7,
).add(Duration(minutes: minutes)).toIso8601String();

Map<String, Object?> change(
  String collection,
  String id,
  Map<String, Object?> body, {
  String kind = 'put',
  String? baseVersion,
  String? editedAt,
  String? changeId,
}) => {
  'change_id': changeId ?? uuid(),
  'collection': collection,
  'id': id,
  'base_version': baseVersion,
  'edited_at': editedAt ?? at(0),
  'kind': kind,
  'body': body,
};

/// A client of the wire protocol. It knows nothing about the server but the
/// address.
class WireClient {
  WireClient(this.address);

  final String address;
  final _http = HttpClient();
  String apiPrefix = 'alkion-sync/v1';
  String? token;
  String? epoch;
  late Map<String, Object?> limits;

  Future<Resp> send(
    String method,
    String url, {
    String? body,
    String contentType = 'application/json',
    Map<String, String> headers = const {},
  }) async {
    final req = await _http.openUrl(method, Uri.parse(url));
    headers.forEach(req.headers.set);
    if (body != null) {
      req.headers.set('content-type', contentType);
      req.add(utf8.encode(body));
    }
    final res = await req.close();
    return Resp(res.statusCode, await utf8.decodeStream(res));
  }

  Future<Resp> discovery() => send('GET', '$address/.well-known/alkion-sync');

  /// Reads discovery, signs in when the server asks, reads the session.
  Future<void> open({String? user, String? password}) async {
    final found = (await discovery()).map;
    apiPrefix = ((found['api']! as Map)['1']! as String).replaceAll(
      RegExp(r'^/'),
      '',
    );
    final sign = found['sign_in']! as Map<String, Object?>;
    final methods = sign['methods']! as List;
    if (methods.contains('steps')) {
      token = await signIn(
        found,
        user ?? wireUser ?? 'alkion',
        password ?? wirePassword ?? 'alkion',
      );
    } else if (!methods.contains('none') && wireToken != null) {
      token = wireToken;
    }
    final session = (await this.session()).map;
    epoch = session['epoch']! as String;
    limits = session['limits']! as Map<String, Object?>;
  }

  static String _pkceChallenge(String verifier) => base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');

  Future<Resp> challenge(
    Map<String, Object?> discovery,
    Map<String, String> fields,
  ) {
    final steps = (discovery['sign_in']! as Map)['steps']! as Map;
    return send(
      'POST',
      '$address/${steps['challenge_endpoint']}',
      body: Uri(queryParameters: fields).query,
      contentType: 'application/x-www-form-urlencoded',
    );
  }

  Future<Resp> exchange(
    Map<String, Object?> discovery,
    Map<String, String> fields,
  ) {
    final steps = (discovery['sign_in']! as Map)['steps']! as Map;
    return send(
      'POST',
      '$address/${steps['token_endpoint']}',
      body: Uri(queryParameters: fields).query,
      contentType: 'application/x-www-form-urlencoded',
    );
  }

  /// The `credentials` step, start to access token. Returns null on refusal.
  Future<String?> signIn(
    Map<String, Object?> discovery,
    String user,
    String password,
  ) async {
    const verifier = 'wire-suite-verifier-0123456789-0123456789-abcdefghij';
    final first = await challenge(discovery, {
      'client_id': 'alkion',
      'response_type': 'code',
      'code_challenge': _pkceChallenge(verifier),
      'code_challenge_method': 'S256',
    });
    final session = first.map['auth_session']! as String;
    final second = await challenge(discovery, {
      'response_type': 'code',
      'code_challenge': _pkceChallenge(verifier),
      'code_challenge_method': 'S256',
      'auth_session': session,
      'username': user,
      'password': password,
    });
    final code = second.map['authorization_code'] as String?;
    if (code == null) return null;
    final tokens = await exchange(discovery, {
      'grant_type': 'authorization_code',
      'code': code,
      'client_id': 'alkion',
      'code_verifier': verifier,
    });
    return tokens.map['access_token'] as String?;
  }

  String _url(String path) => '$address/$apiPrefix/$path';

  Map<String, String> _headers({String? epoch, bool sendEpoch = true}) => {
    if (token != null) 'authorization': 'Bearer $token',
    if (sendEpoch) 'alkion-epoch': epoch ?? this.epoch!,
  };

  Future<Resp> session({bool sendToken = true}) => send(
    'GET',
    _url('session'),
    headers: {if (sendToken && token != null) 'authorization': 'Bearer $token'},
  );

  /// `rawBody` replaces the encoded request, to send exact bytes.
  Future<Resp> push(
    List<Map<String, Object?>> changes, {
    String? epoch,
    bool sendEpoch = true,
    String? rawBody,
  }) => send(
    'POST',
    _url('push'),
    body: rawBody ?? jsonEncode({'changes': changes}),
    headers: _headers(epoch: epoch, sendEpoch: sendEpoch),
  );

  Future<Resp> feed({
    String? cursor,
    int? limit,
    String? epoch,
    bool sendEpoch = true,
  }) => send(
    'GET',
    Uri.parse(_url('feed'))
        .replace(
          queryParameters: {
            'cursor': ?cursor,
            if (limit != null) 'limit': '$limit',
          },
        )
        .toString(),
    headers: _headers(epoch: epoch, sendEpoch: sendEpoch),
  );

  Future<Resp> listing(
    String collection, {
    String? page,
    int? limit,
    String? epoch,
    bool sendEpoch = true,
  }) => send(
    'GET',
    Uri.parse(_url('listing'))
        .replace(
          queryParameters: {
            'collection': collection,
            'page': ?page,
            if (limit != null) 'limit': '$limit',
          },
        )
        .toString(),
    headers: _headers(epoch: epoch, sendEpoch: sendEpoch),
  );

  Future<Resp> fetch(
    List<(String, String)> records, {
    String? epoch,
    bool sendEpoch = true,
  }) => send(
    'POST',
    _url('fetch'),
    body: jsonEncode({
      'records': [
        for (final (c, id) in records) {'collection': c, 'id': id},
      ],
    }),
    headers: _headers(epoch: epoch, sendEpoch: sendEpoch),
  );

  /// Reads the whole feed after [cursor] (everything when null), a page of
  /// [limit] at a time. Returns the records and the last cursor.
  Future<(List<Map<String, Object?>>, String)> readFeed({
    String? cursor,
    int limit = 100,
  }) async {
    final records = <Map<String, Object?>>[];
    String? last = cursor;
    for (var more = true; more;) {
      final page = await feed(cursor: last, limit: limit);
      if (page.status != 200) {
        throw StateError('feed ${page.status} ${page.text}');
      }
      records.addAll(page.list('records'));
      last = page.map['cursor']! as String;
      more = page.map['more']! as bool;
    }
    return (records, last!);
  }

  /// The feed's current end, to read only what comes after it.
  Future<String> feedEnd() async => (await readFeed()).$2;

  void close() => _http.close(force: true);
}

/// The server a group runs against: the external one, or a fresh in-process
/// reference server.
class Target {
  Target._(this.address, this.server);

  final String address;
  final ReferenceServer? server;

  bool get external => server == null;

  static Future<Target> start({
    SyncPolicy policy = SyncPolicy.lastArrival,
    bool credentials = false,
    int maxChanges = 100,
    bool local = false,
  }) async {
    final url = externalUrl;
    if (url != null && !local) return Target._(url, null);
    final server = await ReferenceServer.start(
      policy: policy,
      credentials: credentials,
      user: 'sam',
      password: 'correct horse',
      maxChanges: maxChanges,
    );
    return Target._(server.address, server);
  }

  Future<WireClient> client() async {
    final client = WireClient(address);
    await client.open(
      user: server == null ? null : 'sam',
      password: server == null ? null : 'correct horse',
    );
    return client;
  }

  Future<void> stop() async => server?.close();
}
