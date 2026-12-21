import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'canonical_json.dart';
import 'merge.dart';

/// How the server settles two changes to one record.
enum SyncPolicy {
  /// Whatever arrives last is stored.
  lastArrival,

  /// Changes to different parts are both kept; for one part the later edit
  /// time wins; a delete beats an edit.
  merge,
}

const syncCollections = {
  'exercises',
  'splits',
  'workouts',
  'bodyweight',
  'goals',
  'settings',
};

/// The smallest server for the Alkion sync protocol, version 1. A test and
/// example tool: one account, no TLS, memory (or one JSON file) for storage.
class ReferenceServer {
  ReferenceServer._({
    required this.policy,
    required String epoch,
    required this.credentials,
    required this.user,
    required this.password,
    required this.dataFile,
    required this.maxChanges,
    required this.maxChangeBytes,
    required this.maxRequestBytes,
    required this.maxFetch,
  }) : _epoch = epoch;

  final SyncPolicy policy;
  final bool credentials;
  final String user;
  final String password;
  final String? dataFile;
  final int maxChanges;
  final int maxChangeBytes;
  final int maxRequestBytes;
  final int maxFetch;

  late final HttpServer _http;
  String _epoch;
  int _counter = 0;
  final _records = <String, _Record>{};
  final _answers = <String, _Answer>{};
  // Sign-in state: auth_session -> PKCE challenge, code -> challenge, tokens.
  final _sessions = <String, String>{};
  final _codes = <String, String>{};
  final _tokens = <String>{};
  static final _random = Random.secure();

  static const _prefix = 'alkion-sync/v1';

  /// Starts listening. Port 0 picks a free port.
  static Future<ReferenceServer> start({
    String host = '127.0.0.1',
    int port = 0,
    SyncPolicy policy = SyncPolicy.lastArrival,
    String? epoch,
    bool credentials = false,
    String user = 'alkion',
    String password = 'alkion',
    String? dataFile,
    int maxChanges = 100,
    int maxChangeBytes = 1048576,
    int maxRequestBytes = 4194304,
    int maxFetch = 200,
  }) async {
    final server = ReferenceServer._(
      policy: policy,
      epoch: epoch ?? _token('e-'),
      credentials: credentials,
      user: user,
      password: password,
      dataFile: dataFile,
      maxChanges: maxChanges,
      maxChangeBytes: maxChangeBytes,
      maxRequestBytes: maxRequestBytes,
      maxFetch: maxFetch,
    );
    server._load();
    server._http = await HttpServer.bind(host, port);
    server._http.listen(server._handle);
    return server;
  }

  /// The server address a client types.
  String get address => 'http://${_http.address.host}:${_http.port}';

  String get epoch => _epoch;

  Future<void> close() => _http.close(force: true);

  /// Test hook: forgets all data and changes the epoch.
  void reset({String? epoch}) {
    _records.clear();
    _answers.clear();
    _counter = 0;
    _epoch = epoch ?? _token('e-');
    _save();
  }

  /// Test hook: loses one record, as a server restored from an older copy
  /// would, without changing the epoch.
  void forget(String collection, String id) {
    _records.remove('$collection/$id');
    _save();
  }

  static String _token(String prefix) {
    final bytes = List.generate(16, (_) => _random.nextInt(256));
    return prefix +
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  // ---------------------------------------------------------------- routing

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      final method = req.method;
      if (method == 'GET' && path == '/.well-known/alkion-sync') {
        return _send(res, 200, _discovery());
      }
      if (credentials &&
          method == 'POST' &&
          path == '/alkion-sync/sign-in/challenge') {
        return _challenge(res, await _form(req));
      }
      if (credentials &&
          method == 'POST' &&
          path == '/alkion-sync/sign-in/token') {
        return _tokenExchange(res, await _form(req));
      }
      if (!path.startsWith('/$_prefix/')) return _error(res, 404, 'not_found');
      final call = path.substring(_prefix.length + 2);
      final isPost = method == 'POST';
      final known = switch (call) {
        'session' || 'feed' || 'listing' => method == 'GET',
        'push' || 'fetch' => isPost,
        _ => false,
      };
      if (!known) return _error(res, 404, 'not_found');
      // Sign-in and permission first, then the epoch (section 11).
      if (credentials && !_tokens.contains(_bearer(req))) {
        return _error(res, 401, 'unauthorized', message: 'Sign in first.');
      }
      if (call == 'session') return _send(res, 200, _session());
      if (req.headers.value('alkion-epoch') != _epoch) {
        return _error(
          res,
          409,
          'epoch_mismatch',
          message: 'The epoch changed or was not sent.',
          extra: {'epoch': _epoch},
        );
      }
      switch (call) {
        case 'push':
          return _push(res, await _readBytes(req));
        case 'fetch':
          return _fetch(res, await _readBytes(req));
        case 'feed':
          return _feed(res, req.uri.queryParameters);
        default:
          return _listing(res, req.uri.queryParameters);
      }
    } catch (e) {
      try {
        _error(res, 500, 'server_error', message: '$e');
      } catch (_) {
        // The response was already started; nothing more to say.
      }
    }
  }

  String? _bearer(HttpRequest req) {
    final header = req.headers.value('authorization') ?? '';
    return header.startsWith('Bearer ') ? header.substring(7) : null;
  }

  Future<List<int>> _readBytes(HttpRequest req) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in req) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<Map<String, String>> _form(HttpRequest req) async =>
      Uri.splitQueryString(utf8.decode(await _readBytes(req)));

  void _send(HttpResponse res, int status, Object body) {
    final bytes = utf8.encode(jsonEncode(body));
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.headers.contentLength = bytes.length;
    res.add(bytes);
    res.close();
  }

  void _error(
    HttpResponse res,
    int status,
    String code, {
    String? message,
    Map<String, Object?> extra = const {},
  }) {
    _send(res, status, {'error': code, 'message': ?message, ...extra});
  }

  // ------------------------------------------------- discovery and sign-in

  Map<String, Object?> _discovery() => {
    'protocol': 'alkion-sync',
    'versions': [1],
    'api': {'1': _prefix},
    'server': {
      'id': 'alkion-sync-reference',
      'name': 'Alkion reference server',
    },
    'sign_in': credentials
        ? {
            'methods': ['steps'],
            'steps': {
              'challenge_endpoint': 'alkion-sync/sign-in/challenge',
              'token_endpoint': 'alkion-sync/sign-in/token',
              'client_id': 'alkion',
            },
          }
        : {
            'methods': ['none'],
          },
  };

  void _challenge(HttpResponse res, Map<String, String> form) {
    String? challenge;
    var session = form['auth_session'];
    if (session == null) {
      challenge = form['code_challenge'];
      if (form['client_id'] != 'alkion' ||
          form['response_type'] != 'code' ||
          challenge == null ||
          form['code_challenge_method'] != 'S256') {
        return _send(res, 400, {'error': 'invalid_request'});
      }
      session = _token('as-');
      _sessions[session] = challenge;
    } else {
      challenge = _sessions[session];
      if (challenge == null) {
        return _send(res, 400, {'error': 'invalid_session'});
      }
    }
    final username = form['username'];
    final step = <String, Object?>{'kind': 'credentials', 'label': 'Username'};
    if (username == null && form['password'] == null) {
      return _send(res, 403, {
        'error': 'insufficient_authorization',
        'auth_session': session,
        'step': step,
      });
    }
    if (username != user || form['password'] != password) {
      return _send(res, 403, {
        'error': 'insufficient_authorization',
        'auth_session': session,
        'step': {...step, 'message': 'Wrong username or password.'},
      });
    }
    final code = _token('code-');
    _codes[code] = challenge;
    _sessions.remove(session);
    _send(res, 200, {'authorization_code': code});
  }

  void _tokenExchange(HttpResponse res, Map<String, String> form) {
    final challenge = _codes.remove(form['code']);
    final verifier = form['code_verifier'];
    if (form['grant_type'] != 'authorization_code' ||
        challenge == null ||
        verifier == null ||
        base64Url
                .encode(sha256.convert(ascii.encode(verifier)).bytes)
                .replaceAll('=', '') !=
            challenge) {
      return _send(res, 400, {'error': 'invalid_grant'});
    }
    final token = _token('at-');
    _tokens.add(token);
    _send(res, 200, {
      'access_token': token,
      'token_type': 'Bearer',
      'expires_in': 3600,
    });
  }

  // ---------------------------------------------------------------- session

  Map<String, Object?> _session() => {
    'account': {'id': 'default', 'name': ''},
    'collections': {
      for (final c in syncCollections) c: {'writable': true},
    },
    'limits': {
      'max_request_bytes': maxRequestBytes,
      'max_changes': maxChanges,
      'max_change_bytes': maxChangeBytes,
      'max_fetch': maxFetch,
    },
    'epoch': _epoch,
  };

  // ------------------------------------------------------------------- push

  void _push(HttpResponse res, List<int> bytes) {
    if (bytes.length > maxRequestBytes) {
      return _error(res, 413, 'too_large');
    }
    final Object? request;
    try {
      request = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return _error(res, 400, 'invalid_request', message: 'Not JSON.');
    }
    final changes = request is Map ? request['changes'] : null;
    if (changes is! List) {
      return _error(res, 400, 'invalid_request', message: 'No changes list.');
    }
    if (changes.length > maxChanges) return _error(res, 413, 'too_large');
    // A change with no usable ID cannot be answered, so the request is
    // malformed as a whole. Any other fault rejects only that change.
    for (final change in changes) {
      if (change is! Map ||
          change['change_id'] is! String ||
          !_uuid.hasMatch(change['change_id'] as String)) {
        return _error(
          res,
          400,
          'invalid_request',
          message: 'A change has no lowercase UUID change_id.',
        );
      }
    }
    final results = [
      for (final change in changes) _answer(change as Map<String, Object?>),
    ];
    _save();
    _send(res, 200, {'results': results});
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _recordId = RegExp(r'^[A-Za-z0-9._~-]{1,64}$');
  static final _instant = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$');

  Map<String, Object?> _answer(Map<String, Object?> change) {
    final problem = _checkChange(change);
    if (problem == null) return _applyChange(change);
    return _result(
      change['change_id']! as String,
      'rejected',
      _records['${change['collection']}/${change['id']}'],
      extra: {'reason': 'invalid_body', 'detail': problem},
    );
  }

  String? _checkChange(Map<Object?, Object?> change) {
    if (!syncCollections.contains(change['collection'])) {
      return 'Unknown collection.';
    }
    if (change['id'] is! String ||
        !_recordId.hasMatch(change['id'] as String)) {
      return 'Bad record id.';
    }
    if (!const {'put', 'delete', 'restore'}.contains(change['kind'])) {
      return 'Unknown kind.';
    }
    if (change['edited_at'] is! String ||
        !_instant.hasMatch(change['edited_at'] as String)) {
      return 'edited_at is not a UTC instant with milliseconds.';
    }
    final base = change['base_version'];
    if (base != null && base is! String) return 'Bad base_version.';
    if (change['body'] is! Map) return 'The body is not an object.';
    return null;
  }

  Map<String, Object?> _applyChange(Map<String, Object?> change) {
    final changeId = change['change_id']! as String;
    final canonical = canonicalJson(change);
    final key = '${change['collection']}/${change['id']}';
    final known = _answers[changeId];
    if (known != null) {
      if (known.canonical == canonical) return known.result;
      return _result(
        changeId,
        'rejected',
        _records[key],
        extra: {
          'reason': 'change_id_reused',
          'detail': 'This change ID was used with other content.',
        },
      );
    }
    final result = utf8.encode(canonical).length > maxChangeBytes
        ? _result(
            changeId,
            'rejected',
            _records[key],
            extra: {'reason': 'too_large'},
          )
        : _decide(changeId, change, key);
    _answers[changeId] = _Answer(canonical, result);
    return result;
  }

  Map<String, Object?> _decide(
    String changeId,
    Map<String, Object?> change,
    String key,
  ) {
    final kind = change['kind']! as String;
    final sent = change['body']! as Map<String, Object?>;
    final edited = change['edited_at']! as String;
    final cur = _records[key];

    Map<String, Object?> finish(
      _Record rec,
      Map<String, Object?> body,
      bool deleted,
      String editedAt,
    ) {
      final changed =
          rec.version.isEmpty ||
          rec.deleted != deleted ||
          canonicalJson(rec.body) != canonicalJson(body);
      if (changed) {
        _counter++;
        rec
          ..version = 'v$_counter'
          ..pos = _counter
          ..body = body
          ..deleted = deleted
          ..editedAt = editedAt;
        rec.history[rec.version] = body;
        _records[key] = rec;
      }
      final asSent =
          deleted == (kind == 'delete') &&
          canonicalJson(body) == canonicalJson(sent);
      final result = asSent ? 'applied' : (changed ? 'merged' : 'superseded');
      return _result(changeId, result, rec);
    }

    if (cur == null) {
      return finish(
        _Record(change['collection']! as String, change['id']! as String),
        sent,
        kind == 'delete',
        edited,
      );
    }
    // A delete is stored with the sent body and beats any edit; a restore
    // revives with the sent body.
    if (kind == 'delete') return finish(cur, sent, true, edited);
    if (kind == 'restore' && cur.deleted) {
      return finish(cur, sent, false, edited);
    }
    // A put never revives a deleted record: the server keeps it deleted.
    if (cur.deleted) return _result(changeId, 'superseded', cur);
    if (policy == SyncPolicy.lastArrival) {
      return finish(cur, sent, false, edited);
    }

    final mineWins = !DateTime.parse(
      edited,
    ).isBefore(DateTime.parse(cur.editedAt));
    final laterEdit = mineWins ? edited : cur.editedAt;
    final collection = cur.collection;
    final base = cur.history[change['base_version']];
    if (base == null) {
      // No version to compare with: the later edit time wins the whole record.
      return mineWins
          ? finish(cur, sent, false, edited)
          : _result(changeId, 'superseded', cur);
    }
    final baseBody = base as Map<String, Object?>;
    var merged = joinParts(
      collection,
      mergeParts(
        splitParts(collection, baseBody),
        splitParts(collection, cur.body),
        splitParts(collection, sent),
        mineWins: mineWins,
      ),
    );
    if (collection == 'workouts') {
      merged = keepSelections(merged, [baseBody, cur.body, sent]);
    }
    return finish(cur, merged, false, laterEdit);
  }

  Map<String, Object?> _result(
    String changeId,
    String result,
    _Record? record, {
    Map<String, Object?> extra = const {},
  }) => {
    'change_id': changeId,
    'result': result,
    'record': record?.envelope(),
    ...extra,
  };

  // ------------------------------------------------------ feed, list, fetch

  void _feed(HttpResponse res, Map<String, String> query) {
    final limit = _limit(query['limit'], 100);
    if (limit == null) {
      return _error(res, 400, 'invalid_request', message: 'Bad limit.');
    }
    var after = 0;
    final cursor = query['cursor'];
    if (cursor != null && cursor.isNotEmpty) {
      final dot = cursor.lastIndexOf('.');
      final pos = dot < 2 ? null : int.tryParse(cursor.substring(dot + 1));
      if (!cursor.startsWith('c.') ||
          pos == null ||
          cursor.substring(2, dot) != _epoch ||
          pos < 0 ||
          pos > _counter) {
        return _error(res, 410, 'cursor_expired');
      }
      after = pos;
    }
    final newer = _records.values.where((r) => r.pos > after).toList()
      ..sort((a, b) => a.pos.compareTo(b.pos));
    final page = newer.take(limit).toList();
    final last = page.isEmpty ? after : page.last.pos;
    _send(res, 200, {
      'records': [for (final r in page) r.envelope()],
      'cursor': 'c.$_epoch.$last',
      'more': newer.length > page.length,
    });
  }

  void _listing(HttpResponse res, Map<String, String> query) {
    final collection = query['collection'];
    final limit = _limit(query['limit'], 100);
    if (!syncCollections.contains(collection) || limit == null) {
      return _error(res, 400, 'invalid_request');
    }
    // The page token is the last ID of the previous page.
    final page = query['page'];
    final after = page == null || page.isEmpty
        ? null
        : (page.startsWith('p-') ? page.substring(2) : null);
    if (page != null && page.isNotEmpty && after == null) {
      return _error(res, 400, 'invalid_request', message: 'Bad page token.');
    }
    final all =
        _records.values.where((r) => r.collection == collection).toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    final rest = [
      for (final r in all)
        if (after == null || r.id.compareTo(after) > 0) r,
    ];
    final entries = rest.take(limit).toList();
    _send(res, 200, {
      'collection': collection,
      'entries': [
        for (final r in entries)
          {'id': r.id, 'version': r.version, 'deleted': r.deleted},
      ],
      'next_page': rest.length > entries.length ? 'p-${entries.last.id}' : null,
    });
  }

  void _fetch(HttpResponse res, List<int> bytes) {
    if (bytes.length > maxRequestBytes) return _error(res, 413, 'too_large');
    final Object? request;
    try {
      request = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return _error(res, 400, 'invalid_request', message: 'Not JSON.');
    }
    final wanted = request is Map ? request['records'] : null;
    if (wanted is! List ||
        wanted.any(
          (w) => w is! Map || w['collection'] is! String || w['id'] is! String,
        )) {
      return _error(res, 400, 'invalid_request');
    }
    if (wanted.length > maxFetch) return _error(res, 413, 'too_large');
    final records = <Object?>[];
    final missing = <Object?>[];
    for (final w in wanted) {
      final rec = _records['${w['collection']}/${w['id']}'];
      if (rec == null) {
        missing.add({'collection': w['collection'], 'id': w['id']});
      } else {
        records.add(rec.envelope());
      }
    }
    _send(res, 200, {'records': records, 'missing': missing});
  }

  int? _limit(String? text, int fallback) {
    if (text == null) return fallback;
    final n = int.tryParse(text);
    return n == null || n < 1 ? null : min(n, 500);
  }

  // ------------------------------------------------------------ persistence

  void _save() {
    final path = dataFile;
    if (path == null) return;
    File(path).writeAsStringSync(
      jsonEncode({
        'epoch': _epoch,
        'counter': _counter,
        'records': [for (final r in _records.values) r.toJson()],
        'answers': {
          for (final e in _answers.entries)
            e.key: {'canonical': e.value.canonical, 'result': e.value.result},
        },
      }),
    );
  }

  void _load() {
    final path = dataFile;
    if (path == null || !File(path).existsSync()) return;
    final data =
        jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
    _epoch = data['epoch']! as String;
    _counter = data['counter']! as int;
    for (final r in data['records']! as List) {
      final rec = _Record.fromJson(r as Map<String, Object?>);
      _records['${rec.collection}/${rec.id}'] = rec;
    }
    for (final e in (data['answers']! as Map<String, Object?>).entries) {
      final a = e.value! as Map<String, Object?>;
      _answers[e.key] = _Answer(
        a['canonical']! as String,
        a['result']! as Map<String, Object?>,
      );
    }
  }
}

class _Answer {
  _Answer(this.canonical, this.result);
  final String canonical;
  final Map<String, Object?> result;
}

class _Record {
  _Record(this.collection, this.id);

  factory _Record.fromJson(Map<String, Object?> json) =>
      _Record(json['collection']! as String, json['id']! as String)
        ..version = json['version']! as String
        ..deleted = json['deleted']! as bool
        ..editedAt = json['edited_at']! as String
        ..body = json['body']! as Map<String, Object?>
        ..pos = json['pos']! as int
        ..history.addAll(json['history']! as Map<String, Object?>);

  final String collection;
  final String id;
  String version = '';
  bool deleted = false;
  String editedAt = '';
  Map<String, Object?> body = {};
  int pos = 0;

  /// Every body this record held, by version: the base of a merge.
  final history = <String, Object?>{};

  Map<String, Object?> envelope() => {
    'collection': collection,
    'id': id,
    'version': version,
    'deleted': deleted,
    'edited_at': editedAt,
    'body': body,
  };

  Map<String, Object?> toJson() => {
    ...envelope(),
    'pos': pos,
    'history': history,
  };
}
