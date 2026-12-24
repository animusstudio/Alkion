import 'dart:async';

import 'package:flutter/foundation.dart';

import 'adapters/http_sync_api.dart' show SyncAuthorization;
import 'connection_record.dart';
import 'core/discovery.dart';
import 'core/secret_store.dart';
import 'core/server_address.dart';
import 'core/server_identity.dart';
import 'core/session.dart';
import 'core/sign_in_steps.dart';
import 'core/tokens.dart';
import 'core/transport.dart';
import 'engine/sync_api.dart' show SyncApiFailure, SyncApiFailureKind;
import 'oidc_sign_in.dart';

enum SyncConnectionPhase {
  disconnected,
  readingServer,
  choosingMethod,

  /// [SyncConnectionController.step] is the step to show, or null while the
  /// app talks to the server or the browser is open.
  signingIn,
  connected,

  /// A revoked or expired token: everything local is kept.
  signInAgain,

  /// [SyncConnectionController.error] says why.
  failed,
}

enum SyncConnectionError {
  /// [SyncConnectionController.addressError] says what is wrong with it.
  invalidAddress,

  /// No valid discovery document: nothing was stored (C3).
  notAlkionServer,
  unreachable,

  /// 429 or 5xx: try again later.
  unavailable,

  /// No shared protocol version, no sign-in method or step this app knows.
  newerAlkionNeeded,

  /// The server sends the user to the browser and lists no browser sign-in.
  cannotSignInHere,

  /// The server or issuer refused; [SyncConnectionController.message] may
  /// hold the server's text.
  refused,
  timedOut,

  /// The server lost the sign-in session twice: start again.
  sessionLost,

  /// 403 `forbidden`: this account is not allowed on this server (C7).
  forbidden,

  /// 403 `account_unavailable` (C7).
  accountUnavailable,

  /// Another server ID at the connected address: no token is sent (D3).
  serverChanged,
  secureStorageUnavailable,
  localStoreUnavailable,
  invalidResponse,
}

/// What discovery said about the server being connected.
final class SyncServerInfo {
  const SyncServerInfo({
    required this.identity,
    required this.name,
    required this.methods,
  });

  final ServerIdentity identity;
  final String name;

  /// The server's methods that this app knows, in the server's order. Of
  /// `oidc_code` and `oidc` only the one this app uses here is named.
  final List<SyncSignInMethod> methods;

  ServerAddress get address => identity.address;
  bool get plainHttp => address.plainHttp;
}

/// The sync connection of plan 2026-12-21-sync-connection, for the screens of
/// task B3. Foreground only: no call is made before an explicit action (D10),
/// nothing refreshes on a timer, and nothing is written before sign-in
/// succeeded (C3, C4). The constructor performs no I/O.
///
/// It is also the [SignInPresenter] of the `steps` engine: a step shows as
/// [step] while [phase] is `signingIn`, and [answer] sends the user's answer.
final class SyncConnectionController extends ChangeNotifier
    implements SignInPresenter {
  SyncConnectionController({
    required SyncSecretStore secrets,
    required SyncConnectionRecords records,
    SyncOidcPort? oidc,
    SyncTransport Function(ServerAddress origin)? transportFor,
    DateTime Function()? now,
  }) : _secrets = secrets,
       _records = records,
       _oidc = oidc ?? OidcSyncSignIn(transportFor: transportFor),
       _transportFor = transportFor ?? SyncTransport.new,
       _now = now ?? DateTime.now;

  final SyncSecretStore _secrets;
  final SyncConnectionRecords _records;
  final SyncOidcPort _oidc;
  final SyncTransport Function(ServerAddress origin) _transportFor;
  final DateTime Function() _now;

  SyncConnectionPhase _phase = SyncConnectionPhase.disconnected;
  SyncConnectionPhase _resting = SyncConnectionPhase.disconnected;
  SyncConnectionError? _error;
  String? _message;
  ServerAddressError? _addressError;
  SyncServerInfo? _server;
  Discovery? _discovery;
  bool _httpWarningAccepted = false;
  bool _browserOffered = false;
  SyncSignInMethod? _method;
  SignInStep? _step;
  SyncConnectionRecord? _connection;
  SyncTokens? _tokens;

  int _epoch = 0;
  SyncTransport? _transport;
  StepsSignInEngine? _engine;
  Completer<SignInAnswer>? _ask;
  bool _oidcRunning = false;
  bool _committing = false;
  bool _closed = false;

  /// Disconnects that run now. Until one is done [_connection] still says
  /// signed in, but its token serves nobody: a renewal that began meanwhile
  /// would write tokens back after they were deleted.
  int _disconnecting = 0;

  /// Refresh calls in flight; [_fence] closes them.
  final _refreshTransports = <SyncTransport>{};

  /// Asked for while a sign-in was being stored, run once the commit has
  /// finished, so a tap is never lost: a Disconnect first, then the one
  /// latest other action. A later request never replaces a Disconnect.
  Completer<void>? _deferredDisconnect;
  Future<void> Function()? _deferred;
  Completer<void>? _deferredDone;

  /// The refresh write in flight. A delete or another write waits for it, so
  /// a delete asked after it always wins. Not a standing future chain: one
  /// that outlived its caller's zone could never complete in another.
  Future<void>? _refreshWrite;

  SyncConnectionPhase get phase => _phase;
  SyncConnectionError? get error => _error;

  /// The server's own text for a refusal or an error, when it sent one.
  String? get message => _message;
  ServerAddressError? get addressError => _addressError;

  /// While reading the server, choosing a method and signing in.
  SyncServerInfo? get server => _server;

  /// A plain-HTTP server whose warning was not accepted yet: no method can
  /// be chosen before [acceptHttpWarning] (D7, C6).
  bool get needsHttpWarning =>
      _phase == SyncConnectionPhase.choosingMethod &&
      (_server?.plainHttp ?? false) &&
      !_httpWarningAccepted;

  /// The server asked for a step this app does not know; [server] now lists
  /// only the browser sign-in.
  bool get browserOffered => _browserOffered;
  SyncSignInMethod? get method => _method;
  SignInStep? get step => _step;

  /// The persisted connection: the server and account this profile is
  /// connected to, or was before Disconnect (then `signedIn` is false).
  SyncConnectionRecord? get connection => _connection;

  /// Change server is running: Cancel returns to the kept connection.
  bool get changingServer =>
      _resting == SyncConnectionPhase.connected &&
      _phase != SyncConnectionPhase.connected;

  bool _current(int epoch) => !_closed && epoch == _epoch;

  void _publish(
    SyncConnectionPhase phase, {
    SyncConnectionError? error,
    String? message,
    bool rest = false,
  }) {
    if (_closed) return;
    _phase = phase;
    _error = error;
    _message = message;
    // Where Cancel returns to: the last settled connection state.
    if (rest) _resting = phase;
    notifyListeners();
  }

  void _fail(SyncConnectionError error, {String? message}) {
    _step = null;
    _closeTransport();
    _publish(SyncConnectionPhase.failed, error: error, message: message);
  }

  /// Ends the running attempt: the request in flight is aborted, a pending
  /// step is answered with Cancel and the browser is closed. Nothing of the
  /// attempt was stored, so nothing has to be removed.
  void _fence() {
    _epoch++;
    final ask = _ask;
    _ask = null;
    if (ask != null && !ask.isCompleted) ask.complete(const SignInCancel());
    _engine?.cancel();
    _engine = null;
    _closeTransport();
    for (final transport in _refreshTransports.toList()) {
      unawaited(transport.close());
    }
    _refreshTransports.clear();
    if (_oidcRunning) {
      _oidcRunning = false;
      unawaited(_oidc.cancel().catchError((Object _) {}));
    }
    _step = null;
    _method = null;
    _browserOffered = false;
    _addressError = null;
  }

  Future<void> _afterRefreshWrite() async {
    final write = _refreshWrite;
    if (write != null) await write.catchError((Object _) {});
  }

  /// Runs [action] after the running commit (and after a Disconnect asked
  /// for meanwhile); a newer request replaces an older one not run yet.
  Future<void> _afterCommit(Future<void> Function() action) {
    _dropDeferred();
    final done = _deferredDone = Completer<void>();
    _deferred = action;
    return done.future;
  }

  /// A Disconnect asked for during the commit: it is the latest request, so
  /// an older pending action is dropped; later ones run after it.
  Future<void> _disconnectAfterCommit() {
    _dropDeferred();
    return (_deferredDisconnect ??= Completer<void>()).future;
  }

  void _dropDeferred() {
    final replaced = _deferredDone;
    _deferred = null;
    _deferredDone = null;
    if (replaced != null && !replaced.isCompleted) replaced.complete();
  }

  void _endCommit() {
    _committing = false;
    final disconnectDone = _deferredDisconnect;
    final action = _deferred, done = _deferredDone;
    _deferredDisconnect = null;
    _deferred = null;
    _deferredDone = null;
    if (disconnectDone == null && action == null) return;
    unawaited(() async {
      if (disconnectDone != null) {
        try {
          await disconnect();
        } finally {
          disconnectDone.complete();
        }
      }
      if (action != null && done != null) {
        try {
          await action();
        } finally {
          if (!done.isCompleted) done.complete();
        }
      }
    }());
  }

  void _closeTransport() {
    final transport = _transport;
    _transport = null;
    if (transport != null) unawaited(transport.close());
  }

  /// Reads the persisted connection and its tokens: local only, no network.
  Future<void> restore() async {
    if (_closed) return;
    if (_committing) return _afterCommit(restore);
    _fence();
    final epoch = _epoch;
    final SyncConnectionRecord? record;
    try {
      record = await _records.load();
    } on Object {
      if (_current(epoch)) _fail(SyncConnectionError.localStoreUnavailable);
      return;
    }
    if (!_current(epoch)) return;
    _connection = record;
    _tokens = null;
    if (record == null || !record.signedIn) {
      _publish(SyncConnectionPhase.disconnected, rest: true);
      return;
    }
    if (record.method == SyncSignInMethod.none) {
      _publish(SyncConnectionPhase.connected, rest: true);
      return;
    }
    final String? secret;
    try {
      secret = await _secrets.read(record.secretKey);
    } on Object {
      if (_current(epoch)) _fail(SyncConnectionError.secureStorageUnavailable);
      return;
    }
    if (!_current(epoch)) return;
    final tokens = secret == null ? null : SyncTokens.fromSecret(secret);
    if (tokens == null || tokens.method != record.method) {
      _publish(SyncConnectionPhase.signInAgain, rest: true);
      return;
    }
    _tokens = tokens;
    _publish(SyncConnectionPhase.connected, rest: true);
  }

  /// Reads `<address>/.well-known/alkion-sync`, then offers its methods.
  Future<void> connect(String typedAddress) async {
    if (_closed) return;
    if (_committing) return _afterCommit(() => connect(typedAddress));
    _fence();
    final epoch = _epoch;
    _server = null;
    _discovery = null;
    final ServerAddress address;
    try {
      address = ServerAddress.parse(typedAddress);
    } on ServerAddressException catch (e) {
      _addressError = e.error;
      _fail(SyncConnectionError.invalidAddress);
      return;
    }
    _publish(SyncConnectionPhase.readingServer);
    final transport = _transport = _transportFor(address);
    final Discovery discovery;
    try {
      discovery = await Discovery.fetch(transport);
    } on DiscoveryFailure catch (failure) {
      if (_current(epoch)) {
        _fail(switch (failure.kind) {
          DiscoveryFailureKind.unreachable => SyncConnectionError.unreachable,
          DiscoveryFailureKind.unavailable => SyncConnectionError.unavailable,
          DiscoveryFailureKind.notAlkionServer =>
            SyncConnectionError.notAlkionServer,
          DiscoveryFailureKind.unsupportedVersion =>
            SyncConnectionError.newerAlkionNeeded,
        });
      }
      return;
    }
    if (!_current(epoch)) return;
    // The browser sign-in this app does not use here counts as unknown.
    final unused = discovery.oidc?.method == SyncSignInMethod.oidc_code
        ? SyncSignInMethod.oidc
        : SyncSignInMethod.oidc_code;
    final methods = [
      for (final name in discovery.methods)
        ...SyncSignInMethod.values.where((m) => m.name == name && m != unused),
    ];
    if (methods.isEmpty) {
      _fail(SyncConnectionError.newerAlkionNeeded);
      return;
    }
    _discovery = discovery;
    _server = SyncServerInfo(
      identity: discovery.identity,
      name: discovery.serverName,
      methods: List.unmodifiable(methods),
    );
    final known = _connection;
    _httpWarningAccepted =
        !address.plainHttp ||
        (known != null &&
            known.identity == discovery.identity &&
            known.httpWarningShown);
    _publish(SyncConnectionPhase.choosingMethod);
  }

  /// The user saw the plain-HTTP warning for [server]. Stored with the
  /// connection once sign-in succeeds.
  void acceptHttpWarning() {
    if (_phase != SyncConnectionPhase.choosingMethod || _server == null) {
      return;
    }
    _httpWarningAccepted = true;
    if (!_closed) notifyListeners();
  }

  /// Signs in with [method], one of [server]'s methods.
  Future<void> chooseMethod(SyncSignInMethod method) async {
    final server = _server, discovery = _discovery, transport = _transport;
    if (_phase != SyncConnectionPhase.choosingMethod ||
        server == null ||
        discovery == null ||
        transport == null ||
        !server.methods.contains(method) ||
        needsHttpWarning ||
        _closed) {
      return;
    }
    final epoch = _epoch;
    _method = method;
    _browserOffered = false;
    _publish(SyncConnectionPhase.signingIn);
    SyncTokens? tokens;
    if (method == SyncSignInMethod.steps) {
      final engine = _engine = StepsSignInEngine(
        transport: transport,
        discovery: discovery,
        presenter: this,
        now: _now,
      );
      final outcome = await engine.run();
      if (!_current(epoch)) return;
      _engine = null;
      _step = null;
      switch (outcome.end) {
        case StepsEnd.signedIn:
          tokens = outcome.tokens;
        case StepsEnd.cancelled:
          _method = null;
          _publish(SyncConnectionPhase.choosingMethod);
          return;
        case StepsEnd.continueInBrowser:
          _method = discovery.oidc!.method;
          _publish(SyncConnectionPhase.signingIn);
          tokens = await _signInOidc(epoch, discovery);
          if (tokens == null) return;
        case StepsEnd.browserOffered:
          _method = null;
          _browserOffered = true;
          _server = SyncServerInfo(
            identity: server.identity,
            name: server.name,
            methods: [discovery.oidc!.method],
          );
          _publish(SyncConnectionPhase.choosingMethod);
          return;
        case StepsEnd.refused:
          _fail(SyncConnectionError.refused, message: outcome.message);
          return;
        case StepsEnd.needsNewerApp:
          _fail(SyncConnectionError.newerAlkionNeeded);
          return;
        case StepsEnd.cannotSignInHere:
          _fail(SyncConnectionError.cannotSignInHere);
          return;
        case StepsEnd.sessionLost:
          _fail(SyncConnectionError.sessionLost);
          return;
        case StepsEnd.unreachable:
          _fail(SyncConnectionError.unreachable);
          return;
        case StepsEnd.unavailable:
          _fail(SyncConnectionError.unavailable);
          return;
        case StepsEnd.invalid:
          _fail(SyncConnectionError.invalidResponse);
          return;
      }
    } else if (method != SyncSignInMethod.none) {
      tokens = await _signInOidc(epoch, discovery);
      if (tokens == null) return;
    }
    final kept =
        _current(epoch) && await _commit(epoch, transport, discovery, tokens);
    if (!kept && tokens != null) _giveUp(tokens, discovery.address);
  }

  /// Tells the server, once and without waiting, that a sign-in ended whose
  /// tokens this phone no longer has: it would go on listing the phone.
  void _giveUp(SyncTokens tokens, ServerAddress server) =>
      unawaited(revokeSyncTokens(tokens, server, transportFor: _transportFor));

  /// Null when it ended otherwise; the state is already published then.
  Future<SyncTokens?> _signInOidc(int epoch, Discovery discovery) async {
    final oidc = discovery.oidc;
    if (oidc == null) {
      _fail(SyncConnectionError.cannotSignInHere);
      return null;
    }
    _oidcRunning = true;
    try {
      final tokens = await _oidc.signIn(oidc);
      if (!_current(epoch)) {
        if (tokens != null) _giveUp(tokens, discovery.address);
        return null;
      }
      if (tokens == null) {
        _method = null;
        _publish(SyncConnectionPhase.choosingMethod);
      }
      return tokens;
    } on SyncOidcFailure catch (failure) {
      if (_current(epoch)) {
        _fail(switch (failure.kind) {
          SyncOidcFailureKind.refused => SyncConnectionError.refused,
          SyncOidcFailureKind.timedOut => SyncConnectionError.timedOut,
          SyncOidcFailureKind.unreachable => SyncConnectionError.unreachable,
          SyncOidcFailureKind.forbidden => SyncConnectionError.forbidden,
          SyncOidcFailureKind.accountUnavailable =>
            SyncConnectionError.accountUnavailable,
          SyncOidcFailureKind.invalid => SyncConnectionError.invalidResponse,
        });
      }
      return null;
    } finally {
      if (_current(epoch)) _oidcRunning = false;
    }
  }

  /// Reads the session with the new tokens; only then are the tokens and the
  /// record written (C4). The old connection's tokens go when another server
  /// or account replaces it. True when [tokens] are what this phone keeps.
  Future<bool> _commit(
    int epoch,
    SyncTransport transport,
    Discovery discovery,
    SyncTokens? tokens,
  ) async {
    _step = null;
    final SyncSession session;
    try {
      session = await SyncSession.fetch(
        transport,
        discovery,
        accessToken: tokens?.accessToken,
      );
    } on SessionFailure catch (failure) {
      if (_current(epoch)) {
        _fail(_sessionError(failure.kind), message: failure.message);
      }
      return false;
    }
    if (!_current(epoch)) return false;
    final previous = _connection;
    final record = SyncConnectionRecord(
      identity: discovery.identity,
      serverName: discovery.serverName,
      method: _method!,
      accountId: session.account.id,
      accountName: session.account.name,
      httpWarningShown: discovery.address.plainHttp && _httpWarningAccepted,
      signedIn: true,
    );
    final key = record.secretKey;
    final replaced =
        previous != null &&
        previous.signedIn &&
        previous.method != SyncSignInMethod.none &&
        (previous.secretKey != key || tokens == null);
    final sameSlot =
        previous != null &&
        previous.signedIn &&
        previous.method != SyncSignInMethod.none &&
        previous.secretKey == key;
    _committing = true;
    try {
      try {
        if (tokens != null) {
          if (_refreshWrite != null) await _afterRefreshWrite();
          await _secrets.write(key, tokens.toSecret());
        }
        try {
          await _records.save(record);
        } on Object {
          var kept = false;
          if (tokens != null) {
            // The kept connection gets its own tokens back. If the store
            // refuses that, the new ones are what it holds after a restart.
            if (_refreshWrite != null) await _afterRefreshWrite();
            final before = sameSlot ? _tokens : null;
            try {
              await (before == null
                  ? _secrets.delete(key)
                  : _secrets.write(key, before.toSecret()));
            } on Object {
              kept = sameSlot;
            }
          }
          if (_current(epoch)) {
            _fail(SyncConnectionError.localStoreUnavailable);
          }
          return kept;
        }
      } on Object {
        if (_current(epoch)) {
          _fail(SyncConnectionError.secureStorageUnavailable);
        }
        return false;
      }
      if (replaced) {
        if (_refreshWrite != null) await _afterRefreshWrite();
        await _secrets.delete(previous.secretKey).catchError((Object _) {});
      }
      _connection = record;
      _tokens = tokens;
      if (!_current(epoch)) return true;
      _closeTransport();
      _server = null;
      _discovery = null;
      _method = null;
      _publish(SyncConnectionPhase.connected, rest: true);
      return true;
    } finally {
      // Cancel, Disconnect, Change server, connect or restore asked for
      // meanwhile runs now, on the settled state.
      _endCommit();
    }
  }

  static SyncConnectionError _sessionError(SessionFailureKind kind) =>
      switch (kind) {
        SessionFailureKind.forbidden => SyncConnectionError.forbidden,
        SessionFailureKind.accountUnavailable =>
          SyncConnectionError.accountUnavailable,
        SessionFailureKind.retryLater => SyncConnectionError.unavailable,
        SessionFailureKind.unreachable => SyncConnectionError.unreachable,
        SessionFailureKind.signInAgain ||
        SessionFailureKind.notFound ||
        SessionFailureKind.invalid => SyncConnectionError.invalidResponse,
      };

  @override
  Future<SignInAnswer> ask(SignInStep step) {
    if (_closed || _phase != SyncConnectionPhase.signingIn) {
      return Future.value(const SignInCancel());
    }
    final ask = _ask = Completer<SignInAnswer>();
    _step = step;
    notifyListeners();
    return ask.future;
  }

  /// The user's answer to [step]. [SignInCancel] returns to the methods.
  void answer(SignInAnswer answer) {
    final ask = _ask;
    if (ask == null || ask.isCompleted) return;
    _ask = null;
    _step = null;
    if (!_closed) notifyListeners();
    ask.complete(answer);
  }

  /// Stops reading the server or signing in. Nothing was stored; the state
  /// returns to where it was before (a kept connection stays).
  Future<void> cancel() async {
    if (_closed) return;
    if (_committing) return _afterCommit(cancel);
    _fence();
    _server = null;
    _discovery = null;
    _publish(_resting);
  }

  /// Leaves the current connection in place until another sign-in succeeds.
  void changeServer() {
    if (_closed) return;
    if (_committing) {
      unawaited(_afterCommit(() async => changeServer()));
      return;
    }
    _fence();
    _server = null;
    _discovery = null;
    _publish(SyncConnectionPhase.disconnected);
  }

  /// Removes the tokens and keeps everything else, the record included, so
  /// signing in again to the same server and account finds the same identity
  /// (C8). An `oidc_code` server is told that the sign-in ended, without
  /// waiting for it: with no network the phone disconnects just the same.
  Future<void> disconnect() async {
    if (_closed) return;
    if (_committing) return _disconnectAfterCommit();
    _disconnecting++;
    try {
      await _disconnect();
    } finally {
      _disconnecting--;
    }
  }

  Future<void> _disconnect() async {
    _fence();
    _server = null;
    _discovery = null;
    final epoch = _epoch;
    final record = _connection;
    if (record != null && record.signedIn) {
      try {
        if (record.method != SyncSignInMethod.none) {
          if (_refreshWrite != null) await _afterRefreshWrite();
          await _secrets.delete(record.secretKey);
        }
      } on Object {
        if (_current(epoch)) {
          _fail(SyncConnectionError.secureStorageUnavailable);
        }
        return;
      }
      final ended = _tokens;
      _tokens = null;
      if (ended != null) _giveUp(ended, record.address);
      try {
        await _records.save(record.disconnected());
      } on Object {
        if (_current(epoch)) _fail(SyncConnectionError.localStoreUnavailable);
        return;
      }
      _connection = record.disconnected();
    }
    if (!_current(epoch)) return;
    _publish(SyncConnectionPhase.disconnected, rest: true);
  }

  /// An explicit check of the connected session (C7, C9): rereads discovery,
  /// sends the token only to the same server identity, refreshes once after
  /// a 401 when it can, and reports "Sign in again" when that fails. Local
  /// data, the record and the tokens are kept. Only from a settled state: it
  /// never ends a sign-in or a Change server in progress.
  Future<void> checkSession() async {
    // A refresh already running (one for sync) is waited for, not cut off:
    // its answer may have rotated the refresh token, so starting another
    // with the old one would end in "Sign in again".
    final running = _refreshing;
    if (running != null) {
      await running.result.then<void>((_) {}, onError: (Object _) {});
      return checkSession();
    }
    final record = _connection;
    if (_committing ||
        _disconnecting > 0 ||
        _closed ||
        !const {
          SyncConnectionPhase.connected,
          SyncConnectionPhase.signInAgain,
          SyncConnectionPhase.failed,
        }.contains(_phase) ||
        record == null ||
        !record.signedIn ||
        (record.method != SyncSignInMethod.none && _tokens == null)) {
      return;
    }
    _fence();
    final epoch = _epoch;
    final transport = _transport = _transportFor(record.address);
    try {
      final discovery = await Discovery.fetch(transport);
      if (!_current(epoch)) return;
      if (discovery.identity != record.identity) {
        _fail(SyncConnectionError.serverChanged);
        return;
      }
      var tokens = _tokens;
      var refreshed = false;
      if (tokens != null &&
          tokens.refreshToken != null &&
          !identical(tokens, _refused) &&
          tokens.expired(_now().toUtc())) {
        tokens = await _sharedRefresh(epoch, record, tokens);
        if (tokens == null) return;
        refreshed = true;
      }
      while (true) {
        try {
          final session = await SyncSession.fetch(
            transport,
            discovery,
            accessToken: tokens?.accessToken,
          );
          if (!_current(epoch)) return;
          if (session.account.id != record.accountId) {
            _fail(SyncConnectionError.invalidResponse);
            return;
          }
          _closeTransport();
          _publish(SyncConnectionPhase.connected, rest: true);
          return;
        } on SessionFailure catch (failure) {
          if (!_current(epoch)) return;
          if (failure.kind != SessionFailureKind.signInAgain) {
            _fail(_sessionError(failure.kind), message: failure.message);
            return;
          }
          if (refreshed ||
              tokens?.refreshToken == null ||
              identical(tokens, _refused)) {
            _closeTransport();
            _publish(SyncConnectionPhase.signInAgain, rest: true);
            return;
          }
          tokens = await _sharedRefresh(epoch, record, tokens!);
          if (tokens == null) return;
          refreshed = true;
        }
      }
    } on DiscoveryFailure catch (failure) {
      if (!_current(epoch)) return;
      _fail(switch (failure.kind) {
        DiscoveryFailureKind.unreachable => SyncConnectionError.unreachable,
        DiscoveryFailureKind.unavailable => SyncConnectionError.unavailable,
        _ => SyncConnectionError.notAlkionServer,
      });
    } on SyncTokenFailure catch (failure) {
      if (!_current(epoch)) return;
      if (failure.kind == SyncTokenFailureKind.rejected) {
        _closeTransport();
        _publish(SyncConnectionPhase.signInAgain, rest: true);
        return;
      }
      _fail(switch (failure.kind) {
        SyncTokenFailureKind.unreachable => SyncConnectionError.unreachable,
        SyncTokenFailureKind.retryLater => SyncConnectionError.unavailable,
        _ => SyncConnectionError.invalidResponse,
      });
    } on SyncSecretStoreUnavailable {
      if (_current(epoch)) _fail(SyncConnectionError.secureStorageUnavailable);
    } on ServerAddressException {
      if (_current(epoch)) _fail(SyncConnectionError.invalidResponse);
    }
  }

  /// A `steps` or `oidc_code` refresh token goes only to the server's own
  /// origin; an `oidc` one only to the issuer's token endpoint kept from
  /// sign-in (D4, C5).
  /// Null when Disconnect, Cancel, Change server or restore came first: the
  /// answer is dropped and nothing is written.
  Future<SyncTokens?> _refresh(
    int epoch,
    SyncConnectionRecord record,
    SyncTokens tokens,
  ) async {
    if (tokens.method.tokensFromServer &&
        !record.address.sameOrigin(tokens.tokenEndpoint)) {
      throw const SyncTokenFailure(SyncTokenFailureKind.rejected);
    }
    final SyncTokens fresh;
    SyncTransport? used;
    try {
      fresh = await refreshSyncTokens(
        tokens,
        transportFor: (origin) {
          final transport = used = _transportFor(origin);
          _refreshTransports.add(transport);
          return transport;
        },
        now: _now,
      );
    } on SyncTokenFailure catch (failure) {
      if (!_current(epoch)) return null;
      if (failure.kind == SyncTokenFailureKind.rejected ||
          failure.kind == SyncTokenFailureKind.invalid) {
        // Spent or revoked: no caller sends it again.
        if (identical(_tokens, tokens)) _refused = tokens;
      }
      rethrow;
    } finally {
      _refreshTransports.remove(used);
    }
    if (!_current(epoch)) return null;
    // The old refresh token may already be spent: the new one is kept for
    // this run even if the store refuses it.
    _tokens = fresh;
    // Started now, while current: a later Disconnect's delete waits for it.
    final write = _refreshWrite = _secrets.write(
      record.secretKey,
      fresh.toSecret(),
    );
    try {
      await write;
    } on Object {
      // Sync keeps working until the app restarts; after a restart the stored,
      // already rotated refresh token fails and the user signs in again.
      if (!_current(epoch)) return null;
      throw const SyncSecretStoreUnavailable();
    } finally {
      if (identical(_refreshWrite, write)) _refreshWrite = null;
    }
    return _current(epoch) ? fresh : null;
  }

  /// The access token of [record]'s connection for the sync engine (sync
  /// engine plan C3), refreshed through this controller and its fencing.
  /// The tokens never leave this controller and the secret store.
  SyncAuthorization syncAuthorization(SyncConnectionRecord record) =>
      _ControllerSyncAuthorization(this, record);

  /// Tokens whose refresh was refused: neither sync nor a check tries them
  /// again.
  SyncTokens? _refused;
  Future<bool>? _syncRefresh;

  /// The one refresh in flight, and the tokens it replaces.
  _Refresh? _refreshing;

  /// One refresh at a time for [checkSession] and sync: a caller with the
  /// same tokens joins the running refresh and gets its answer, so a
  /// rotated refresh token is never sent twice (protocol 4.4).
  Future<SyncTokens?> _sharedRefresh(
    int epoch,
    SyncConnectionRecord record,
    SyncTokens tokens,
  ) {
    final running = _refreshing;
    if (running != null && identical(running.from, tokens)) {
      return running.result;
    }
    final refresh = _refreshing = _Refresh(
      tokens,
      _refresh(epoch, record, tokens),
    );
    void clear() {
      if (identical(_refreshing, refresh)) _refreshing = null;
    }

    refresh.result.then((_) => clear(), onError: (Object _) => clear());
    return refresh.result;
  }

  /// The sync engine found the sign-in gone (401 after one refresh): the
  /// connection shows "Sign in again" too, so the Profile row and the
  /// scheduler agree. Only while [record] is the settled connection; a
  /// sign-in or Change server in progress is left alone.
  void syncSignInLost(SyncConnectionRecord record) {
    if (_committing ||
        !_syncServes(record) ||
        _phase != SyncConnectionPhase.connected) {
      return;
    }
    _publish(SyncConnectionPhase.signInAgain, rest: true);
  }

  /// Whether [record] is still this controller's signed-in connection, so
  /// its token may go to its server.
  bool _syncServes(SyncConnectionRecord record) {
    final current = _connection;
    return !_closed &&
        _disconnecting == 0 &&
        current != null &&
        current.signedIn &&
        current.method == record.method &&
        current.identity == record.identity &&
        current.accountId == record.accountId;
  }

  /// A Disconnect that runs may still fail, and then the sign-in goes on:
  /// sync tries again later instead of taking the sign-in for gone.
  void _notWhileDisconnecting() {
    if (_disconnecting > 0) {
      throw const SyncApiFailure(SyncApiFailureKind.unreachable);
    }
  }

  Future<String?> _syncAccessToken(SyncConnectionRecord record) async {
    _notWhileDisconnecting();
    if (!_syncServes(record)) return null;
    final tokens = _tokens;
    if (tokens == null) return null;
    // Before `expires_in` runs out (protocol 4.4).
    if (tokens.refreshToken != null &&
        tokens.expired(_now().toUtc()) &&
        !identical(tokens, _refused)) {
      await _syncRefreshOnce(record);
      _notWhileDisconnecting();
      return _syncServes(record) ? _tokens?.accessToken : null;
    }
    return tokens.accessToken;
  }

  /// One refresh at a time; a second caller joins the running one.
  Future<bool> _syncRefreshOnce(SyncConnectionRecord record) => _syncRefresh ??=
      _syncRefreshNow(record).whenComplete(() => _syncRefresh = null);

  /// True when a fresh token is held. False when the sign-in is gone:
  /// sync pauses with "Sign in again". A refresh that could not reach the
  /// endpoint, or that Disconnect, Change server, Cancel or another check
  /// cut off, throws [SyncApiFailure] so the cycle is tried again later.
  Future<bool> _syncRefreshNow(SyncConnectionRecord record) async {
    _notWhileDisconnecting();
    if (!_syncServes(record)) return false;
    final tokens = _tokens;
    if (tokens == null ||
        tokens.refreshToken == null ||
        identical(tokens, _refused)) {
      return false;
    }
    if (_committing) {
      throw const SyncApiFailure(SyncApiFailureKind.unreachable);
    }
    // No fence: a refresh for sync never ends a sign-in or a check. Any
    // fence meanwhile closes its transport and drops its answer.
    final epoch = _epoch;
    final SyncTokens? fresh;
    try {
      fresh = await _sharedRefresh(epoch, _connection!, tokens);
    } on SyncTokenFailure catch (failure) {
      switch (failure.kind) {
        case SyncTokenFailureKind.rejected || SyncTokenFailureKind.invalid:
          if (identical(_tokens, tokens)) _refused = tokens;
          return false;
        case SyncTokenFailureKind.retryLater:
          throw const SyncApiFailure(SyncApiFailureKind.retryLater);
        case SyncTokenFailureKind.unreachable:
          throw const SyncApiFailure(SyncApiFailureKind.unreachable);
      }
    } on SyncSecretStoreUnavailable {
      // The fresh token is kept in memory for this run (see [_refresh]).
      return _syncServes(record) && !identical(_tokens, tokens);
    }
    if (fresh != null) return true;
    // Cut off: someone else may have refreshed meanwhile.
    if (_syncServes(record) && _tokens != null && !identical(_tokens, tokens)) {
      return true;
    }
    throw const SyncApiFailure(SyncApiFailureKind.unreachable);
  }

  /// Ends any running attempt; the stored connection stays.
  Future<void> close() async {
    if (_closed) return;
    _fence();
    _closed = true;
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}

/// [SyncAuthorization] over the connection controller, bound to one
/// connection: after another sign-in replaced it, no token is given.
final class _ControllerSyncAuthorization implements SyncAuthorization {
  _ControllerSyncAuthorization(this._controller, this._record);
  final SyncConnectionController _controller;
  final SyncConnectionRecord _record;

  @override
  Future<String?> accessToken() => _controller._syncAccessToken(_record);

  @override
  Future<bool> refresh() => _controller._syncRefreshOnce(_record);
}

/// A refresh in flight: the tokens it replaces and its answer.
final class _Refresh {
  _Refresh(this.from, this.result);
  final SyncTokens from;
  final Future<SyncTokens?> result;
}
