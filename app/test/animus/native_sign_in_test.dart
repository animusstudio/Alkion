import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alkion/animus/adapters/browser_port.dart';
import 'package:alkion/animus/adapters/native_sign_in.dart';
import 'package:alkion/animus/adapters/sign_in_presenter.dart';
import 'package:alkion/animus/adapters/sign_in_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'native_sign_in_support.dart';

/// Replays every qualification capture (fixtures/native_signin/README.md)
/// through the real port and HTTP client, plus mutations of those captures for the
/// replies the provider was never seen sending.
void main() {
  final servers = <ReplayServer>[];
  Future<NativeHarness> harness(
    List<CapturedExchange> script, {
    AnimusSignInPresenter? presenter,
    bool noPresenter = false,
    TestClocks? clocks,
    Duration tick = const Duration(milliseconds: 20),
    Duration requestTimeout = NativeAnimusSignIn.defaultRequestTimeout,
  }) async {
    final server = await ReplayServer.start(script);
    servers.add(server);
    return NativeHarness(
      server,
      presenter: presenter,
      noPresenter: noPresenter,
      wallClock: clocks?.wall,
      monotonicClock: clocks?.monotonic,
      tick: tick,
      requestTimeout: requestTimeout,
    );
  }

  tearDown(() async {
    for (final server in servers) {
      await server.close();
    }
    servers.clear();
  });

  Matcher throwsEnd<T>() => throwsA(isA<T>());

  void expectEnded(NativeHarness h) {
    expect(h.jars, hasLength(1));
    expect(h.jars.single.isEmpty, isTrue, reason: 'jar empty after ending');
    expect(h.port.authorizePending, isFalse);
  }

  group('capture replay', () {
    for (final name in ['happy', 'reforward']) {
      test('$name: 2 screens, 1 ceremony, the exact captured requests and '
          'the callback from the second authorize, never fetched', () async {
        final capture = loadCapture(name);
        final presenter = ScriptedPresenter([credentials(), code()]);
        final h = await harness(capture, presenter: presenter);
        final callback = await h.authorize(capture.first.url);
        expect(callback.toString(), capture.last.header('location'));
        expect(presenter.screens, ['credentials', 'code']);
        expect(presenter.ends, isEmpty);
        expect(h.server.received, hasLength(capture.length));
        for (var i = 0; i < capture.length; i++) {
          final sent = h.server.received[i];
          final expected = capture[i];
          expect(sent.method, expected.method, reason: '$i');
          expect(
            '$fixtureOrigin${sent.target}',
            expected.url,
            reason: 'request $i byte for byte',
          );
          final names = {
            for (final name in sent.headers.keys)
              if (const {
                'accept',
                'content-type',
                'cookie',
                'origin',
                'referer',
                'user-agent',
                'x-authentik-csrf',
              }.contains(name))
                name,
          };
          expect(names, {
            for (final name in expected.headerNames) name.toLowerCase(),
          }, reason: 'headers of request $i');
          expect(sent.headers.containsKey('accept-encoding'), isFalse);
          expect(sent.header('user-agent'), 'Alkion');
          expect(sent.header('origin'), fixtureOrigin);
          expect(sent.header('referer'), '$fixtureOrigin/');
          if (expected.bodyKeys.isEmpty) {
            expect(sent.body, isEmpty);
          } else {
            final body = jsonDecode(utf8.decode(sent.body)) as Map;
            expect(body.keys.toList()..sort(), expected.bodyKeys);
          }
        }
        expectEnded(h);
      });
    }

    test('the built executor URL equals the server Location byte for byte, '
        'and query is the same on every executor request', () async {
      final capture = loadCapture('happy');
      final h = await harness(
        capture,
        presenter: ScriptedPresenter([credentials(), code()]),
      );
      await h.authorize(capture.first.url);
      final executor = {
        for (final request in h.server.received.skip(1).take(6)) request.target,
      };
      expect(executor, hasLength(1));
      final built = executor.single;
      expect(built, startsWith('/api/v3/flows/executor/test-flow/?query='));
      // Every executor 302 in the capture points at exactly that URL.
      final redirects = [
        for (final exchange in capture)
          if (exchange.kind == 'executor' && exchange.status == 302)
            exchange.header('location'),
      ];
      expect(redirects, isNotEmpty);
      expect(redirects.toSet(), {built});
      // And it is quote_plus of the first Location's raw query.
      final location = capture.first.header('location')!;
      final query = location.substring(location.indexOf('?') + 1);
      expect(
        built,
        '/api/v3/flows/executor/test-flow/?query=${animusQuotePlus(query)}',
      );
    });

    test('the happy trace equals the harness native trace file', () async {
      final capture = loadCapture('happy');
      final h = await harness(
        capture,
        presenter: ScriptedPresenter([credentials(), code()]),
      );
      await h.authorize(capture.first.url);
      final file =
          jsonDecode(
                File(
                  'test/animus/fixtures/native_signin/happy.trace.json',
                ).readAsStringSync(),
              )
              as List;
      expect(jsonDecode(jsonEncode(h.traces)), file);
      // The trace holds structure only.
      final text = jsonEncode(h.traces);
      for (final secret in [testPassword, testCode, 'redacted', 'state-1']) {
        expect(text, isNot(contains(secret)));
      }
    });

    test('wrong password, then the right one: one ceremony', () async {
      final capture = loadCapture('wrong-password');
      final presenter = ScriptedPresenter([
        credentials(password: 'pw-wrong-first'),
        credentials(),
        code(),
      ]);
      final h = await harness(capture, presenter: presenter);
      final callback = await h.authorize(capture.first.url);
      expect(callback, isNotNull);
      expect(presenter.screens, [
        'credentials',
        'credentials:incorrect',
        'code',
      ]);
      expect(h.server.received, hasLength(capture.length));
      expectEnded(h);
    });

    test('wrong code, then the right one (throttled retry kept on the code '
        'screen): one ceremony', () async {
      final capture = loadCapture('wrong-code');
      final presenter = ScriptedPresenter([
        credentials(),
        code('000000'),
        code(),
      ]);
      final h = await harness(capture, presenter: presenter);
      expect(await h.authorize(capture.first.url), isNotNull);
      expect(presenter.screens, ['credentials', 'code', 'code:codeRejected']);
      expectEnded(h);
    });

    for (final name in [
      'notice-outside-group',
      'notice-over-300s',
      'no-device',
    ]) {
      test('$name ends refused with no code and nothing more sent', () async {
        final capture = loadCapture(name);
        final presenter = ScriptedPresenter([credentials(), code()]);
        final h = await harness(capture, presenter: presenter);
        await expectLater(
          h.authorize(capture.first.url),
          throwsEnd<AnimusSignInRefused>(),
        );
        expect(presenter.ends, [AnimusSignInEnd.refused]);
        expect(h.server.received, hasLength(capture.length));
        expectEnded(h);
      });
    }

    test('inactive reads as incorrect; Close then ends cancelled', () async {
      final capture = loadCapture('inactive');
      final presenter = ScriptedPresenter([credentials()]);
      final h = await harness(capture, presenter: presenter);
      expect(await h.authorize(capture.first.url), isNull);
      expect(presenter.screens, ['credentials', 'credentials:incorrect']);
      expect(presenter.ends, [AnimusSignInEnd.cancelled]);
      expect(h.server.received, hasLength(capture.length));
      expectEnded(h);
    });

    test('rollback: the first Prompt is unsupported, with no POST and no '
        'screen', () async {
      final capture = loadCapture('rollback-first-prompt');
      final presenter = ScriptedPresenter([credentials(), code()]);
      final h = await harness(capture, presenter: presenter);
      await expectLater(
        h.authorize(capture.first.url),
        throwsEnd<AnimusSignInUnsupported>(),
      );
      expect(presenter.steps, isEmpty);
      expect(presenter.ends, [AnimusSignInEnd.unsupported]);
      expect(h.server.received.where((r) => r.method == 'POST'), isEmpty);
      expect(h.server.received, hasLength(2));
      expectEnded(h);
    });
  });

  group('first authorize', () {
    late List<CapturedExchange> happy;
    late String location;
    setUp(() {
      happy = loadCapture('happy');
      location = happy.first.header('location')!;
    });

    Future<void> expectFirst(
      CapturedExchange first,
      Matcher outcome, {
      AnimusSignInEnd end = AnimusSignInEnd.unsupported,
    }) async {
      final presenter = ScriptedPresenter([credentials(), code()]);
      final h = await harness([first, ...happy.skip(1)], presenter: presenter);
      await expectLater(h.authorize(happy.first.url), outcome);
      expect(h.server.received, hasLength(1), reason: 'nothing more sent');
      expect(presenter.steps, isEmpty);
      expect(presenter.ends, [end]);
      expectEnded(h);
    }

    final unsupported = throwsEnd<AnimusSignInUnsupported>();
    final refused = throwsEnd<AnimusSignInRefused>();

    test('a 200 HTML login page, a 4xx and a 5xx are unsupported', () async {
      // Mutation: the captured first 302 turned into a page or an error status.
      for (final status in [200, 400, 404, 500, 503]) {
        await expectFirst(
          happy.first.copyWith(
            status: status,
            headers: [('content-type', 'text/html; charset=utf-8')],
          ),
          unsupported,
        );
      }
    });

    test('a 303 or a 302 without Location is unsupported', () async {
      // Mutation: the captured first 302 with another status.
      await expectFirst(happy.first.copyWith(status: 303), unsupported);
      await expectFirst(
        // Mutation: the captured first 302 without its Location.
        happy.first.copyWith(
          headers: [('content-type', 'text/html; charset=utf-8')],
        ),
        unsupported,
      );
    });

    test('origin, raw path and next are checked in order', () async {
      final query = location.substring(location.indexOf('?'));
      // Mutation: the captured first Location with one part changed per case.
      for (final bad in [
        'http://other.example.test/if/flow/test-flow/$query',
        'https://identity.example.test/if/flow/test-flow/$query',
        '//other.example.test/if/flow/test-flow/$query',
        '/if/flow/test%2Fflow/$query',
        '/if/flow/test-%66low/$query',
        '/if/flow\\test-flow/$query',
        '/if/flow/test-flow$query',
        '/if/flow/test-flow/x/$query',
        '/if/flow/../flow/test-flow/$query',
        'if/flow/test-flow/$query',
        '/if/flow/${'a' * 65}/$query',
        '/if/flow/test-flow/$query#fragment',
        '/if/flow/test-flow/',
        location.substring(0, location.indexOf('&next=')),
        '$location&next=%2Fother',
        '$location&flow_token=x',
        '$location&inspector=1',
        location.replaceFirst('state%3Dstate-1', 'state%3Dstate-2'),
      ]) {
        await expectFirst(happy.first.withLocation(bad), unsupported);
      }
    });

    test('the absolute form of the checked Location is accepted', () async {
      final presenter = ScriptedPresenter([credentials(), code()]);
      final h = await harness([
        // Mutation: the captured first Location in its absolute form.
        happy.first.withLocation('$fixtureOrigin$location'),
        ...happy.skip(1),
      ], presenter: presenter);
      expect(await h.authorize(happy.first.url), isNotNull);
    });

    test('a callback here (silent issuance or error) is refused', () async {
      // Mutation: the captured first 302 pointing at the callback.
      for (final callback in [
        '$fixtureRedirect?code=code-1&state=state-1',
        '$fixtureRedirect?error=access_denied&state=state-1',
      ]) {
        await expectFirst(
          happy.first.withLocation(callback),
          refused,
          end: AnimusSignInEnd.refused,
        );
      }
    });

    test('an authorization endpoint off the issuer origin is unsupported '
        'before any request', () async {
      final presenter = ScriptedPresenter([]);
      final h = await harness(happy, presenter: presenter);
      // Mutation: the captured authorize URL moved off the issuer origin.
      for (final url in [
        happy.first.url.replaceFirst(
          fixtureOrigin,
          'http://other.example.test',
        ),
        happy.first.url.replaceFirst('http://', 'https://'),
        happy.first.url.replaceFirst(
          fixtureOrigin,
          'http://identity.example.test:8443',
        ),
        '${happy.first.url}#fragment',
        happy.first.url.substring(0, happy.first.url.indexOf('?')),
      ]) {
        await expectLater(h.authorize(url), unsupported);
      }
      expect(h.server.received, isEmpty);
      expect(presenter.ends, everyElement(AnimusSignInEnd.unsupported));
    });

    test('with no presenter the port sends nothing', () async {
      final h = await harness(happy, noPresenter: true);
      expect(h.port.available, isFalse);
      await expectLater(h.authorize(happy.first.url), unsupported);
      expect(h.server.received, isEmpty);
    });
  });

  group('executor', () {
    late List<CapturedExchange> happy;
    setUp(() => happy = loadCapture('happy'));

    Future<(NativeHarness, ScriptedPresenter)> run(
      List<CapturedExchange> script,
      Matcher outcome, {
      List<Object>? answers,
    }) async {
      final presenter = ScriptedPresenter(answers ?? [credentials(), code()]);
      final h = await harness(script, presenter: presenter);
      await expectLater(h.authorize(happy.first.url), outcome);
      expectEnded(h);
      return (h, presenter);
    }

    final unsupported = throwsEnd<AnimusSignInUnsupported>();

    // Exchange 2 is the provider's 302 after the password answer.
    test('a 302 elsewhere (another slug or host) is unsupported', () async {
      final executor = happy[2].header('location')!;
      // Mutation: the captured executor 302 pointing elsewhere.
      for (final bad in [
        executor.replaceFirst('/test-flow/', '/other-flow/'),
        'http://other.example.test$executor',
        executor.replaceFirst('query=', 'query=x'),
        executor.substring(0, executor.indexOf('?')),
      ]) {
        final (h, presenter) = await run([
          ...happy.take(2),
          happy[2].withLocation(bad),
          ...happy.skip(3),
        ], unsupported);
        expect(h.server.received, hasLength(3));
        expect(presenter.ends, [AnimusSignInEnd.unsupported]);
      }
    });

    test(
      'an executor callback before the second authorize is refused',
      () async {
        final (h, _) = await run([
          ...happy.take(2),
          // Mutation: the captured executor 302 pointing at the callback.
          happy[2].withLocation('$fixtureRedirect?code=code-1&state=state-1'),
        ], throwsEnd<AnimusSignInRefused>());
        expect(h.server.received, hasLength(3));
      },
    );

    test('xak-flow-redirect: final false to the same URL is followed; any '
        'other target is unsupported', () async {
      final executor = happy[2].header('location')!;
      // Mutation: a captured reply turned into an xak-flow-redirect.
      CapturedExchange redirect(Object? to, Object? last) => happy[2].copyWith(
        status: 200,
        headers: [('content-type', 'application/json')],
        body: {
          'component': 'xak-flow-redirect',
          'to': to,
          'final_redirect': last,
        },
      );
      final presenter = ScriptedPresenter([credentials(), code()]);
      final followed = await harness([
        ...happy.take(2),
        redirect(executor, false),
        ...happy.skip(3),
      ], presenter: presenter);
      expect(await followed.authorize(happy.first.url), isNotNull);

      final finalTo = happy[6].body!['to'] as String;
      for (final (to, last) in [
        (executor, true),
        (finalTo, false),
        ('/application/o/authorize/?other=1', true),
        ('$fixtureOrigin$finalTo', true),
        (null, true),
      ]) {
        await run([
          ...happy.take(6),
          redirect(to, last),
          ...happy.skip(7),
        ], unsupported);
      }
    });

    test('too many hops between two user actions is unsupported', () async {
      final loop = [for (var i = 0; i < 20; i++) happy[2]];
      final (h, _) = await run([...happy.take(2), ...loop], unsupported);
      // Twelve requests after the password answer, then nothing.
      expect(h.server.received, hasLength(2 + NativeAnimusSignIn.requestBound));
    });

    test('HTML, unknown components and unsupported shapes are unsupported '
        'and send nothing more', () async {
      final identification = happy[1];
      final validate = happy[3];
      Map<String, dynamic> withField(
        CapturedExchange exchange,
        String key,
        Object? value,
      ) => {...exchange.body!, key: value};
      // Mutation: the captured identification reply with one field changed.
      for (final reply in [
        identification.copyWith(
          headers: [('content-type', 'text/html; charset=utf-8')],
          clearBody: true,
        ),
        identification.copyWith(status: 500),
        identification.copyWith(status: 403),
        identification.copyWith(
          body: withField(identification, 'component', 'ak-stage-consent'),
        ),
        identification.copyWith(
          body: withField(identification, 'flow_designation', 'enrollment'),
        ),
        identification.copyWith(
          body: withField(identification, 'password_fields', false),
        ),
        identification.copyWith(
          body: withField(identification, 'user_fields', ['email']),
        ),
        identification.copyWith(
          body: withField(identification, 'captcha_stage', {'redacted': 1}),
        ),
        identification.copyWith(
          body: withField(identification, 'passkey_challenge', {'x': 1}),
        ),
        identification.copyWith(
          body: withField(identification, 'sources', [{}]),
        ),
        identification.copyWith(
          body: withField(identification, 'response_errors', {'x': []}),
        ),
      ]) {
        final (h, presenter) = await run([happy.first, reply], unsupported);
        expect(h.server.received, hasLength(2));
        expect(presenter.steps, isEmpty);
      }
      final device = (validate.body!['device_challenges'] as List).single;
      // Mutation: the captured validation challenge with one field changed.
      for (final body in [
        withField(validate, 'device_challenges', []),
        withField(validate, 'device_challenges', [device, device]),
        withField(validate, 'device_challenges', [
          {...device as Map, 'device_class': 'webauthn'},
        ]),
        withField(validate, 'configuration_stages', [{}]),
      ]) {
        final (h, presenter) = await run([
          ...happy.take(3),
          happy[3].copyWith(
            status: 200,
            headers: [('content-type', 'application/json')],
            body: body,
          ),
        ], unsupported);
        expect(presenter.screens, ['credentials']);
        expect(
          h.server.received.where((r) => r.method == 'POST'),
          hasLength(1),
        );
      }
    });

    test('a flow error or a denial anywhere is refused', () async {
      // Mutation: the captured identification reply as a denial or flow error.
      for (final component in [
        'ak-stage-flow-error',
        'ak-stage-access-denied',
      ]) {
        await run([
          happy.first,
          happy[1].copyWith(body: {'component': component}),
        ], throwsEnd<AnimusSignInRefused>());
      }
    });

    test('chunked replies of unknown length are read in full', () async {
      final presenter = ScriptedPresenter([credentials(), code()]);
      final h = await harness(happy, presenter: presenter);
      h.server.chunked.addAll(List.generate(happy.length, (i) => i));
      expect(await h.authorize(happy.first.url), isNotNull);
    });

    test('a chunked reply over 1 MiB is unsupported', () async {
      final presenter = ScriptedPresenter([credentials(), code()]);
      // Mutation: the captured identification challenge padded past 1 MiB,
      // sent chunked so no Content-Length declares it.
      final h = await harness([
        happy.first,
        happy[1].copyWith(
          body: {...happy[1].body!, 'pad': 'x' * (1024 * 1024)},
        ),
      ], presenter: presenter);
      h.server.chunked.add(1);
      await expectLater(
        h.authorize(happy.first.url),
        throwsEnd<AnimusSignInUnsupported>(),
      );
      expect(presenter.steps, isEmpty);
      expect(presenter.ends, [AnimusSignInEnd.unsupported]);
      expectEnded(h);
    });

    test('a reply over 1 MiB is unsupported', () async {
      // Mutation: the captured identification challenge padded past 1 MiB,
      // with its Content-Length.
      await run([
        happy.first,
        happy[1].copyWith(
          body: {...happy[1].body!, 'pad': 'x' * (1024 * 1024)},
        ),
      ], unsupported);
    });
  });

  group('second authorize', () {
    late List<CapturedExchange> happy;
    setUp(() => happy = loadCapture('happy'));
    final refused = throwsEnd<AnimusSignInRefused>();

    Future<void> second(CapturedExchange reply) async {
      final presenter = ScriptedPresenter([credentials(), code()]);
      final h = await harness([...happy.take(7), reply], presenter: presenter);
      await expectLater(h.authorize(happy.first.url), refused);
      expect(presenter.ends, [AnimusSignInEnd.refused]);
      expect(h.server.received, hasLength(8), reason: 'callback never fetched');
      expectEnded(h);
    }

    test('HTML, a 4xx or a 5xx is refused', () async {
      // Mutation: the captured second authorize as a page or an error status.
      for (final status in [200, 400, 500]) {
        await second(
          happy[7].copyWith(
            status: status,
            headers: [('content-type', 'text/html; charset=utf-8')],
          ),
        );
      }
    });

    test(
      'an error, wrong-path, code-less or other Location is refused',
      () async {
        // Mutation: the captured callback Location with one part changed.
        for (final location in [
          '$fixtureRedirect?error=access_denied&state=state-1',
          '$fixtureRedirect?code=code-1&error=x&state=state-1',
          '$fixtureRedirect?state=state-1',
          'dev.animusstudio.alkion.dev:/other?code=code-1&state=state-1',
          '$fixtureRedirect#code=code-1&state=state-1',
          '/if/flow/test-flow/?next=x',
        ]) {
          await second(happy[7].withLocation(location));
        }
      },
    );
  });

  group('cookies', () {
    final http = Uri.parse('$fixtureOrigin/api/v3/flows/executor/x/?query=a');
    final https = Uri.parse(
      'https://identity.example.test/api/v3/flows/executor/x/?query=a',
    );
    // Every header below is a captured Set-Cookie shape; deletion and Secure
    // are the same shapes with one attribute changed.
    late List<String> captured;
    setUp(() {
      captured = [
        for (final exchange in loadCapture('happy'))
          for (final (name, value) in exchange.headers)
            if (name == 'set-cookie') value,
      ];
    });

    test('each Set-Cookie is parsed on its own, Expires commas included, and '
        'the CSRF header follows the cookie', () async {
      final capture = loadCapture('happy');
      final h = await harness(
        capture,
        presenter: ScriptedPresenter([credentials(), code()]),
      );
      await h.authorize(capture.first.url);
      // The User Login GET (request 5) set three cookies in one reply.
      expect(
        capture[5].headers.where((h) => h.$1 == 'set-cookie'),
        hasLength(3),
      );
      final next = h.server.received[6];
      expect(next.header('cookie')!.split('; '), hasLength(3));
      expect(next.header('x-authentik-csrf'), 'redacted');
      for (final request in h.server.received.take(6)) {
        expect(request.headers.containsKey('x-authentik-csrf'), isFalse);
      }
      expect(h.server.received.first.headers.containsKey('cookie'), isFalse);
    });

    test('deletion by Max-Age or a past Expires', () {
      final jar = NativeAnimusCookieJar(origin: Uri.parse(fixtureOrigin));
      final later = captured.firstWhere(
        (c) => c.startsWith('cookie-1=') && c.contains('Max-Age'),
      );
      jar.receive([captured.first], requestUri: http);
      expect(jar.length, 1);
      jar.receive([
        // Mutation: a captured Set-Cookie with Max-Age=0.
        later.replaceFirst('Max-Age=1799', 'Max-Age=0'),
      ], requestUri: http);
      expect(jar.isEmpty, isTrue);
      jar.receive([captured.first], requestUri: http);
      jar.receive([
        // Mutation: a captured Set-Cookie with a past Expires.
        captured.first.replaceFirst(
          '; HttpOnly',
          '; expires=Thu, 01 Jan 1970 00:00:00 GMT; HttpOnly',
        ),
      ], requestUri: http);
      expect(jar.isEmpty, isTrue);
    });

    test('Secure cookies only over HTTPS, in and out', () {
      final secure = '${captured.first}; Secure';
      final plain = NativeAnimusCookieJar(origin: Uri.parse(fixtureOrigin));
      plain.receive([secure], requestUri: http);
      expect(plain.isEmpty, isTrue);
      final tls = NativeAnimusCookieJar(
        origin: Uri.parse('https://identity.example.test'),
      );
      tls.receive([secure], requestUri: https);
      expect(tls.header(https), 'cookie-1=redacted');
      expect(tls.header(http), isNull);
    });

    test('origin binding: another host, port or Domain gets nothing', () {
      final jar = NativeAnimusCookieJar(origin: Uri.parse(fixtureOrigin));
      jar.receive([
        captured.first,
      ], requestUri: Uri.parse('http://other.example.test/'));
      jar.receive([
        captured.first,
      ], requestUri: Uri.parse('http://identity.example.test:81/'));
      jar.receive(['${captured.first}; Domain=example.test'], requestUri: http);
      expect(jar.isEmpty, isTrue);
      jar.receive([
        '${captured.first}; Domain=.identity.example.test',
      ], requestUri: http);
      expect(jar.length, 1);
      expect(jar.header(Uri.parse('http://other.example.test/')), isNull);
      expect(jar.header(http), 'cookie-1=redacted');
    });

    test('bounds: 16 cookies of at most 4 KiB, malformed ones dropped', () {
      final jar = NativeAnimusCookieJar(origin: Uri.parse(fixtureOrigin));
      jar.receive([
        for (var i = 0; i < 20; i++)
          // Mutation: a captured Set-Cookie renamed 20 times.
          captured.first.replaceFirst('cookie-1', 'c$i'),
      ], requestUri: http);
      expect(jar.length, NativeAnimusCookieJar.maxCookies);
      jar.clear();
      jar.receive([
        // Mutation: a captured Set-Cookie made too large, then malformed ones.
        captured.first.replaceFirst('redacted', 'x' * 4096),
        '=nameless; Path=/',
        'novalue',
        'bad name=1; Path=/',
        'c=a b; Path=/',
        'c=a"b; Path=/',
      ], requestUri: http);
      expect(jar.isEmpty, isTrue);
    });

    test('Path scopes the Cookie header', () {
      final jar = NativeAnimusCookieJar(origin: Uri.parse(fixtureOrigin));
      jar.receive([
        captured.first,
        captured.first
            // Mutation: a captured Set-Cookie renamed and scoped to /api.
            .replaceFirst('cookie-1', 'scoped')
            .replaceFirst('Path=/', 'Path=/api'),
      ], requestUri: http);
      expect(jar.header(http), 'scoped=redacted; cookie-1=redacted');
      expect(
        jar.header(Uri.parse('$fixtureOrigin/application/o/authorize/')),
        'cookie-1=redacted',
      );
      expect(jar.header(Uri.parse('$fixtureOrigin/apix')), 'cookie-1=redacted');
    });
  });

  group('secrets', () {
    test(
      'no password, code, cookie or callback in prints, logs, traces, '
      'exceptions or answer text; the body is zeroed after its reply',
      () async {
        // The captured cookies with a distinctive value instead of `redacted`.
        const cookieValue = 'cookie-value-never-printed';
        final capture = [
          for (final exchange in loadCapture('happy'))
            exchange.rewrite(
              (text) => text.replaceAll('=redacted;', '=$cookieValue;'),
            ),
        ];
        final printed = <String>[];
        final logged = <String>[];
        final subscription = Logger.root.onRecord.listen(
          (record) => logged.add('${record.message} ${record.error}'),
        );
        final answers = [credentials(), code()];
        final answerText = answers.map((a) => a.toString()).join(' ');
        final presenter = ScriptedPresenter(answers);
        late NativeHarness h;
        Uri? callback;
        await runZoned(
          () async {
            h = await harness(capture, presenter: presenter);
            callback = await h.authorize(capture.first.url);
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => printed.add(line),
          ),
        );
        await subscription.cancel();
        expect(callback, isNotNull);
        // The values really reached the provider...
        final posts = h.server.received.where((r) => r.method == 'POST');
        expect(utf8.decode(posts.first.body), contains(testPassword));
        expect(utf8.decode(posts.last.body), contains(testCode));
        // ...and nowhere else.
        final everything = [
          ...printed,
          ...logged,
          jsonEncode(h.traces),
          answerText,
          presenter.steps.join(' '),
          h.jars.single.toString(),
          const AnimusSignInRefused().toString(),
          const AnimusSignInUnsupported().toString(),
          const AnimusSignInUnavailable().toString(),
          const AnimusBrowserTimedOut().toString(),
        ].join('\n');
        expect(h.server.received.last.header('cookie'), contains(cookieValue));
        for (final secret in [testPassword, testCode, cookieValue, 'code-1']) {
          expect(everything, isNot(contains(secret)));
        }
        expect(h.bodies, hasLength(2));
        for (final body in h.bodies) {
          expect(body, everyElement(0), reason: 'body zeroed after its reply');
        }
        // Answers carry their values once.
        expect(
          () => (answers.first as AnimusSignInCredentials).take(),
          throwsStateError,
        );
        expect(
          () => (answers.last as AnimusSignInCode).take(),
          throwsStateError,
        );
      },
    );

    test('JSON bodies escape any typed character', () async {
      final capture = loadCapture('happy');
      const tricky = 'p"w\\\n\u0001é😀';
      final h = await harness(
        capture,
        presenter: ScriptedPresenter([credentials(password: tricky), code()]),
      );
      await h.authorize(capture.first.url);
      final body = jsonDecode(utf8.decode(h.server.received[2].body)) as Map;
      expect(body['password'], tricky);
      expect(body['uid_field'], testUser);
      expect(body['component'], 'ak-stage-identification');
    });
  });

  group('time and cancellation', () {
    test(
      'a submit with less than 5 s left is timed out and sends nothing',
      () async {
        final capture = loadCapture('happy');
        final clocks = TestClocks();
        final presenter = ScriptedPresenter([
          credentials(),
          (AnimusSignInStep step) {
            clocks.advance(const Duration(seconds: 296));
            return code();
          },
        ]);
        final h = await harness(
          capture,
          presenter: presenter,
          clocks: clocks,
          tick: const Duration(hours: 1),
        );
        await expectLater(
          h.authorize(capture.first.url),
          throwsEnd<AnimusBrowserTimedOut>(),
        );
        expect(presenter.ends, [AnimusSignInEnd.timedOut]);
        expect(
          h.server.received.where((r) => r.method == 'POST'),
          hasLength(1),
        );
        expectEnded(h);
      },
    );

    test('a resume after the window (wall clock only) is timed out at once, '
        'and the countdown end is reported with each step', () async {
      final capture = loadCapture('happy');
      final clocks = TestClocks();
      final presenter = ScriptedPresenter([credentials(), code()])
        ..gate = Completer<void>();
      final h = await harness(capture, presenter: presenter, clocks: clocks);
      final outcome = expectLater(
        h.authorize(capture.first.url),
        throwsEnd<AnimusBrowserTimedOut>(),
      );
      await presenter.asked(0);
      expect(
        presenter.steps.single.windowEndsAt,
        clocks.now.add(AnimusSignInWindow.maxLength),
      );
      expect(h.port.windowElapsed, isFalse);
      // Suspended: the monotonic clock stood still.
      clocks.advance(const Duration(seconds: 301), monotonicToo: false);
      expect(h.port.windowElapsed, isTrue);
      await outcome;
      presenter.gate!.complete();
      expect(presenter.ends, [AnimusSignInEnd.timedOut]);
      expect(h.server.received, hasLength(2));
      expectEnded(h);
    });

    test('back on a screen within 5 s of the end is timed out', () async {
      final capture = loadCapture('happy');
      final clocks = TestClocks();
      final presenter = ScriptedPresenter([credentials(), code()])
        ..gate = Completer<void>();
      final h = await harness(capture, presenter: presenter, clocks: clocks);
      final outcome = expectLater(
        h.authorize(capture.first.url),
        throwsEnd<AnimusBrowserTimedOut>(),
      );
      await presenter.asked(0);
      clocks.advance(const Duration(seconds: 296));
      await outcome;
      presenter.gate!.complete();
      expectEnded(h);
    });

    test(
      'Back during a request aborts it: null, cancelled, jar empty',
      () async {
        final capture = loadCapture('happy');
        final presenter = ScriptedPresenter([credentials(), code()]);
        final h = await harness(capture, presenter: presenter);
        h.server
          ..holdIndex = 4
          ..hold = Completer<void>();
        final pending = h.authorize(capture.first.url);
        await h.server.arrived(4);
        expect(h.jars.single.isEmpty, isFalse);
        presenter.abort!();
        expect(await pending, isNull);
        expect(presenter.ends, [AnimusSignInEnd.cancelled]);
        h.server.hold!.complete();
        expect(h.server.received, hasLength(5));
        expectEnded(h);
      },
    );

    test(
      'an external cancel during a screen ignores the late answer',
      () async {
        final capture = loadCapture('happy');
        final presenter = ScriptedPresenter([credentials(), code()])
          ..gate = Completer<void>();
        final h = await harness(capture, presenter: presenter);
        final pending = h.authorize(capture.first.url);
        await presenter.asked(0);
        await h.port.cancel();
        expect(presenter.ends, [AnimusSignInEnd.cancelled]);
        presenter.gate!.complete();
        expect(await pending, isNull);
        expect(h.server.received, hasLength(2));
        expect(presenter.ends, [AnimusSignInEnd.cancelled]);
        expectEnded(h);
      },
    );

    test('an unreachable server is unavailable', () async {
      final capture = loadCapture('happy');
      final presenter = ScriptedPresenter([credentials(), code()]);
      final h = await harness(capture, presenter: presenter);
      h.server.dropIndex = 2;
      await expectLater(
        h.authorize(capture.first.url),
        throwsEnd<AnimusSignInUnavailable>(),
      );
      expect(presenter.ends, [AnimusSignInEnd.unavailable]);
      expectEnded(h);
    });

    test('close ends the ceremony and refuses new ones', () async {
      final capture = loadCapture('happy');
      final presenter = ScriptedPresenter([credentials(), code()])
        ..gate = Completer<void>();
      final h = await harness(capture, presenter: presenter);
      final pending = h.authorize(capture.first.url);
      await presenter.asked(0);
      await h.port.close();
      expect(await pending, isNull);
      expect(await h.authorize(capture.first.url), isNull);
      expect(h.server.received, hasLength(2));
      presenter.gate!.complete();
    });

    test('a callback that arrives after the window is timed out, never '
        'returned', () async {
      final capture = loadCapture('happy');
      final clocks = TestClocks();
      final presenter = ScriptedPresenter([credentials(), code()]);
      final h = await harness(
        capture,
        presenter: presenter,
        clocks: clocks,
        // Only the late reply may notice: the port's own tick never runs.
        tick: const Duration(hours: 1),
      );
      h.server
        ..holdIndex = 7
        ..hold = Completer<void>();
      final outcome = expectLater(
        h.authorize(capture.first.url),
        throwsEnd<AnimusBrowserTimedOut>(),
      );
      await h.server.arrived(7);
      clocks.advance(const Duration(seconds: 400));
      h.server.hold!.complete();
      await outcome;
      expect(presenter.ends, [AnimusSignInEnd.timedOut]);
      expect(h.server.received, hasLength(8));
      expectEnded(h);
    });

    test('a reply held past the request timeout is unavailable', () async {
      final capture = loadCapture('happy');
      final presenter = ScriptedPresenter([credentials(), code()]);
      final h = await harness(
        capture,
        presenter: presenter,
        requestTimeout: const Duration(seconds: 1),
      );
      h.server
        ..holdIndex = 2
        ..hold = Completer<void>();
      await expectLater(
        h.authorize(capture.first.url),
        throwsEnd<AnimusSignInUnavailable>(),
      );
      expect(presenter.ends, [AnimusSignInEnd.unavailable]);
      h.server.hold!.complete();
      expect(h.server.received, hasLength(3));
      expectEnded(h);
    });

    test('the native client never uses an environment proxy', () async {
      const proxy = 'proxy.example.test';
      await HttpOverrides.runZoned(() async {
        final capture = loadCapture('happy');
        final h = await harness(
          capture,
          presenter: ScriptedPresenter([credentials(), code()]),
        );
        // Control, on its own server: a default client in this zone is sent
        // to the proxy, so the override is in force.
        final controlServer = await ReplayServer.start(capture);
        servers.add(controlServer);
        final control = controlServer.client();
        try {
          final request = await control.openUrl(
            'GET',
            Uri.parse(capture.first.url),
          );
          await (await request.close()).drain<void>();
        } finally {
          control.close(force: true);
        }
        expect(controlServer.proxyHosts, [proxy]);

        expect(await h.authorize(capture.first.url), isNotNull);
        expect(h.server.proxyHosts, isNotEmpty);
        expect(h.server.proxyHosts, everyElement(isNull));
      }, findProxyFromEnvironment: (uri, environment) => 'PROXY $proxy:3128');
    });

    test('the dual-clock window takes the earlier end', () {
      final clocks = TestClocks();
      final window = AnimusSignInWindow.start(
        length: const Duration(seconds: 300),
        wallClock: clocks.wall,
        monotonicClock: clocks.monotonic,
      );
      clocks.advance(const Duration(seconds: 100), monotonicToo: false);
      expect(window.left, const Duration(seconds: 200));
      clocks.monotonicNow += const Duration(seconds: 150);
      expect(window.left, const Duration(seconds: 150));
      clocks.monotonicNow += const Duration(seconds: 160);
      expect(window.left, const Duration(seconds: -10));
      expect(window.elapsed, isTrue);
    });
  });

  test('the executor query encoder is quote_plus', () {
    // Expected values are Python 3 `urllib.parse.quote_plus` output.
    expect(animusQuotePlus(''), '');
    expect(animusQuotePlus('a b+c/~é'), 'a+b%2Bc%2F~%C3%A9');
    expect(animusQuotePlus('A-Z_a.z~09'), 'A-Z_a.z~09');
    expect(
      animusQuotePlus('k=v&n=%2F:?#[]@!\$\'()*,;'),
      'k%3Dv%26n%3D%252F%3A%3F%23%5B%5D%40%21%24%27%28%29%2A%2C%3B',
    );
  });
}
