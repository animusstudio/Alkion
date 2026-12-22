// Flutter-free: dart: libraries and package:crypto only.

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'discovery.dart';
import 'json_fields.dart';
import 'tokens.dart';
import 'transport.dart';

/// One step the server asks the app to show (sync protocol section 4.2).
/// [message] is the server's plain text above the step; a wrong answer comes
/// back as the same step with a message.
sealed class SignInStep {
  const SignInStep({this.message, this.label, this.repeated = false});
  final String? message;
  final String? label;

  /// The same kind of step as the one answered just before: a retry.
  final bool repeated;
}

/// Username and password; [label] names the username field.
final class CredentialsStep extends SignInStep {
  const CredentialsStep({super.message, super.label, super.repeated});
}

/// One field for a one-time code; [label] says where it comes from.
final class CodeStep extends SignInStep {
  const CodeStep({super.message, super.label, super.repeated});
}

final class SignInOption {
  const SignInOption(this.id, this.label);
  final String id;
  final String label;
}

/// One button per option.
final class ChooseStep extends SignInStep {
  const ChooseStep(this.options, {super.message, super.label, super.repeated});
  final List<SignInOption> options;
}

/// Open [url] in the system browser; answer [BrowserReturned] on coming back.
final class BrowserStep extends SignInStep {
  const BrowserStep(this.url, {super.message, super.label, super.repeated});
  final Uri url;
}

/// What the user answered. Values can be read once and are never shown by
/// [toString].
sealed class SignInAnswer {
  const SignInAnswer();
}

final class CredentialsAnswer extends SignInAnswer {
  CredentialsAnswer({required String username, required String password})
    : _username = username,
      _password = password;
  String? _username;
  String? _password;

  ({String username, String password}) take() {
    final username = _username, password = _password;
    _username = null;
    _password = null;
    if (username == null || password == null) {
      throw StateError('Sign-in answer already used');
    }
    return (username: username, password: password);
  }

  @override
  String toString() => 'CredentialsAnswer(redacted)';
}

final class CodeAnswer extends SignInAnswer {
  CodeAnswer(String code) : _code = code;
  String? _code;

  String take() {
    final code = _code;
    _code = null;
    if (code == null) throw StateError('Sign-in answer already used');
    return code;
  }

  @override
  String toString() => 'CodeAnswer(redacted)';
}

final class ChoiceAnswer extends SignInAnswer {
  const ChoiceAnswer(this.id);
  final String id;
}

/// The user came back from the browser step.
final class BrowserReturned extends SignInAnswer {
  const BrowserReturned();
}

/// Back, Close or dismissal.
final class SignInCancel extends SignInAnswer {
  const SignInCancel();
}

/// What the screens implement: show a step, complete with the answer.
abstract interface class SignInPresenter {
  Future<SignInAnswer> ask(SignInStep step);
}

enum StepsEnd {
  signedIn,
  cancelled,

  /// The final `access_denied`; [StepsOutcome.message] is the server's text.
  refused,

  /// `redirect_to_web` while discovery lists `oidc`: continue there.
  continueInBrowser,

  /// A step kind this app does not know while discovery lists `oidc`: offer
  /// the browser.
  browserOffered,

  /// A step kind this app does not know and no `oidc`.
  needsNewerApp,

  /// `redirect_to_web` and no `oidc`: this app cannot sign in here.
  cannotSignInHere,

  /// The server lost the sign-in session again right after a fresh start.
  sessionLost,
  unreachable,
  unavailable,
  invalid,
}

final class StepsOutcome {
  const StepsOutcome(this.end, {this.tokens, this.message});
  final StepsEnd end;
  final SyncTokens? tokens;
  final String? message;
}

/// PKCE (RFC 7636) with S256: 32 random bytes give a 43-character verifier.
final class SyncPkce {
  SyncPkce._(this.verifier)
    : challenge = base64Url
          .encode(sha256.convert(ascii.encode(verifier)).bytes)
          .replaceAll('=', '');

  factory SyncPkce.generate() {
    final random = Random.secure();
    return SyncPkce._(
      base64Url
          .encode(List.generate(32, (_) => random.nextInt(256)))
          .replaceAll('=', ''),
    );
  }

  final String verifier;
  final String challenge;
}

/// The generic `steps` exchange (sync protocol section 4.2): asks the server
/// what to show, has [presenter] show it, sends the answer, until a code
/// comes; then exchanges the code. Every request goes through [transport],
/// which reaches only the server's own origin and follows no redirect. No
/// token leaves this engine before the exchange answered; it stores nothing.
final class StepsSignInEngine {
  StepsSignInEngine({
    required this.transport,
    required this.discovery,
    required this.presenter,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    if (discovery.steps == null || transport.server != discovery.address) {
      throw ArgumentError('No steps sign-in for this server');
    }
  }

  static const maxBytes = 64 * 1024;
  static const timeout = Duration(seconds: 20);

  /// Requests in one run, answers and fresh starts included.
  static const maxRequests = 50;
  static const _known = {'credentials', 'code', 'choose', 'browser'};

  final SyncTransport transport;
  final Discovery discovery;
  final SignInPresenter presenter;
  final DateTime Function() _now;
  bool _cancelled = false;

  /// Ends [run] as cancelled at its next turn; the owner closes [transport]
  /// to abort a request in flight and answers a pending step itself.
  void cancel() => _cancelled = true;

  Future<StepsOutcome> run() async {
    final steps = discovery.steps!;
    var requests = 0;
    var freshStart = false;
    exchange:
    while (true) {
      final pkce = SyncPkce.generate();
      String? authSession;
      var answer = const <String, String>{};
      String? previousKind;
      while (true) {
        if (_cancelled) return const StepsOutcome(StepsEnd.cancelled);
        if (++requests > maxRequests) {
          return const StepsOutcome(StepsEnd.invalid);
        }
        final form = {
          if (authSession == null) 'client_id': steps.clientId,
          'response_type': 'code',
          if (steps.scopes.isNotEmpty) 'scope': steps.scopes.join(' '),
          'code_challenge': pkce.challenge,
          'code_challenge_method': 'S256',
          'auth_session': ?authSession,
          ...answer,
        };
        answer = const {};
        final reply = await _challenge(steps.challengeEndpoint, form);
        form.clear();
        if (_cancelled) return const StepsOutcome(StepsEnd.cancelled);
        switch (reply) {
          case _Code(:final code):
            return _exchange(steps, code, pkce);
          case _Next(:final session, :final step):
            authSession = session;
            freshStart = false;
            final kind = step['kind']! as String;
            if (!_known.contains(kind)) {
              return StepsOutcome(
                discovery.oidc != null
                    ? StepsEnd.browserOffered
                    : StepsEnd.needsNewerApp,
              );
            }
            final SignInStep shown;
            try {
              shown = _step(step, repeated: kind == previousKind);
            } on FormatException {
              return const StepsOutcome(StepsEnd.invalid);
            } on ArgumentError {
              return const StepsOutcome(StepsEnd.invalid);
            }
            previousKind = kind;
            final SignInAnswer given;
            try {
              given = await presenter.ask(shown);
            } on Object {
              return const StepsOutcome(StepsEnd.cancelled);
            }
            if (_cancelled) return const StepsOutcome(StepsEnd.cancelled);
            final fields = _fields(shown, given);
            if (fields == null) return const StepsOutcome(StepsEnd.cancelled);
            answer = fields;
          case _End(:final outcome):
            return outcome;
          case _Restart():
            // Start again from the first request (section 4.2), once: a
            // session lost again before any step ends the attempt.
            if (freshStart || authSession == null) {
              return const StepsOutcome(StepsEnd.sessionLost);
            }
            freshStart = true;
            continue exchange;
        }
      }
    }
  }

  Future<_Reply> _challenge(Uri endpoint, Map<String, String> form) async {
    final SyncHttpResponse response;
    try {
      response = await transport.post(
        endpoint,
        body: utf8.encode(Uri(queryParameters: form).query),
        contentType: SyncContentType.form,
        maxResponseBytes: maxBytes,
        timeout: timeout,
      );
    } on SyncHttpFailure catch (failure) {
      return _End(
        StepsOutcome(switch (failure.kind) {
          SyncHttpFailureKind.offline ||
          SyncHttpFailureKind.timeout => StepsEnd.unreachable,
          SyncHttpFailureKind.closed => StepsEnd.cancelled,
          _ => StepsEnd.invalid,
        }),
      );
    }
    final status = response.statusCode;
    if (status == 429 || (status >= 500 && status <= 599)) {
      return const _End(StepsOutcome(StepsEnd.unavailable));
    }
    try {
      final json = decodeSyncObject(response.body);
      final error = json['error'];
      if (status == 200 && error == null) {
        return _Code(jsonString(json, 'authorization_code', maxLength: 4096));
      }
      if (status == 400 && error == 'invalid_session') return const _Restart();
      if (status != 403) throw const FormatException('Unexpected answer');
      switch (error) {
        case 'insufficient_authorization':
          final step = jsonObject(json['step']);
          final kind = jsonString(step, 'kind', maxLength: 64);
          // `refused` comes only in the final `access_denied` answer.
          if (kind == 'refused') throw const FormatException('Invalid step');
          return _Next(jsonString(json, 'auth_session', maxLength: 4096), step);
        case 'redirect_to_web':
          return _End(
            StepsOutcome(
              discovery.oidc != null
                  ? StepsEnd.continueInBrowser
                  : StepsEnd.cannotSignInHere,
            ),
          );
        case 'access_denied':
          final step = jsonObject(json['step']);
          if (step['kind'] != 'refused') {
            throw const FormatException('Invalid refusal');
          }
          return _End(
            StepsOutcome(StepsEnd.refused, message: _text(step, 'message')),
          );
      }
      throw const FormatException('Unexpected error');
    } on FormatException {
      return const _End(StepsOutcome(StepsEnd.invalid));
    } on ArgumentError {
      return const _End(StepsOutcome(StepsEnd.invalid));
    }
  }

  static String? _text(Map<String, Object?> step, String name, [int? max]) =>
      step[name] == null
      ? null
      : jsonString(step, name, minLength: 0, maxLength: max ?? 1000);

  /// A known step, checked against `step-response.schema.json`; a malformed
  /// one throws [FormatException] before anything is shown.
  static SignInStep _step(Map<String, Object?> step, {required bool repeated}) {
    final message = _text(step, 'message');
    final label = _text(step, 'label', 200);
    switch (step['kind']) {
      case 'credentials':
        return CredentialsStep(
          message: message,
          label: label,
          repeated: repeated,
        );
      case 'code':
        return CodeStep(message: message, label: label, repeated: repeated);
      case 'choose':
        final options = jsonList(step, 'options', minLength: 1);
        if (options.length > 50) throw const FormatException('Options');
        return ChooseStep(
          List.unmodifiable(
            options.map((o) {
              final option = jsonObject(o);
              return SignInOption(
                jsonString(option, 'id', maxLength: 128),
                jsonString(option, 'label', maxLength: 200),
              );
            }),
          ),
          message: message,
          label: label,
          repeated: repeated,
        );
      default:
        final text = jsonString(step, 'url', maxLength: 4096);
        final url = Uri.tryParse(text);
        if (url == null ||
            !(url.isScheme('http') || url.isScheme('https')) ||
            url.host.isEmpty ||
            url.userInfo.isNotEmpty) {
          throw const FormatException('Invalid browser step');
        }
        return BrowserStep(
          url,
          message: message,
          label: label,
          repeated: repeated,
        );
    }
  }

  /// Only the fields the step asks for; null when the answer does not fit it.
  static Map<String, String>? _fields(SignInStep step, SignInAnswer answer) =>
      switch ((step, answer)) {
        (CredentialsStep(), final CredentialsAnswer a) => () {
          final (:username, :password) = a.take();
          return {'username': username, 'password': password};
        }(),
        (CodeStep(), final CodeAnswer a) => {'code': a.take()},
        (ChooseStep(:final options), ChoiceAnswer(:final id))
            when options.any((o) => o.id == id) =>
          {'choice': id},
        (BrowserStep(), BrowserReturned()) => const {},
        _ => null,
      };

  Future<StepsOutcome> _exchange(
    StepsSignIn steps,
    String code,
    SyncPkce pkce,
  ) async {
    try {
      final tokens = await requestSyncTokens(
        transport,
        endpoint: steps.tokenEndpoint,
        form: {
          'grant_type': 'authorization_code',
          'code': code,
          'client_id': steps.clientId,
          'code_verifier': pkce.verifier,
        },
        method: SyncSignInMethod.steps,
        clientId: steps.clientId,
        now: _now,
      );
      if (_cancelled) return const StepsOutcome(StepsEnd.cancelled);
      return StepsOutcome(StepsEnd.signedIn, tokens: tokens);
    } on SyncTokenFailure catch (failure) {
      if (_cancelled) return const StepsOutcome(StepsEnd.cancelled);
      return StepsOutcome(switch (failure.kind) {
        SyncTokenFailureKind.unreachable => StepsEnd.unreachable,
        SyncTokenFailureKind.retryLater => StepsEnd.unavailable,
        SyncTokenFailureKind.rejected ||
        SyncTokenFailureKind.invalid => StepsEnd.invalid,
      });
    }
  }
}

sealed class _Reply {
  const _Reply();
}

final class _Code extends _Reply {
  const _Code(this.code);
  final String code;
}

final class _Next extends _Reply {
  const _Next(this.session, this.step);
  final String session;
  final Map<String, Object?> step;
}

final class _End extends _Reply {
  const _End(this.outcome);
  final StepsOutcome outcome;
}

final class _Restart extends _Reply {
  const _Restart();
}
