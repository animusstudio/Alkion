import 'dart:async';

import 'package:alkion/animus/adapters/auth.dart';
import 'package:alkion/animus/connection.dart';
import 'package:alkion/animus/contracts.dart';
import 'package:alkion/animus/ports.dart';
import 'package:alkion/animus/probe.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/ui/animus_connection_panel.dart';
import 'package:alkion/ui/profile_rows.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:alkion/ui/training_preferences_sheet.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/layout_expect.dart';
import '../support/screen_harness.dart';
import 'support.dart';

/// Opens Details and lets its fold settle.
Future<void> _openDetails(WidgetTester tester) async {
  final toggle = find.byKey(const Key('animus-details'));
  await tester.ensureVisible(toggle);
  await tester.tap(toggle);
  await tester.pumpAndSettle();
}

void main() {
  Widget panel(
    AnimusConnectionController? connection, {
    String locale = 'en',
    Brightness brightness = Brightness.dark,
  }) => ChangeNotifierProvider<AnimusConnectionController?>.value(
    value: connection,
    child: MaterialApp(
      theme: buildTheme(brightness, accents[0]),
      locale: Locale(locale),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const Scaffold(
        body: SingleChildScrollView(child: AnimusConnectionPanel()),
      ),
    ),
  );

  testWidgets('absent and disabled connection leave local Profile unchanged', (
    tester,
  ) async {
    final harness = ScreenHarness();
    addTearDown(harness.close);
    await harness.open(tester);
    await tester.pumpWidget(harness.wrap(ProfileScreen(onClose: () {})));
    await settleReal(tester);
    expect(find.byKey(const Key('animus-connection-panel')), findsNothing);
    await scrollIntoView(
      tester,
      find.byType(ProfileScreen),
      find.byKey(const Key('profile-data-actions')),
    );
    expect(find.byKey(const Key('profile-data-actions')), findsOneWidget);
    await harness.unmount(tester);
    final disabled = AnimusConnectionController();
    await tester.pumpWidget(panel(disabled));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('animus-connection-panel')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    disabled.dispose();
  });

  testWidgets(
    'Profile keeps training preferences and optional connection usable together',
    (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      await harness.open(tester);
      final auth = _Auth(), probe = _Probe();
      final connection = AnimusConnectionController(
        config: syntheticAnimusConfig(),
        auth: auth,
        probe: probe,
      );
      addTearDown(connection.dispose);
      await tester.pumpWidget(
        harness.wrap(
          ProfileScreen(onClose: () {}),
          extra: [
            ChangeNotifierProvider<AnimusConnectionController?>.value(
              value: connection,
            ),
          ],
        ),
      );
      await settleReal(tester);
      final host = find.byType(ProfileScreen);
      await scrollIntoView(tester, host, find.text('Training preferences'));
      await tester.tap(find.text('Training preferences').last);
      await settleReal(tester);
      expect(find.byType(TrainingPreferencesSheet), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('training-rep-entry-range')));
      await settleReal(tester);
      expect(harness.settings.repEntry, RepEntry.range);
      await tester.binding.handlePopRoute();
      await settleReal(tester);
      expect(find.byType(TrainingPreferencesSheet), findsNothing);
      await scrollIntoView(tester, host, find.text('Connect to Animus'));
      expect(find.byKey(const Key('animus-connection-panel')), findsOneWidget);
      expect(find.text('Connect to Animus'), findsOneWidget);
      expect(auth.calls, 0);
      expect(probe.calls, 0);
      await harness.unmount(tester);
    },
  );

  testWidgets(
    'account and space must be confirmed before retain or API read; disconnect is local',
    (tester) async {
      final auth = _Auth(), probe = _Probe();
      final controller = AnimusConnectionController(
        config: syntheticAnimusConfig(),
        auth: auth,
        probe: probe,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(panel(controller));
      await tester.pumpAndSettle();
      expect(auth.calls, 0);
      expect(probe.calls, 0);
      await tester.tap(find.text('Connect to Animus'));
      await tester.pumpAndSettle();
      expect(
        find.text('Signed in. Confirm the account and data space.'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'https://identity.example.test/application/o/alkion/',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('synthetic-subject'), findsOneWidget);
      expect(find.text(syntheticAnimusConfig().dataSpaceId), findsOneWidget);
      expect(auth.retains, 0);
      expect(probe.calls, 0);
      await tester.tap(find.text('Confirm account and space'));
      await tester.pumpAndSettle();
      expect(auth.retains, 1);
      expect(probe.calls, 1);
      // One status row on the front; the check's result is under Details.
      expect(
        find.text('Connected as Synthetic workout account'),
        findsOneWidget,
      );
      expect(find.text('Workout read access verified.'), findsNothing);
      await _openDetails(tester);
      expect(find.text('Workout read access verified.'), findsOneWidget);
      expect(
        find.textContaining(
          'Sending is manual; local workouts and backups remain available.',
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Disconnect'));
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'Local workouts, drafts, pending changes and backups are kept.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Disconnect').last);
      await tester.pumpAndSettle();
      expect(controller.state, AnimusConnectionState.disconnected);
      expect(probe.calls, 1);
      expect(find.byKey(const Key('animus-account-identity')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('cancel pending sign-in does not show verified access', (
    tester,
  ) async {
    final auth = _Auth()..pending = Completer<AnimusAuthSession?>();
    final controller = AnimusConnectionController(
      config: syntheticAnimusConfig(),
      auth: auth,
      probe: _Probe(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(panel(controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect to Animus'));
    await tester.pump();
    // The in-app sign-in is registered with the panel: no browser wording.
    expect(find.text('Signing in…'), findsOneWidget);
    expect(find.text('Opening sign-in in your browser…'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    auth.pending!.complete(_session());
    await tester.pumpAndSettle();
    expect(controller.state, AnimusConnectionState.cancelled);
    expect(auth.retains, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a timed-out sign-in reads differently from a cancel', (
    tester,
  ) async {
    final controller = AnimusConnectionController(
      config: syntheticAnimusConfig(),
      auth: _Auth()
        ..failure = const AnimusAuthFailure(AnimusAuthFailureKind.timedOut),
      probe: _Probe(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(panel(controller));
    await tester.tap(find.text('Connect to Animus'));
    await tester.pumpAndSettle();
    // The in-app end screen says it first; Close returns to Profile.
    expect(
      find.text('Sign-in timed out before it was finished. Try again.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('animus-sign-in-try-again')), findsOneWidget);
    await tester.tap(find.byKey(const Key('animus-sign-in-close')));
    await tester.pumpAndSettle();
    expect(
      find.text('Sign-in timed out before it was finished. Try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('cancelled'), findsNothing);
    expect(find.text('Connect to Animus'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Disconnect says when the server sign-out is unconfirmed', (
    tester,
  ) async {
    final auth = _Auth()..revoked = false;
    final controller = AnimusConnectionController(
      config: syntheticAnimusConfig(),
      auth: auth,
      probe: _Probe(),
    );
    addTearDown(controller.dispose);
    await controller.connect();
    await controller.confirm();
    await tester.pumpWidget(panel(controller));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Disconnect'));
    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect').last);
    await tester.pumpAndSettle();
    expect(auth.signOuts, 1);
    expect(
      find.text(
        'Disconnected on this device. The server sign-out could not be confirmed.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('animus-account-identity')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the section is a label, text and full-width hairline action '
      'rows, with no box', (tester) async {
    setPhone(tester, width: 412);
    final controller = AnimusConnectionController(
      config: syntheticAnimusConfig(),
      auth: _Auth(),
      probe: _Probe(),
    );
    addTearDown(controller.dispose);
    await controller.connect();
    await controller.confirm();
    await tester.pumpWidget(panel(controller));
    await tester.pumpAndSettle();
    final section = find.byKey(const Key('animus-connection-panel'));
    expect(
      find.descendant(of: section, matching: find.text('ANIMUS')),
      findsOneWidget,
    );
    for (final box in tester.widgetList<DecoratedBox>(
      find.descendant(of: section, matching: find.byType(DecoratedBox)),
    )) {
      final decoration = box.decoration;
      if (decoration is! BoxDecoration) continue;
      expect(decoration.color, isNull, reason: 'no panel fill');
      final border = decoration.border;
      expect(
        border is Border &&
            border.left.style != BorderStyle.none &&
            border.right.style != BorderStyle.none,
        isFalse,
        reason: 'no bordered panel',
      );
    }
    // Status and account stay text, inset 16 dp, with the live region.
    final status = find.byKey(const Key('animus-status'));
    expect(tester.getTopLeft(status).dx, 16);
    expect(
      find.ancestor(
        of: status,
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.liveRegion == true,
        ),
      ),
      findsOneWidget,
    );
    // The front: Disconnect and Details. The account is under Details.
    final rows = find.descendant(
      of: section,
      matching: find.byType(TextButton),
    );
    expect(rows, findsNWidgets(2));
    expect(find.byKey(const Key('animus-account-identity')), findsNothing);
    await _openDetails(tester);
    expect(find.byKey(const Key('animus-account-identity')), findsOneWidget);
    expect(find.byKey(const Key('animus-data-space')), findsOneWidget);
    // Verify, Change account (under Details), Disconnect and Details: rows
    // edge to edge, 48 dp or more.
    expect(rows, findsNWidgets(4));
    for (final label in ['Verify access', 'Change account', 'Disconnect']) {
      expect(
        find.descendant(of: section, matching: find.text(label)),
        findsOneWidget,
        reason: label,
      );
    }
    for (final row in rows.evaluate()) {
      final rect = tester.getRect(find.byWidget(row.widget));
      expect(rect.left, 0);
      expect(rect.right, 412);
      expect(rect.height, greaterThanOrEqualTo(48));
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('narrow large-text states fit all locales and both themes', (
    tester,
  ) async {
    setPhone(tester, width: 320, textScale: 2);
    for (final locale in ['en', 'de', 'es', 'it']) {
      for (final brightness in Brightness.values) {
        final pendingAuth = _Auth()..pending = Completer<AnimusAuthSession?>();
        final signingIn = AnimusConnectionController(
          config: syntheticAnimusConfig(),
          auth: pendingAuth,
          probe: _Probe(),
        );
        final login = signingIn.connect();
        await tester.pumpWidget(
          panel(signingIn, locale: locale, brightness: brightness),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await signingIn.cancel();
        pendingAuth.pending!.complete(null);
        await login;
        await tester.pumpWidget(const SizedBox());
        signingIn.dispose();

        for (final result in [null, ...AnimusProbeResult.values]) {
          final auth = _Auth(),
              probe = _Probe()..result = result ?? AnimusProbeResult.verified;
          final controller = AnimusConnectionController(
            config: syntheticAnimusConfig(),
            auth: auth,
            probe: probe,
          );
          await controller.connect();
          if (result != null) await controller.confirm();
          await tester.pumpWidget(
            panel(controller, locale: locale, brightness: brightness),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: '$locale $brightness $result',
          );
          for (final button in tester.widgetList<TextButton>(
            find.byType(TextButton),
          )) {
            expect(
              button.style!.minimumSize!.resolve({})!.height,
              greaterThanOrEqualTo(48),
            );
          }
          await tester.pumpWidget(const SizedBox());
          controller.dispose();
        }
        for (final failure in [
          const AnimusSecretStoreUnavailable(),
          ...AnimusAuthFailureKind.values.map(AnimusAuthFailure.new),
        ]) {
          final controller = AnimusConnectionController(
            config: syntheticAnimusConfig(),
            auth: _Auth()..failure = failure,
            probe: _Probe(),
          );
          await controller.connect();
          await tester.pumpWidget(
            panel(controller, locale: locale, brightness: brightness),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          controller.dispose();
        }
        final unconfirmed = AnimusConnectionController(
          config: syntheticAnimusConfig(),
          auth: _Auth()..revoked = false,
          probe: _Probe(),
        );
        await unconfirmed.connect();
        await unconfirmed.confirm();
        await unconfirmed.disconnect();
        expect(
          unconfirmed.issue,
          AnimusConnectionIssue.serverSignOutUnconfirmed,
        );
        await tester.pumpWidget(
          panel(unconfirmed, locale: locale, brightness: brightness),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        unconfirmed.dispose();
        final invalid = AnimusConnectionController(misconfigured: true);
        await tester.pumpWidget(
          panel(invalid, locale: locale, brightness: brightness),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TextButton), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        invalid.dispose();
      }
    }
  });

  testWidgets('the front in each state: Connect, Reconnect, Connected as, '
      'Disconnect and Details; the other checks are under Details', (
    tester,
  ) async {
    final l = lookupAppLocalizations(const Locale('en'));
    final auth = _Auth(), probe = _Probe();
    final controller = AnimusConnectionController(
      config: syntheticAnimusConfig(),
      auth: auth,
      probe: probe,
    );
    addTearDown(controller.dispose);
    final section = find.byKey(const Key('animus-connection-panel'));
    List<String> rows() => [
      for (final row in tester.widgetList<ProfileRow>(
        find.descendant(of: section, matching: find.byType(ProfileRow)),
      ))
        row.title,
    ];
    void removedFromFront() {
      for (final label in [
        l.animusVerify,
        l.animusChangeAccount,
        'Check saved connection',
        'Verify sent copy',
      ]) {
        expect(find.text(label), findsNothing, reason: label);
      }
    }

    // First use: no restore and no I/O until a tap.
    await tester.pumpWidget(panel(controller));
    await tester.pumpAndSettle();
    expect(find.text(l.animusDisconnected), findsOneWidget);
    expect(rows(), [l.animusConnect, l.animusRestore, l.animusDetails]);
    removedFromFront();
    expect(find.byKey(const Key('animus-account-identity')), findsNothing);
    expect(auth.calls, 0);
    expect(probe.calls, 0);
    // Details, closed and open: nothing to check yet, the note on sending.
    await _openDetails(tester);
    expect(rows(), [
      l.animusConnect,
      l.animusRestore,
      l.animusDetails,
      l.animusDisconnect,
    ]);
    expect(find.text(l.animusReadOnly), findsOneWidget);
    expect(auth.calls, 0);
    await tester.tap(find.byKey(const Key('animus-details')));
    await tester.pumpAndSettle();
    expect(find.text(l.animusReadOnly), findsNothing);

    // Reconnect restores the saved connection: one status row.
    await tester.tap(find.text(l.animusRestore));
    await tester.pumpAndSettle();
    expect(auth.retains, 0);
    expect(probe.calls, 1);
    expect(controller.state, AnimusConnectionState.verified);
    expect(
      find.text(l.animusConnectedAs('Synthetic workout account')),
      findsOneWidget,
    );
    expect(rows(), [l.animusDisconnect, l.animusDetails]);
    removedFromFront();
    expect(find.byKey(const Key('animus-account-identity')), findsNothing);
    expect(find.byKey(const Key('animus-data-space')), findsNothing);
    await _openDetails(tester);
    expect(rows(), [
      l.animusDisconnect,
      l.animusDetails,
      l.animusVerify,
      l.animusChangeAccount,
    ]);
    expect(find.byKey(const Key('animus-access')), findsOneWidget);
    expect(find.text(l.animusVerified), findsOneWidget);
    expect(find.byKey(const Key('animus-account-identity')), findsOneWidget);
    expect(find.text(syntheticAnimusConfig().dataSpaceId), findsOneWidget);
    // Verify, under Details, still checks access.
    await tester.tap(find.text(l.animusVerify));
    await tester.pumpAndSettle();
    expect(probe.calls, 2);
    await tester.tap(find.byKey(const Key('animus-details')));
    await tester.pumpAndSettle();

    // Disconnected again: Connect and Reconnect.
    await tester.tap(find.text(l.animusDisconnect));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.animusDisconnect).last);
    await tester.pumpAndSettle();
    expect(controller.state, AnimusConnectionState.disconnected);
    expect(rows(), [l.animusConnect, l.animusRestore, l.animusDetails]);
    removedFromFront();
    await tester.pumpWidget(const SizedBox());

    // A connection that ended (session expired): Connect, no Reconnect.
    final expired = AnimusConnectionController(
      config: syntheticAnimusConfig(),
      auth: _Auth()
        ..failure = const AnimusAuthFailure(
          AnimusAuthFailureKind.sessionExpired,
        ),
      probe: _Probe(),
    );
    addTearDown(expired.dispose);
    await expired.connect();
    await tester.pumpWidget(panel(expired));
    await tester.pumpAndSettle();
    expect(expired.state, AnimusConnectionState.unavailable);
    expect(rows(), [l.animusConnect, l.animusDetails]);
    removedFromFront();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Details toggle is one button node with its expanded state', (
    tester,
  ) async {
    final l = lookupAppLocalizations(const Locale('en'));
    final controller = AnimusConnectionController(
      config: syntheticAnimusConfig(),
      auth: _Auth(),
      probe: _Probe(),
    );
    addTearDown(controller.dispose);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(panel(controller));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('animus-details'));
    expect(
      tester.getSemantics(toggle),
      containsSemantics(
        label: l.animusDetails,
        isButton: true,
        hasTapAction: true,
        hasExpandedState: true,
        isExpanded: false,
      ),
    );
    await _openDetails(tester);
    expect(
      tester.getSemantics(toggle),
      containsSemantics(
        label: l.animusDetails,
        isButton: true,
        hasTapAction: true,
        hasExpandedState: true,
        isExpanded: true,
      ),
    );
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a sign-in that waits for confirmation keeps its account and '
      'space on the front, with no Details', (tester) async {
    final controller = AnimusConnectionController(
      config: syntheticAnimusConfig(),
      auth: _Auth(),
      probe: _Probe(),
    );
    addTearDown(controller.dispose);
    await controller.connect();
    await tester.pumpWidget(panel(controller));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('animus-account-identity')), findsOneWidget);
    expect(find.byKey(const Key('animus-data-space')), findsOneWidget);
    expect(find.text('Confirm account and space'), findsOneWidget);
    expect(find.byKey(const Key('animus-details')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('four locales hold at the layout sizes, Details open and '
      'closed', (tester) async {
    for (final width in const [320.0, 412.0]) {
      for (final textScale in const [1.0, 2.0]) {
        setPhone(tester, width: width, textScale: textScale);
        for (final locale in ['en', 'de', 'es', 'it']) {
          for (final connected in [false, true]) {
            final where =
                '${width.round()}dp ${textScale}x $locale '
                '${connected ? 'connected' : 'first use'}';
            final controller = AnimusConnectionController(
              config: syntheticAnimusConfig(),
              auth: _Auth(),
              probe: _Probe(),
            );
            if (connected) {
              await controller.connect();
              await controller.confirm();
            }
            await tester.pumpWidget(panel(controller, locale: locale));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: where);
            expectNoSplitWords(
              tester,
              within: find.byKey(const Key('animus-connection-panel')),
              where: where,
            );
            await _openDetails(tester);
            expect(tester.takeException(), isNull, reason: '$where details');
            await tester.pumpWidget(const SizedBox());
            controller.dispose();
          }
        }
      }
    }
  });
}

AnimusAuthSession _session() => AnimusAuthSession(
  identity: AnimusIdentity(
    issuer: syntheticAnimusConfig().issuer,
    subject: 'synthetic-subject',
    displayName: 'Synthetic workout account',
  ),
  accessToken: 'synthetic-never-displayed',
  expiresAt: DateTime.utc(2100),
);

class _Auth implements AnimusAuthPort {
  int calls = 0, retains = 0;
  Completer<AnimusAuthSession?>? pending;
  int signOuts = 0;
  bool revoked = true;
  Completer<bool>? signOutGate;
  Object? failure;
  @override
  Future<AnimusAuthSession?> authorize({
    AnimusAuthIntent intent = AnimusAuthIntent.signIn,
  }) async {
    calls++;
    if (failure != null) throw failure!;
    return pending == null ? _session() : pending!.future;
  }

  @override
  Future<AnimusAuthSession?> restore() => authorize();
  @override
  Future<AnimusAuthSession?> refresh() => authorize();
  @override
  Future<void> retain(AnimusAuthSession session) async {
    retains++;
  }

  @override
  Future<bool> signOut() async {
    signOuts++;
    await clearForConnect();
    if (signOutGate != null) return signOutGate!.future;
    return revoked;
  }

  @override
  Future<void> clearForConnect() async {
    calls++;
  }

  @override
  Future<void> cancel() async {
    calls++;
  }

  @override
  Future<void> close() async {
    calls++;
  }
}

class _Probe implements AnimusProbePort {
  int calls = 0;
  AnimusProbeResult result = AnimusProbeResult.verified;
  @override
  Future<AnimusProbeResult> verify(AnimusAuthSession session) async {
    calls++;
    return result;
  }

  @override
  Future<void> cancel() async {}
  @override
  Future<void> close() async {}
}
