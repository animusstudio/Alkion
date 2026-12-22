import 'dart:async';

import 'package:alkion/sync/signin/browser_port.dart';
import 'package:alkion/sync/signin/composite_browser.dart';
import 'package:alkion/sync/signin/sign_in_presenter.dart';
import 'package:flutter_test/flutter_test.dart';

import 'native_sign_in_support.dart';

/// The composite port the sync sign-in builds: a native call goes to the
/// in-app ceremony when a presenter is registered, everything else to the
/// system browser, and the outer bound, cancel and close reach whichever port
/// is active (ported from the retired connection's auth test).
void main() {
  final servers = <ReplayServer>[];
  tearDown(() async {
    for (final server in servers) {
      await server.close();
    }
    servers.clear();
  });

  final authorizationUri = Uri.parse(
    '$fixtureOrigin/application/o/authorize/?a=1',
  );
  final redirect = Uri.parse(fixtureRedirect);

  Future<
    ({
      CompositeAnimusBrowser composite,
      _RecordingPort browser,
      NativeHarness native,
      CapturedExchange first,
    })
  >
  build({AnimusSignInPresenter? presenter, TestClocks? clocks}) async {
    final capture = loadCapture('happy');
    final server = await ReplayServer.start(capture);
    servers.add(server);
    final native = NativeHarness(
      server,
      presenter: presenter,
      noPresenter: presenter == null,
      wallClock: clocks?.wall,
      monotonicClock: clocks?.monotonic,
      tick: const Duration(hours: 1),
    );
    final browser = _RecordingPort();
    return (
      composite: CompositeAnimusBrowser(browser: browser, native: native.port),
      browser: browser,
      native: native,
      first: capture.first,
    );
  }

  group('routing', () {
    test('a native call with a presenter runs the in-app ceremony and never '
        'touches the browser', () async {
      final presenter = ScriptedPresenter([credentials(), code()]);
      final run = await build(presenter: presenter);
      final callback = await run.composite.authorize(
        authorizationUri: Uri.parse(run.first.url),
        redirectUri: redirect,
        native: true,
      );
      expect(callback, isNotNull);
      expect(presenter.screens, ['credentials', 'code']);
      expect(run.browser.calls, isEmpty);
      expect(run.composite.authorizePending, isFalse);
    });

    test(
      'a native call without a presenter falls back to the browser',
      () async {
        final run = await build();
        final held = run.composite.authorize(
          authorizationUri: authorizationUri,
          redirectUri: redirect,
          native: true,
        );
        expect(run.browser.calls, [authorizationUri]);
        expect(run.native.server.received, isEmpty);
        run.browser.pending.single.complete(null);
        expect(await held, isNull);
      },
    );

    test(
      'a call that is not native uses the browser even with a presenter',
      () async {
        final presenter = ScriptedPresenter([]);
        final run = await build(presenter: presenter);
        final held = run.composite.authorize(
          authorizationUri: authorizationUri,
          redirectUri: redirect,
        );
        expect(run.browser.calls, [authorizationUri]);
        expect(presenter.steps, isEmpty);
        expect(run.native.server.received, isEmpty);
        run.browser.pending.single.complete(null);
        expect(await held, isNull);
      },
    );
  });

  test('a late-unwinding earlier call never clears the active port of a '
      'newer call', () async {
    final run = await build();
    final first = run.composite.authorize(
      authorizationUri: authorizationUri,
      redirectUri: redirect,
    );
    final second = run.composite.authorize(
      authorizationUri: authorizationUri,
      redirectUri: redirect,
    );
    expect(run.browser.pending, hasLength(2));
    run.browser.pending.first.complete(null);
    expect(await first, isNull);
    expect(run.composite.authorizePending, isTrue, reason: 'second still runs');
    run.browser.elapsed = true;
    expect(run.composite.windowElapsed, isTrue);
    run.browser.pending.last.complete(null);
    expect(await second, isNull);
    expect(run.composite.authorizePending, isFalse);
  });

  group('the outer bound and cancel reach a native call', () {
    test('pending and the window follow the active native port', () async {
      final clocks = TestClocks();
      final presenter = ScriptedPresenter([credentials(), code()])
        ..gate = Completer<void>();
      final run = await build(presenter: presenter, clocks: clocks);
      expect(run.composite.authorizePending, isFalse);
      final pending = run.composite.authorize(
        authorizationUri: Uri.parse(run.first.url),
        redirectUri: redirect,
        native: true,
      );
      await presenter.asked(0);
      expect(run.composite.authorizePending, isTrue);
      expect(run.composite.windowElapsed, isFalse);
      // The caller's outer bound reads this once the window has run out.
      clocks.advance(const Duration(seconds: 301), monotonicToo: false);
      expect(run.composite.windowElapsed, isTrue);
      await run.composite.cancel();
      await expectLater(pending, completion(isNull));
      expect(run.composite.authorizePending, isFalse);
      expect(run.native.jars.single.isEmpty, isTrue);
      presenter.gate!.complete();
    });

    for (final (label, action)
        in <(String, Future<void> Function(CompositeAnimusBrowser))>[
          ('cancel', (c) => c.cancel()),
          ('close', (c) => c.close()),
        ]) {
      test(
        '$label during a native request cancels it and drops the jar',
        () async {
          final presenter = ScriptedPresenter([credentials(), code()]);
          final run = await build(presenter: presenter);
          run.native.server
            ..holdIndex = 2
            ..hold = Completer<void>();
          final pending = run.composite.authorize(
            authorizationUri: Uri.parse(run.first.url),
            redirectUri: redirect,
            native: true,
          );
          final settled = expectLater(pending, completion(isNull));
          await run.native.server.arrived(2);
          await action(run.composite);
          await settled;
          expect(presenter.ends, [AnimusSignInEnd.cancelled]);
          expect(run.native.jars.single.isEmpty, isTrue);
          expect(run.native.port.authorizePending, isFalse);
          expect(run.composite.authorizePending, isFalse);
          run.native.server.hold!.complete();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(run.native.server.received, hasLength(3));
        },
      );
    }
  });
}

/// A browser port whose calls stay open until a test completes them.
final class _RecordingPort implements AnimusBrowserPort {
  final pending = <Completer<Uri?>>[];
  final calls = <Uri>[];
  bool elapsed = false;

  @override
  Future<Uri?> authorize({
    required Uri authorizationUri,
    required Uri redirectUri,
    bool native = false,
  }) {
    calls.add(authorizationUri);
    final call = Completer<Uri?>();
    pending.add(call);
    return call.future;
  }

  @override
  bool get authorizePending => pending.any((call) => !call.isCompleted);

  @override
  bool get windowElapsed => authorizePending && elapsed;

  @override
  Future<void> cancel() async {}

  @override
  Future<void> close() async {}
}
