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
import '../../theme/workout_canvas.dart';
import '../../widgets/busy_row.dart';
import 'animus_sign_in.dart';
import '../profile_rows.dart';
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

/// Registered in the app-wide registry the `oidc` sign-in reads. It hands the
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
    final tokens = context.tokens;
    final connected = _showsConnected;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        backgroundColor: tokens.bg,
        // The waves reach the screen's edge behind the title; the page scrolls
        // below it.
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          forceMaterialTransparency: true,
          automaticallyImplyLeading: false,
          leading: connected
              ? null
              : IconButton(
                  key: const Key('sync-back'),
                  tooltip: l.commonBack,
                  onPressed: () => unawaited(_leave()),
                  icon: const AlkionIcon(AlkionGlyph.back),
                ),
          title: Text(
            connected ? l.syncConnectedTitle : l.syncSignIn,
            style: WorkoutType.body(
              size: 20,
              weight: FontWeight.w500,
              color: tokens.text,
            ),
          ),
        ),
        body: WorkoutCanvas(
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 32),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: AnimusSignInHost(
                    // The in-app screens of an `oidc` server; they register
                    // here, behind the bridge.
                    presenters: _hosts,
                    child: _body(context, l, tokens),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AppLocalizations l, WorkoutTokens tokens) {
    final c = _c;
    return Column(
      key: ValueKey('sync-phase-${c.phase.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: switch (c.phase) {
        SyncConnectionPhase.disconnected => _form(l, tokens),
        SyncConnectionPhase.readingServer => _busy(l.syncReadingServer),
        SyncConnectionPhase.choosingMethod => _methods(l, tokens),
        SyncConnectionPhase.signingIn =>
          c.step == null
              ? _busy(
                  c.method == SyncSignInMethod.oidc
                      ? l.syncBrowserWaiting
                      : l.syncSigningIn,
                )
              : _step(l, tokens, c.step!),
        SyncConnectionPhase.connected => _connected(l, tokens),
        SyncConnectionPhase.signInAgain => _signInAgain(l, tokens),
        SyncConnectionPhase.failed =>
          _addressProblem(c.error)
              ? _form(l, tokens, failed: true)
              : _failure(l, tokens),
      },
    );
  }

  // ── Pieces ────────────────────────────────────────────────────────────────

  Widget _text(
    String text,
    WorkoutTokens tokens, {
    bool heading = false,
    bool danger = false,
    Key? key,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(profileInset, 12, profileInset, 4),
    child: Semantics(
      header: heading,
      child: Text(
        text,
        key: key,
        style: heading
            ? WorkoutType.body(
                size: 16,
                weight: FontWeight.w500,
                color: tokens.text,
              )
            : WorkoutType.body(
                size: 14,
                color: danger ? tokens.danger : tokens.dim,
              ),
      ),
    ),
  );

  Widget _button(
    String label,
    VoidCallback? onPressed, {
    required Key key,
    bool primary = true,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(profileInset, 16, profileInset, 0),
    child: primary
        ? FilledButton(
            key: key,
            style: FilledButton.styleFrom(minimumSize: const Size(48, 56)),
            onPressed: onPressed,
            child: Text(label),
          )
        : TextButton(
            key: key,
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onPressed,
            child: Text(label),
          ),
  );

  Widget _cancel(AppLocalizations l) => _button(
    l.commonCancel,
    () => unawaited(_c.cancel()),
    key: const Key('sync-cancel'),
    primary: false,
  );

  List<Widget> _busy(String label) => [
    Padding(
      padding: const EdgeInsets.fromLTRB(profileInset, 24, profileInset, 0),
      child: BusyRow(label, key: const Key('sync-busy')),
    ),
    _cancel(AppLocalizations.of(context)),
  ];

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

  List<Widget> _form(
    AppLocalizations l,
    WorkoutTokens tokens, {
    bool failed = false,
  }) {
    final field = Padding(
      padding: const EdgeInsets.fromLTRB(profileInset, 12, profileInset, 0),
      child: TextField(
        key: const Key('sync-address'),
        controller: _address,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.go,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(labelText: l.syncServerAddress),
        onSubmitted: (_) => unawaited(_connect()),
      ),
    );
    // With no default server named by the build, the field shows directly.
    final direct = widget.defaultServer.isEmpty;
    final open = _advanced;
    return [
      _text(l.syncSignInIntro, tokens),
      if (failed) _errorText(l, tokens),
      if (direct || failed)
        field
      else ...[
        const SizedBox(height: 8),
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
        Fold(open: open, child: open ? field : null),
      ],
      _button(
        l.syncContinue,
        () => unawaited(_connect()),
        key: const Key('sync-continue'),
      ),
    ];
  }

  List<Widget> _methods(AppLocalizations l, WorkoutTokens tokens) {
    final c = _c;
    final server = c.server;
    if (server == null) return const [];
    if (c.needsHttpWarning) {
      return [
        _text(l.syncHttpTitle, tokens, heading: true),
        _text(l.syncHttpBody, tokens, key: const Key('sync-http-body')),
        _button(
          l.syncHttpContinue,
          c.acceptHttpWarning,
          key: const Key('sync-http-continue'),
        ),
        _cancel(l),
      ];
    }
    return [
      _text(l.syncChooseMethod(server.name), tokens, heading: true),
      if (c.browserOffered)
        _text(
          l.syncBrowserOffered,
          tokens,
          key: const Key('sync-browser-offered'),
        ),
      const SizedBox(height: 8),
      const ProfileHairline(),
      for (final method in server.methods)
        ProfileRow(
          key: Key('sync-method-${method.name}'),
          title: syncMethodLabel(l, method),
          opens: true,
          onTap: () => unawaited(c.chooseMethod(method)),
        ),
      _cancel(l),
    ];
  }

  List<Widget> _step(
    AppLocalizations l,
    WorkoutTokens tokens,
    SignInStep step,
  ) {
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

        return [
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
              obscure: true,
              action: TextInputAction.done,
              onSubmitted: submit,
            ),
          ]),
          _button(l.syncSignIn, submit, key: const Key('sync-step-submit')),
          _cancel(l),
        ];
      case CodeStep():
        void submit() {
          final code = _code.text.trim();
          if (code.isEmpty) return;
          _code.clear();
          c.answer(CodeAnswer(code));
        }

        return [
          ...head,
          // Shown as typed: a one-time code is read and compared.
          _group([
            _field(
              const Key('sync-code'),
              _code,
              step.label ?? l.syncCode,
              hints: const [AutofillHints.oneTimeCode],
              action: TextInputAction.done,
              onSubmitted: submit,
            ),
          ]),
          _button(l.syncContinue, submit, key: const Key('sync-step-submit')),
          _cancel(l),
        ];
      case ChooseStep(:final options):
        return [
          ...head,
          const SizedBox(height: 8),
          const ProfileHairline(),
          for (final option in options)
            ProfileRow(
              key: Key('sync-choice-${option.id}'),
              title: option.label,
              opens: true,
              onTap: () => c.answer(ChoiceAnswer(option.id)),
            ),
          _cancel(l),
        ];
      case BrowserStep(:final url):
        return [
          ...head,
          _text(l.syncBrowserBody, tokens),
          _button(
            l.syncBrowserOpen,
            () => unawaited(widget.launchUrl(url)),
            key: const Key('sync-browser-open'),
          ),
          _button(
            l.syncBrowserBack,
            () => c.answer(const BrowserReturned()),
            key: const Key('sync-browser-back'),
            primary: false,
          ),
          _cancel(l),
        ];
    }
  }

  /// The fields of one step, one autofill context. Leaving the screen never
  /// saves by itself (the context is finished explicitly).
  Widget _group(List<Widget> fields) => AutofillGroup(
    onDisposeAction: AutofillContextAction.cancel,
    child: Column(children: fields),
  );

  Widget _field(
    Key key,
    TextEditingController controller,
    String label, {
    required List<String> hints,
    required TextInputAction action,
    bool obscure = false,
    VoidCallback? onSubmitted,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(profileInset, 12, profileInset, 0),
    child: TextField(
      key: key,
      controller: controller,
      obscureText: obscure,
      autofillHints: hints,
      textInputAction: action,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      decoration: InputDecoration(labelText: label),
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
    ),
  );

  List<Widget> _connected(AppLocalizations l, WorkoutTokens tokens) {
    final record = _c.connection;
    if (record == null) return const [];
    return [
      _text(
        l.syncConnectedBody(record.serverName),
        tokens,
        key: const Key('sync-connected-body'),
      ),
      const SizedBox(height: 8),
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
    ];
  }

  List<Widget> _signInAgain(AppLocalizations l, WorkoutTokens tokens) {
    final record = _c.connection;
    return [
      _text(l.syncSignInAgainTitle, tokens, heading: true),
      if (record != null)
        _text(
          l.syncSignInAgainBody(record.serverName),
          tokens,
          key: const Key('sync-sign-in-again-body'),
        ),
      if (record != null)
        _button(
          l.syncSignInAgainTitle,
          () => unawaited(_c.connect(record.address.toString())),
          key: const Key('sync-sign-in-again'),
        ),
    ];
  }

  List<Widget> _failure(AppLocalizations l, WorkoutTokens tokens) => [
    _errorText(l, tokens),
    _button(l.syncTryAgain, _tryAgain, key: const Key('sync-try-again')),
  ];
}
