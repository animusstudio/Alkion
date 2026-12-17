import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';

import '../catalog/catalog_bundle.dart' show catalogCanonicalJson;
import '../store/local_store.dart';
import 'adapters/http.dart';
import 'adapters/auth.dart';
import 'catalog_workout_translation.dart';
import 'connection.dart';
import 'contracts.dart';
import 'ports.dart';
import 'recovery_protocol.dart';
import 'remote_recovery_repository.dart';
import 'strict_json.dart';
import 'workout_send_models.dart';
import 'workout_translation.dart';
import 'workout_upload_repository.dart';

export 'workout_send_models.dart';

const _responseLimit = 8 * 1024 * 1024;
const _timeout = Duration(seconds: 20);

/// Manual, one-selection foreground sender. Construction and local inspection
/// perform no network, token restore or authentication. A request whose outcome
/// is unknown is retried only with its existing operation ID and exact bytes.
final class AnimusWorkoutSender extends ChangeNotifier
    implements AnimusWorkoutSendPort {
  AnimusWorkoutSender({
    required LocalDatabase database,
    required String installationId,
    required this.connection,
    AnimusUploadHttpPort? http,
    AnimusRecoveryPort? recovery,
  }) : _repository = WorkoutUploadRepository(database, installationId),
       _injectedRecovery = recovery,
       _http = http ?? IoAnimusHttpPort();
  final AnimusConnectionController connection;
  final WorkoutUploadRepository _repository;
  final AnimusUploadHttpPort _http;
  final AnimusRecoveryPort? _injectedRecovery;
  AnimusRecoveryPort? _durableRecovery;
  String? _recoveryScope;
  AnimusRecoveryPort _recovery(Map<String, dynamic> binding) {
    if (_injectedRecovery != null) return _injectedRecovery;
    final key = jsonEncode(binding);
    if (_recoveryScope != key) {
      _recoveryScope = key;
      _durableRecovery = DurableAnimusRecovery(
        _repository.db,
        RemoteRecoveryBinding.fromWorkoutBinding(binding),
        allowLegacyDevelopment:
            kDebugMode &&
            (connection.config!.allowLoopbackHttp ||
                connection.config!.allowPrivateHttp),
      );
    }
    return _durableRecovery!;
  }

  final _transient = <String, AnimusWorkoutSelection>{};
  Future<void>? _running;
  Future<void>? _closing;
  final _covered = <Future<void>>{};

  Future<AnimusHttpResponse> _cover(Future<AnimusHttpResponse> pending) {
    late final Future<void> settled;
    settled = pending.then<void>(
      (_) => _covered.remove(settled),
      onError: (Object error, StackTrace stack) {
        // The foreground caller receives this error; close only drains evidence.
        _covered.remove(settled);
      },
    );
    _covered.add(settled);
    return pending;
  }

  bool _closed = false, _disposed = false;
  @override
  bool get busy => _running != null;

  void _notify() {
    if (!_disposed && !_closed) notifyListeners();
  }

  Map<String, dynamic> _binding() {
    final config = connection.config, identity = connection.identity;
    if (!connection.confirmed || config == null || identity == null) {
      throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.notConnected);
    }
    if (identity.issuer != config.issuer) {
      throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.differentScope);
    }
    return workoutBinding(
      _repository.installationId,
      _repository.db.token,
      config,
      identity,
    );
  }

  void _current(int epoch, AnimusIdentity identity) {
    if (_closed || !connection.foregroundCurrent(epoch, identity)) {
      throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.cancelled);
    }
  }

  AnimusWorkoutSelection _unsupported(
    String sessionId,
    AnimusWorkoutSendIssue issue,
  ) => AnimusWorkoutSelection(
    sessionId: sessionId,
    selectionId: '',
    exerciseCount: 0,
    setCount: 0,
    exerciseNames: const [],
    status: issue == AnimusWorkoutSendIssue.recoveryBlocked
        ? AnimusWorkoutSendStatus.needsReview
        : AnimusWorkoutSendStatus.unsupported,
    issue: issue,
  );

  @override
  Future<AnimusWorkoutSelection> select(String sessionId) async {
    if (_closed) {
      return _unsupported(sessionId, AnimusWorkoutSendIssue.cancelled);
    }
    if (busy) return _unsupported(sessionId, AnimusWorkoutSendIssue.busy);
    final done = Completer<void>();
    _running = done.future;
    try {
      final binding = _binding(),
          epoch = connection.foregroundEpoch,
          identity = connection.identity!;
      final recovery = _recovery(binding);
      if (recovery.preflightSelection) {
        final response = await _ForegroundRequests(
          this,
          null,
          binding,
          epoch,
          identity,
        ).get(['v1', 'system', 'info']);
        _requireCapability(response);
      }
      final frozen = await _repository.select(
        sessionId,
        binding,
        () => _current(epoch, identity),
        prepareOrigins: (tx, selection) =>
            recovery.prepareSelectionTx(tx, selection.operations),
      );
      _current(epoch, identity);
      _transient.remove(sessionId);
      return await _repository.summary(frozen);
    } on Object catch (e) {
      return _unsupported(sessionId, _issue(e));
    } finally {
      _running = null;
      done.complete();
      _notify();
    }
  }

  @override
  Future<AnimusWorkoutSelection?> selectionFor(String sessionId) async {
    final cached = _transient[sessionId];
    if (cached != null && busy) return cached;
    FrozenWorkoutSelection? frozen;
    try {
      frozen = await _repository.load(sessionId);
      if (frozen == null) return cached;
      final summary = await _repository.summary(frozen);
      final binding = _binding();
      await _repository.check(binding, frozen);
      await _recovery(binding).checkReady();
      return cached ?? summary;
    } on Object catch (e) {
      return frozen?.summary(
            status: AnimusWorkoutSendStatus.needsReview,
            issue: _issue(e),
          ) ??
          cached?.withState(AnimusWorkoutSendStatus.needsReview, _issue(e)) ??
          _unsupported(sessionId, _issue(e));
    }
  }

  @override
  Future<void> send(AnimusWorkoutSelection selected) {
    if (_closed || busy || selected.selectionId.isEmpty) {
      return _running ?? Future.value();
    }
    final done = Completer<void>();
    _running = done.future;
    _transient[selected.sessionId] = selected.withState(
      AnimusWorkoutSendStatus.sending,
      null,
    );
    _notify();
    () async {
      FrozenWorkoutSelection? frozen;
      try {
        final binding = _binding(),
            epoch = connection.foregroundEpoch,
            identity = connection.identity!;
        void scopeCheck() => _current(epoch, identity);
        frozen = await _repository.load(selected.sessionId);
        if (frozen == null || frozen.id != selected.selectionId) {
          throw const WorkoutUploadBlocked(
            AnimusWorkoutSendIssue.differentScope,
          );
        }
        final selection = frozen;
        // A native selection an older build froze is retained evidence:
        // never sent, nor any attempt it holds retried.
        if (!selection.catalog) {
          throw const WorkoutUploadBlocked(
            AnimusWorkoutSendIssue.unsupportedWorkout,
          );
        }
        // So is an attempt of another translation, such as the native one,
        // that its finish operation holds: never posted nor read back.
        final frozenFinish = await _repository.attempt(selection.operationId);
        if (frozenFinish != null &&
            frozenFinish.row['translation_version'] !=
                animusCatalogWorkoutTranslation) {
          throw const WorkoutUploadBlocked(
            AnimusWorkoutSendIssue.unsupportedWorkout,
          );
        }
        final saved = await _repository.summary(selection);
        if (saved.status == AnimusWorkoutSendStatus.needsReview &&
            saved.issue == AnimusWorkoutSendIssue.invalidValues) {
          throw const WorkoutUploadBlocked(
            AnimusWorkoutSendIssue.invalidValues,
          );
        }
        await _repository.check(binding, selection);
        scopeCheck();
        // A frozen finish is retried and read back as frozen, never
        // translated again. Otherwise the same commands every time: nothing
        // is sent unless they translate and every definition can be written.
        final translation = frozenFinish == null ? selection.translate() : null;
        for (final definition in translation?.definitions ?? const []) {
          await _checkDefinition(selection, binding, definition);
        }
        final requests = _ForegroundRequests(
          this,
          selection,
          binding,
          epoch,
          identity,
        );
        // This authorized read happens before the very first dependency write,
        // including when retrying an existing selection after reconnecting.
        final info = await requests.get(['v1', 'system', 'info']);
        _requireCapability(info);
        final attempt =
            frozenFinish ??
            await _finish(
              requests,
              selection,
              binding,
              translation!,
              scopeCheck,
            );
        await _written(requests, selection, binding, attempt, scopeCheck);
        // A read failure after an acknowledged remote commit does not erase it.
        try {
          final response = await requests.get([
            'v1',
            'data-spaces',
            connection.config!.dataSpaceId,
            'training',
            'workouts',
            selection.data['target_id'] as String,
          ], expected: attempt.command);
          if (response.statusCode != 200) _httpStatus(response.statusCode);
          final read = _json(response, _responseLimit);
          _validateRecord(read, attempt.command);
          await _repository.outcome(selection, binding, attempt, {
            'kind': 'read_back',
            'record': read,
          }, scopeCheck);
        } on AnimusRecoveryFailure {
          rethrow;
        } on Object catch (error) {
          if (_issue(error) == AnimusWorkoutSendIssue.recoveryBlocked ||
              _issue(error) == AnimusWorkoutSendIssue.differentScope) {
            rethrow;
          }
          scopeCheck();
          _transient[selected.sessionId] = selection.summary(
            status: AnimusWorkoutSendStatus.sent,
            issue: AnimusWorkoutSendIssue.readBackFailed,
          );
        }
        scopeCheck();
        final summary = await _repository.summary(selection);
        _transient[selected.sessionId] = summary;
      } on Object catch (e) {
        final issue = _issue(e);
        AnimusWorkoutSelection summary = selected;
        if (frozen != null) {
          try {
            summary = await _repository.summary(frozen);
          } on Object {
            /* preserved evidence remains authoritative */
          }
        }
        _transient[selected.sessionId] = summary.withState(
          issue == AnimusWorkoutSendIssue.recoveryBlocked
              ? AnimusWorkoutSendStatus.needsReview
              : summary.status == AnimusWorkoutSendStatus.sent
              ? AnimusWorkoutSendStatus.sent
              // Refused locally with nothing pending: it stays local, and a
              // retry would refuse it again.
              : summary.status == AnimusWorkoutSendStatus.ready &&
                    (issue == AnimusWorkoutSendIssue.unsupportedWorkout ||
                        issue == AnimusWorkoutSendIssue.unsupportedDefinition)
              ? AnimusWorkoutSendStatus.unsupported
              : issue == AnimusWorkoutSendIssue.network ||
                    issue == AnimusWorkoutSendIssue.invalidResponse ||
                    issue == AnimusWorkoutSendIssue.localCommitUncertain ||
                    issue == AnimusWorkoutSendIssue.cancelled
              ? AnimusWorkoutSendStatus.uncertain
              : AnimusWorkoutSendStatus.needsReview,
          issue,
          serverReason: summary.issue == issue ? summary.serverReason : null,
        );
      } finally {
        _running = null;
        _notify();
        done.complete();
      }
    }();
    return done.future;
  }

  /// Definitions first, then the finish pinning each acknowledged revision,
  /// frozen: once frozen, the finish is never rebuilt.
  Future<WorkoutUploadAttempt> _finish(
    _ForegroundRequests requests,
    FrozenWorkoutSelection selection,
    Map<String, dynamic> binding,
    CatalogWorkoutTranslation translation,
    void Function() current,
  ) async {
    final revisions = <String, int>{}, dependencies = <String>[];
    final fresh = <String>{};
    for (final definition in translation.definitions) {
      final pinned = await _definition(
        requests,
        selection,
        binding,
        definition,
        fresh,
        current,
      );
      revisions[definition.exerciseId] = pinned.revision;
      if (pinned.operation case final String op) dependencies.add(op);
    }
    return _repository.freezeAttempt(
      selection,
      binding,
      translation.finishCommand(
        definitionRevisions: revisions,
        dependencies: dependencies,
      ),
      current,
    );
  }

  /// Refuses [definition] before any request when it cannot be sent: its
  /// operation wrote another command before, or the attachment holds a
  /// write that supersedes it.
  Future<void> _checkDefinition(
    FrozenWorkoutSelection selection,
    Map<String, dynamic> binding,
    CatalogDefinitionV2 definition,
  ) async {
    final operationId = _operation(selection, definition);
    // The exercise's revision operation wrote it before, for this or another
    // selection: the same command or nothing.
    final own = await _repository.attempt(operationId);
    if (own != null) {
      final base = own.command['base_revision'];
      if (own.row['translation_version'] != animusCatalogWorkoutTranslation ||
          base is! int ||
          !listEquals(
            catalogCommandBytes(
              definition.command(operationId: operationId, baseRevision: base),
            ).wire,
            own.bytes,
          )) {
        throw const WorkoutUploadBlocked(
          AnimusWorkoutSendIssue.unsupportedDefinition,
        );
      }
    }
    if (await _stale(
      definition,
      operationId,
      await _newest(binding, definition.exerciseId),
      written: own != null && await _repository.acknowledged(own) != null,
    )) {
      throw const WorkoutUploadBlocked(
        AnimusWorkoutSendIssue.unsupportedDefinition,
      );
    }
  }

  /// Writes [definition] unless this attachment already holds it as sent,
  /// and returns the revision the finish pins, with the operation that wrote
  /// it when this send acknowledged it ([fresh]): an earlier write needs no
  /// ordering.
  Future<({int revision, String? operation})> _definition(
    _ForegroundRequests requests,
    FrozenWorkoutSelection selection,
    Map<String, dynamic> binding,
    CatalogDefinitionV2 definition,
    Set<String> fresh,
    void Function() current,
  ) async {
    Future<Map<String, dynamic>> written(WorkoutUploadAttempt attempt) async {
      final held = await _repository.acknowledged(attempt) != null;
      final ack = await _written(
        requests,
        selection,
        binding,
        attempt,
        current,
      );
      if (!held) fresh.add(attempt.operationId);
      return ack;
    }

    final id = definition.exerciseId,
        operationId = _operation(selection, definition);
    // An unresolved write is resolved first, with its own operation id and
    // bytes: this selection's own (checked before any request), then each
    // write still unresolved at the newest acknowledged revision.
    final own = await _repository.attempt(operationId);
    if (own != null) await written(own);
    while (true) {
      final base = (await _newest(binding, id))?.revision ?? 0;
      WorkoutUploadAttempt? unresolved;
      for (final earlier in await _repository.definitionAttempts(binding, id)) {
        if (earlier.command['base_revision'] == base &&
            !(await _repository.outcomes(earlier)).any(
              (o) => o['kind'] == 'acknowledged' || o['kind'] == 'rejected',
            )) {
          unresolved = earlier;
          break;
        }
      }
      if (unresolved == null) break;
      await written(unresolved);
    }
    final newest = await _newest(binding, id);
    // Its own write, or the same definition written by another operation,
    // is pinned as acknowledged.
    if (newest != null &&
        (newest.operation == operationId ||
            newest.body == _sentBody(definition, operationId))) {
      return (
        revision: newest.revision,
        operation: fresh.contains(newest.operation) ? newest.operation : null,
      );
    }
    if (await _stale(definition, operationId, newest, written: own != null)) {
      throw const WorkoutUploadBlocked(
        AnimusWorkoutSendIssue.unsupportedDefinition,
      );
    }
    final attempt = await _repository.freezeAttempt(
      selection,
      binding,
      definition.command(
        operationId: operationId,
        baseRevision: newest?.revision ?? 0,
      ),
      current,
    );
    final ack = await written(attempt);
    return (
      revision: _definitionRecord(ack)['revision'] as int,
      operation: operationId,
    );
  }

  /// The newest revision this attachment holds as acknowledged for
  /// [exerciseId]: its number, the operation that wrote it and its
  /// definition.
  Future<({int revision, String operation, String body})?> _newest(
    Map<String, dynamic> binding,
    String exerciseId,
  ) async {
    ({int revision, String operation, String body})? newest;
    for (final attempt in await _repository.definitionAttempts(
      binding,
      exerciseId,
    )) {
      final ack = await _repository.acknowledged(attempt);
      if (ack == null) continue;
      final record = _definitionRecord(ack);
      final revision = record['revision'] as int;
      if (newest == null || revision > newest.revision) {
        newest = (
          revision: revision,
          operation: attempt.operationId,
          body: catalogCanonicalJson(record['definition']),
        );
      }
    }
    return newest;
  }

  /// Whether [newest], another operation's write of a different definition,
  /// supersedes this selection's: it was written over this selection's own
  /// acknowledged write ([written]), or from a later local revision of the
  /// exercise. Such a definition is never pinned, nor written over it.
  Future<bool> _stale(
    CatalogDefinitionV2 definition,
    String operationId,
    ({int revision, String operation, String body})? newest, {
    required bool written,
  }) async =>
      newest != null &&
      newest.operation != operationId &&
      newest.body != _sentBody(definition, operationId) &&
      (written ||
          await _repository.laterRevision(
            definition.exerciseId,
            newest.operation,
            than: operationId,
          ));

  /// The acknowledgement of [attempt]: retained, or from posting its exact
  /// bytes.
  Future<Map<String, dynamic>> _written(
    _ForegroundRequests requests,
    FrozenWorkoutSelection selection,
    Map<String, dynamic> binding,
    WorkoutUploadAttempt attempt,
    void Function() current,
  ) async {
    final ack = await _repository.acknowledged(attempt);
    if (ack == null) {
      return _post(requests, selection, binding, attempt, current);
    }
    // A retained receipt is usable only in its original attachment.
    await _repository.freezeAttempt(
      selection,
      binding,
      attempt.command,
      current,
    );
    return ack;
  }

  Future<Map<String, dynamic>> _post(
    _ForegroundRequests requests,
    FrozenWorkoutSelection selection,
    Map<String, dynamic> binding,
    WorkoutUploadAttempt attempt,
    void Function() current,
  ) async {
    AnimusHttpResponse? received;
    var rejected = false;
    try {
      final response = received = await requests.post(attempt);
      final status = response.statusCode;
      if (status != 200) {
        if (![400, 401, 403, 404, 409, 413, 422].contains(status)) {
          throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.network);
        }
        final reason = _reason(response);
        final issue = status == 401 || status == 403
            ? AnimusWorkoutSendIssue.accessDenied
            : status == 413
            ? AnimusWorkoutSendIssue.requestTooLarge
            // The server does not know a pinned catalog revision yet.
            : reason == 'unknown_catalog_revision' ||
                  reason == 'catalog_pin_mismatch'
            ? AnimusWorkoutSendIssue.capabilityMissing
            // Values or a definition the server will never take: the same
            // bytes are not offered again; the reason stays with them.
            : reason == 'measurement_mismatch' || reason == 'definition_not_v2'
            ? AnimusWorkoutSendIssue.invalidValues
            : status == 400 && attempt.command['workout'] != null
            ? AnimusWorkoutSendIssue.invalidValues
            : AnimusWorkoutSendIssue.dependencyFailed;
        // HTTP rejection is retained separately from transport uncertainty.
        await _repository.outcome(selection, binding, attempt, {
          'kind': 'rejected',
          'issue': issue.name,
          'http_status': status,
          if (reason != null) 'reason': reason,
        }, current);
        rejected = true;
        throw WorkoutUploadBlocked(issue);
      }
      final body = _json(response, _responseLimit);
      _requireResult(body, attempt.command);
      final encoded = AnimusCommandBytes(attempt.command);
      final evidence = {
        'kind': 'acknowledged',
        'record': body['record'],
        'response_base64': base64Encode(response.body),
        'replayed': body['replayed'],
        'position': body['position'],
        'canonical_hash': encoded.canonicalHash,
        'canonical_bytes': encoded.canonical.length,
      };
      await _repository.outcome(selection, binding, attempt, evidence, current);
      current();
      return evidence;
    } on Object catch (e) {
      if (e is AnimusRecoveryFailure) rethrow;
      // The attempt was durable before I/O. Failure to commit this outcome leaves
      // that same attempt uncertain; no replacement identity can be allocated.
      if (!rejected) {
        try {
          await _repository.outcome(selection, binding, attempt, {
            'kind': 'uncertain',
            'issue': _issue(e).name,
            if (received != null) 'http_status': received.statusCode,
            if (received != null && received.body.length <= _responseLimit)
              'response_base64': base64Encode(received.body),
          }, current);
        } on Object {
          /* never mask the preserved original attempt */
        }
      }
      rethrow;
    }
  }

  @override
  Future<void> close() {
    if (_closing != null) return _closing!;
    _closed = true;
    return _closing = () async {
      await _http.close();
      await Future.wait(_covered.toList());
    }();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(close());
    super.dispose();
  }
}

final class _ForegroundRequests {
  _ForegroundRequests(
    this.owner,
    this.selection,
    this.binding,
    this.epoch,
    this.identity,
  ) : recovery = owner._recovery(binding);
  final AnimusWorkoutSender owner;
  final FrozenWorkoutSelection? selection;
  final Map<String, dynamic> binding;
  final int epoch;
  final AnimusIdentity identity;
  final AnimusRecoveryPort recovery;
  bool _refreshed = false;
  bool current() =>
      !owner._closed && owner.connection.foregroundCurrent(epoch, identity);
  Future<AnimusHttpResponse> get(
    List<String> path, {
    Map<String, dynamic>? expected,
  }) => _request(path, null, expected: expected);
  Future<AnimusHttpResponse> post(WorkoutUploadAttempt attempt) => _request(
    [
      'v1',
      'data-spaces',
      owner.connection.config!.dataSpaceId,
      'training',
      'actions',
    ],
    attempt.bytes,
    attempt: attempt,
    expected: attempt.command,
  );
  Future<AnimusHttpResponse> _request(
    List<String> path,
    List<int>? body, {
    WorkoutUploadAttempt? attempt,
    Map<String, dynamic>? expected,
  }) async {
    void check() => owner._current(epoch, identity);
    Future<AnimusHttpResponse> run(AnimusAuthSession session) async {
      if (selection != null) await owner._repository.check(binding, selection!);
      check();
      final config = owner.connection.config!;
      final uri = config.apiOrigin.replace(pathSegments: path);
      Future<AnimusHttpResponse> send(Map<String, String> extra) {
        final headers = {
          'Authorization': 'Bearer ${session.accessToken}',
          'Accept': 'application/json',
          AnimusDefinitionReadContract.admissionHeader: config.readAdmission,
          ...extra,
        };
        return body == null
            ? owner._http.get(
                uri: uri,
                headers: headers,
                maxResponseBytes: path.length == 3 ? 64 * 1024 : _responseLimit,
                timeout: _timeout,
              )
            : owner._http.post(
                uri: uri,
                headers: headers,
                body: body,
                maxResponseBytes: _responseLimit,
                timeout: _timeout,
              );
      }

      final discovery = path.length == 3;
      final response = await owner._cover(
        discovery
            ? recovery.discover(send, current)
            : recovery.exchange(
                attempt == null
                    ? RemoteApiRequest.read('workouts', path.last)
                    : RemoteApiRequest.action(
                        attempt.operationId,
                        attempt.id,
                        attempt.row['request_hash'] as String,
                      ),
                send,
                current,
                (response) {
                  if (response.statusCode != 200) return;
                  final value = _json(response, _responseLimit);
                  if (attempt != null) {
                    _requireResult(value, expected!);
                  } else if (expected != null) {
                    _validateRecord(value, expected);
                  }
                },
              ),
      );
      check();
      if (selection != null) await owner._repository.check(binding, selection!);
      check();
      return response;
    }

    check();
    final refreshes = owner.connection.foregroundRefreshes;
    var session = await owner.connection.sessionForForeground(epoch);
    if (owner.connection.foregroundRefreshes != refreshes) _refreshed = true;
    check();
    var result = await run(session);
    if (result.statusCode == 401 && !_refreshed) {
      _refreshed = true;
      session = await owner.connection.sessionForForeground(
        epoch,
        refresh: true,
      );
      check();
      result = await run(session);
    }
    return result;
  }
}

/// The catalog send needs its capability and the v2 per-kind versions.
void _requireCapability(AnimusHttpResponse info) {
  if (info.statusCode != 200) _httpStatus(info.statusCode);
  final discovery = _json(info, 64 * 1024);
  final training = discovery['training'];
  if (training is! Map ||
      training['implemented'] is! List ||
      !(training['implemented'] as List).contains(
        animusCatalogWorkoutCapability,
      ) ||
      training['max_command_bytes'] != animusWireLimit ||
      !_datasetsCompatible(training['datasets'])) {
    throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.capabilityMissing);
  }
  if (discovery['recovery'] is Map &&
      (discovery['recovery'] as Map)['required'] == true) {
    final datasets = training['datasets'] as List;
    if (datasets.length != 2 ||
        !datasets.every(
          (d) =>
              d is Map &&
              const ['definitions', 'workouts'].contains(d['name']) &&
              d['actions'] is List &&
              (d['actions'] as List).toSet().length ==
                  (d['name'] == 'definitions' ? 2 : 1) &&
              (d['actions'] as List).length ==
                  (d['name'] == 'definitions' ? 2 : 1) &&
              (d['actions'] as List).every(
                (a) =>
                    (d['name'] == 'definitions'
                            ? const ['create', 'edit']
                            : const ['finish'])
                        .contains(a),
              ),
        )) {
      throw const WorkoutUploadBlocked(
        AnimusWorkoutSendIssue.capabilityMissing,
      );
    }
  }
}

bool _datasetsCompatible(Object? datasets) =>
    datasets is List &&
    {
      'definitions': animusDefinitionV2,
      'workouts': animusWorkoutV2,
    }.entries.every(
      (version) => datasets.any(
        (d) =>
            d is Map &&
            d['name'] == version.key &&
            d['semantic_versions'] is List &&
            (d['semantic_versions'] as List).contains(version.value),
      ),
    );
void _httpStatus(int status) => throw WorkoutUploadBlocked(
  status == 401 || status == 403
      ? AnimusWorkoutSendIssue.accessDenied
      : AnimusWorkoutSendIssue.network,
);
Map<String, dynamic> _json(AnimusHttpResponse response, int limit) {
  if (response.body.length > limit ||
      !(response.headers['content-type'] ?? '').toLowerCase().startsWith(
        'application/json',
      ) ||
      !['', 'identity'].contains(response.headers['content-encoding'] ?? '')) {
    throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.invalidResponse);
  }
  try {
    final text = utf8.decode(response.body);
    return uploadMap(decodeStrictAnimusJson(text, maxDepth: 48));
  } on Object {
    throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.invalidResponse);
  }
}

final _reasonPattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

/// The stable `reason` of a rejection, when its body names one.
String? _reason(AnimusHttpResponse response) {
  try {
    final reason = _json(response, 64 * 1024)['reason'];
    return reason is String && _reasonPattern.hasMatch(reason) ? reason : null;
  } on WorkoutUploadBlocked {
    return null;
  }
}

/// The operation [selection] writes [definition] with when it must.
String _operation(
  FrozenWorkoutSelection selection,
  CatalogDefinitionV2 definition,
) =>
    selection.definitions.singleWhere(
          (d) => d['local_id'] == definition.exerciseId,
        )['operation_id']
        as String;

/// The definition an acknowledged write recorded.
Map<String, dynamic> _definitionRecord(Map<String, dynamic> ack) =>
    uploadMap(uploadMap(ack['record'])['definition_v2']);

/// [definition] as its command sends it, in canonical form.
String _sentBody(CatalogDefinitionV2 definition, String operationId) {
  final sent = uploadMap(
    jsonDecode(
      utf8.decode(
        catalogCommandBytes(definition.command(operationId: operationId)).wire,
      ),
    ),
  );
  return catalogCanonicalJson(uploadMap(sent['definition'])['definition']);
}

bool _v2(Map<String, dynamic> command) => const [
  animusDefinitionV2,
  animusWorkoutV2,
].contains(command['semantic_version']);

/// An action's result: its one record and nothing related. A v2 create can
/// be the first change of its dataset, at position 0.
void _requireResult(Map<String, dynamic> value, Map<String, dynamic> command) {
  if (value['record'] is! Map ||
      value['related'] is! List ||
      (value['related'] as List).isNotEmpty ||
      value['replayed'] is! bool ||
      value['position'] is! int ||
      (value['position'] as int) < (_v2(command) ? 0 : 1)) {
    throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.invalidResponse);
  }
  _validateRecord(uploadMap(value['record']), command);
}

void _validateRecord(
  Map<String, dynamic> record,
  Map<String, dynamic> command,
) {
  if (_v2(command)) return _validateV2Record(record, command);
  // The sender writes v2 commands only. A v1 command is a retained attempt of
  // the retired native send. A reviewed retry never posts one, but `send`
  // posts and reads back whatever attempt a catalog selection's finish
  // operation holds; its record is checked as before.
  Never bad() =>
      throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.invalidResponse);
  final target = uploadMap(command['target']), kind = target['kind'];
  final member = kind == 'exercise' ? 'definition' : 'workout';
  if (record['kind'] != kind ||
      record.keys.where((k) => k != 'kind').length != 1 ||
      record[member] is! Map) {
    bad();
  }
  final r = uploadMap(record[member]);
  if (!mapEquals(uploadMap(r['ref']), target) ||
      r['revision'] != (command['base_revision'] as int) + 1 ||
      r['deleted_at'] != null ||
      r['source_origin'] != 'native' ||
      r['field_attribution'] is! Map ||
      uploadMap(r['id'])['value'] != target['id']) {
    bad();
  }
  final op = command['operation_id'];
  final attrs = uploadMap(r['field_attribution']);
  final patch = uploadMap(uploadMap(command[member])[member]);
  for (final field in patch.keys) {
    final expected = uploadMap(patch[field]), actual = uploadMap(r[field]);
    if (actual['state'] != expected['state'] ||
        !deepUploadEqual(actual['value'], expected['value']) ||
        uploadMap(attrs[field])['operation_id'] != op) {
      bad();
    }
  }
  if (kind == 'workout') {
    final w = uploadMap(command['workout']), draft = uploadMap(w['draft']);
    if (uploadMap(attrs['finished_at'])['operation_id'] != op ||
        uploadMap(r['date'])['value'] !=
            (w['finished_at'] as String).substring(0, 10) ||
        uploadMap(r['duration_min'])['value'] !=
            ((draft['elapsed_seconds'] as int) + 30) ~/ 60 ||
        uploadMap(r['day_template_id'])['state'] != 'null') {
      bad();
    }
    final returnedTime = uploadMap(r['finished_at'])['value'];
    if (returnedTime is! String ||
        DateTime.tryParse(returnedTime) !=
            DateTime.tryParse(w['finished_at'] as String)) {
      bad();
    }
    final bases = (w['definition_bases'] as List).map(uploadMap).toList();
    final returnedBases = (r['reference_bases'] as List)
        .map(uploadMap)
        .toList();
    if (bases.length != returnedBases.length ||
        bases.any((b) => !returnedBases.any((a) => deepUploadEqual(a, b)))) {
      bad();
    }
    final expectedSets = <Map<String, dynamic>>[];
    final expectedBlocks = <Map<String, dynamic>>[];
    for (final raw in draft['blocks'] as List) {
      final block = uploadMap(raw);
      final sets = (block['sets'] as List)
          .map((s) => uploadMap(uploadMap(s)['set']))
          .toList();
      expectedSets.addAll(sets);
      expectedBlocks.add({
        'id': block['id'],
        'exercise': block['exercise'],
        'set_ids': [for (final s in sets) uploadMap(s['id'])['value']],
      });
    }
    if (!deepUploadEqual(expectedBlocks, r['blocks']) ||
        (r['sets'] as List).length != expectedSets.length) {
      bad();
    }
    for (var i = 0; i < expectedSets.length; i++) {
      final actual = uploadMap((r['sets'] as List)[i]),
          expected = expectedSets[i];
      if (uploadMap(actual['set_number'])['value'] != i + 1 ||
          !deepUploadEqual(uploadMap(actual['session_id'])['value'], target)) {
        bad();
      }
      for (final field in expected.keys) {
        if (!deepUploadEqual(
              uploadMap(actual[field])['value'],
              uploadMap(expected[field])['value'],
            ) ||
            uploadMap(actual[field])['state'] !=
                uploadMap(expected[field])['state']) {
          bad();
        }
      }
    }
  }
}

// A v2 record is what the command asked for: its definition as sent, or the
// workout the server's finish rules record from it. The sent draft is
// already normalized, so its selections and blocks are the record's.
void _validateV2Record(
  Map<String, dynamic> record,
  Map<String, dynamic> command,
) {
  Never bad() =>
      throw const WorkoutUploadBlocked(AnimusWorkoutSendIssue.invalidResponse);
  final target = uploadMap(command['target']), kind = target['kind'];
  final member = kind == 'exercise' ? 'definition_v2' : 'workout_v2';
  if (record['kind'] != kind ||
      record.keys.where((k) => k != 'kind').length != 1 ||
      record[member] is! Map) {
    bad();
  }
  final r = uploadMap(record[member]);
  if (r['ref'] is! Map ||
      !mapEquals(uploadMap(r['ref']), target) ||
      r['revision'] != (command['base_revision'] as int) + 1 ||
      r['semantic_version'] != command['semantic_version'] ||
      r['deleted_at'] != null) {
    bad();
  }
  if (kind == 'exercise') {
    if (catalogCanonicalJson(r['definition']) !=
        catalogCanonicalJson(uploadMap(command['definition'])['definition'])) {
      bad();
    }
    return;
  }
  final w = uploadMap(command['workout']), draft = uploadMap(w['draft']);
  final sent = w['finished_at'] as String;
  final finished = DateTime.parse(sent);
  final started = draft['started_at'] is String
      ? DateTime.parse(draft['started_at'] as String)
      : null;
  final elapsed =
      (draft['elapsed_seconds'] as int) +
      (started == null ? 0 : max(0, finished.difference(started).inSeconds));
  final returned = r['finished_at'] is String
      ? DateTime.tryParse(r['finished_at'] as String)
      : null;
  final metadata = uploadMap(w['workout']);
  // Text the finish does not hold is recorded as null.
  String text(String field) => catalogCanonicalJson(
    metadata[field] ?? {'state': 'null', 'raw': null, 'value': null},
  );
  final bases = (w['definition_bases'] as List).map(uploadMap).toList();
  final returnedBases = r['definition_bases'] is List
      ? (r['definition_bases'] as List).map(uploadMap).toList()
      : const <Map<String, dynamic>>[];
  if (returned == null ||
      !returned.isAtSameMomentAs(finished) ||
      r['date'] != sent.substring(0, 10) ||
      r['duration_min'] != (elapsed + 30) ~/ 60 ||
      catalogCanonicalJson(r['split_label']) != text('split_label') ||
      catalogCanonicalJson(r['notes']) != text('notes') ||
      bases.length != returnedBases.length ||
      bases.any((b) => !returnedBases.any((a) => deepUploadEqual(a, b))) ||
      catalogCanonicalJson({
            'selections': r['selections'],
            'blocks': r['blocks'],
          }) !=
          catalogCanonicalJson({
            'selections': draft['selections'],
            'blocks': draft['blocks'],
          })) {
    bad();
  }
}

bool deepUploadEqual(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && deepUploadEqual(a[k], b[k]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        List.generate(
          a.length,
          (i) => i,
        ).every((i) => deepUploadEqual(a[i], b[i]));
  }
  return a == b;
}

AnimusWorkoutSendIssue _issue(Object e) {
  if (e is AnimusRecoveryFailure ||
      e is StoreException && e.category.startsWith('remote_')) {
    return AnimusWorkoutSendIssue.recoveryBlocked;
  }
  if (e is WorkoutUploadBlocked) return e.issue;
  if (e is CatalogWorkoutRefused) return catalogRefusalIssue(e.reason);
  if (e is AnimusAuthFailure) {
    return switch (e.kind) {
      AnimusAuthFailureKind.accountChanged =>
        AnimusWorkoutSendIssue.differentScope,
      AnimusAuthFailureKind.sessionExpired =>
        AnimusWorkoutSendIssue.notConnected,
      AnimusAuthFailureKind.cancelled => AnimusWorkoutSendIssue.cancelled,
      _ => AnimusWorkoutSendIssue.invalidResponse,
    };
  }
  if (e is AnimusHttpFailure) {
    return e.kind == AnimusHttpFailureKind.invalidResponse ||
            e.kind == AnimusHttpFailureKind.responseTooLarge
        ? AnimusWorkoutSendIssue.invalidResponse
        : AnimusWorkoutSendIssue.network;
  }
  if (e is StoreException &&
      [
        'stale_generation',
        'foreign_profile',
        'profile_fenced',
      ].contains(e.category)) {
    return AnimusWorkoutSendIssue.differentScope;
  }
  if (e is FormatException || e is TypeError) {
    return AnimusWorkoutSendIssue.invalidResponse;
  }
  return AnimusWorkoutSendIssue.localCommitUncertain;
}

/// Shared validation for an explicit reviewed retry of the frozen wire command.
void validateReviewedWorkoutRecord(
  Map<String, dynamic> record,
  Map<String, dynamic> command,
) => _validateRecord(record, command);

/// The catalog send's capability and v2 versions, for a reviewed retry.
void requireCatalogWorkoutCapability(AnimusHttpResponse response) =>
    _requireCapability(response);
