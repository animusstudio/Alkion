// Flutter-free: dart: libraries and package:meta only.

/// The two in-app screens of a native sign-in.
enum AnimusSignInScreen { credentials, code }

/// Why a screen is shown again. Never provider text.
enum AnimusSignInRetry {
  /// Wrong password, unknown user or inactive user: all look the same.
  incorrect,

  /// The code was refused, including a right code sent while the provider
  /// still throttles after a wrong one.
  codeRejected,
}

/// What the presenter is asked to show. Holds no value the user typed.
final class AnimusSignInStep {
  const AnimusSignInStep({
    required this.screen,
    required this.windowEndsAt,
    this.retry,
  });

  final AnimusSignInScreen screen;

  /// Set when the same screen comes back after a refused answer.
  final AnimusSignInRetry? retry;

  /// Wall-clock end of the ceremony window, for the last-60-s countdown.
  final DateTime windowEndsAt;

  @override
  String toString() => 'AnimusSignInStep(${screen.name}, ${retry?.name})';
}

/// One answer to one [AnimusSignInPresenter.ask]. Values can be read once;
/// [toString] never shows them and answers implement no equality.
sealed class AnimusSignInAnswer {
  const AnimusSignInAnswer();
}

final class AnimusSignInCredentials extends AnimusSignInAnswer {
  AnimusSignInCredentials({required String username, required String password})
    : _username = username,
      _password = password;

  String? _username;
  String? _password;

  /// Returns both values and forgets them. A second call throws.
  ({String username, String password}) take() {
    final username = _username, password = _password;
    _username = null;
    _password = null;
    if (username == null || password == null) {
      throw StateError('Animus sign-in answer already used');
    }
    return (username: username, password: password);
  }

  @override
  String toString() => 'AnimusSignInCredentials(redacted)';
}

final class AnimusSignInCode extends AnimusSignInAnswer {
  AnimusSignInCode(String code) : _code = code;

  String? _code;

  /// Returns the code and forgets it. A second call throws.
  String take() {
    final code = _code;
    _code = null;
    if (code == null) throw StateError('Animus sign-in answer already used');
    return code;
  }

  @override
  String toString() => 'AnimusSignInCode(redacted)';
}

/// Back, Close or dismissal of the sign-in route.
final class AnimusSignInCancel extends AnimusSignInAnswer {
  const AnimusSignInCancel();
  @override
  String toString() => 'AnimusSignInCancel';
}

/// How a native sign-in ended without tokens. After the callback [refused]
/// stands for every failure: the sign-in itself reports which one it was.
enum AnimusSignInEnd { cancelled, refused, unsupported, timedOut, unavailable }

/// Implemented by the UI. The native port calls [ask], [progress] and
/// [finish]; the sign-in calls [finish] when it fails or is cancelled after the
/// port returned a callback, and [succeeded]. Each sign-in ends with exactly one
/// [finish] or [succeeded].
///
/// - [ask] shows a screen and completes with the user's answer. Back or close
///   completes it with [AnimusSignInCancel]. After [finish], a late answer is
///   ignored.
/// - [progress] is called before each run of requests. While it runs, the
///   screen disables its controls. [abort] cancels the sign-in (Back with a
///   request in flight, the code exchange included): the request is dropped,
///   the jar is cleared and `authorize` returns null.
/// - [finish] is called for a ceremony that ends without a callback, including
///   an external cancel (fence, Disconnect, close, timeout), and for a callback
///   that is refused or whose code is not exchanged.
/// - [succeeded] is called after the code exchange.
abstract interface class AnimusSignInPresenter {
  Future<AnimusSignInAnswer> ask(AnimusSignInStep step);
  void progress(void Function() abort);
  void finish(AnimusSignInEnd end);
  void succeeded();
}

/// The one presenter of the running app. The UI registers it while mounted;
/// a sign-in started with none registered uses the browser.
final class AnimusSignInPresenters {
  AnimusSignInPresenter? _current;

  AnimusSignInPresenter? get current => _current;

  void register(AnimusSignInPresenter presenter) => _current = presenter;

  /// Only the registered presenter can remove itself.
  void unregister(AnimusSignInPresenter presenter) {
    if (identical(_current, presenter)) _current = null;
  }
}

/// App-wide registry used by the runtime's default ports.
final animusSignInPresenters = AnimusSignInPresenters();
