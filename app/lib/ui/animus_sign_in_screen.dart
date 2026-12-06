import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../animus/adapters/sign_in_presenter.dart';
import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../theme/workout_canvas.dart';
import '../widgets/busy_row.dart';
import '../widgets/pending_input.dart';
import 'animus_sign_in.dart';

/// The code screen submits on its own at this many digits.
const animusSignInCodeLength = 6;

/// The time left is shown only in the window's last minute.
const animusSignInCountdownFrom = 60;

/// Screen readers hear the time left only at these seconds.
const animusSignInCountdownAnnounced = [60, 30, 10];

/// The full-screen sign-in route: username and password, then the code, then
/// an end screen when sign-in could not finish. One [AutofillGroup] spans the
/// route; screen 1 stays mounted off stage while the code shows, so a password
/// manager can save both fields after the code exchange.
class AnimusSignInScreenRoute extends StatefulWidget {
  const AnimusSignInScreenRoute({
    super.key,
    required this.session,
    required this.actions,
    required this.now,
  });

  final AnimusSignInSession session;
  final AnimusSignInActions actions;
  final DateTime Function() now;

  @override
  State<AnimusSignInScreenRoute> createState() =>
      _AnimusSignInScreenRouteState();
}

class _AnimusSignInScreenRouteState extends State<AnimusSignInScreenRoute> {
  final _usernameFocus = FocusNode(debugLabel: 'animus-sign-in-username');
  final _passwordFocus = FocusNode(debugLabel: 'animus-sign-in-password');
  final _codeFocus = FocusNode(debugLabel: 'animus-sign-in-code');
  int _focusedStep = -1;

  AnimusSignInSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _session.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    _session.removeListener(_changed);
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    _codeFocus.dispose();
    // The route owns its session: leaving the navigator clears and drops it.
    _session.dispose();
    super.dispose();
  }

  void _changed() {
    final session = _session;
    if (session.busy || session.end != null || session.step == _focusedStep) {
      return;
    }
    _focusedStep = session.step;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || session.busy || session.end != null) return;
      final node = switch (session.screen) {
        AnimusSignInScreen.credentials =>
          session.username.text.isEmpty ? _usernameFocus : _passwordFocus,
        AnimusSignInScreen.code => _codeFocus,
      };
      node.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.actions.back();
      },
      child: Scaffold(
        key: const Key('animus-sign-in'),
        backgroundColor: tokens.bg,
        // The same quiet margin material as the other full-screen routes.
        body: WorkoutCanvas(
          child: SafeArea(
            // A password manager's picker and the authenticator app both
            // change the lifecycle state; the field must stay connected.
            child: KeepFocusAcrossLifecycle(
              child: AutofillGroup(
                onDisposeAction: AutofillContextAction.cancel,
                child: ListenableBuilder(
                  listenable: _session,
                  builder: (context, _) {
                    final session = _session;
                    final end = session.end;
                    final credentials =
                        end == null &&
                        session.screen == AnimusSignInScreen.credentials;
                    final code =
                        end == null &&
                        session.screen == AnimusSignInScreen.code;
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.sm,
                        AppSpacing.lg,
                        AppSpacing.lg,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: TextButton.icon(
                                  key: const Key('animus-sign-in-back'),
                                  onPressed: widget.actions.back,
                                  icon: const AlkionIcon(AlkionGlyph.back),
                                  label: Text(l.commonBack),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.lg),
                              // Mounted on every screen so the autofill group
                              // keeps both fields; focus never reaches it hidden.
                              Offstage(
                                offstage: !credentials,
                                child: ExcludeFocus(
                                  excluding: !credentials,
                                  child: _CredentialsStep(
                                    session: session,
                                    actions: widget.actions,
                                    usernameFocus: _usernameFocus,
                                    passwordFocus: _passwordFocus,
                                  ),
                                ),
                              ),
                              if (code)
                                _CodeStep(
                                  session: session,
                                  actions: widget.actions,
                                  focus: _codeFocus,
                                ),
                              if (end != null)
                                _EndStep(end: end, actions: widget.actions),
                              if (end == null) ...[
                                if (session.busy)
                                  BusyRow(
                                    l.animusSignInRunning,
                                    key: const Key('animus-sign-in-progress'),
                                  ),
                                if (session.windowEndsAt case final endsAt?)
                                  AnimusSignInCountdown(
                                    key: const Key('animus-sign-in-countdown'),
                                    endsAt: endsAt,
                                    now: widget.now,
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, {this.body});
  final String title;
  final String? body;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: WorkoutType.display(
              size: 28,
              weight: FontWeight.w500,
              color: tokens.text,
            ),
          ),
        ),
        if (body != null) ...[
          const SizedBox(height: AppSpacing.md),
          Text(body!, style: WorkoutType.body(size: 16, color: tokens.dim)),
        ],
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }
}

/// The surface the fields and messages sit on, as on the Profile panel.
class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border.all(color: tokens.line),
        borderRadius: BorderRadius.circular(AppRadius.panel),
      ),
      padding: const EdgeInsets.all(AppSpacing.pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.md),
    child: Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: WorkoutType.body(size: 14, color: context.tokens.danger),
      ),
    ),
  );
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.buttonKey,
    required this.label,
    required this.onPressed,
  });
  final Key buttonKey;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    key: buttonKey,
    style: FilledButton.styleFrom(minimumSize: const Size(48, 56)),
    onPressed: onPressed,
    child: Text(label),
  );
}

class _CredentialsStep extends StatelessWidget {
  const _CredentialsStep({
    required this.session,
    required this.actions,
    required this.usernameFocus,
    required this.passwordFocus,
  });

  final AnimusSignInSession session;
  final AnimusSignInActions actions;
  final FocusNode usernameFocus;
  final FocusNode passwordFocus;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final busy = session.busy;
    return ListenableBuilder(
      listenable: Listenable.merge([session.username, session.password]),
      builder: (context, _) {
        final ready =
            !busy &&
            session.username.text.isNotEmpty &&
            session.password.text.isNotEmpty;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Heading(l.animusSignInTitle),
            _Panel(
              children: [
                if (session.retry == AnimusSignInRetry.incorrect)
                  _Problem(
                    l.animusSignInIncorrect,
                    key: const Key('animus-sign-in-incorrect'),
                  ),
                TextField(
                  key: const Key('animus-sign-in-username'),
                  controller: session.username,
                  focusNode: usernameFocus,
                  enabled: !busy,
                  autofillHints: const [AutofillHints.username],
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  decoration: InputDecoration(
                    labelText: l.animusSignInUsername,
                  ),
                  onSubmitted: (_) => passwordFocus.requestFocus(),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  key: const Key('animus-sign-in-password'),
                  controller: session.password,
                  focusNode: passwordFocus,
                  enabled: !busy,
                  obscureText: !session.passwordVisible,
                  autofillHints: const [AutofillHints.password],
                  keyboardType: TextInputType.visiblePassword,
                  textInputAction: TextInputAction.done,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  decoration: InputDecoration(
                    labelText: l.animusSignInPassword,
                  ),
                  onSubmitted: (_) => actions.submitCredentials(),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const Key('animus-sign-in-show-password'),
                    onPressed: busy ? null : session.togglePassword,
                    child: Text(
                      session.passwordVisible
                          ? l.animusSignInHidePassword
                          : l.animusSignInShowPassword,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _PrimaryButton(
              buttonKey: const Key('animus-sign-in-continue'),
              label: l.animusSignInContinue,
              onPressed: ready ? actions.submitCredentials : null,
            ),
          ],
        );
      },
    );
  }
}

class _CodeStep extends StatelessWidget {
  const _CodeStep({
    required this.session,
    required this.actions,
    required this.focus,
  });

  final AnimusSignInSession session;
  final AnimusSignInActions actions;
  final FocusNode focus;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final busy = session.busy;
    final checking = session.checkingCode != null;
    return ListenableBuilder(
      listenable: session.code,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Heading(l.animusSignInCodeTitle, body: l.animusSignInCodeBody),
          _Panel(
            children: [
              if (session.retry == AnimusSignInRetry.codeRejected)
                _Problem(
                  l.animusSignInCodeRejected,
                  key: const Key('animus-sign-in-code-rejected'),
                ),
              TextField(
                key: const Key('animus-sign-in-code'),
                controller: session.code,
                focusNode: focus,
                enabled: !busy,
                autofillHints: const [AutofillHints.oneTimeCode],
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(animusSignInCodeLength),
                ],
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                style: WorkoutType.mono(size: 20, color: context.tokens.text),
                decoration: InputDecoration(
                  labelText: l.animusSignInCode,
                  // The submitted digits, while they are checked.
                  hint: checking ? _CheckingCode(session) : null,
                  floatingLabelBehavior: checking
                      ? FloatingLabelBehavior.always
                      : null,
                ),
                onChanged: (value) {
                  if (value.length == animusSignInCodeLength) {
                    actions.submitCode();
                  }
                },
                onSubmitted: (_) => actions.submitCode(),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          _PrimaryButton(
            buttonKey: const Key('animus-sign-in-submit'),
            label: l.animusSignInSubmit,
            onPressed:
                !busy && session.code.text.length == animusSignInCodeLength
                ? actions.submitCode
                : null,
          ),
        ],
      ),
    );
  }
}

/// The code being checked, in the place of the field's text. Takes the
/// session, not the digits, so this widget's own diagnostics never show them;
/// the [Text] it builds still holds them while the code is checked, so a
/// debug tree dump taken in those seconds can.
class _CheckingCode extends StatelessWidget {
  const _CheckingCode(this.session);
  final AnimusSignInSession session;

  @override
  Widget build(BuildContext context) => Text(
    session.checkingCode ?? '',
    key: const Key('animus-sign-in-code-checking'),
    style: WorkoutType.mono(size: 20, color: context.tokens.dim),
  );
}

class _EndStep extends StatelessWidget {
  const _EndStep({required this.end, required this.actions});
  final AnimusSignInEnd end;
  final AnimusSignInActions actions;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final message = switch (end) {
      AnimusSignInEnd.refused => l.animusSignInRefused,
      AnimusSignInEnd.timedOut => l.animusSignInTimedOut,
      AnimusSignInEnd.unavailable => l.animusSignInUnreachable,
      AnimusSignInEnd.unsupported => l.animusSignInNeedsBrowser,
      // Cancel closes the route; it never shows an end screen.
      AnimusSignInEnd.cancelled => l.animusCancelled,
    };
    final browser = end == AnimusSignInEnd.unsupported;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(l.animusSignInTitle),
        _Panel(
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                key: const Key('animus-sign-in-end'),
                style: WorkoutType.body(size: 16, color: tokens.text),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        if (browser)
          _PrimaryButton(
            buttonKey: const Key('animus-sign-in-browser'),
            label: l.animusSignInContinueInBrowser,
            onPressed: actions.continueInBrowser,
          )
        else
          _PrimaryButton(
            buttonKey: const Key('animus-sign-in-try-again'),
            label: l.animusSignInTryAgain,
            onPressed: actions.tryAgain,
          ),
        const SizedBox(height: AppSpacing.sm),
        TextButton(
          key: const Key('animus-sign-in-close'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: actions.back,
          child: Text(l.animusSignInClose),
        ),
      ],
    );
  }
}

/// Nothing until the last minute of the window, then a live "0:59 left".
/// Screen readers are told only at 60, 30 and 10 seconds.
class AnimusSignInCountdown extends StatefulWidget {
  const AnimusSignInCountdown({
    super.key,
    required this.endsAt,
    required this.now,
  });

  final DateTime endsAt;
  final DateTime Function() now;

  @override
  State<AnimusSignInCountdown> createState() => _AnimusSignInCountdownState();
}

class _AnimusSignInCountdownState extends State<AnimusSignInCountdown> {
  Timer? _timer;
  int? _seconds;
  int? _announced;

  @override
  void initState() {
    super.initState();
    _seconds = _left();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void didUpdateWidget(AnimusSignInCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.endsAt != widget.endsAt) {
      _announced = null;
      _seconds = _left();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Whole seconds left, rounded up; null while more than a minute is left.
  int? _left() {
    final left = widget.endsAt.difference(widget.now()).inMilliseconds;
    final seconds = left <= 0 ? 0 : (left + 999) ~/ 1000;
    return seconds > animusSignInCountdownFrom ? null : seconds;
  }

  void _tick() {
    final seconds = _left();
    if (seconds != _seconds) setState(() => _seconds = seconds);
  }

  void _announce(String text, int seconds) {
    // The lowest mark reached, once: a jump from 70 s to 25 s says 0:25 once.
    int? due;
    for (final mark in animusSignInCountdownAnnounced) {
      if (seconds <= mark && (due == null || mark < due)) due = mark;
    }
    if (due == null || (_announced != null && due >= _announced!)) return;
    _announced = due;
    final view = View.of(context);
    final direction = Directionality.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(SemanticsService.sendAnnouncement(view, text, direction));
    });
  }

  @override
  Widget build(BuildContext context) {
    final seconds = _seconds;
    if (seconds == null) return const SizedBox.shrink();
    final time =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final text = AppLocalizations.of(context).animusSignInTimeLeft(time);
    _announce(text, seconds);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: WorkoutType.mono(size: 14, color: context.tokens.dim),
      ),
    );
  }
}
