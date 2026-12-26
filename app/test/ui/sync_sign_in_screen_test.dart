import 'dart:async';
import 'dart:io';

import 'package:alkion/sync/signin/sign_in_presenter.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/sync/animus_sign_in.dart' show AnimusSecureWindow;
import 'package:alkion/ui/sync/sync_sign_in_screen.dart';
import 'package:alkion/widgets/alkion_brand.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/sync_reference/reference_server.dart';
import '../support/app_fonts.dart';
import '../sync/oidc_code_support.dart';
import '../sync/sign_in_support.dart';
import '../sync/signin/native_sign_in_support.dart' as native;
import '../sync/support.dart';
import 'sync_ui_support.dart';

final l = lookupAppLocalizations(const Locale('en'));

final class _Window implements AnimusSecureWindow {
  final calls = <bool>[];
  @override
  Future<void> setSecure(bool secure) async => calls.add(secure);
}

void main() {
  setUpAll(preloadAppFonts);
  // Real loopback servers: the test binding answers every request 400.
  setUp(() => HttpOverrides.global = null);

  Future<void> mount(
    WidgetTester tester,
    SyncRig rig, {
    String defaultServer = '',
    String? initialAddress,
    VoidCallback? onDone,
  }) => tester.pumpWidget(
    syncApp(
      SyncSignInScreen(
        controller: rig.controller,
        defaultServer: defaultServer,
        initialAddress: initialAddress,
        onDone: onDone,
      ),
    ),
  );

  Future<void> typeAddress(WidgetTester tester, String address) async {
    await tester.enterText(find.byKey(const Key('sync-address')), address);
    await tapKey(tester, 'sync-continue');
  }

  Future<FakeSyncServer> fake(
    SyncRig rig, {
    List<String> methods = const ['steps'],
    Map<String, Object?>? oidc,
  }) async {
    final server = await rig.serve(
      () => FakeSyncServer.start(methods: methods, oidc: oidc),
      (s) => s.close(),
    );
    server.challenge = (form) =>
        (200, {'authorization_code': server.issueCode(form)});
    return server;
  }

  Future<void> acceptWarning(WidgetTester tester) async {
    await waitForKey(tester, 'sync-http-continue');
    await tapKey(tester, 'sync-http-continue');
  }

  for (final size in const [Size(412, 892), Size(1280, 800)]) {
    testWidgets('A1: every page is one centred block at '
        '${size.width.round()} dp', (tester) async {
      setView(tester, size);
      final rig = SyncRig(tester);
      final server = await fake(rig);
      server.challenge = (form) {
        if (form['auth_session'] == null) {
          return (403, stepBody('as-1', {'kind': 'credentials'}));
        }
        if (form['username'] != null) {
          return (403, stepBody('as-2', {'kind': 'code'}));
        }
        return (200, {'authorization_code': server.issueCode(form)});
      };
      void centred(String title, String last) {
        final heading = find.text(title).first;
        expect(heading, findsOneWidget);
        expect(
          tester.getCenter(heading).dx,
          closeTo(size.width / 2, .5),
          reason: title,
        );
        expectCentredBlock(tester, find.byKey(Key(last)));
      }

      await mount(tester, rig);
      expect(find.text(l.syncSignInIntro), findsOneWidget);
      centred(l.syncSignIn, 'sync-continue');
      await typeAddress(tester, server.address);
      await waitForKey(tester, 'sync-http-continue');
      centred(l.syncHttpTitle, 'sync-cancel');
      await tapKey(tester, 'sync-http-continue');
      await waitForKey(tester, 'sync-username');
      centred(l.syncSignIn, 'sync-cancel');
      await tester.enterText(find.byKey(const Key('sync-username')), 'sam');
      await tester.enterText(find.byKey(const Key('sync-password')), 'pw');
      await tapKey(tester, 'sync-step-submit');
      await waitForKey(tester, 'sync-code');
      centred(l.animusSignInCodeTitle, 'sync-cancel');
      await tester.enterText(find.byKey(const Key('sync-code')), '123456');
      await tapKey(tester, 'sync-step-submit');
      await waitForKey(tester, 'sync-done');
      centred(l.syncConnectedTitle, 'sync-done');
      expect(find.byKey(const Key('sync-back')), findsNothing);
      await rig.close();
    });
  }

  testWidgets('A2: on a narrow phone the form comes before the arm while the '
      'keyboard is open', (tester) async {
    setView(tester, const Size(320, 640), keyboard: 300);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final rig = SyncRig(tester);
    await mount(tester, rig);
    expect(tester.getSize(find.byType(AlkionArm)), Size.zero);
    for (final key in ['sync-address', 'sync-continue']) {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pump();
      final rect = tester.getRect(find.byKey(Key(key)));
      expect(rect.top, greaterThanOrEqualTo(44 + 48), reason: key);
      expect(rect.bottom, lessThanOrEqualTo(340), reason: key);
    }
    expect(tester.takeException(), isNull);
    await rig.close();
  });

  testWidgets('with no default server the address field shows directly', (
    tester,
  ) async {
    final rig = SyncRig(tester);
    await mount(tester, rig);
    expect(find.byKey(const Key('sync-address')), findsOneWidget);
    expect(find.byKey(const Key('sync-advanced')), findsNothing);
    await rig.close();
  });

  testWidgets('D8: a default server sits under Advanced, pre-filled', (
    tester,
  ) async {
    final rig = SyncRig(tester);
    await mount(tester, rig, defaultServer: 'https://sync.example.org');
    expect(find.byKey(const Key('sync-address')), findsNothing);
    await tapKey(tester, 'sync-advanced');
    await tester.pump(const Duration(seconds: 1));
    final field = tester.widget<TextField>(
      find.byKey(const Key('sync-address')),
    );
    expect(field.controller!.text, 'https://sync.example.org');
    await rig.close();
  });

  testWidgets('C2: exactly the methods the server lists', (tester) async {
    final rig = SyncRig(tester);
    final server = await fake(
      rig,
      methods: ['steps', 'oidc'],
      oidc: {
        'issuer': 'http://127.0.0.1:9',
        'client_id': 'alkion',
        'scopes': ['openid'],
      },
    );
    await mount(tester, rig);
    await typeAddress(tester, server.address);
    await acceptWarning(tester);
    await waitForKey(tester, 'sync-method-steps');
    for (final method in ['steps', 'oidc']) {
      expect(find.byKey(Key('sync-method-$method')), findsOneWidget);
    }
    expect(find.byKey(const Key('sync-method-none')), findsNothing);
    expect(find.text(l.syncMethodSteps), findsOneWidget);
    expect(find.text(l.syncMethodOidc), findsOneWidget);
    expect(find.byKey(const Key('sync-address')), findsNothing);
    rig.expectNothingStored();
    await rig.close();
  });

  testWidgets('C2, C6: a none server connects on its own and shows its '
      'account; the warning comes once per server', (tester) async {
    final rig = SyncRig(tester);
    final server = await rig.serve(ReferenceServer.start, (s) => s.close());
    var done = 0;
    await mount(tester, rig, onDone: () => done++);
    await typeAddress(tester, server.address);
    await waitForKey(tester, 'sync-http-continue');
    expect(find.text(l.syncHttpTitle), findsOneWidget);
    expect(
      find.textContaining('Anyone on the same network can read and change'),
      findsOneWidget,
    );
    await tapKey(tester, 'sync-http-continue');
    await waitForKey(tester, 'sync-done');
    expect(find.byKey(const Key('sync-connected-server')), findsOneWidget);
    expect(find.text('Alkion reference server'), findsWidgets);
    expect(find.text('default'), findsOneWidget);
    expect(find.text(l.syncAccount), findsOneWidget);
    expect(rig.records.record!.signedIn, isTrue);
    expect(rig.secrets.writes, isEmpty, reason: 'none has no token');
    await tapKey(tester, 'sync-done');
    expect(done, 1);

    // The same server again: no second warning.
    rig.controller.changeServer();
    await tester.pump();
    await typeAddress(tester, server.address);
    await waitForKey(tester, 'sync-done');
    expect(find.byKey(const Key('sync-http-continue')), findsNothing);
    await rig.close();
  });

  testWidgets('C4: a wrong password is retried; nothing is kept before '
      'success', (tester) async {
    final rig = SyncRig(tester);
    final server = await rig.serve(
      () => ReferenceServer.start(
        credentials: true,
        user: 'sam',
        password: 'correct horse',
      ),
      (s) => s.close(),
    );
    await mount(tester, rig);
    await typeAddress(tester, server.address);
    await acceptWarning(tester);
    // One method: straight on to the step.
    await waitForKey(tester, 'sync-username');
    expect(find.byKey(const Key('sync-method-steps')), findsNothing);
    await tester.enterText(find.byKey(const Key('sync-username')), 'sam');
    await tester.enterText(find.byKey(const Key('sync-password')), 'wrong');
    await tapKey(tester, 'sync-show-password');
    expect(find.byTooltip(l.animusSignInHidePassword), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('sync-password')))
          .obscureText,
      isFalse,
    );
    await tapKey(tester, 'sync-step-submit');
    await waitForKey(tester, 'sync-step-message');
    expect(find.text('Wrong username or password.'), findsOneWidget);
    rig.expectNothingStored();
    // The name stays, the password is gone and hidden again, and both fields
    // are usable.
    expect(find.byTooltip(l.animusSignInShowPassword), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('sync-username')))
          .controller!
          .text,
      'sam',
    );
    final password = tester.widget<TextField>(
      find.byKey(const Key('sync-password')),
    );
    expect(password.controller!.text, isEmpty);
    expect(password.enabled, isNot(false));
    await tester.enterText(
      find.byKey(const Key('sync-password')),
      'correct horse',
    );
    await tapKey(tester, 'sync-step-submit');
    await waitForKey(tester, 'sync-done');
    expect(rig.secrets.writes, hasLength(1));
    expect(rig.records.record!.signedIn, isTrue);
    await rig.close();
  });

  testWidgets('C4: credentials, then a one-time code', (tester) async {
    final rig = SyncRig(tester);
    final server = await fake(rig);
    server.challenge = (form) {
      if (form['auth_session'] == null) {
        return (403, stepBody('as-1', {'kind': 'credentials'}));
      }
      if (form['username'] != null) {
        return (403, stepBody('as-2', {'kind': 'code', 'label': 'App code'}));
      }
      if (form['code'] == '000000') {
        return (
          403,
          stepBody('as-3', {'kind': 'code', 'message': 'Wrong code.'}),
        );
      }
      return (200, {'authorization_code': server.issueCode(form)});
    };
    await mount(tester, rig);
    await typeAddress(tester, server.address);
    await acceptWarning(tester);
    await waitForKey(tester, 'sync-username');
    await tester.enterText(find.byKey(const Key('sync-username')), 'sam');
    await tester.enterText(find.byKey(const Key('sync-password')), 'pw');
    await tapKey(tester, 'sync-step-submit');
    await waitForKey(tester, 'sync-code');
    expect(find.text('App code'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('sync-code'))).obscureText,
      isFalse,
      reason: 'a one-time code stays visible',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('sync-code')))
          .autofillHints,
      [AutofillHints.oneTimeCode],
    );
    await tester.enterText(find.byKey(const Key('sync-code')), '000000');
    await tapKey(tester, 'sync-step-submit');
    await waitForKey(tester, 'sync-step-message');
    expect(find.text('Wrong code.'), findsOneWidget);
    rig.expectNothingStored();
    await tester.enterText(find.byKey(const Key('sync-code')), '123456');
    await tapKey(tester, 'sync-step-submit');
    await waitForKey(tester, 'sync-done');
    expect(rig.secrets.writes, hasLength(1));
    await rig.close();
  });

  testWidgets('C4: a choice step has one button per option, and Cancel '
      'ends the attempt', (tester) async {
    final rig = SyncRig(tester);
    final server = await fake(rig);
    server.challenge = (form) => (
      403,
      stepBody('as-1', {
        'kind': 'choose',
        'message': 'Pick one.',
        'options': [
          {'id': 'a', 'label': 'Option A'},
          {'id': 'b', 'label': 'Option B'},
        ],
      }),
    );
    await mount(tester, rig);
    await typeAddress(tester, server.address);
    await acceptWarning(tester);
    await waitForKey(tester, 'sync-choice-a');
    expect(find.text('Pick one.'), findsOneWidget);
    expect(find.byKey(const Key('sync-choice-b')), findsOneWidget);
    await tapKey(tester, 'sync-cancel');
    await waitForKey(tester, 'sync-address');
    rig.expectNothingStored();
    await rig.close();
  });

  testWidgets('C4: an unknown step offers the browser when oidc is listed', (
    tester,
  ) async {
    final rig = SyncRig(tester);
    final server = await fake(
      rig,
      methods: ['steps', 'oidc'],
      oidc: {
        'issuer': 'http://127.0.0.1:9',
        'client_id': 'alkion',
        'scopes': ['openid'],
      },
    );
    server.challenge = (_) => (403, stepBody('as-1', {'kind': 'passkey'}));
    await mount(tester, rig);
    await typeAddress(tester, server.address);
    await acceptWarning(tester);
    await waitForKey(tester, 'sync-method-steps');
    await tapKey(tester, 'sync-method-steps');
    await waitForKey(tester, 'sync-browser-offered');
    expect(find.byKey(const Key('sync-method-oidc')), findsOneWidget);
    expect(find.byKey(const Key('sync-method-steps')), findsNothing);
    await rig.close();
  });

  testWidgets('C4: an unknown step with no oidc says a newer Alkion is '
      'needed', (tester) async {
    final rig = SyncRig(tester);
    final server = await fake(rig);
    server.challenge = (_) => (403, stepBody('as-1', {'kind': 'passkey'}));
    await mount(tester, rig);
    await typeAddress(tester, server.address);
    await acceptWarning(tester);
    await waitForKey(tester, 'sync-error');
    expect(find.text(l.syncErrorNewerAlkion), findsOneWidget);
    await rig.close();
  });

  testWidgets('a browser step opens the page and waits for I\u2019m back', (
    tester,
  ) async {
    final rig = SyncRig(tester);
    final server = await fake(rig);
    server.challenge = (form) {
      if (form['auth_session'] == null) {
        return (
          403,
          stepBody('as-1', {'kind': 'browser', 'url': 'https://idp.example/x'}),
        );
      }
      return (200, {'authorization_code': server.issueCode(form)});
    };
    final opened = <Uri>[];
    await tester.pumpWidget(
      syncApp(
        SyncSignInScreen(
          controller: rig.controller,
          defaultServer: '',
          launchUrl: (url) async {
            opened.add(url);
            return true;
          },
        ),
      ),
    );
    await typeAddress(tester, server.address);
    await acceptWarning(tester);
    await waitForKey(tester, 'sync-browser-open');
    await tapKey(tester, 'sync-browser-open');
    expect(opened, [Uri.parse('https://idp.example/x')]);
    await tapKey(tester, 'sync-browser-back');
    await waitForKey(tester, 'sync-done');
    await rig.close();
  });

  group('C3: an address with no valid discovery document', () {
    for (final (typed, sentence) in [
      ('ftp://example.org', l.syncErrorScheme),
      ('', l.syncErrorEmpty),
    ]) {
      testWidgets('"$typed" is refused and nothing is stored', (tester) async {
        final rig = SyncRig(tester);
        await mount(tester, rig);
        await typeAddress(tester, typed);
        await waitForKey(tester, 'sync-error');
        expect(find.text(sentence), findsOneWidget);
        // The field is back, with what was typed, ready to correct.
        expect(find.byKey(const Key('sync-address')), findsOneWidget);
        rig.expectNothingStored();
        await rig.close();
      });
    }

    testWidgets('not an Alkion server, and one that does not answer', (
      tester,
    ) async {
      final rig = SyncRig(tester);
      final loopback = Loopback();
      final stub = await rig.serve(
        () async => loopback.serve(answer(404, const [])),
        (_) => loopback.close(),
      );
      await mount(tester, rig);
      await typeAddress(tester, stub.address.toString());
      await waitForKey(tester, 'sync-error');
      expect(find.text(l.syncErrorNotAlkion), findsOneWidget);
      rig.expectNothingStored();

      // A port nobody listens on.
      final closed = await rig.real(() async {
        final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = socket.port;
        await socket.close();
        return port;
      });
      await typeAddress(tester, 'http://127.0.0.1:$closed');
      await waitUntil(
        tester,
        () => find.text(l.syncErrorUnreachable).evaluate().isNotEmpty,
      );
      rig.expectNothingStored();
      await rig.close();
    });
  });

  testWidgets('C7, C9: forbidden, account unavailable and sign in again read '
      'differently', (tester) async {
    final rig = SyncRig(tester);
    final server = await fake(rig, methods: ['none']);
    final sentences = <String>{};
    for (final (code, sentence) in [
      ('forbidden', l.syncErrorForbidden),
      ('account_unavailable', l.syncErrorAccountUnavailable),
    ]) {
      server.session = (_) => (403, {'error': code, 'message': 'Text $code'});
      await mount(tester, rig);
      await typeAddress(tester, server.address);
      await acceptWarning(tester);
      await waitForKey(tester, 'sync-error');
      expect(find.text(sentence), findsOneWidget);
      // The server's own text sits under the app's sentence.
      expect(find.text('Text $code'), findsOneWidget);
      sentences.add(sentence);
      await tapKey(tester, 'sync-try-again');
      await waitForKey(tester, 'sync-address');
    }
    rig.expectNothingStored();
    sentences.add(l.syncSignInAgainBody('S'));
    expect(sentences, hasLength(3));
    await rig.close();
  });

  testWidgets('D10: showing the screen makes no call', (tester) async {
    final rig = SyncRig(tester);
    final server = await fake(rig);
    await mount(tester, rig, initialAddress: server.address);
    await tester.pump(const Duration(seconds: 1));
    await rig.real(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    expect(server.received, isEmpty);
    await rig.close();
  });

  testWidgets('the in-app screens of an oidc server are registered while the '
      'screen shows, and close quietly when a sign-in ends', (tester) async {
    final rig = SyncRig(tester);
    await mount(tester, rig);
    final presenter = animusSignInPresenters.current!;
    final answer = presenter.ask(
      AnimusSignInStep(
        screen: AnimusSignInScreen.credentials,
        windowEndsAt: DateTime.now().add(const Duration(minutes: 5)),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('animus-sign-in-username')), findsOneWidget);
    // The host has no end screens; the sync screen shows how it ended.
    presenter.finish(AnimusSignInEnd.unsupported);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('animus-sign-in-username')), findsNothing);
    expect(await answer, isA<AnimusSignInCancel>());
    await rig.close();
    expect(animusSignInPresenters.current, isNull);
  });

  for (final locale in ['en', 'de', 'it', 'es']) {
    testWidgets('the screens fit at 320 dp and twice the text ($locale)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final rig = SyncRig(tester);
      final server = await fake(
        rig,
        methods: ['steps', 'oidc'],
        oidc: {
          'issuer': 'http://127.0.0.1:9',
          'client_id': 'alkion',
          'scopes': ['openid'],
        },
      );
      final loc = lookupAppLocalizations(Locale(locale));
      await tester.pumpWidget(
        syncApp(
          SyncSignInScreen(
            controller: rig.controller,
            defaultServer: server.address,
          ),
          locale: locale,
        ),
      );
      expect(find.text(loc.syncAdvanced), findsOneWidget);
      expectWholeText(tester, where: locale);
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'sync-continue');
      await waitForKey(tester, 'sync-http-continue');
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'sync-http-continue');
      await waitForKey(tester, 'sync-method-steps');
      expect(find.text(loc.syncMethodOidc), findsOneWidget);
      expectWholeText(tester, where: locale);
      expect(tester.takeException(), isNull);
      await rig.close();
    });
  }

  for (final locale in ['en', 'de', 'es', 'it']) {
    testWidgets('A2: the password, code, connected, sign-in-again and failure '
        'pages keep their words whole at 320 dp and twice the text ($locale)', (
      tester,
    ) async {
      setView(tester, const Size(320, 760));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final loc = lookupAppLocalizations(Locale(locale));
      final rig = SyncRig(tester);
      final server = await fake(rig);
      server.challenge = (form) {
        if (form['auth_session'] == null) {
          return (403, stepBody('as-1', {'kind': 'credentials'}));
        }
        if (form['username'] != null) {
          return (403, stepBody('as-2', {'kind': 'code'}));
        }
        return (200, {'authorization_code': server.issueCode(form)});
      };
      final split = <String>[];
      void whole(String title) {
        expect(find.text(title), findsWidgets);
        expect(tester.takeException(), isNull, reason: '$locale: $title');
        try {
          expectWholeText(tester, where: '$locale: $title');
        } on TestFailure catch (failure) {
          split.add('${failure.message}');
        }
      }

      await tester.pumpWidget(
        syncApp(
          SyncSignInScreen(controller: rig.controller, defaultServer: ''),
          locale: locale,
        ),
      );
      await typeAddress(tester, server.address);
      await acceptWarning(tester);
      await waitForKey(tester, 'sync-username');
      whole(loc.syncSignIn);
      await tester.enterText(find.byKey(const Key('sync-username')), 'sam');
      await tester.enterText(find.byKey(const Key('sync-password')), 'pw');
      await tapKey(tester, 'sync-step-submit');
      await waitForKey(tester, 'sync-code');
      whole(loc.animusSignInCodeTitle);
      await tester.enterText(find.byKey(const Key('sync-code')), '123456');
      await tapKey(tester, 'sync-step-submit');
      await waitForKey(tester, 'sync-done');
      whole(loc.syncConnectedTitle);
      server.revokeAll();
      await rig.real(rig.controller.checkSession);
      await waitForKey(tester, 'sync-sign-in-again');
      whole(loc.syncSignInAgainTitle);
      // Refused by the server: the failure page, with the server's own text.
      server.challenge = (form) =>
          (200, {'authorization_code': server.issueCode(form)});
      server.session = (_) =>
          (403, {'error': 'forbidden', 'message': 'Not on the list.'});
      await tapKey(tester, 'sync-sign-in-again');
      await waitForKey(tester, 'sync-try-again');
      expect(find.text(loc.syncErrorForbidden), findsOneWidget);
      whole(loc.syncSignIn);
      expect(split, isEmpty);
      await rig.close();
    });
  }

  group('a password or code is asked for in a protected window', () {
    Future<(_Window, List<bool>)> mountWatched(
      WidgetTester tester,
      SyncRig rig,
    ) async {
      final window = _Window();
      final autofill = <bool>[];
      await tester.pumpWidget(
        syncApp(
          SyncSignInScreen(
            controller: rig.controller,
            defaultServer: '',
            secureWindow: window,
            finishAutofillContext: ({required shouldSave}) =>
                autofill.add(shouldSave),
          ),
        ),
      );
      return (window, autofill);
    }

    Future<ReferenceServer> credentialsServer(SyncRig rig) => rig.serve(
      () => ReferenceServer.start(
        credentials: true,
        user: 'sam',
        password: 'correct horse',
      ),
      (s) => s.close(),
    );

    testWidgets('a rejected answer offers nothing to save; only a finished '
        'sign-in does', (tester) async {
      final rig = SyncRig(tester);
      final server = await credentialsServer(rig);
      final (window, autofill) = await mountWatched(tester, rig);
      await typeAddress(tester, server.address);
      await acceptWarning(tester);
      await waitForKey(tester, 'sync-username');
      expect(window.calls, [true]);
      expect(autofill, isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('sync-password')))
            .obscureText,
        isTrue,
      );
      await tester.enterText(find.byKey(const Key('sync-username')), 'sam');
      await tester.enterText(find.byKey(const Key('sync-password')), 'wrong');
      await tapKey(tester, 'sync-step-submit');
      await waitForKey(tester, 'sync-step-message');
      expect(autofill, [false]);
      await tester.enterText(
        find.byKey(const Key('sync-password')),
        'correct horse',
      );
      await tapKey(tester, 'sync-step-submit');
      await waitForKey(tester, 'sync-done');
      expect(autofill, [false, true]);
      expect(window.calls, [true, false]);
      await rig.close();
    });

    testWidgets('Cancel on the step offers nothing to save', (tester) async {
      final rig = SyncRig(tester);
      final server = await credentialsServer(rig);
      final (window, autofill) = await mountWatched(tester, rig);
      await typeAddress(tester, server.address);
      await acceptWarning(tester);
      await waitForKey(tester, 'sync-username');
      await tapKey(tester, 'sync-cancel');
      await waitForKey(tester, 'sync-address');
      expect(autofill, [false]);
      expect(window.calls, [true, false]);
      await rig.close();
    });
  });

  group('the in-app screens of an oidc_code server, all answered,', () {
    const channel = MethodChannel('dev.animusstudio.alkion/secure-window');
    late List<Object?> secure;
    late OidcCodeServer server;
    final route = find.byKey(const Key('animus-sign-in'));

    /// What the password manager was told: true to save.
    List<Object?> autofill(WidgetTester tester) => [
      for (final call in tester.testTextInput.log)
        if (call.method == 'TextInput.finishAutofillContext') call.arguments,
    ];

    /// Signs in on the real path, up to the exchange of the code.
    Future<SyncRig> answerAll(
      WidgetTester tester, {
      Future<void> Function(HttpRequest)? exchange,
      Uri Function(FakeIssuer issuer, Uri request)? callback,
    }) async {
      secure = [];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        secure.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final rig = SyncRig(tester);
      final issuer = await rig.serve(FakeIssuer.start, (s) => s.close());
      server = await rig.serve(
        () => OidcCodeServer.start(issuer),
        (s) => s.close(),
      );
      if (exchange != null) server.tokenAnswers.add(exchange);
      final screens = await rig.serve(
        () => native.ReplayedScreens.start(
          (r) => callback?.call(issuer, r) ?? issuer.authorize(r),
        ),
        (s) => s.replay.close(),
      );
      HttpOverrides.global = screens;
      await mount(tester, rig);
      await typeAddress(tester, server.address);
      await acceptWarning(tester);
      await waitForKey(tester, 'animus-sign-in-username');
      await tester.enterText(
        find.byKey(const Key('animus-sign-in-username')),
        native.testUser,
      );
      await tester.enterText(
        find.byKey(const Key('animus-sign-in-password')),
        native.testPassword,
      );
      await tester.pump();
      await tapKey(tester, 'animus-sign-in-continue');
      await waitForKey(tester, 'animus-sign-in-code');
      expect(secure, [true]);
      await tester.enterText(
        find.byKey(const Key('animus-sign-in-code')),
        native.testCode,
      );
      await tester.pump();
      return rig;
    }

    /// The sign-in screen shows alone, with nothing offered to save.
    Future<void> expectClosed(WidgetTester tester, SyncRig rig) async {
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(route, findsNothing);
      expect(secure, [true, false]);
      expect(autofill(tester), everyElement(isFalse));
      rig.expectNothingStored();
    }

    for (final (what, exchange, callback, error) in [
      (
        'the exchange is refused',
        (HttpRequest r) => answerJson(r, 400, {'error': 'invalid_grant'}),
        null,
        l.syncErrorRefused,
      ),
      ('the exchange gets no answer', dropAnswer, null, l.syncErrorUnreachable),
      (
        'the callback is for another sign-in',
        null,
        (FakeIssuer issuer, Uri r) => issuer.authorize(
          r.replace(queryParameters: {...r.queryParameters, 'state': 'other'}),
        ),
        l.syncErrorInvalidResponse,
      ),
    ]) {
      testWidgets('close and leave the error when $what', (tester) async {
        final rig = await answerAll(
          tester,
          exchange: exchange,
          callback: callback,
        );
        await waitForKey(tester, 'sync-error');
        await expectClosed(tester, rig);
        expect(find.text(error), findsOneWidget);
        await rig.close();
      });
    }

    testWidgets('close on Back while the code is exchanged, and the sign-in '
        'is cancelled', (tester) async {
      final arrived = Completer<void>(), hold = Completer<void>();
      final rig = await answerAll(
        tester,
        exchange: (request) async {
          arrived.complete();
          await hold.future;
          await answerJson(request, 400, {'error': 'invalid_grant'});
        },
      );
      await waitUntil(tester, () => arrived.isCompleted);
      await tapKey(tester, 'animus-sign-in-back');
      await waitForKey(tester, 'sync-method-oidc_code');
      await expectClosed(tester, rig);
      expect(find.byKey(const Key('sync-error')), findsNothing);
      hold.complete();
      await rig.close();
    });

    testWidgets('close after a success and offer to save', (tester) async {
      final rig = await answerAll(tester);
      await waitForKey(tester, 'sync-done');
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(route, findsNothing);
      expect(secure, [true, false]);
      expect(autofill(tester).first, isTrue);
      await rig.close();
    });
  });

  testWidgets('the presenter bridge forwards a succeeded sign-in', (
    tester,
  ) async {
    final rig = SyncRig(tester);
    await mount(tester, rig);
    final presenter = animusSignInPresenters.current!;
    unawaited(
      presenter.ask(
        AnimusSignInStep(
          screen: AnimusSignInScreen.credentials,
          windowEndsAt: DateTime.now().add(const Duration(minutes: 5)),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('animus-sign-in-username')), findsOneWidget);
    presenter.succeeded();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('animus-sign-in-username')), findsNothing);
    await rig.close();
  });
}
