import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../sync/signin/sign_in_presenter.dart';
import '../../l10n/app_localizations.dart';
import '../../sync/adapters/browser_launcher.dart';
import '../../sync/connection.dart';
import '../../sync/core/sign_in_steps.dart';
import '../../sync/core/tokens.dart' show SyncSignInMethod;
import '../../sync/default_server.dart';
import '../../theme/app_theme.dart';
import '../../theme/alkion_icon.dart';
import '../../theme/motion.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../widgets/busy_row.dart';
import 'animus_sign_in.dart';
import '../profile_rows.dart';
import 'sign_in_frame.dart';
import 'sync_copy.dart';

/// Opens [url] in the system browser (a browser step of the server).
typedef SyncLaunchUrl = Future<bool> Function(Uri url);

/// Keeps what the user types out of diagnostics: a text controller's
/// `toString` prints its value.
final class _SecretController extends TextEditingController {
  @override
  String toString() => 'SyncSignInField(redacted)';
}

/// The Sign in screen of the sync connection (plan D8): the server address
/// (under Advanced when the build names a default), the server's own methods,
/// the plain-HTTP warning, the server's steps and the result. It only binds to
/// [controller]; every decision is the controller's.
///
/// [onDone] runs when the user is done after a successful connection; the
/// default closes the screen. Leaving earlier cancels the running attempt.
class SyncSignInScreen extends StatefulWidget {
  const SyncSignInScreen({
    super.key,
    required this.controller,
    this.onDone,
    this.initialAddress,
    this.openAddress = false,
    this.defaultServer = alkionSyncDefaultServer,
    this.launchUrl = launchSyncBrowser,
    this.secureWindow = const AnimusPlatformSecureWindow(),
    @visibleForTesting this.finishAutofillContext,
  });

  final SyncConnectionController controller;
  final VoidCallback? onDone;

  /// The address the field starts with; the build's default server when null.
  final String? initialAddress;

  /// Shows the address field at once, as when a server is being changed.
  final bool openAddress;
  final String defaultServer;
  final SyncLaunchUrl launchUrl;

  /// Screenshots and the recent-apps snapshot are off while a password or a
  /// code is asked for, as on today's sign-in screens.
  final AnimusSecureWindow secureWindow;
  final void Function({required bool shouldSave})? finishAutofillContext;

  @override
  State<SyncSignInScreen> createState() => _SyncSignInScreenState();
}

/// Registered in the app-wide registry the browser sign-in reads. It hands the
/// in-app screens to the one host of this screen, and closes them quietly
/// whenever a ceremony ends: this screen shows how it ended.
final class _PresenterBridge implements AnimusSignInPresenter {
  _PresenterBridge(this._hosts);
  final AnimusSignInPresenters _hosts;

  @override
  Future<AnimusSignInAnswer> ask(AnimusSignInStep step) =>
      _hosts.current?.ask(step) ?? Future.value(const AnimusSignInCancel());

  @override
  void progress(void Function() abort) => _hosts.current?.progress(abort);

  @override
  void finish(AnimusSignInEnd end) =>
      _hosts.current?.finish(AnimusSignInEnd.cancelled);

  @override
  void succeeded() => _hosts.current?.succeeded();
}

class _SyncSignInScreenState extends State<SyncSignInScreen> {
  late final _address = TextEditingController(
    text: widget.initialAddress ?? widget.defaultServer,
  );
  final _username = _SecretController();
  final _password = _SecretController();
  final _code = _SecretController();
  final _hosts = AnimusSignInPresenters();
  late final _bridge = _PresenterBridge(_hosts);

  late bool _advanced =
      widget.openAddress ||
      (widget.initialAddress ?? widget.defaultServer).isEmpty;
  bool _autoChosen = false;
  SignInStep? _lastStep;
  SyncConnectionPhase? _lastPhase;
  bool _secure = false;

  /// A password or code field was shown in this attempt, so the platform's
  /// autofill context has something to finish.
  bool _askedSecret = false;

  /// The typed password shows; hidden again with every new step.
  bool _passwordVisible = false;

  SyncConnectionController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    animusSignInPresenters.register(_bridge);
    _c.addListener(_changed);
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    animusSignInPresenters.unregister(_bridge);
    _setSecure(false);
    if (_askedSecret) _finishAutofill(shouldSave: false);
    _address.dispose();
    _username.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final c = _c;
    if (c.phase != SyncConnectionPhase.signingIn) {
      _username.clear();
      _password.clear();
      _code.clear();
    }
    final step = c.step;
    final stepChanged = !identical(step, _lastStep);
    if (stepChanged) {
      _lastStep = step;
      _passwordVisible = false;
      if (step != null) {
        _password.clear();
        _code.clear();
        // A wrong password keeps the name that was typed.
        if (!(step is CredentialsStep && step.repeated)) _username.clear();
      }
    }
    final phase = c.phase;
    final secret = step is CredentialsStep || step is CodeStep;
    if (secret) _askedSecret = true;
    // Protected from the first password or code until the sign-in ends, also
    // while a request with it runs.
    _setSecure(phase == SyncConnectionPhase.signingIn && _askedSecret);
    // A rejected answer comes back as the same step again: nothing typed is
    // offered to the password manager. Only a finished sign-in is.
    if (stepChanged && step != null && step.repeated && secret) {
      _finishAutofill(shouldSave: false);
      _askedSecret = true;
    }
    if (_lastPhase == SyncConnectionPhase.signingIn &&
        phase != SyncConnectionPhase.signingIn &&
        _askedSecret) {
      _finishAutofill(shouldSave: phase == SyncConnectionPhase.connected);
    }
    _lastPhase = phase;
    if (phase == SyncConnectionPhase.readingServer ||
        phase == SyncConnectionPhase.disconnected ||
        phase == SyncConnectionPhase.failed) {
      _autoChosen = false;
    } else if (phase == SyncConnectionPhase.choosingMethod) {
      // One method: go straight on, once for each reading of the server.
      final server = c.server;
      if (!_autoChosen &&
          server != null &&
          server.methods.length == 1 &&
          !c.needsHttpWarning &&
          !c.browserOffered) {
        _autoChosen = true;
        unawaited(c.chooseMethod(server.methods.single));
      }
    }
    setState(() {});
  }

  void _setSecure(bool secure) {
    if (_secure == secure) return;
    _secure = secure;
    unawaited(widget.secureWindow.setSecure(secure));
  }

  void _finishAutofill({required bool shouldSave}) {
    _askedSecret = false;
    final finish = widget.finishAutofillContext;
    if (finish != null) {
      finish(shouldSave: shouldSave);
    } else {
      TextInput.finishAutofillContext(shouldSave: shouldSave);
    }
  }

  bool get _showsConnected => _c.phase == SyncConnectionPhase.connected;

  /// Back, or the system back gesture: ends a running attempt first.
  Future<void> _leave() async {
    final c = _c;
    if (_showsConnected) return _finished();
    final running = switch (c.phase) {
      SyncConnectionPhase.readingServer ||
      SyncConnectionPhase.choosingMethod ||
      SyncConnectionPhase.signingIn ||
      SyncConnectionPhase.failed => true,
      _ => c.changingServer,
    };
    // A cancel can wait for a commit to end; leaving does not.
    if (running) unawaited(c.cancel());
    if (mounted) Navigator.of(context).pop();
  }

  void _finished() {
    final done = widget.onDone;
    if (done != null) {
      done();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _connect() => _c.connect(_address.text);

  void _tryAgain() {
    if (_c.changingServer) {
      _c.changeServer();
    } else {
      unawaited(_c.cancel());
    }
  }

  /// An error about the address itself: the field is shown again with it.
  static bool _addressProblem(SyncConnectionError? error) => switch (error) {
    SyncConnectionError.invalidAddress ||
    SyncConnectionError.notAlkionServer ||
    SyncConnectionError.unreachable ||
    SyncConnectionError.unavailable ||
    SyncConnectionError.newerAlkionNeeded => true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final page = _page(l, context.tokens);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: AnimusSignInHost(
        // The in-app screens of an `oidc` server; they register here, behind
        // the bridge.
        presenters: _hosts,
        child: SignInFrame(
          title: page.title,
          line: page.line,
          lineKey: page.lineKey,
          backKey: const Key('sync-back'),
          onBack: _showsConnected ? null : () => unawaited(_leave()),
          children: [
            Column(
              key: ValueKey('sync-phase-${_c.phase.name}'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: page.children,
            ),
          ],
        ),
      ),
    );
  }

  _SignInPage _page(AppLocalizations l, WorkoutTokens tokens) {
    final c = _c;
    return switch (c.phase) {
      SyncConnectionPhase.disconnected => _form(l, tokens),
      SyncConnectionPhase.readingServer => _busy(l, l.syncReadingServer),
      SyncConnectionPhase.choosingMethod => _methods(l, tokens),
      SyncConnectionPhase.signingIn =>
        c.step == null
            ? _busy(
                l,
                c.method == SyncSignInMethod.oidc ||
                        c.method == SyncSignInMethod.oidc_code
                    ? l.syncBrowserWaiting
                    : l.syncSigningIn,
              )
            : _step(l, tokens, c.step!),
      SyncConnectionPhase.connected => _connected(l),
      SyncConnectionPhase.signInAgain => _signInAgain(l),
      SyncConnectionPhase.failed =>
        _addressProblem(c.error)
            ? _form(l, tokens, failed: true)
            : _failure(l, tokens),
    };
  }

  // ── Pieces ────────────────────────────────────────────────────────────────

  /// A sentence between the title and the form.
  Widget _text(
    String text,
    WorkoutTokens tokens, {
    bool danger = false,
    Key? key,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(profileInset, 0, profileInset, 16),
    child: Text(
      text,
      key: key,
      textAlign: TextAlign.center,
      style: WorkoutType.body(
        size: 14,
        color: danger ? tokens.danger : tokens.dim,
      ),
    ),
  );

  Widget _button(
    String label,
    VoidCallback? onPressed, {
    required Key key,
    bool primary = true,
    double top = AppSpacing.lg,
  }) => SignInInset(
    top: primary ? top : AppSpacing.sm,
    child: SignInButton(
      label,
      buttonKey: key,
      kind: primary ? SignInButtonKind.filled : SignInButtonKind.text,
      onPressed: onPressed,
    ),
  );

  Widget _cancel(AppLocalizations l) => _button(
    l.commonCancel,
    () => unawaited(_c.cancel()),
    key: const Key('sync-cancel'),
    primary: false,
  );

  _SignInPage _busy(AppLocalizations l, String label) => _SignInPage(
    l.syncSignIn,
    children: [
      SignInInset(child: BusyRow(label, key: const Key('sync-busy'))),
      _cancel(l),
    ],
  );

  /// The sentence for the controller's error, the server's own text under it.
  Widget _errorText(AppLocalizations l, WorkoutTokens tokens) {
    final c = _c;
    final error = c.error;
    if (error == null) return const SizedBox.shrink();
    final message = c.message;
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _text(
            syncErrorSentence(l, error, address: c.addressError),
            tokens,
            danger: true,
            key: const Key('sync-error'),
          ),
          if (message != null && message.isNotEmpty)
            _text(message, tokens, key: const Key('sync-error-message')),
        ],
      ),
    );
  }

  // ── Phases ────────────────────────────────────────────────────────────────

  _SignInPage _form(
    AppLocalizations l,
    WorkoutTokens tokens, {
    bool failed = false,
  }) {
    final field = SignInInset(
      child: TextField(
        key: const Key('sync-address'),
        controller: _address,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.go,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          label: SignInFieldLabel(l.syncServerAddress),
        ),
        onSubmitted: (_) => unawaited(_connect()),
      ),
    );
    // With no default server named by the build, the field shows directly.
    final direct = widget.defaultServer.isEmpty;
    final open = _advanced;
    final children = [
      if (failed) _errorText(l, tokens),
      if (direct || failed)
        field
      else ...[
        const ProfileHairline(),
        MergeSemantics(
          child: Semantics(
            expanded: open,
            child: ProfileRow(
              key: const Key('sync-advanced'),
              title: l.syncAdvanced,
              onTap: () => setState(() => _advanced = !_advanced),
              trailing: FoldChevron(
                open: open,
                turns: Directionality.of(context) == TextDirection.rtl
                    ? -0.25
                    : 0.25,
                child: AlkionIcon(
                  AlkionGlyph.chevronRight,
                  size: 16,
                  color: tokens.faint,
                ),
              ),
            ),
          ),
        ),
        Fold(
          open: open,
          child: open
              ? Padding(
                  // Room for the label on the field's border.
                  padding: const EdgeInsets.only(top: AppSpacing.pad),
                  child: field,
                )
              : null,
        ),
      ],
      _button(
        l.syncContinue,
        () => unawaited(_connect()),
        key: const Key('sync-continue'),
      ),
    ];
    return _SignInPage(
      l.syncSignIn,
      // An error takes the line's place.
      line: failed ? null : l.syncSignInIntro,
      children: children,
    );
  }

  _SignInPage _methods(AppLocalizations l, WorkoutTokens tokens) {
    final c = _c;
    final server = c.server;
    if (server == null) return _SignInPage(l.syncSignIn, children: const []);
    if (c.needsHttpWarning) {
      return _SignInPage(
        l.syncHttpTitle,
        line: l.syncHttpBody,
        lineKey: const Key('sync-http-body'),
        children: [
          _button(
            l.syncHttpContinue,
            c.acceptHttpWarning,
            key: const Key('sync-http-continue'),
            top: 0,
          ),
          _cancel(l),
        ],
      );
    }
    final offered = c.browserOffered;
    return _SignInPage(
      l.syncSignIn,
      line: offered ? l.syncBrowserOffered : l.syncChooseMethod(server.name),
      lineKey: offered ? const Key('sync-browser-offered') : null,
      children: [
        const ProfileHairline(),
        for (final method in server.methods)
          ProfileRow(
            key: Key('sync-method-${method.name}'),
            title: syncMethodLabel(l, method),
            opens: true,
            onTap: () => unawaited(c.chooseMethod(method)),
          ),
        _cancel(l),
      ],
    );
  }

  _SignInPage _step(AppLocalizations l, WorkoutTokens tokens, SignInStep step) {
    final c = _c;
    final message = step.message;
    final head = <Widget>[
      if (message != null && message.isNotEmpty)
        Semantics(
          liveRegion: true,
          child: _text(
            message,
            tokens,
            danger: step.repeated,
            key: const Key('sync-step-message'),
          ),
        ),
    ];
    switch (step) {
      case CredentialsStep():
        void submit() {
          final username = _username.text, password = _password.text;
          if (username.isEmpty || password.isEmpty) return;
          _password.clear();
          c.answer(CredentialsAnswer(username: username, password: password));
        }

        return _SignInPage(
          l.syncSignIn,
          children: [
            ...head,
            _group([
              _field(
                const Key('sync-username'),
                _username,
                step.label ?? l.syncUsername,
                hints: const [AutofillHints.username],
                action: TextInputAction.next,
              ),
              _field(
                const Key('sync-password'),
                _password,
                l.syncPassword,
                hints: const [AutofillHints.password],
                password: true,
                action: TextInputAction.done,
                onSubmitted: submit,
              ),
            ]),
            _button(l.syncSignIn, submit, key: const Key('sync-step-submit')),
            _cancel(l),
          ],
        );
      case CodeStep():
        void submit() {
          final code = _code.text.trim();
          if (code.isEmpty) return;
          _code.clear();
          c.answer(CodeAnswer(code));
        }

        return _SignInPage(
          l.animusSignInCodeTitle,
          children: [
            ...head,
            // Shown as typed: a one-time code is read and compared.
            _group([
              _field(
                const Key('sync-code'),
                _code,
                step.label ?? l.syncCode,
                hints: const [AutofillHints.oneTimeCode],
                code: true,
                action: TextInputAction.done,
                onSubmitted: submit,
              ),
            ]),
            _button(l.syncContinue, submit, key: const Key('sync-step-submit')),
            _cancel(l),
          ],
        );
      case ChooseStep(:final options):
        return _SignInPage(
          l.syncSignIn,
          children: [
            ...head,
            const ProfileHairline(),
            for (final option in options)
              ProfileRow(
                key: Key('sync-choice-${option.id}'),
                title: option.label,
                opens: true,
                onTap: () => c.answer(ChoiceAnswer(option.id)),
              ),
            _cancel(l),
          ],
        );
      case BrowserStep(:final url):
        return _SignInPage(
          l.syncSignIn,
          line: l.syncBrowserBody,
          children: [
            ...head,
            _button(
              l.syncBrowserOpen,
              () => unawaited(widget.launchUrl(url)),
              key: const Key('sync-browser-open'),
              top: 0,
            ),
            _button(
              l.syncBrowserBack,
              () => c.answer(const BrowserReturned()),
              key: const Key('sync-browser-back'),
              primary: false,
            ),
            _cancel(l),
          ],
        );
    }
  }

  /// The fields of one step, one autofill context. Leaving the screen never
  /// saves by itself (the context is finished explicitly).
  Widget _group(List<Widget> fields) => AutofillGroup(
    onDisposeAction: AutofillContextAction.cancel,
    child: Column(spacing: AppSpacing.pad, children: fields),
  );

  Widget _field(
    Key key,
    TextEditingController controller,
    String label, {
    required List<String> hints,
    required TextInputAction action,
    bool password = false,
    bool code = false,
    VoidCallback? onSubmitted,
  }) => SignInInset(
    child: TextField(
      key: key,
      controller: controller,
      obscureText: password && !_passwordVisible,
      autofillHints: hints,
      textInputAction: action,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      textAlign: code ? TextAlign.center : TextAlign.start,
      style: code ? signInCodeStyle(context.tokens.text) : null,
      decoration: InputDecoration(
        label: SignInFieldLabel(label),
        floatingLabelBehavior: code ? FloatingLabelBehavior.always : null,
        suffixIcon: password
            ? SignInPasswordEye(
                key: const Key('sync-show-password'),
                visible: _passwordVisible,
                onPressed: () =>
                    setState(() => _passwordVisible = !_passwordVisible),
              )
            : null,
      ),
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
    ),
  );

  _SignInPage _connected(AppLocalizations l) {
    final record = _c.connection;
    if (record == null) {
      return _SignInPage(l.syncConnectedTitle, children: const []);
    }
    return _SignInPage(
      l.syncConnectedTitle,
      line: l.syncConnectedBody(record.serverName),
      lineKey: const Key('sync-connected-body'),
      children: [
        const ProfileHairline(),
        ProfileRow(
          key: const Key('sync-connected-server'),
          title: record.serverName,
          sub: record.address.toString(),
        ),
        ProfileRow(
          key: const Key('sync-connected-account'),
          title: l.syncAccount,
          value: syncAccountLabel(record.accountName, record.accountId),
        ),
        _button(l.commonDone, _finished, key: const Key('sync-done')),
      ],
    );
  }

  _SignInPage _signInAgain(AppLocalizations l) {
    final record = _c.connection;
    return _SignInPage(
      l.syncSignInAgainTitle,
      line: record == null ? null : l.syncSignInAgainBody(record.serverName),
      lineKey: const Key('sync-sign-in-again-body'),
      children: [
        if (record != null)
          _button(
            l.syncSignInAgainTitle,
            () => unawaited(_c.connect(record.address.toString())),
            key: const Key('sync-sign-in-again'),
            top: 0,
          ),
      ],
    );
  }

  _SignInPage _failure(AppLocalizations l, WorkoutTokens tokens) => _SignInPage(
    l.syncSignIn,
    children: [
      _errorText(l, tokens),
      _button(
        l.syncTryAgain,
        _tryAgain,
        key: const Key('sync-try-again'),
        top: AppSpacing.sm,
      ),
    ],
  );
}

/// What one phase puts in the [SignInFrame].
final class _SignInPage {
  const _SignInPage(
    this.title, {
    this.line,
    this.lineKey,
    required this.children,
  });

  final String title;
  final String? line;
  final Key? lineKey;
  final List<Widget> children;
}
