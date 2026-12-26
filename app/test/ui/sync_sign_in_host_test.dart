import 'dart:async';

import 'package:alkion/sync/signin/sign_in_presenter.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/sync/animus_sign_in.dart';
import 'package:alkion/widgets/alkion_brand.dart';
import 'package:alkion/widgets/busy_row.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/lifecycle_runtime.dart';
import '../support/app_fonts.dart';
import '../support/screen_harness.dart' show setPhone;
import 'sync_ui_support.dart' show expectCentredBlock, expectWholeText, setView;

// Synthetic values only; none is a real account.
const _user = 'synthetic-user';
const _password = 'synthetic-pass-41';
const _code = '246810';

final _start = DateTime.utc(2030, 1, 1, 12);

const _username = Key('animus-sign-in-username');
const _passwordField = Key('animus-sign-in-password');
const _codeField = Key('animus-sign-in-code');
const _continue = Key('animus-sign-in-continue');
const _submit = Key('animus-sign-in-submit');
const _back = Key('animus-sign-in-back');
const _route = Key('animus-sign-in');

/// One app with one host, driven the way the native port and the sign-in drive
/// it.
final class _Host {
  _Host(this.tester);

  final WidgetTester tester;
  final registry = AnimusSignInPresenters();
  final events = <String>[];
  DateTime clock = _start;
  int aborts = 0;

  /// False sends autofill endings over the real text-input channel.
  bool recordAutofill = true;

  AnimusSignInPresenter get presenter => registry.current!;

  Future<void> mount({String locale = 'en'}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark, accents[0]),
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: AnimusSignInHost(
            key: ObjectKey(this),
            presenters: registry,
            secureWindow: _SecureRecorder(events),
            finishAutofillContext: recordAutofill
                ? ({required shouldSave}) => events.add(
                    'autofill:${shouldSave ? 'save' : 'no-save'}:${fields()}',
                  )
                : null,
            now: () => clock,
            child: const Text('home'),
          ),
        ),
      ),
    );
  }

  /// The values the fields hold now, off stage included.
  String fields() {
    String read(Key key) {
      final found = find.byKey(key, skipOffstage: false);
      if (found.evaluate().isEmpty) return '';
      return tester.widget<TextField>(found).controller!.text;
    }

    return '${read(_username)}|${read(_passwordField)}|${read(_codeField)}';
  }

  AnimusSignInStep step(
    AnimusSignInScreen screen, {
    AnimusSignInRetry? retry,
    Duration left = const Duration(seconds: 300),
  }) => AnimusSignInStep(
    screen: screen,
    retry: retry,
    windowEndsAt: clock.add(left),
  );

  void progress() => presenter.progress(() => aborts++);

  /// Shows a step and lets the route settle. The answer is not awaited.
  Future<({Future<AnimusSignInAnswer> answer})> ask(
    AnimusSignInScreen screen, {
    AnimusSignInRetry? retry,
    Duration left = const Duration(seconds: 300),
  }) async {
    final answer = presenter.ask(step(screen, retry: retry, left: left));
    await settle();
    return (answer: answer);
  }

  /// Route transitions, without waiting on the progress bar's endless ticker.
  Future<void> settle() async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<AnimusSignInCredentials> typeCredentials(
    Future<AnimusSignInAnswer> answer, {
    String user = _user,
  }) async {
    if (user.isNotEmpty) await tester.enterText(find.byKey(_username), user);
    await tester.enterText(find.byKey(_passwordField), _password);
    await tester.pump();
    await tester.tap(find.byKey(_continue));
    await tester.pump();
    return await answer as AnimusSignInCredentials;
  }

  Future<void> unmount() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }
}

final class _SecureRecorder implements AnimusSecureWindow {
  _SecureRecorder(this.events);
  final List<String> events;
  @override
  Future<void> setSecure(bool secure) async => events.add('secure:$secure');
}

bool _enabled(WidgetTester tester, Key key) =>
    tester.widget<TextField>(find.byKey(key, skipOffstage: false)).enabled ??
    true;

VoidCallback? _onPressed(WidgetTester tester, Key key) =>
    tester.widget<ButtonStyleButton>(find.byKey(key)).onPressed;

FocusNode _focusOf(WidgetTester tester, Key key) =>
    tester.widget<TextField>(find.byKey(key)).focusNode!;

/// The code being checked, shown in its field in place of the field's text.
Finder _checking(String code) => find.descendant(
  of: find.byKey(_codeField),
  matching: find.byWidgetPredicate(
    (w) =>
        w is Text &&
        w.key == const Key('animus-sign-in-code-checking') &&
        w.data == code,
  ),
);

/// A password manager's fill, as the platform sends it: tagged by each
/// field's autofill id, not addressed to the connected field.
Future<void> _autofill(WidgetTester tester, Map<Key, String> values) async {
  String idOf(Key key) => tester
      .state<EditableTextState>(
        find.descendant(
          of: find.byKey(key),
          matching: find.byType(EditableText),
        ),
      )
      .autofillId;
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.textInput.name,
    SystemChannels.textInput.codec.encodeMethodCall(
      MethodCall('TextInputClient.updateEditingStateWithTag', [
        -1,
        {
          for (final entry in values.entries)
            idOf(entry.key): TextEditingValue(text: entry.value).toJSON(),
        },
      ]),
    ),
    (_) {},
  );
}

/// The text the platform was last told the connected field holds.
String? _lastSentText(WidgetTester tester) {
  String? text;
  for (final call in tester.testTextInput.log) {
    if (call.method == 'TextInput.setEditingState') {
      text = (call.arguments as Map)['text'] as String?;
    }
  }
  return text;
}

void main() {
  setUpAll(preloadAppFonts);

  testWidgets('screen 1 asks for username and password and answers once', (
    tester,
  ) async {
    final host = _Host(tester);
    await host.mount();
    expect(find.byKey(_route), findsNothing);
    host.progress();
    await tester.pump();
    // Progress before the first screen pushes nothing.
    expect(find.byKey(_route), findsNothing);
    final answer = host.presenter.ask(
      host.step(AnimusSignInScreen.credentials),
    );
    await host.settle();
    expect(find.byKey(_route), findsOneWidget);
    expect(host.events, ['secure:true']);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('Username or password is incorrect.'), findsNothing);
    // Nothing to send yet.
    expect(_onPressed(tester, _continue), isNull);

    final username = tester.widget<TextField>(find.byKey(_username));
    final password = tester.widget<TextField>(find.byKey(_passwordField));
    expect(username.autofillHints, [AutofillHints.username]);
    expect(password.autofillHints, [AutofillHints.password]);
    expect(password.obscureText, isTrue);
    for (final field in [username, password]) {
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
    }

    final values = (await host.typeCredentials(answer)).take();
    expect(values.username, _user);
    expect(values.password, _password);
    expect(find.byType(BusyRow), findsOneWidget);
    expect(find.text('Signing in…'), findsOneWidget);
    // In flight: every control is disabled and a second tap sends nothing.
    expect(_enabled(tester, _username), isFalse);
    expect(_enabled(tester, _passwordField), isFalse);
    expect(_onPressed(tester, _continue), isNull);
    // The values stay for the save offer after the code exchange.
    expect(host.fields(), '$_user|$_password|');
    await host.unmount();
  });

  testWidgets('a wrong password keeps the username, clears the password and '
      'hides it again', (tester) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    final first = (await host.ask(AnimusSignInScreen.credentials)).answer;
    await tester.enterText(find.byKey(_username), _user);
    await tester.enterText(find.byKey(_passwordField), _password);
    await tester.tap(find.byKey(const Key('animus-sign-in-show-password')));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byKey(_passwordField)).obscureText,
      isFalse,
    );
    expect(find.byTooltip('Hide password'), findsOneWidget);
    await tester.tap(find.byKey(_continue));
    await tester.pump();
    (await first as AnimusSignInCredentials).take();
    host.progress();
    final retry = (await host.ask(
      AnimusSignInScreen.credentials,
      retry: AnimusSignInRetry.incorrect,
    )).answer;
    expect(find.text('Username or password is incorrect.'), findsOneWidget);
    expect(host.fields(), '$_user||');
    // Hidden again whenever screen 1 appears.
    expect(
      tester.widget<TextField>(find.byKey(_passwordField)).obscureText,
      isTrue,
    );
    expect(find.byTooltip('Show password'), findsOneWidget);
    expect(_enabled(tester, _username), isTrue);
    await tester.enterText(find.byKey(_passwordField), _password);
    await tester.pump();
    await tester.tap(find.byKey(_continue));
    await tester.pump();
    final values = (await retry as AnimusSignInCredentials).take();
    expect(values.username, _user);
    await host.unmount();
  });

  testWidgets('screen 2 uses the number pad and submits at 6 digits', (
    tester,
  ) async {
    final second = _Host(tester);
    await second.mount();
    second.progress();
    final credentials = second.presenter.ask(
      second.step(AnimusSignInScreen.credentials),
    );
    await second.settle();
    (await second.typeCredentials(credentials)).take();
    second.progress();
    final code = (await second.ask(AnimusSignInScreen.code)).answer;
    expect(find.text('Enter your code'), findsOneWidget);
    expect(
      find.text('Open your authenticator app and enter the 6-digit code.'),
      findsOneWidget,
    );
    expect(find.text('Sign in'), findsOneWidget);
    final field = tester.widget<TextField>(find.byKey(_codeField));
    expect(field.keyboardType, TextInputType.number);
    expect(field.autofillHints, [AutofillHints.oneTimeCode]);
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
    // Digits only, at most 6.
    await tester.enterText(find.byKey(_codeField), '12a4');
    await tester.pump();
    expect(second.fields().split('|').last, '124');
    expect(_onPressed(tester, _submit), isNull);
    var answered = false;
    unawaited(code.then((_) => answered = true));
    await tester.pump();
    expect(answered, isFalse);
    await tester.enterText(find.byKey(_codeField), _code);
    await tester.pump();
    // Submitted on its own at 6 digits. The digits stay on screen, disabled,
    // while they are checked; the field itself holds nothing.
    expect(answered, isTrue);
    expect((await code as AnimusSignInCode).take(), _code);
    expect(second.fields(), '$_user|$_password|');
    expect(_checking(_code), findsOneWidget);
    expect(_enabled(tester, _codeField), isFalse);
    expect(_onPressed(tester, _submit), isNull);

    // A refused code comes back to an empty field with the retry message.
    second.progress();
    final again = (await second.ask(
      AnimusSignInScreen.code,
      retry: AnimusSignInRetry.codeRejected,
    )).answer;
    expect(
      find.text("That code didn't work. Enter the current code."),
      findsOneWidget,
    );
    expect(second.fields().split('|').last, isEmpty);
    expect(_checking(_code), findsNothing);
    expect(_enabled(tester, _codeField), isTrue);
    // Sign in also submits.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: _code),
    );
    await tester.pump();
    expect((await again as AnimusSignInCode).take(), _code);
    await second.unmount();
  });

  testWidgets('one autofill group spans both screens and cancels on dispose', (
    tester,
  ) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    final credentials = host.presenter.ask(
      host.step(AnimusSignInScreen.credentials),
    );
    await host.settle();
    (await host.typeCredentials(credentials)).take();
    host.progress();
    await host.ask(AnimusSignInScreen.code);

    AutofillGroup groupOf(Key key) => tester.widget<AutofillGroup>(
      find.ancestor(
        of: find.byKey(key, skipOffstage: false),
        matching: find.byType(AutofillGroup, skipOffstage: false),
      ),
    );
    final group = groupOf(_codeField);
    expect(identical(groupOf(_username), group), isTrue);
    expect(identical(groupOf(_passwordField), group), isTrue);
    expect(group.onDisposeAction, AutofillContextAction.cancel);
    // Screen 1 stays mounted off stage and cannot take focus.
    expect(find.byKey(_username), findsNothing);
    expect(find.byKey(_username, skipOffstage: false), findsOneWidget);
    final exclude = tester.widget<ExcludeFocus>(
      find
          .ancestor(
            of: find.byKey(_username, skipOffstage: false),
            matching: find.byType(ExcludeFocus, skipOffstage: false),
          )
          .first,
    );
    expect(exclude.excluding, isTrue);
    expect(
      find.ancestor(
        of: find.byKey(_username, skipOffstage: false),
        matching: find.byWidgetPredicate(
          (w) => w is Offstage && w.offstage,
          skipOffstage: false,
        ),
      ),
      findsOneWidget,
    );
    await host.unmount();
  });

  testWidgets('succeeded clears FLAG_SECURE, saves, clears, then closes', (
    tester,
  ) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    final credentials = host.presenter.ask(
      host.step(AnimusSignInScreen.credentials),
    );
    await host.settle();
    (await host.typeCredentials(credentials)).take();
    host.progress();
    final code = (await host.ask(AnimusSignInScreen.code)).answer;
    await tester.enterText(find.byKey(_codeField), _code);
    await tester.pump();
    (await code as AnimusSignInCode).take();
    host.progress();
    final username = tester
        .widget<TextField>(find.byKey(_username, skipOffstage: false))
        .controller!;
    final password = tester
        .widget<TextField>(find.byKey(_passwordField, skipOffstage: false))
        .controller!;
    host.events.clear();
    host.presenter.succeeded();
    // The save sees both values; they are cleared right after it.
    expect(host.events, ['secure:false', 'autofill:save:$_user|$_password|']);
    expect(username.text, isEmpty);
    expect(password.text, isEmpty);
    await host.settle();
    expect(find.byKey(_route), findsNothing);
    // A late ending after success changes nothing.
    host.presenter.finish(AnimusSignInEnd.unavailable);
    await host.settle();
    expect(find.byKey(_route), findsNothing);
    expect(host.events, ['secure:false', 'autofill:save:$_user|$_password|']);
    await host.unmount();
  });

  for (final end in AnimusSignInEnd.values) {
    testWidgets('${end.name} never offers to save and closes the route', (
      tester,
    ) async {
      final host = _Host(tester);
      await host.mount();
      host.progress();
      final credentials = host.presenter.ask(
        host.step(AnimusSignInScreen.credentials),
      );
      await host.settle();
      (await host.typeCredentials(credentials)).take();
      host.events.clear();
      host.presenter.finish(end);
      // A second report of the same ending is ignored.
      host.presenter.finish(end);
      expect(host.events, [
        'autofill:no-save:$_user|$_password|',
        'secure:false',
      ]);
      expect(host.fields(), '||');
      await host.settle();
      expect(find.byKey(_route), findsNothing);
      await host.unmount();
    });
  }

  testWidgets('an ending before the first screen opens no route', (
    tester,
  ) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    host.presenter.finish(AnimusSignInEnd.unsupported);
    await host.settle();
    expect(find.byKey(_route), findsNothing);
    expect(host.events, isEmpty);
    await host.unmount();
  });

  testWidgets('Back cancels a pending step and aborts a request in flight', (
    tester,
  ) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    final answer = (await host.ask(AnimusSignInScreen.credentials)).answer;
    await tester.enterText(find.byKey(_username), _user);
    await tester.tap(find.byKey(_back));
    await tester.pump();
    expect(await answer, isA<AnimusSignInCancel>());
    expect(host.aborts, 0);
    // The port reports the cancel: no save, fields cleared, route closed.
    host.presenter.finish(AnimusSignInEnd.cancelled);
    expect(host.events, [
      'secure:true',
      'autofill:no-save:$_user||',
      'secure:false',
    ]);
    await host.settle();
    expect(find.byKey(_route), findsNothing);

    // A request in flight: Back aborts it.
    host.events.clear();
    host.progress();
    final next = host.presenter.ask(host.step(AnimusSignInScreen.credentials));
    await host.settle();
    await host.typeCredentials(next);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(host.aborts, 1);
    host.presenter.finish(AnimusSignInEnd.cancelled);
    await host.settle();
    expect(find.byKey(_route), findsNothing);
    expect(host.events, [
      'secure:true',
      'autofill:no-save:$_user|$_password|',
      'secure:false',
    ]);
    await host.unmount();
  });

  testWidgets('the countdown starts at 60 s and is announced at 60, 30, 10', (
    tester,
  ) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    final answer = (await host.ask(
      AnimusSignInScreen.credentials,
      left: const Duration(seconds: 62),
    )).answer;
    expect(find.textContaining(' left'), findsNothing);
    tester.takeAnnouncements();
    Future<void> second() async {
      host.clock = host.clock.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    await second();
    expect(find.textContaining(' left'), findsNothing);
    await second();
    expect(find.text('1:00 left'), findsOneWidget);
    await tester.pump();
    expect(tester.takeAnnouncements().map((a) => a.message), ['1:00 left']);
    await second();
    expect(find.text('0:59 left'), findsOneWidget);
    await tester.pump();
    expect(tester.takeAnnouncements(), isEmpty);
    final heard = <String>[];
    for (var i = 0; i < 54; i++) {
      await second();
      await tester.pump();
      heard.addAll(tester.takeAnnouncements().map((a) => a.message));
    }
    expect(find.text('0:05 left'), findsOneWidget);
    expect(heard, ['0:30 left', '0:10 left']);
    // The port ends the idle screen near 0:05: the route closes.
    host.presenter.finish(AnimusSignInEnd.timedOut);
    await host.settle();
    expect(find.textContaining(' left'), findsNothing);
    expect(find.textContaining(RegExp(r'-\d')), findsNothing);
    expect(find.byKey(_route), findsNothing);
    expect(await answer, isA<AnimusSignInCancel>());
    // A window that already passed never shows a negative time.
    final late = _Host(tester);
    await late.mount();
    late.progress();
    await late.ask(AnimusSignInScreen.code, left: const Duration(seconds: -3));
    expect(find.text('0:00 left'), findsOneWidget);
    await late.unmount();
  });

  testWidgets('the platform window flag goes over the runtime channel', (
    tester,
  ) async {
    const channel = MethodChannel('dev.animusstudio.alkion/secure-window');
    final calls = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add('${call.method}:${call.arguments}');
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await const AnimusPlatformSecureWindow().setSecure(true);
      expect(calls, isEmpty, reason: 'neither Android nor iOS');
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = platform;
        await const AnimusPlatformSecureWindow().setSecure(true);
        await const AnimusPlatformSecureWindow().setSecure(false);
        expect(calls, [
          'setSecure:true',
          'setSecure:false',
        ], reason: platform.name);
        calls.clear();
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('typed secrets stay out of semantics and logs', (tester) async {
    final printed = <String>[];
    final previous = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add('$message');
    final semantics = tester.ensureSemantics();
    try {
      final host = _Host(tester);
      await host.mount();
      host.progress();
      final credentials = host.presenter.ask(
        host.step(AnimusSignInScreen.credentials),
      );
      await host.settle();
      await tester.enterText(find.byKey(_username), _user);
      await tester.enterText(find.byKey(_passwordField), _password);
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp(_password)), findsNothing);
      final password = tester.getSemantics(find.byKey(_passwordField));
      expect(password.value, isNot(contains(_password)));
      await tester.tap(find.byKey(_continue));
      await tester.pump();
      final answer = await credentials;
      expect('$answer', isNot(contains(_password)));
      (answer as AnimusSignInCredentials).take();
      host.progress();
      final code = (await host.ask(AnimusSignInScreen.code)).answer;
      await tester.enterText(find.byKey(_codeField), _code);
      await tester.pump();
      expect('${await code}', isNot(contains(_code)));
      host.presenter.finish(AnimusSignInEnd.refused);
      await host.settle();
      for (final text in printed) {
        expect(text, isNot(contains(_password)));
        expect(text, isNot(contains(_code)));
      }
      await host.unmount();
    } finally {
      debugPrint = previous;
      semantics.dispose();
    }
  });

  testWidgets('a host leaving mid-step cancels and closes its route', (
    tester,
  ) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    final answer = (await host.ask(AnimusSignInScreen.credentials)).answer;
    final presenter = host.presenter;
    await tester.enterText(find.byKey(_username), _user);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark, accents[0]),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Text('elsewhere'),
      ),
    );
    await host.settle();
    expect(await answer, isA<AnimusSignInCancel>());
    expect(host.registry.current, isNull);
    expect(tester.takeException(), isNull);
    // Late port calls on the gone host are answered with cancel.
    expect(
      await presenter.ask(host.step(AnimusSignInScreen.code)),
      isA<AnimusSignInCancel>(),
    );
    presenter.finish(AnimusSignInEnd.refused);
    await host.settle();
    expect(find.byKey(_route), findsNothing);
    await host.unmount();
  });

  for (final size in const [Size(412, 892), Size(1280, 800)]) {
    testWidgets('A1: account and code are one centred block at '
        '${size.width.round()} dp', (tester) async {
      setView(tester, size);
      final host = _Host(tester);
      await host.mount();
      host.progress();
      final answer = (await host.ask(AnimusSignInScreen.credentials)).answer;
      expectCentredBlock(tester, find.byKey(_continue));
      expect(tester.getTopLeft(find.byKey(_back)), const Offset(4, 44));
      (await host.typeCredentials(answer)).take();
      host.progress();
      await host.ask(AnimusSignInScreen.code);
      expectCentredBlock(tester, find.byKey(_submit));
      expect(tester.getSize(find.byType(AlkionArm)).width, 112);
      await host.unmount();
    });
  }

  testWidgets('A2: the block centres above the keyboard with a small arm, and '
      'goes without it where the form needs the place', (tester) async {
    const keyboard = 336.0;
    setView(tester, const Size(412, 892), keyboard: keyboard);
    final host = _Host(tester);
    await host.mount();
    host.progress();
    final answer = (await host.ask(AnimusSignInScreen.credentials)).answer;
    (await host.typeCredentials(answer)).take();
    host.progress();
    await host.ask(AnimusSignInScreen.code);
    final arm = tester.getRect(find.byType(AlkionArm));
    final submit = tester.getRect(find.byKey(_submit));
    expect(arm.width, 72);
    expect(submit.bottom, lessThan(892 - keyboard));
    expect(
      (arm.top + submit.bottom) / 2,
      closeTo((44 + 892 - keyboard) / 2, .5),
    );
    // A short phone: no arm, and the title and the form stay in reach.
    tester.view.physicalSize = const Size(360, 640);
    await host.settle();
    expect(tester.getSize(find.byType(AlkionArm)), Size.zero);
    expect(_focusOf(tester, _codeField).hasPrimaryFocus, isTrue);
    await tester.ensureVisible(find.byKey(_submit));
    await tester.pump();
    expect(
      tester.getRect(find.byKey(_submit)).bottom,
      lessThanOrEqualTo(640 - keyboard),
    );
    expect(tester.takeException(), isNull);
    await host.unmount();
  });

  testWidgets('A2: narrow large text with the keyboard open keeps the field '
      'and the action in reach in all locales', (tester) async {
    const keyboard = 300.0, size = Size(320, 760);
    setView(tester, size, keyboard: keyboard);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final locale in ['en', 'de', 'es', 'it']) {
      final host = _Host(tester);
      await host.mount(locale: locale);
      host.progress();
      final answer = (await host.ask(
        AnimusSignInScreen.credentials,
        retry: AnimusSignInRetry.incorrect,
      )).answer;
      Future<void> reach(Key key) async {
        await tester.ensureVisible(find.byKey(key));
        await tester.pump();
        final rect = tester.getRect(find.byKey(key));
        expect(rect.top, greaterThanOrEqualTo(44), reason: '$locale $key');
        expect(
          rect.bottom,
          lessThanOrEqualTo(size.height - keyboard),
          reason: '$locale $key',
        );
      }

      for (final key in [_username, _passwordField, _continue]) {
        await reach(key);
      }
      expectWholeText(tester, where: locale);
      await tester.enterText(find.byKey(_username), _user);
      await tester.enterText(find.byKey(_passwordField), _password);
      await tester.pump();
      await reach(_continue);
      await tester.tap(find.byKey(_continue));
      (await answer as AnimusSignInCredentials).take();
      host.progress();
      await host.ask(AnimusSignInScreen.code);
      for (final key in [_codeField, _submit]) {
        await reach(key);
      }
      expectWholeText(tester, where: locale);
      expect(tester.takeException(), isNull, reason: locale);
      await host.unmount();
    }
  });

  for (final (size, scale, keyboard) in const [
    (Size(412, 892), 1.0, 0.0),
    // The page scrolls here, and is at its end when the row comes.
    (Size(320, 640), 2.0, 300.0),
  ]) {
    testWidgets('the countdown and the progress move neither the fields nor '
        'the button at ${size.width.round()} dp', (tester) async {
      setView(tester, size, keyboard: keyboard);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final host = _Host(tester);
      await host.mount();
      host.progress();
      const left = Duration(seconds: 90);

      /// Types with [type], then lets the last minute come, submits and lets
      /// the answer arrive as a new step.
      Future<void> check(
        List<Key> keys,
        Future<void> Function() type,
        VoidCallback submit,
      ) async {
        await type();
        await tester.ensureVisible(find.byKey(keys.last));
        await host.settle();
        List<Rect> places() => [
          for (final key in keys) tester.getRect(find.byKey(key)),
        ];
        final before = places();
        expect(find.textContaining(' left'), findsNothing);
        host.clock = host.clock.add(const Duration(seconds: 50));
        await tester.pump(const Duration(seconds: 1));
        expect(find.textContaining(' left'), findsOneWidget);
        expect(places(), before, reason: 'the countdown came');
        submit();
        await tester.pump();
        await tester.pump();
        expect(find.byType(BusyRow), findsOneWidget);
        expect(places(), before, reason: 'the progress came');
      }

      final answer = (await host.ask(
        AnimusSignInScreen.credentials,
        left: left,
      )).answer;
      await check(
        const [_username, _passwordField, _continue],
        () async {
          await tester.enterText(find.byKey(_username), _user);
          await tester.enterText(find.byKey(_passwordField), _password);
        },
        () => _onPressed(tester, _continue)!(),
      );
      final places = tester.getRect(find.byKey(_continue));
      (await answer as AnimusSignInCredentials).take();
      // The same page again: both rows go, and nothing moves back.
      final again = host.presenter.ask(
        host.step(AnimusSignInScreen.credentials, left: left),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(BusyRow), findsNothing);
      expect(find.textContaining(' left'), findsNothing);
      expect(tester.getRect(find.byKey(_continue)), places);
      await host.settle();
      await tester.enterText(find.byKey(_passwordField), _password);
      await tester.pump();
      _onPressed(tester, _continue)!();
      (await again as AnimusSignInCredentials).take();
      host.progress();
      await host.ask(AnimusSignInScreen.code, left: left);
      await check(
        const [_codeField, _submit],
        () => tester.enterText(find.byKey(_codeField), '24681'),
        () => tester.testTextInput.updateEditingValue(
          const TextEditingValue(text: _code),
        ),
      );
      await host.unmount();
    });
  }

  testWidgets('D3: the eye in the password field has a full target', (
    tester,
  ) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    await host.ask(AnimusSignInScreen.credentials);
    final eye = find.byKey(const Key('animus-sign-in-show-password'));
    expect(
      find.descendant(of: find.byKey(_passwordField), matching: eye),
      findsOneWidget,
    );
    expect(tester.getSize(eye).shortestSide, greaterThanOrEqualTo(48));
    await host.unmount();
  });

  testWidgets('every screen fits narrow large text in all locales', (
    tester,
  ) async {
    setPhone(tester, width: 320, textScale: 2);
    for (final locale in ['en', 'de', 'es', 'it']) {
      final host = _Host(tester);
      await host.mount(locale: locale);
      host.progress();
      final credentials = (await host.ask(
        AnimusSignInScreen.credentials,
        retry: AnimusSignInRetry.incorrect,
        left: const Duration(seconds: 40),
      )).answer;
      expect(tester.takeException(), isNull, reason: locale);
      await tester.enterText(find.byKey(_username), _user);
      await tester.enterText(find.byKey(_passwordField), _password);
      await tester.pump();
      await tester.tap(find.byKey(_continue));
      await tester.pump();
      (await credentials as AnimusSignInCredentials).take();
      host.progress();
      await host.ask(
        AnimusSignInScreen.code,
        retry: AnimusSignInRetry.codeRejected,
        left: const Duration(seconds: 40),
      );
      expect(tester.takeException(), isNull, reason: locale);
      for (final end in [
        AnimusSignInEnd.refused,
        AnimusSignInEnd.timedOut,
        AnimusSignInEnd.unavailable,
        AnimusSignInEnd.unsupported,
      ]) {
        host.presenter.finish(end);
        await host.settle();
        expect(tester.takeException(), isNull, reason: '$locale $end');
        for (final button in tester.widgetList<ButtonStyleButton>(
          find.byWidgetPredicate((w) => w is ButtonStyleButton),
        )) {
          expect(
            tester.getSize(find.byWidget(button)).height,
            greaterThanOrEqualTo(48),
          );
        }
        // Reopen for the next end screen.
        host.progress();
      }
      await host.unmount();
    }
  });

  testWidgets('field diagnostics never show what was typed', (tester) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    final credentials = host.presenter.ask(
      host.step(AnimusSignInScreen.credentials),
    );
    await host.settle();
    await tester.enterText(find.byKey(_username), _user);
    await tester.enterText(find.byKey(_passwordField), _password);
    await tester.pump();
    for (final key in [_username, _passwordField]) {
      final field = tester.widget<TextField>(find.byKey(key));
      for (final text in [
        field.toStringDeep(),
        '${field.controller}',
        tester.element(find.byKey(key)).toStringDeep(),
      ]) {
        expect(text, isNot(contains(_user)));
        expect(text, isNot(contains(_password)));
      }
    }
    await tester.tap(find.byKey(_continue));
    await tester.pump();
    (await credentials as AnimusSignInCredentials).take();
    host.progress();
    final code = (await host.ask(AnimusSignInScreen.code)).answer;
    await tester.enterText(find.byKey(_codeField), '2468');
    await tester.pump();
    final field = tester.widget<TextField>(find.byKey(_codeField));
    expect(field.toStringDeep(), isNot(contains('2468')));
    expect('${field.controller}', isNot(contains('2468')));
    host.presenter.finish(AnimusSignInEnd.cancelled);
    expect(await code, isA<AnimusSignInCancel>());
    await host.unmount();
  });

  testWidgets('a repeated wrong answer is announced again', (tester) async {
    final semantics = tester.ensureSemantics();
    final host = _Host(tester);
    await host.mount();
    const incorrect = 'Username or password is incorrect.';
    const rejected = "That code didn't work. Enter the current code.";
    host.progress();
    var answer = (await host.ask(AnimusSignInScreen.credentials)).answer;
    Element? shown;
    for (var round = 0; round < 3; round++) {
      await host.typeCredentials(answer);
      // While the answer is checked the message leaves.
      expect(find.text(incorrect), findsNothing);
      host.progress();
      answer = (await host.ask(
        AnimusSignInScreen.credentials,
        retry: AnimusSignInRetry.incorrect,
      )).answer;
      final element = tester.element(find.text(incorrect));
      // A new live region each time, so TalkBack speaks it again.
      expect(identical(element, shown), isFalse);
      shown = element;
      expect(
        tester.getSemantics(find.text(incorrect)).flagsCollection.isLiveRegion,
        isTrue,
      );
    }
    await tester.enterText(find.byKey(_passwordField), _password);
    await tester.pump();
    await tester.tap(find.byKey(_continue));
    await tester.pump();
    (await answer as AnimusSignInCredentials).take();
    host.progress();
    var code = (await host.ask(AnimusSignInScreen.code)).answer;
    shown = null;
    for (var round = 0; round < 2; round++) {
      await tester.enterText(find.byKey(_codeField), _code);
      await tester.pump();
      (await code as AnimusSignInCode).take();
      expect(find.text(rejected), findsNothing);
      host.progress();
      code = (await host.ask(
        AnimusSignInScreen.code,
        retry: AnimusSignInRetry.codeRejected,
      )).answer;
      final element = tester.element(find.text(rejected));
      expect(identical(element, shown), isFalse);
      shown = element;
    }
    host.presenter.finish(AnimusSignInEnd.cancelled);
    await host.settle();
    semantics.dispose();
    await host.unmount();
  });

  testWidgets('the code shows while it is checked and never reaches a save', (
    tester,
  ) async {
    final host = _Host(tester);
    await host.mount();
    host.progress();
    final credentials = host.presenter.ask(
      host.step(AnimusSignInScreen.credentials),
    );
    await host.settle();
    (await host.typeCredentials(credentials)).take();
    host.progress();
    final code = (await host.ask(AnimusSignInScreen.code)).answer;
    tester.testTextInput.log.clear();
    await tester.enterText(find.byKey(_codeField), _code);
    await tester.pump();
    (await code as AnimusSignInCode).take();
    host.progress();
    await tester.pump();
    // Shown and disabled while the request is pending.
    expect(_checking(_code), findsOneWidget);
    expect(find.byType(BusyRow), findsOneWidget);
    expect(_enabled(tester, _codeField), isFalse);
    // The platform's autofill state was told the field is empty before the
    // field let go of its connection.
    expect(_lastSentText(tester), isEmpty);
    expect(tester.testTextInput.hasAnyClients, isFalse);

    host.events.clear();
    host.presenter.succeeded();
    expect(host.events, ['secure:false', 'autofill:save:$_user|$_password|']);
    await host.settle();
    expect(find.byKey(_route), findsNothing);
    await host.unmount();
  });

  group('app lifecycle changes', () {
    /// Away to a password manager's picker or the authenticator app and back:
    /// the focused field keeps its focus and its text input connection.
    Future<void> roundTrip(WidgetTester tester, FocusNode focus) async {
      for (final state in lifecycleRoundTrip) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
        expect(focus.hasPrimaryFocus, isTrue, reason: state.name);
        expect(tester.testTextInput.hasAnyClients, isTrue, reason: state.name);
      }
    }

    testWidgets('a password manager fill lands after its picker', (
      tester,
    ) async {
      await withLifecycleRuntime(tester, () async {
        final host = _Host(tester);
        await host.mount();
        host.progress();
        final answer = (await host.ask(AnimusSignInScreen.credentials)).answer;
        final username = _focusOf(tester, _username);
        expect(username.hasPrimaryFocus, isTrue);
        await roundTrip(tester, username);
        await _autofill(tester, {_username: _user, _passwordField: _password});
        await tester.pump();
        expect(host.fields(), '$_user|$_password|');
        expect(username.hasPrimaryFocus, isTrue);
        await tester.tap(find.byKey(_continue));
        await tester.pump();
        final values = (await answer as AnimusSignInCredentials).take();
        expect(values.username, _user);
        expect(values.password, _password);
        await host.unmount();
      });
    });

    testWidgets('the code field stays ready while the authenticator is open', (
      tester,
    ) async {
      await withLifecycleRuntime(tester, () async {
        final host = _Host(tester);
        await host.mount();
        host.progress();
        final credentials = host.presenter.ask(
          host.step(AnimusSignInScreen.credentials),
        );
        await host.settle();
        (await host.typeCredentials(credentials)).take();
        host.progress();
        final code = (await host.ask(AnimusSignInScreen.code)).answer;
        final field = _focusOf(tester, _codeField);
        expect(field.hasPrimaryFocus, isTrue);
        await roundTrip(tester, field);
        // Typed into the still connected field, without focusing it again.
        tester.testTextInput.enterText(_code);
        await tester.pump();
        expect((await code as AnimusSignInCode).take(), _code);
        host.presenter.finish(AnimusSignInEnd.cancelled);
        await host.settle();
        await host.unmount();
      });
    });
  });

  group('the real autofill channel', () {
    List<Object?> autofillEndings(WidgetTester tester) => [
      for (final call in tester.testTextInput.log)
        if (call.method == 'TextInput.finishAutofillContext') call.arguments,
    ];

    Future<_Host> toCode(WidgetTester tester) async {
      final host = _Host(tester)..recordAutofill = false;
      await host.mount();
      host.progress();
      final credentials = host.presenter.ask(
        host.step(AnimusSignInScreen.credentials),
      );
      await host.settle();
      (await host.typeCredentials(credentials)).take();
      host.progress();
      final code = (await host.ask(AnimusSignInScreen.code)).answer;
      await tester.enterText(find.byKey(_codeField), _code);
      await tester.pump();
      (await code as AnimusSignInCode).take();
      tester.testTextInput.log.clear();
      return host;
    }

    testWidgets('success saves before the dispose cancel', (tester) async {
      final host = await toCode(tester);
      host.presenter.succeeded();
      await host.settle();
      expect(find.byKey(_route), findsNothing);
      expect(autofillEndings(tester), [true, false]);
      await host.unmount();
    });

    testWidgets('a failure never saves', (tester) async {
      final host = await toCode(tester);
      host.presenter.finish(AnimusSignInEnd.refused);
      await host.settle();
      expect(find.byKey(_route), findsNothing);
      expect(autofillEndings(tester), isNotEmpty);
      expect(autofillEndings(tester), everyElement(isFalse));
      await host.unmount();
    });
  });
}
