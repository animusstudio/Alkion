import 'dart:async';

import 'package:alkion/sync/core/discovery.dart';
import 'package:alkion/sync/core/server_address.dart';
import 'package:alkion/sync/core/sign_in_steps.dart';
import 'package:alkion/sync/core/tokens.dart';
import 'package:alkion/sync/core/transport.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/sync_reference/reference_server.dart';
import '../sign_in_support.dart';

void main() {
  final transports = <SyncTransport>[];
  final closers = <Future<void> Function()>[];
  tearDown(() async {
    for (final transport in transports) {
      await transport.close();
    }
    transports.clear();
    for (final close in closers) {
      await close();
    }
    closers.clear();
  });

  Future<(StepsSignInEngine, SyncTransport)> engineFor(
    String address,
    SignInPresenter presenter,
  ) async {
    final transport = SyncTransport(ServerAddress.parse(address));
    transports.add(transport);
    final discovery = await Discovery.fetch(transport);
    return (
      StepsSignInEngine(
        transport: transport,
        discovery: discovery,
        presenter: presenter,
      ),
      transport,
    );
  }

  Future<FakeSyncServer> fake({
    List<String> methods = const ['steps'],
    Map<String, Object?>? oidc,
  }) async {
    final server = await FakeSyncServer.start(methods: methods, oidc: oidc);
    closers.add(server.close);
    return server;
  }

  const oidcEntry = {
    'issuer': 'http://127.0.0.1:9/issuer',
    'client_id': 'alkion',
    'scopes': ['openid'],
  };

  group('C4 against the reference server', () {
    late ReferenceServer reference;
    setUp(() async {
      reference = await ReferenceServer.start(
        credentials: true,
        user: 'sam',
        password: 'correct horse',
      );
      closers.add(reference.close);
    });

    test(
      'credentials-only: a wrong password is retried, then a token',
      () async {
        final presenter = ScriptedPresenter([
          (_) => CredentialsAnswer(username: 'sam', password: 'wrong'),
          (_) => CredentialsAnswer(username: 'sam', password: 'correct horse'),
        ]);
        final (engine, _) = await engineFor(reference.address, presenter);
        final outcome = await engine.run();
        expect(outcome.end, StepsEnd.signedIn);
        expect(outcome.tokens!.method, SyncSignInMethod.steps);
        expect(outcome.tokens!.accessToken, startsWith('at-'));
        expect(
          outcome.tokens!.tokenEndpoint.toString(),
          '${reference.address}/alkion-sync/sign-in/token',
        );
        expect(outcome.tokens.toString(), isNot(contains('at-')));
        expect(presenter.steps, hasLength(2));
        final first = presenter.steps[0] as CredentialsStep;
        final retry = presenter.steps[1] as CredentialsStep;
        expect(
          (first.label, first.message, first.repeated),
          ('Username', null, false),
        );
        expect(retry.message, 'Wrong username or password.');
        expect(retry.repeated, isTrue);
      },
    );

    test('Cancel on a step ends the exchange; nothing more is sent', () async {
      final presenter = ScriptedPresenter([(_) => const SignInCancel()]);
      final (engine, _) = await engineFor(reference.address, presenter);
      expect((await engine.run()).end, StepsEnd.cancelled);
    });
  });

  test(
    'C4: credentials then code; each request carries only its fields',
    () async {
      final server = await fake();
      server.challenge = (form) {
        if (form['auth_session'] == null) {
          return (403, stepBody('as-1', {'kind': 'credentials'}));
        }
        if (form['username'] != null) {
          return (403, stepBody('as-2', {'kind': 'code', 'label': 'App'}));
        }
        if (form['code'] == '000000') {
          return (
            403,
            stepBody('as-3', {'kind': 'code', 'message': 'Wrong code.'}),
          );
        }
        return (200, {'authorization_code': server.issueCode(form)});
      };
      final presenter = ScriptedPresenter([
        (_) => CredentialsAnswer(username: 'sam', password: 'pw'),
        (_) => CodeAnswer('000000'),
        (_) => CodeAnswer('123456'),
      ]);
      final (engine, _) = await engineFor(server.address, presenter);
      final outcome = await engine.run();
      expect(outcome.end, StepsEnd.signedIn);
      expect(presenter.steps.map((s) => s.runtimeType), [
        CredentialsStep,
        CodeStep,
        CodeStep,
      ]);
      expect(presenter.steps[2].repeated, isTrue);
      expect(presenter.steps[2].message, 'Wrong code.');
      final forms = server
          .calls('/sign-in/challenge')
          .map((r) => r.form)
          .toList();
      final challenge = forms.first['code_challenge'];
      expect(forms.map((f) => f['code_challenge']).toSet(), {challenge});
      expect(forms.map((f) => f['code_challenge_method']).toSet(), {'S256'});
      expect(forms[0].keys.toSet(), {
        'client_id',
        'response_type',
        'code_challenge',
        'code_challenge_method',
      });
      expect(forms[1].keys.toSet(), {
        'response_type',
        'code_challenge',
        'code_challenge_method',
        'auth_session',
        'username',
        'password',
      });
      expect((forms[2]['auth_session'], forms[2]['code']), ('as-2', '000000'));
      expect(forms[2].containsKey('password'), isFalse);
      expect((forms[3]['auth_session'], forms[3]['code']), ('as-3', '123456'));
      final exchange = server.calls('/sign-in/token').single.form;
      expect(exchange.keys.toSet(), {
        'grant_type',
        'code',
        'client_id',
        'code_verifier',
      });
      expect(s256(exchange['code_verifier']!), challenge);
      expect(outcome.tokens!.refreshToken, startsWith('rt-'));
    },
  );

  test('choose and browser steps, then a code', () async {
    final server = await fake();
    server.challenge = (form) => switch (form['auth_session']) {
      null => (
        403,
        stepBody('as-1', {
          'kind': 'choose',
          'options': [
            {'id': 'totp', 'label': 'Authenticator app'},
            {'id': 'email', 'label': 'Email code'},
          ],
        }),
      ),
      'as-1' when form['choice'] == 'email' => (
        403,
        stepBody('as-2', {
          'kind': 'browser',
          'url': 'https://id.example.org/confirm',
          'message': 'Confirm on the web page.',
        }),
      ),
      'as-2' => (200, {'authorization_code': server.issueCode(form)}),
      _ => (400, {'error': 'invalid_request'}),
    };
    final presenter = ScriptedPresenter([
      (step) => ChoiceAnswer((step as ChooseStep).options.last.id),
      (_) => const BrowserReturned(),
    ]);
    final (engine, _) = await engineFor(server.address, presenter);
    expect((await engine.run()).end, StepsEnd.signedIn);
    final browser = presenter.steps[1] as BrowserStep;
    expect(browser.url, Uri.parse('https://id.example.org/confirm'));
    final back = server.calls('/sign-in/challenge').last.form;
    expect(back.keys.toSet(), {
      'response_type',
      'code_challenge',
      'code_challenge_method',
      'auth_session',
    });
  });

  test('a choice outside the options ends as cancelled', () async {
    final server = await fake();
    server.challenge = (_) => (
      403,
      stepBody('as-1', {
        'kind': 'choose',
        'options': [
          {'id': 'totp', 'label': 'Authenticator app'},
        ],
      }),
    );
    final presenter = ScriptedPresenter([(_) => const ChoiceAnswer('other')]);
    final (engine, _) = await engineFor(server.address, presenter);
    expect((await engine.run()).end, StepsEnd.cancelled);
    expect(server.calls('/sign-in/challenge'), hasLength(1));
  });

  test('the final refusal shows the server message', () async {
    final server = await fake();
    server.challenge = (form) => form['auth_session'] == null
        ? (403, stepBody('as-1', {'kind': 'credentials'}))
        : (
            403,
            {
              'error': 'access_denied',
              'step': {'kind': 'refused', 'message': 'This account is locked.'},
            },
          );
    final presenter = ScriptedPresenter([
      (_) => CredentialsAnswer(username: 'sam', password: 'pw'),
    ]);
    final (engine, _) = await engineFor(server.address, presenter);
    final outcome = await engine.run();
    expect(
      (outcome.end, outcome.message),
      (StepsEnd.refused, 'This account is locked.'),
    );
    expect(server.calls('/sign-in/token'), isEmpty);
  });

  group('C4: an unknown step kind', () {
    for (final (oidc, end) in [
      (oidcEntry, StepsEnd.browserOffered),
      (null, StepsEnd.needsNewerApp),
    ]) {
      test('with oidc ${oidc != null}: ${end.name}, never a guess', () async {
        final server = await fake(
          methods: ['steps', if (oidc != null) 'oidc'],
          oidc: oidc,
        );
        server.challenge = (_) =>
            (403, stepBody('as-1', {'kind': 'passkey', 'label': 'Key'}));
        final presenter = ScriptedPresenter([]);
        final (engine, _) = await engineFor(server.address, presenter);
        expect((await engine.run()).end, end);
        expect(presenter.steps, isEmpty);
        expect(server.calls('/sign-in/challenge'), hasLength(1));
      });
    }
  });

  for (final (oidc, end) in [
    (oidcEntry, StepsEnd.continueInBrowser),
    (null, StepsEnd.cannotSignInHere),
  ]) {
    test('redirect_to_web with oidc ${oidc != null}: ${end.name}', () async {
      final server = await fake(
        methods: ['steps', if (oidc != null) 'oidc'],
        oidc: oidc,
      );
      server.challenge = (_) => (403, {'error': 'redirect_to_web'});
      final (engine, _) = await engineFor(
        server.address,
        ScriptedPresenter([]),
      );
      expect((await engine.run()).end, end);
    });
  }

  test('invalid_session starts again once; lost again ends cleanly', () async {
    final server = await fake();
    var lost = 0;
    server.challenge = (form) {
      if (form['auth_session'] == null) {
        if (lost == 2) return (400, {'error': 'invalid_session'});
        return (403, stepBody('as-$lost', {'kind': 'credentials'}));
      }
      lost++;
      return (400, {'error': 'invalid_session'});
    };
    final presenter = ScriptedPresenter([
      (_) => CredentialsAnswer(username: 'sam', password: 'pw'),
      (_) => CredentialsAnswer(username: 'sam', password: 'pw'),
    ]);
    final (engine, _) = await engineFor(server.address, presenter);
    expect((await engine.run()).end, StepsEnd.sessionLost);
    final forms = server
        .calls('/sign-in/challenge')
        .map((r) => r.form)
        .toList();
    expect(forms, hasLength(5));
    // Each fresh start is a new exchange: client_id and a new PKCE challenge.
    expect(forms[2]['client_id'], 'alkion');
    expect(forms[2]['code_challenge'], isNot(forms[0]['code_challenge']));
    expect(server.calls('/sign-in/token'), isEmpty);
  });

  test('C5: a redirect is not followed with the password', () async {
    final other = await fake();
    other.challenge = (_) => (200, {'authorization_code': 'stolen'});
    final server = await fake();
    server.challenge = (form) => form['auth_session'] == null
        ? (403, stepBody('as-1', {'kind': 'credentials'}))
        : (307, Uri.parse('${other.address}/sign-in/challenge'));
    final presenter = ScriptedPresenter([
      (_) => CredentialsAnswer(username: 'sam', password: 'secret-pw'),
    ]);
    final (engine, _) = await engineFor(server.address, presenter);
    expect((await engine.run()).end, StepsEnd.invalid);
    expect(other.received, isEmpty);
    expect(server.calls('/sign-in/token'), isEmpty);
  });

  test('a refused code exchange stores and returns no token', () async {
    final server = await fake();
    server.challenge = (_) => (200, {'authorization_code': 'unknown-code'});
    final (engine, _) = await engineFor(server.address, ScriptedPresenter([]));
    final outcome = await engine.run();
    expect((outcome.end, outcome.tokens), (StepsEnd.invalid, null));
  });

  test('cancel while a request is in flight ends as cancelled', () async {
    final server = await fake();
    server.gateToken = Completer();
    server.challenge = (form) =>
        (200, {'authorization_code': server.issueCode(form)});
    final (engine, transport) = await engineFor(
      server.address,
      ScriptedPresenter([]),
    );
    final running = engine.run();
    while (server.calls('/sign-in/token').isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    engine.cancel();
    await transport.close();
    final outcome = await running;
    expect((outcome.end, outcome.tokens), (StepsEnd.cancelled, null));
    server.gateToken!.complete();
  });
}
