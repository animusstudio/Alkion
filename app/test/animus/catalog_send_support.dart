import 'dart:convert';
import 'dart:io';

import 'package:alkion/animus/config.dart' show isCanonicalAnimusUuid;
import 'package:alkion/animus/contracts.dart';
import 'package:alkion/animus/ports.dart';
import 'package:alkion/animus/workout_translation.dart';
import 'package:alkion/catalog/catalog_bundle.dart';
import 'package:alkion/data/catalog_execution_repository.dart';
import 'package:alkion/data/exercise_repository.dart' show prepareDomain;
import 'package:alkion/data/session_writer.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:uuid/uuid.dart';

/// The synthetic captures of the catalog workout send
/// (`test/fixtures/animus_catalog_workout_upload`), read by case name.
const catalogFixtures = 'test/fixtures/animus_catalog_workout_upload';

List<int> catalogFixtureBytes(String file) =>
    File('$catalogFixtures/$file').readAsBytesSync();

Map<String, dynamic> catalogFixture(String file) =>
    uploadMap(jsonDecode(utf8.decode(catalogFixtureBytes(file))));

final catalogManifest = catalogFixture('manifest.json');

final _cases = {
  for (final c in (catalogManifest['cases'] as List).map(uploadMap))
    c['case'] as String: c,
};

Map<String, dynamic> catalogCase(String name) =>
    _cases[name] ?? (throw ArgumentError.value(name, 'case'));

Map<String, dynamic> catalogRequest(String name) =>
    catalogFixture(uploadMap(catalogCase(name)['request'])['file'] as String);

List<int> catalogResponseBytes(String name) => catalogFixtureBytes(
  uploadMap(catalogCase(name)['response'])['file'] as String,
);

/// The status a case was answered with; a constructed one is a 200 body.
int catalogStatus(String name) => catalogCase(name)['status'] as int? ?? 200;

final _alkion = catalogFixture('alkion-selections.json');

// The custom exercises of the captures, by label, at fixed custom ids.
const _customIds = {
  'Synthetic custom row': 'e0000000-0000-4000-8000-000000000201',
};

/// Writes the workouts the captured requests send into [store] the way the
/// app does: each exercise and setup through the catalog repository, each
/// finish through the workout writer. The captured session, block, set and
/// finish operation ids are the stored ones. Exercise, setup and binding ids
/// derive from the store's profile, so they are the store's own; the fake
/// server maps the captured ones to them.
final class CatalogSeed {
  CatalogSeed(this.store);
  final LocalStore store;
  final _owned = <String, CatalogOwnedSelection>{};
  static final _bundles = <String, CatalogBundle>{};

  /// The public synthetic bundle with [digest].
  static CatalogBundle bundle(String digest) =>
      _bundles.putIfAbsent(digest, () {
        final revision = uploadMap(
          catalogManifest['catalog_bundles'],
        ).entries.singleWhere((e) => e.value == digest).key;
        final directory =
            '$catalogFixtures/catalog-${revision.replaceAll('_', '-')}';
        List<int> read(String file) =>
            File('$directory/$file').readAsBytesSync();
        return CatalogBundle.fromBytes(
          read('catalog.json'),
          expectedSha256: digest,
          muscleBundleBytes: read('muscles.json'),
          trustedScopeRegistryBytes: read('muscle-scopes.json'),
        );
      });

  /// The setup of the selection [key] of `alkion-selections.json`. A later
  /// revision of a setup upgrades the earlier one, as a binding upgrade does.
  Future<CatalogOwnedSelection> setup(
    String key, {
    Set<String> groups = const {'Synthetic group'},
  }) async {
    final cached = _owned[key];
    if (cached != null) return cached;
    final object = uploadMap(uploadMap(_alkion['selections'])[key]);
    if ((object['contextRevision'] as int) > 1) {
      await setup(key.replaceFirst('_r2_', '_r1_'));
    }
    final digest = object['bundleDigest'] as String?,
        contextId = object['contextId'] as String,
        label = object['displayLabel'] as String,
        nickname = object['contextLabel'] as String;
    final repository = CatalogExecutionRepository.local(store);
    return _owned[key] = await repository.commitPrepared(
      await repository.prepareSelection(
        bundle: digest == null ? null : bundle(digest),
        variantId: object['variantId'] as String?,
        displayLabel: label,
        // A default setup's id derives from its exercise (a name-based id);
        // another setup is named by its own id.
        setupId: contextId[14] == '5' ? 'default' : contextId,
        nickname: nickname.isEmpty ? null : nickname,
        customId: digest == null ? _customIds[label] : null,
        profile: digest == null
            ? CatalogMeasurementProfileEvidence.fromJson(
                uploadMap(object['profile']),
              )
            : null,
        personalGroups: digest == null ? groups : const {},
        resistanceSource: object['resistanceSource'] as String,
        loadConvention: object['loadConvention'] as String,
      ),
    );
  }

  static String _key(Object? selection) => uploadMap(_alkion['selections'])
      .entries
      .singleWhere(
        (e) => catalogCanonicalJson(e.value) == catalogCanonicalJson(selection),
      )
      .key;

  /// Stores the workout the captured finish request [name] sends and returns
  /// its session id: a fresh finish, with the capture's span between its
  /// start and finish as its elapsed seconds, or, where the capture sent no
  /// start (57, 58), its elapsed seconds. [splitLabel] replaces the
  /// captured label; [session] patches the stored session text after the
  /// writer prepared it; [time] false leaves the time evidence out (an old
  /// finish); [resumed] finishes the workout a second time, as a resumed one.
  Future<String> workout(
    String name, {
    String? splitLabel,
    Map<String, Object?> session = const {},
    bool time = true,
    bool resumed = false,
  }) async {
    final request = catalogRequest(name);
    final workout = uploadMap(request['workout']),
        draft = uploadMap(workout['draft']);
    final owned = {
      for (final entry in (draft['selections'] as List).map(uploadMap))
        entry['id']: await setup(_key(entry['selection'])),
    };
    final sets = <SetWrite>[];
    for (final block in (draft['blocks'] as List).map(uploadMap)) {
      for (final set in (block['sets'] as List).map(uploadMap)) {
        final selection = owned[set['selection_id']]!;
        sets.add(
          SetWrite(
            id: set['id'] as String,
            exerciseId: selection.exercise.id,
            setNumber: sets.length + 1,
            weightKg: null,
            reps: 0,
            rir: set['rir'] as int?,
            isWarmup: set['is_warmup'] as bool,
            catalog: CatalogSetEvidence(
              selection: selection.selection,
              metrics: {
                for (final MapEntry(:key, :value) in uploadMap(
                  set['measurements'],
                ).entries)
                  key: CatalogMetricEvidence.fromJson(uploadMap(value)),
              },
            ),
            blockId: block['id'] as String,
          ),
        );
      }
    }
    final finished = workout['finished_at'] as String;
    final offset = finished.substring(finished.length - 6);
    final elapsed = draft['started_at'] == null
        ? draft['elapsed_seconds'] as int
        : DateTime.parse(
            finished,
          ).difference(DateTime.parse(draft['started_at'] as String)).inSeconds;
    final id = uploadMap(request['target'])['id'] as String;
    final write = SessionWrite(
      id: id,
      dateIso: finished.substring(0, 10),
      splitLabel:
          splitLabel ??
          uploadMap(uploadMap(workout['workout'])['split_label'])['value']
              as String,
      durationMin: elapsed ~/ 60,
      sets: sets,
    );
    final dependencies = {
      for (final selection in owned.values)
        for (final dependency in selection.dependencies)
          dependency.operationId: dependency,
    }.values.toList();
    Future<void> finish(int base) async {
      final draftId = const Uuid().v4();
      final revision =
          (await store.getOptional(
                "SELECT revision FROM local_state WHERE state_kind='draft' AND state_key='active'",
              ))?['revision']
              as int? ??
          0;
      await store.writeTransaction(
        (tx) => tx.putLocalState(
          LocalStateKind.draft,
          'active',
          localBytes({'draftId': draftId}),
          expectedRevision: revision,
        ),
      );
      final repository = WorkoutRepository.local(store);
      final prepared = repository.prepareFinish(
        write: write,
        baseRevision: base,
        setBases: {
          if (base > 0)
            for (final set in sets) set.id: 1,
        },
        recovery: const {},
        draftRevision: revision + 1,
        draftId: draftId,
        operationId: base == 0 ? request['operation_id'] as String : null,
        finishTimeEvidence: time && base == 0
            ? {
                'format': 'alkion-native-finish-time/1',
                'finished_at': finished,
                'offset_minutes':
                    (int.parse(offset.substring(1, 3)) * 60 +
                        int.parse(offset.substring(4))) *
                    (offset.startsWith('-') ? -1 : 1),
                'timezone': 'Synthetic',
                'elapsed_seconds': elapsed,
              }
            : null,
        dependencies: dependencies,
      );
      if (session.isEmpty) {
        await repository.commitPrepared(prepared);
        return;
      }
      // Stored text a writer of another build may have left.
      final input = Map<String, Object?>.from(prepared.input);
      input['session'] = {...uploadMap(input['session']), ...session};
      await repository.commitPrepared(
        prepareDomain(
          store,
          RecordKind.workout,
          prepared.action.action,
          id,
          base,
          input,
          operationId: prepared.action.operationId,
          dependencies: dependencies,
          eligibility: prepared.action.eligibility,
        ),
      );
    }

    await finish(0);
    if (resumed) await finish(1);
    return id;
  }
}

final _id = RegExp(
  r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
);

/// The captured workout cases a request is answered from: the first POST of
/// each workout target, and of each v2 definition (by variant or label) at
/// each base revision.
final _arrivals = () {
  final out = <String, String>{};
  for (final name in _cases.keys) {
    final c = _cases[name]!;
    if (c['method'] != 'POST' || c['request'] == null) continue;
    final request = catalogRequest(name);
    if (request['semantic_version'] == animusDefinitionV2 &&
        catalogStatus(name) == 200) {
      final body = uploadMap(uploadMap(request['definition'])['definition']);
      out.putIfAbsent(
        'definition:${body['variantId'] ?? body['displayLabel']}:${request['base_revision']}',
        () => name,
      );
    } else if (request['semantic_version'] == animusWorkoutV2) {
      out.putIfAbsent(
        'workout:${uploadMap(request['target'])['id']}',
        () => name,
      );
    }
  }
  return out;
}();

/// A fake Animus that answers with the captured responses only.
///
/// Each request is matched to the captured request of the same kind and
/// content. Every value must be the captured one, except an id, which maps
/// once and consistently from the captured id to the one the store made
/// (exercise, setup and binding ids derive from the store's profile; the
/// selection allocates the definition operation ids), and the finish's time:
/// a capture that sent a start and no elapsed seconds is compared as the app
/// sends it, the span as elapsed seconds and no start; a capture that sent
/// the app's form (57, 58) is compared as captured. The reply is the
/// captured response with
/// the same ids mapped. Constructed replies are named where a test asks for
/// them ([replies], [alterRead], [alterAck]) and here: a definition repeated
/// with the same bytes, which no capture holds. Nothing else is synthesized:
/// what does not match is recorded in [problems], which a test expects
/// empty.
class CatalogSendApi implements AnimusUploadHttpPort {
  /// Captured id to stored id.
  final ids = <String, String>{};
  final posts = <List<int>>[];
  final gets = <String>[];

  /// The bytes of each operation the server committed.
  final committed = <String, List<int>>{};
  final problems = <String>[];

  /// The captured system information this server answers with.
  String info = '00-system-info';

  /// Captured cases answered with another case's reply instead: a
  /// rejection, whose body names no id.
  final replies = <String, String>{};

  /// The captured repeat of a committed finish.
  final replays = <String, String>{
    '05-workout-finish': '09-workout-identical-replay',
    '11-workout-two-setups-first-digest':
        '14-workout-first-digest-replay-after-upgrade',
    '46-workout-first-arrival': '48-workout-retry-same-bytes',
    '57-workout-null-start-elapsed': '58-workout-null-start-replay',
  };

  /// Workout targets that no capture holds a finish of: their finish is
  /// recorded and its reply is lost.
  final uncaptured = <String>{};
  bool loseFinish = false, failRead = false;

  /// Constructed: the elapsed seconds a finish is expected to send in place
  /// of the captured span; the replies stay the captured ones.
  int? elapsed;

  /// Constructed: every request answered 401 with an empty body.
  bool always401 = false;

  /// Constructed: every finish answered 401 with an empty body.
  bool unauthorizedFinish = false;

  /// The next finish never reaches the server: the connection drops first.
  bool dropFinish = false;

  /// Answers every action with the pull definition's record (case 44): a
  /// record of another exercise than the one a workout's first command
  /// writes.
  bool invalid = false;

  /// The POST (counting from 1) refused for the data space, as in case 50.
  int? denyAt;

  /// Constructed: every POST from this one (counting from 1) answered 401
  /// with an empty body.
  int? unauthorizedFrom;

  /// The POST (counting from 1) the server commits and whose reply is lost.
  int? loseAt;

  /// Constructed records: each changes the captured workout record a read
  /// returns ([alterRead]) or a finish is acknowledged with ([alterAck]).
  void Function(Map<String, dynamic> record)? alterRead, alterAck;
  Future<void> Function(Map<String, dynamic>)? beforeReply;

  // The case each stored workout or definition was answered from.
  final _answered = <String, String>{};

  static const _reads = {
    '05-workout-finish': '06-workout-read',
    '11-workout-two-setups-first-digest':
        '15-workout-first-digest-read-after-upgrade',
    '12-workout-two-setups-two-digests': '13-workout-two-digests-read',
    '46-workout-first-arrival': '49-workout-retry-read',
  };

  AnimusHttpResponse response(List<int> body, {int status = 200}) =>
      AnimusHttpResponse(
        statusCode: status,
        headers: {'content-type': 'application/json'},
        body: body,
      );

  List<int> mapped(List<int> bytes) => utf8.encode(
    utf8.decode(bytes).replaceAllMapped(_id, (m) => ids[m[0]] ?? m[0]!),
  );

  void _bind(String captured, String stored, String where) {
    final known = ids[captured];
    if (known == null) {
      if (ids.containsValue(stored)) {
        problems.add('$where: $stored already stands for another id');
      }
      ids[captured] = stored;
    } else if (known != stored) {
      problems.add('$where: $captured is $known, not $stored');
    }
  }

  void _walk(Object? captured, Object? actual, String where) {
    if (captured is Map && actual is Map) {
      if (!setEquals(captured.keys.toSet(), actual.keys.toSet())) {
        problems.add('$where: members ${actual.keys} for ${captured.keys}');
        return;
      }
      for (final key in captured.keys) {
        _walk(captured[key], actual[key], '$where.$key');
      }
    } else if (captured is List && actual is List) {
      if (captured.length != actual.length) {
        problems.add('$where: ${actual.length} items for ${captured.length}');
        return;
      }
      for (var i = 0; i < captured.length; i++) {
        _walk(captured[i], actual[i], '$where[$i]');
      }
    } else if (captured is String &&
        actual is String &&
        isCanonicalAnimusUuid(captured) &&
        isCanonicalAnimusUuid(actual)) {
      _bind(captured, actual, where);
    } else if (captured != actual) {
      problems.add('$where: $actual for $captured');
    }
  }

  /// Matches [command] to the captured request of case [name], but for its
  /// dependencies, which [post] checks as the server does: an earlier send
  /// may have written one already, or this one resolved another's.
  void align(String name, Map<String, dynamic> command) {
    final captured = catalogRequest(name)..remove('dependencies');
    command = {...command}..remove('dependencies');
    if (captured['workout'] case {
      'finished_at': final String finished,
      'draft': final Map draft,
    } when draft['started_at'] != null) {
      draft['elapsed_seconds'] =
          elapsed ??
          DateTime.parse(
            finished,
          ).difference(DateTime.parse(draft['started_at'] as String)).inSeconds;
      draft['started_at'] = null;
    }
    _walk(captured, command, name);
  }

  String? _case(Map<String, dynamic> command) {
    if (command['definition'] case {'definition': final Map body}) {
      return _arrivals['definition:${body['variantId'] ?? body['displayLabel']}:${command['base_revision']}'];
    }
    return _arrivals['workout:${uploadMap(command['target'])['id']}'];
  }

  @override
  Future<AnimusHttpResponse> get({
    required Uri uri,
    required Map<String, String> headers,
    required int maxResponseBytes,
    required Duration timeout,
  }) async {
    gets.add(uri.path);
    if (always401) return response([], status: 401);
    if (uri.path == '/v1/system/info') {
      return response(catalogResponseBytes(info));
    }
    if (headers[AnimusDefinitionReadContract.admissionHeader] == null) {
      problems.add('read without admission');
    }
    if (failRead) {
      return response(
        catalogResponseBytes('50-workout-wrong-space'),
        status: 403,
      );
    }
    final answered = _answered[uri.pathSegments.last];
    if (answered == null) {
      return response(
        catalogResponseBytes('16-workout-unknown-digest-no-workout'),
        status: 404,
      );
    }
    // Every captured read is its finish's acknowledged record (06 of 05,
    // 13 of 12, 15 of 11, 49 of 46); a finish without one, or a
    // definition, reads as that.
    final read = _reads[answered];
    final body = mapped(
      read != null
          ? catalogResponseBytes(read)
          : utf8.encode(
              jsonEncode(
                jsonDecode(
                  utf8.decode(catalogResponseBytes(answered)),
                )['record'],
              ),
            ),
    );
    final alter = alterRead;
    if (alter == null || !uri.path.contains('/training/workouts/')) {
      return response(body);
    }
    final record = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    alter(record);
    return response(utf8.encode(jsonEncode(record)));
  }

  @override
  Future<AnimusHttpResponse> post({
    required Uri uri,
    required Map<String, String> headers,
    required List<int> body,
    required int maxResponseBytes,
    required Duration timeout,
  }) async {
    posts.add(List<int>.from(body));
    if (!uri.path.endsWith('/training/actions')) {
      problems.add('POST to ${uri.path}');
    }
    if (always401) return response([], status: 401);
    if (posts.length >= (unauthorizedFrom ?? posts.length + 1)) {
      return response([], status: 401);
    }
    if (denyAt == posts.length) {
      return response(
        catalogResponseBytes('50-workout-wrong-space'),
        status: 403,
      );
    }
    final command = uploadMap(jsonDecode(utf8.decode(body)));
    final operation = command['operation_id'] as String,
        target = uploadMap(command['target'])['id'] as String;
    if (unauthorizedFinish && command['workout'] != null) {
      return response([], status: 401);
    }
    if (dropFinish && command['workout'] != null) {
      dropFinish = false;
      throw const AnimusHttpFailure(AnimusHttpFailureKind.offline);
    }
    // The server's rule: each dependency is a committed operation.
    for (final d in command['dependencies'] as List? ?? const []) {
      if (!committed.containsKey(d)) problems.add('$operation: dependency $d');
    }
    if (uncaptured.contains(target)) {
      committed[operation] = List<int>.from(body);
      throw const AnimusHttpFailure(AnimusHttpFailureKind.timeout);
    }
    var name = _case(command);
    if (name == null) {
      problems.add('no captured request like $command');
      throw const AnimusHttpFailure(AnimusHttpFailureKind.timeout);
    }
    final earlier = committed[operation];
    var replayed = false;
    if (earlier != null) {
      if (!listEquals(earlier, body)) {
        return response(
          catalogResponseBytes('10-workout-changed-bytes-operation-reuse'),
          status: 409,
        );
      }
      final replay = replays[name];
      if (replay != null) {
        name = replay;
      } else if (command['definition'] != null) {
        replayed = true;
      } else {
        problems.add('no captured repeat of $name');
        throw const AnimusHttpFailure(AnimusHttpFailureKind.timeout);
      }
    }
    align(name, command);
    final reply = replies[name] ?? name;
    final status = catalogStatus(reply);
    if (status == 200 && earlier == null) {
      committed[operation] = List<int>.from(body);
      if (command['workout'] != null) {
        _answered.putIfAbsent(target, () => _case(command)!);
      } else {
        // A definition reads as the record its latest write was answered with.
        _answered[target] = reply;
      }
    }
    await beforeReply?.call(command);
    if (loseFinish && command['workout'] != null || loseAt == posts.length) {
      loseFinish = false;
      throw const AnimusHttpFailure(AnimusHttpFailureKind.timeout);
    }
    if (invalid) {
      return response(
        catalogResponseBytes('44-definition-pull-create'),
        status: status,
      );
    }
    var bytes = mapped(catalogResponseBytes(reply));
    final alter = command['workout'] != null ? alterAck : null;
    if (status == 200 && (replayed || alter != null)) {
      final value = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      // No capture holds a definition replay: constructed from the captured
      // reply to the same command, marked as the server marks a replay.
      if (replayed) value['replayed'] = true;
      alter?.call(value['record'] as Map<String, dynamic>);
      bytes = utf8.encode(jsonEncode(value));
    }
    return response(bytes, status: status);
  }

  @override
  Future<void> cancel() async {}
  @override
  Future<void> close() async {}
}

/// A synthetic recovery peer around the captured DTOs: the enforced-open
/// system information (00d) under its own generation, which every other
/// reply carries in its header. Not a live server qualification receipt.
final class CatalogRecoveryPeer extends CatalogSendApi {
  CatalogRecoveryPeer() {
    info = '00d-system-info-enforced-open';
  }
  static const _captured = 'e177ac56-a80a-4f85-9dc4-65defdf5b78d';
  String generation = '10000000-0000-4000-8000-000000000001';
  String? readGeneration;

  /// Constructed changes of the system information: another recovery
  /// profile, a repeated profile member, values left out of its lists.
  String? profile;
  bool duplicateProfile = false;
  final withheld = <String>{};

  /// Constructed refusals: a revoked write grant on every action (no capture
  /// holds one), a recovery error on one, and a refusal that is not JSON.
  bool deny = false;
  int? recoveryErrorAt, malformedDenyAt;
  String malformedType = 'text/plain; charset=utf-8';
  final requestHeaders = <Map<String, String>>[];

  @override
  AnimusHttpResponse response(List<int> body, {int status = 200}) =>
      AnimusHttpResponse(
        statusCode: status,
        headers: {
          'content-type': 'application/json',
          if (status != 401 && status != 403)
            'x-hub-recovery-generation': generation,
        },
        body: body,
      );

  @override
  Future<AnimusHttpResponse> get({
    required Uri uri,
    required Map<String, String> headers,
    required int maxResponseBytes,
    required Duration timeout,
  }) async {
    requestHeaders.add(Map.of(headers));
    final reply = await super.get(
      uri: uri,
      headers: headers,
      maxResponseBytes: maxResponseBytes,
      timeout: timeout,
    );
    if (uri.path == '/v1/system/info' && reply.statusCode == 200) {
      Object? without(Object? value) => switch (value) {
        final Map map => {
          for (final MapEntry(:key, :value) in map.entries) key: without(value),
        },
        final List list => [
          for (final item in list)
            if (!withheld.contains(item)) without(item),
        ],
        _ => value,
      };
      var text = jsonEncode(
        without(jsonDecode(utf8.decode(reply.body))),
      ).replaceAll(_captured, generation);
      if (profile != null) {
        text = text.replaceFirst(
          '"profile":"native-workout-v1"',
          '"profile":"$profile"',
        );
      }
      if (duplicateProfile) {
        text = text.replaceFirst(
          '"profile":"native-workout-v1"',
          '"profile":"native-workout-v1","profile":"unknown"',
        );
      }
      return response(utf8.encode(text));
    }
    return readGeneration == null
        ? reply
        : AnimusHttpResponse(
            statusCode: reply.statusCode,
            headers: {
              ...reply.headers,
              'x-hub-recovery-generation': readGeneration!,
            },
            body: reply.body,
          );
  }

  @override
  Future<AnimusHttpResponse> post({
    required Uri uri,
    required Map<String, String> headers,
    required List<int> body,
    required int maxResponseBytes,
    required Duration timeout,
  }) async {
    requestHeaders.add(Map.of(headers));
    if (deny) {
      posts.add(List<int>.from(body));
      return response(utf8.encode('{"error":"forbidden"}'), status: 403);
    }
    if (malformedDenyAt == posts.length + 1) {
      posts.add(List<int>.from(body));
      return AnimusHttpResponse(
        statusCode: 403,
        headers: {'content-type': malformedType},
        body: utf8.encode(
          malformedType.startsWith('text/html')
              ? '<html><body>403 Forbidden</body></html>'
              : '{"error":"forbidden"}',
        ),
      );
    }
    final reply = await super.post(
      uri: uri,
      headers: headers,
      body: body,
      maxResponseBytes: maxResponseBytes,
      timeout: timeout,
    );
    return recoveryErrorAt == posts.length
        ? response(
            utf8.encode('{"error":"operation_recovery_required"}'),
            status: 409,
          )
        : reply;
  }
}
