import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/animus/connection.dart';
import 'package:alkion/animus/contracts.dart';
import 'package:alkion/animus/ports.dart';
import 'package:alkion/animus/probe.dart';
import 'package:alkion/animus/recovery_review.dart';
import 'package:flutter/services.dart';
import 'package:alkion/animus/workout_send.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/animus_connection_panel.dart';
import 'package:alkion/ui/animus_workout_send.dart';
import 'package:alkion/ui/history_screen.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../animus/support.dart';
import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/layout_expect.dart';
import '../support/pump_until.dart';
import '../support/screen_harness.dart';

const _sendKey = Key('animus-workout-send-action');
const _detailsKey = Key('animus-workout-send-details');
const _frontKey = Key('animus-workout-send-status');
const _verifyKey = Key('animus-workout-send-verify');
const _captureKey = Key('send-capture');
const _session = 'selected-session';
const _frozenName = 'Single-Arm Cable Lateral Raise with Wrist Strap';

AnimusWorkoutSelection _selection({
  AnimusWorkoutSendStatus status = AnimusWorkoutSendStatus.ready,
  AnimusWorkoutSendIssue? issue,
  bool verified = false,
  String? serverReason,
  int? httpStatus,
  String selectionId = 'original-frozen-selection',
}) => AnimusWorkoutSelection(
  sessionId: _session,
  selectionId: selectionId,
  exerciseCount: 1,
  setCount: 4,
  exerciseNames: const [_frozenName],
  workoutLabel: 'Frozen Synthetic Upper A',
  savedDay: '2030-01-01',
  status: status,
  issue: issue,
  readBackVerified: verified,
  serverReason: serverReason,
  httpStatus: httpStatus,
);

class _Sender extends ChangeNotifier implements AnimusWorkoutSendPort {
  AnimusWorkoutSelection? current;
  final selectedIds = <String>[];
  final sent = <AnimusWorkoutSelection>[];

  /// What `select` refuses with: nothing is frozen, so later reads return
  /// no selection, and the read its notification starts races the result.
  AnimusWorkoutSelection? refusal;
  Completer<void>? gate;
  AnimusWorkoutSelection result = _selection(
    status: AnimusWorkoutSendStatus.uncertain,
    issue: AnimusWorkoutSendIssue.network,
  );
  @override
  bool busy = false;
  @override
  Future<AnimusWorkoutSelection?> selectionFor(String id) async => current;
  @override
  Future<AnimusWorkoutSelection> select(String id) async {
    selectedIds.add(id);
    if (refusal case final refused?) {
      notifyListeners();
      return refused;
    }
    return current = _selection();
  }

  void publish(AnimusWorkoutSelection? value) {
    current = value;
    notifyListeners();
  }

  @override
  Future<void> send(AnimusWorkoutSelection selection) async {
    sent.add(selection);
    busy = true;
    publish(_selection(status: AnimusWorkoutSendStatus.sending));
    await gate?.future;
    busy = false;
    publish(result);
  }

  @override
  Future<void> close() async {}
}

RecoveryStage _reviewStage({
  String id = 'synthetic-stage',
  bool verified = false,
}) => RecoveryStage(
  id,
  'synthetic-attachment',
  '10000000-0000-4000-8000-000000000002',
  verified ? 'verified' : 'staging',
  {
    'targets': [
      for (var i = 0; i < 4; i++)
        {
          'dataset': 'definitions',
          'id': 'synthetic-target-$i',
          'expected': <Object?>[],
        },
    ],
    'coverage': 'incomplete-known-targets',
  },
  {
    'definitions/a': RecoveryComparison.unchanged,
    'definitions/b': RecoveryComparison.changed,
    'workouts/a': RecoveryComparison.acknowledgedMissing,
    'workouts/b': RecoveryComparison.uncertainMissing,
  },
);

class _Review extends ChangeNotifier implements AnimusRecoveryReviewPort {
  @override
  bool busy = false;
  @override
  RecoveryReviewIssue? issue;
  @override
  bool reviewedReply = false;
  @override
  RecoveryReviewSnapshot? snapshot = const RecoveryReviewSnapshot(
    required: true,
    adopted: false,
    manualDisposition: false,
  );
  int localLoads = 0, comparisons = 0;
  final adoptions = <String>[], retries = <String>[];
  void publish(RecoveryReviewSnapshot value) {
    snapshot = value;
    notifyListeners();
  }

  @override
  Future<void> load() async {
    localLoads++;
    notifyListeners();
  }

  @override
  Future<void> compare() async {
    comparisons++;
    publish(
      RecoveryReviewSnapshot(
        required: true,
        adopted: false,
        manualDisposition: false,
        canAdopt: true,
        stage: _reviewStage(verified: true),
      ),
    );
  }

  @override
  Future<void> adopt(String stageId) async {
    adoptions.add(stageId);
    publish(
      RecoveryReviewSnapshot(
        required: false,
        adopted: true,
        manualDisposition: false,
        stage: snapshot!.stage,
      ),
    );
  }

  @override
  Future<bool> canRetry(String sessionId) async => snapshot?.adopted == true;
  @override
  Future<ReviewedRetryScope?> prepareRetry(String sessionId) async =>
      snapshot?.adopted != true
      ? null
      : ReviewedRetryScope(
          journalId: 'synthetic-once',
          bindingId: 'synthetic-binding',
          sessionId: sessionId,
          selectionId: 'original-frozen-selection',
          stageId: snapshot!.stage!.id,
          operationId: 'synthetic-op',
          attemptId: 'synthetic-attempt',
          requestHash: 'synthetic-hash',
          origin: 'old-origin',
          generation: 'current-generation',
          epoch: 0,
        );
  @override
  Future<void> retryReviewed(ReviewedRetryScope scope) async {
    retries.add('${scope.sessionId}/${scope.stageId}');
    reviewedReply = true;
    notifyListeners();
  }

  @override
  Future<void> close() async {}
}

class _Auth implements AnimusAuthPort {
  int calls = 0;
  final session = AnimusAuthSession(
    identity: AnimusIdentity(
      issuer: Uri.parse('https://identity.example.test/'),
      subject: 'synthetic-selected-owner',
      displayName: 'Synthetic Athlete',
    ),
    accessToken: 'synthetic-memory-only',
    expiresAt: DateTime.utc(2040),
  );
  @override
  Future<AnimusAuthSession?> authorize({
    AnimusAuthIntent intent = AnimusAuthIntent.signIn,
  }) async {
    calls++;
    return session;
  }

  @override
  Future<AnimusAuthSession?> restore() async {
    calls++;
    return session;
  }

  @override
  Future<AnimusAuthSession?> refresh() async {
    calls++;
    return session;
  }

  @override
  Future<void> retain(AnimusAuthSession session) async {
    calls++;
  }

  @override
  Future<void> cancel() async {}
  @override
  Future<bool> signOut() async {
    await clearForConnect();
    return true;
  }

  @override
  Future<void> clearForConnect() async {}
  @override
  Future<void> close() async {}
}

class _Probe implements AnimusProbePort {
  @override
  Future<AnimusProbeResult> verify(AnimusAuthSession session) async =>
      AnimusProbeResult.verified;
  @override
  Future<void> cancel() async {}
  @override
  Future<void> close() async {}
}

Widget _wrap(
  _Sender sender,
  AnimusConnectionController connection, {
  Locale locale = const Locale('en'),
  bool profile = false,
  Brightness brightness = Brightness.dark,
  AnimusRecoveryReviewPort? review,
}) => MultiProvider(
  providers: [
    ListenableProvider<AnimusWorkoutSendPort?>.value(value: sender),
    ListenableProvider<AnimusRecoveryReviewPort?>.value(value: review),
    ChangeNotifierProvider<AnimusConnectionController?>.value(
      value: connection,
    ),
  ],
  child: RepaintBoundary(
    key: _captureKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(brightness, accents[0]),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: profile
              ? const AnimusConnectionPanel()
              : const AnimusWorkoutSendPanel(sessionId: _session),
        ),
      ),
    ),
  ),
);

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

/// Opens Details and lets its fold settle.
Future<void> _openDetails(WidgetTester tester, {Key key = _detailsKey}) async {
  final toggle = find.byKey(key);
  await tester.ensureVisible(toggle);
  await tester.tap(toggle);
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _confirm(WidgetTester tester, AppLocalizations l) async {
  final action = find.widgetWithText(TextButton, l.animusSend).last;
  await tester.ensureVisible(action);
  await tester.tap(action);
  await _pump(tester);
}

Future<void> _capture(WidgetTester tester, String name) async {
  final path = Platform.environment['ALKION_T3_CAPTURE_DIR'];
  if (path == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(path).create(recursive: true);
    await File('$path/$name.png').writeAsBytes(png!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(preloadAppFonts);
  late _Sender sender;
  late _Auth auth;
  late AnimusConnectionController connection;
  setUp(() {
    sender = _Sender();
    auth = _Auth();
    connection = AnimusConnectionController(
      config: syntheticAnimusConfig(),
      auth: auth,
      probe: _Probe(),
    );
  });
  tearDown(() async {
    await connection.close();
    connection.dispose();
    sender.dispose();
  });
  Future<void> connect() async {
    await connection.connect();
    await connection.confirm();
  }

  testWidgets(
    'opening History status does no connection I/O; Profile is explicit',
    (tester) async {
      var profileOpened = false;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ListenableProvider<AnimusWorkoutSendPort?>.value(value: sender),
            ChangeNotifierProvider<AnimusConnectionController?>.value(
              value: connection,
            ),
          ],
          child: wrapL10n(
            AnimusWorkoutSendPanel(
              sessionId: _session,
              onOpenProfile: () => profileOpened = true,
            ),
          ),
        ),
      );
      await _pump(tester);
      expect(auth.calls, 0);
      expect(sender.selectedIds, isEmpty);
      expect(sender.sent, isEmpty);
      expect(tester.widget<TextButton>(find.byKey(_sendKey)).onPressed, isNull);
      await tester.tap(find.byKey(const Key('animus-send-open-profile')));
      expect(profileOpened, isTrue);
      expect(find.text('Saved locally'), findsOneWidget);
    },
  );

  testWidgets('confirmation names exact scope and cancel performs no send', (
    tester,
  ) async {
    await connect();
    await tester.pumpWidget(_wrap(sender, connection));
    await _pump(tester);
    await tester.tap(find.byKey(_sendKey));
    await _pump(tester);
    final l = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l.animusSendConfirmTitle), findsOneWidget);
    // One confirmation with a short line of what is sent: no identifiers.
    final body = find.textContaining('Frozen Synthetic Upper A');
    expect(body, findsOneWidget);
    final text = tester.widget<Text>(body).data!;
    expect(
      text,
      'Frozen Synthetic Upper A · 2030-01-01\n'
      '1 workout · Exercises: 1 · Sets: 4\n\n'
      'The workout also stays on this device.',
    );
    expect(text, isNot(contains('synthetic-selected-owner')));
    expect(text, isNot(contains('identity.example.test')));
    expect(text, isNot(contains(connection.dataSpaceId!)));
    expect(sender.sent, isEmpty);
    await tester.tap(find.text(l.commonCancel));
    await _pump(tester);
    expect(sender.sent, isEmpty);
    expect(sender.selectedIds, [_session]);
    expect(find.text('Saved locally'), findsOneWidget);
    // The exact scope is under Details: account, space and exercises.
    expect(find.textContaining('synthetic-selected-owner'), findsNothing);
    await _openDetails(tester);
    expect(find.textContaining('synthetic-selected-owner'), findsOneWidget);
    expect(find.text(connection.dataSpaceId!), findsOneWidget);
    final scope = tester
        .widget<Text>(find.byKey(const Key('animus-workout-send-scope')))
        .data!;
    expect(scope, contains(_frozenName));
    expect(scope, contains('Frozen Synthetic Upper A'));
    expect(scope, contains('2030-01-01'));
    expect(scope, contains('1 workout · Exercises: 1 · Sets: 4'));
    expect(sender.sent, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'busy blocks duplicate send; uncertain retry preserves selection',
    (tester) async {
      await connect();
      sender.gate = Completer<void>();
      await tester.pumpWidget(_wrap(sender, connection));
      await _pump(tester);
      final l = lookupAppLocalizations(const Locale('en'));
      await tester.tap(find.byKey(_sendKey));
      await _pump(tester);
      await _confirm(tester, l);
      expect(sender.sent, hasLength(1));
      expect(find.text(l.animusSendSending), findsOneWidget);
      expect(find.text(l.animusSavedLocally), findsOneWidget);
      expect(tester.widget<TextButton>(find.byKey(_sendKey)).onPressed, isNull);
      await _capture(tester, 'sending');
      sender.gate!.complete();
      await _pump(tester);
      // The front says it plainly; the state and its reason are in Details.
      expect(find.text(l.animusSendOffline), findsOneWidget);
      expect(find.text(l.animusSendRetry), findsOneWidget);
      expect(find.text(l.animusSendNetwork), findsNothing);
      await _openDetails(tester);
      expect(find.text(l.animusSendUncertain), findsOneWidget);
      expect(find.text(l.animusSendNetwork), findsOneWidget);
      await _capture(tester, 'uncertain');
      sender.gate = null;
      sender.result = _selection(
        status: AnimusWorkoutSendStatus.sent,
        issue: AnimusWorkoutSendIssue.readBackFailed,
      );
      await tester.tap(find.byKey(_sendKey));
      await _pump(tester);
      await _confirm(tester, l);
      expect(sender.selectedIds, [_session]);
      expect(
        sender.sent.map((s) => s.selectionId),
        everyElement('original-frozen-selection'),
      );
      expect(find.text(l.animusSendSent), findsOneWidget);
      expect(find.text(l.animusSendReadBackFailed), findsOneWidget);
      expect(find.text(l.animusSendVerifyCopy), findsOneWidget);
      expect(find.text(l.animusSavedLocally), findsOneWidget);
      // Sent stays Sent on the front; the copy check is under Details.
      expect(tester.widget<TextButton>(find.byKey(_sendKey)).onPressed, isNull);
      expect(find.byKey(_frontKey), findsNothing);
      await tester.tap(find.byKey(_verifyKey));
      await _pump(tester);
      expect(find.textContaining('already-sent copy'), findsOneWidget);
      expect(sender.sent, hasLength(2));
      await tester.tap(find.text(l.commonCancel));
      await _pump(tester);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('unsupported scope remains visible with a concrete reason', (
    tester,
  ) async {
    await connect();
    sender.current = _selection(
      status: AnimusWorkoutSendStatus.unsupported,
      issue: AnimusWorkoutSendIssue.missingTimeEvidence,
    );
    await tester.pumpWidget(
      _wrap(sender, connection, brightness: Brightness.light),
    );
    await _pump(tester);
    final l = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l.animusSendUnsupported), findsOneWidget);
    expect(find.text(l.animusSendRetry), findsNothing);
    expect(find.text(l.animusSavedLocally), findsOneWidget);
    expect(tester.widget<TextButton>(find.byKey(_sendKey)).onPressed, isNull);
    await _openDetails(tester);
    expect(find.text(l.animusSendMissingTime), findsOneWidget);
    expect(sender.sent, isEmpty);
    await _capture(tester, 'unsupported');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'all four locales hold at narrow large text, including confirmation',
    (tester) async {
      await connect();
      setPhone(tester, width: 320, height: 900, textScale: 2);
      for (final code in ['en', 'de', 'es', 'it']) {
        sender.current = _selection(
          status: AnimusWorkoutSendStatus.needsReview,
          issue: AnimusWorkoutSendIssue.accessDenied,
        );
        await tester.pumpWidget(
          _wrap(sender, connection, locale: Locale(code)),
        );
        await _pump(tester);
        expect(
          tester.takeException(),
          isNull,
          reason: '$code needs review layout',
        );
        final l = lookupAppLocalizations(Locale(code));
        expect(find.text(l.animusSendWrongAccount), findsOneWidget);
        await _openDetails(tester);
        expect(find.text(l.animusSendAccessDenied), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$code details');
        if (code == 'de') await _capture(tester, 'german-large-text');
        sender.publish(_selection());
        await _pump(tester);
        await tester.ensureVisible(find.byKey(_sendKey));
        await tester.tap(find.byKey(_sendKey));
        await _pump(tester);
        expect(
          tester.takeException(),
          isNull,
          reason: '$code confirmation layout',
        );
        if (code == 'de') {
          await _capture(tester, 'german-confirmation-large-text');
        }
        await tester.ensureVisible(find.text(l.commonCancel));
        await tester.tap(find.text(l.commonCancel));
        await _pump(tester);
        expect(sender.sent, isEmpty);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets('Profile retains connection controls and explains active send', (
    tester,
  ) async {
    await connect();
    sender.busy = true;
    setPhone(tester, width: 320, height: 900, textScale: 2);
    await tester.pumpWidget(
      _wrap(sender, connection, profile: true, locale: const Locale('de')),
    );
    await _pump(tester);
    final l = lookupAppLocalizations(const Locale('de'));
    expect(find.text(l.animusSendConnectionBusy), findsOneWidget);
    expect(find.text(l.animusDisconnect), findsOneWidget);
    // The account is under Details.
    await _openDetails(tester, key: const Key('animus-details'));
    expect(find.textContaining('synthetic-selected-owner'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'profile-german-large-text');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ordinary ready connection does not claim a reviewed view', (
    tester,
  ) async {
    await connect();
    final review = _Review();
    addTearDown(review.dispose);
    review.publish(
      const RecoveryReviewSnapshot(
        required: false,
        adopted: false,
        manualDisposition: false,
      ),
    );
    sender.current = _selection();
    await tester.pumpWidget(_wrap(sender, connection, review: review));
    await _pump(tester);
    final l = lookupAppLocalizations(const Locale('en'));
    expect(find.byKey(const Key('animus-recovery-review')), findsNothing);
    expect(find.text(l.animusRecoveryAdopted), findsNothing);
    expect(find.text(l.animusSavedLocally), findsOneWidget);
    expect(
      tester.widget<TextButton>(find.byKey(_sendKey)).onPressed,
      isNotNull,
    );
    expect(review.comparisons, 0);
    expect(review.adoptions, isEmpty);
    expect(review.retries, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'review opening and hiding never grant permission or send; incomplete stage cannot adopt',
    (tester) async {
      await connect();
      final review = _Review();
      addTearDown(review.dispose);
      sender.current = _selection(
        status: AnimusWorkoutSendStatus.needsReview,
        issue: AnimusWorkoutSendIssue.recoveryBlocked,
      );
      await tester.pumpWidget(_wrap(sender, connection, review: review));
      await _pump(tester);
      final l = lookupAppLocalizations(const Locale('en'));
      expect(review.comparisons, 0);
      expect(review.adoptions, isEmpty);
      expect(sender.sent, isEmpty);
      expect(tester.widget<TextButton>(find.byKey(_sendKey)).onPressed, isNull);
      // Not on the front: the review is under Details.
      expect(find.byKey(const Key('animus-recovery-review')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _pump(tester);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('animus-recovery-review')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _pump(tester);
      expect(find.text(l.animusRecoveryCoverage), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('animus-recovery-adopt')))
            .onPressed,
        isNull,
      );
      final semantics = tester.ensureSemantics();
      expect(
        tester
            .getSemantics(find.byKey(const Key('animus-recovery-compare')))
            .label,
        l.animusRecoveryCompare,
      );
      semantics.dispose();
      await tester.tap(find.byKey(const Key('animus-recovery-open')));
      await _pump(tester);
      expect(review.comparisons, 0);
      expect(review.adoptions, isEmpty);
      expect(review.retries, isEmpty);
      expect(sender.sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'explicit comparison/adoption keeps ordinary send blocked; reviewed retry requires its own confirmation',
    (tester) async {
      await connect();
      final review = _Review();
      addTearDown(review.dispose);
      sender.current = _selection(
        status: AnimusWorkoutSendStatus.needsReview,
        issue: AnimusWorkoutSendIssue.recoveryBlocked,
      );
      await tester.pumpWidget(_wrap(sender, connection, review: review));
      await _pump(tester);
      final l = lookupAppLocalizations(const Locale('en'));
      await _openDetails(tester);
      await tester.tap(find.byKey(const Key('animus-recovery-open')));
      await _pump(tester);
      await tester.tap(find.byKey(const Key('animus-recovery-compare')));
      await _pump(tester);
      expect(review.comparisons, 1);
      await tester.ensureVisible(
        find.byKey(const Key('animus-recovery-adopt')),
      );
      await tester.tap(find.byKey(const Key('animus-recovery-adopt')));
      await _pump(tester);
      expect(review.adoptions, isEmpty);
      await tester.tap(
        find.widgetWithText(TextButton, l.animusRecoveryAdopt).last,
      );
      await _pump(tester);
      expect(review.adoptions, ['synthetic-stage']);
      expect(tester.widget<TextButton>(find.byKey(_sendKey)).onPressed, isNull);
      expect(sender.sent, isEmpty);
      await tester.ensureVisible(
        find.byKey(const Key('animus-recovery-retry')),
      );
      await tester.tap(find.byKey(const Key('animus-recovery-retry')));
      await _pump(tester);
      expect(review.retries, isEmpty);
      await tester.tap(find.text(l.commonCancel));
      await _pump(tester);
      expect(review.retries, isEmpty);
      await tester.ensureVisible(
        find.byKey(const Key('animus-recovery-retry')),
      );
      await tester.tap(find.byKey(const Key('animus-recovery-retry')));
      await _pump(tester);
      await tester.tap(
        find.widgetWithText(TextButton, l.animusRecoveryRetry).last,
      );
      await _pump(tester);
      expect(review.retries, ['$_session/synthetic-stage']);
      expect(sender.sent, isEmpty);
      expect(find.text(l.animusRecoveryReviewedReply), findsOneWidget);
      expect(find.text(l.animusSavedLocally), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'confirmation cannot adopt a replaced stage or retry after account changes',
    (tester) async {
      await connect();
      final review = _Review();
      addTearDown(review.dispose);
      await review.compare();
      // The review is reachable after a failed send, under Details.
      sender.current = _selection(
        status: AnimusWorkoutSendStatus.needsReview,
        issue: AnimusWorkoutSendIssue.recoveryBlocked,
      );
      await tester.pumpWidget(_wrap(sender, connection, review: review));
      await _pump(tester);
      final l = lookupAppLocalizations(const Locale('en'));
      await _openDetails(tester);
      await tester.tap(find.byKey(const Key('animus-recovery-open')));
      await _pump(tester);
      await tester.ensureVisible(
        find.byKey(const Key('animus-recovery-adopt')),
      );
      await tester.tap(find.byKey(const Key('animus-recovery-adopt')));
      await _pump(tester);
      expect(find.text(l.animusRecoveryAdoptBody), findsOneWidget);
      review.publish(
        RecoveryReviewSnapshot(
          required: true,
          adopted: false,
          manualDisposition: false,
          canAdopt: true,
          stage: _reviewStage(id: 'newer-stage', verified: true),
        ),
      );
      await _pump(tester);
      await tester.tap(
        find.widgetWithText(TextButton, l.animusRecoveryAdopt).last,
      );
      await _pump(tester);
      expect(review.adoptions, isEmpty);
      await review.adopt('newer-stage');
      await _pump(tester);
      await tester.ensureVisible(
        find.byKey(const Key('animus-recovery-retry')),
      );
      await tester.tap(find.byKey(const Key('animus-recovery-retry')));
      await _pump(tester);
      expect(find.text(l.animusRecoveryRetryBody), findsOneWidget);
      await connection.disconnect();
      await tester.tap(
        find.widgetWithText(TextButton, l.animusRecoveryRetry).last,
      );
      await _pump(tester);
      expect(review.retries, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'recovery comparison uses incumbent themes and four locales at narrow large text',
    (tester) async {
      await connect();
      setPhone(tester, width: 320, height: 900, textScale: 2);
      final review = _Review();
      addTearDown(review.dispose);
      review.publish(
        RecoveryReviewSnapshot(
          required: true,
          adopted: false,
          manualDisposition: true,
          canAdopt: true,
          stage: _reviewStage(verified: true),
        ),
      );
      sender.current = _selection(
        status: AnimusWorkoutSendStatus.needsReview,
        issue: AnimusWorkoutSendIssue.recoveryBlocked,
      );
      for (final brightness in Brightness.values) {
        for (final code in ['en', 'de', 'es', 'it']) {
          await tester.pumpWidget(
            _wrap(
              sender,
              connection,
              review: review,
              locale: Locale(code),
              brightness: brightness,
            ),
          );
          await _pump(tester);
          await _openDetails(tester);
          await tester.ensureVisible(
            find.byKey(const Key('animus-recovery-open')),
          );
          await tester.tap(find.byKey(const Key('animus-recovery-open')));
          await _pump(tester);
          expect(
            find.byKey(const Key('animus-recovery-unknown-history')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull, reason: '$code/$brightness');
          for (final key in [
            'animus-recovery-open',
            'animus-recovery-compare',
            'animus-recovery-adopt',
          ]) {
            expect(
              tester.getSize(find.byKey(Key(key))).height,
              greaterThanOrEqualTo(48),
            );
          }
          if (code == 'en' && brightness == Brightness.dark ||
              code == 'de' && brightness == Brightness.light) {
            await tester.ensureVisible(
              find.byKey(const Key('animus-saved-locally')),
            );
            await _pump(tester);
            await _capture(tester, 'recovery-${brightness.name}-$code-top');
            await tester.ensureVisible(
              find.byKey(const Key('animus-recovery-adopt')),
            );
            await _pump(tester);
            await _capture(tester, 'recovery-${brightness.name}-$code-actions');
          }
          await tester.pumpWidget(const SizedBox());
        }
      }
    },
  );

  testWidgets(
    'selected action composes with real SQLite History without hiding editors',
    (tester) async {
      final harness = ScreenHarness();
      addTearDown(harness.close);
      await harness.open(tester);
      await connect();
      await tester.pumpWidget(
        harness.wrap(
          const Scaffold(body: HistoryScreen()),
          extra: [
            ListenableProvider<AnimusWorkoutSendPort?>.value(value: sender),
            ChangeNotifierProvider<AnimusConnectionController?>.value(
              value: connection,
            ),
          ],
        ),
      );
      await pumpUntilFound(tester, find.byType(SessionCard));
      final card = find.byType(SessionCard).first;
      await tester.ensureVisible(card);
      await tester.tap(card, warnIfMissed: false);
      await settleReal(tester, ticks: 10);
      expect(find.byType(AnimusWorkoutSendPanel), findsOneWidget);
      expect(
        find.byKey(const ValueKey('history-add-exercise')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('history-delete-session')),
        findsOneWidget,
      );
      expect(auth.calls, 2); // Only the explicit connect/confirm above.
      expect(sender.selectedIds, isEmpty);
      expect(sender.sent, isEmpty);
      expect(tester.takeException(), isNull);
      await harness.unmount(tester);
    },
  );

  group('front messages', () {
    const ready = AnimusWorkoutSendStatus.ready,
        sending = AnimusWorkoutSendStatus.sending,
        sent = AnimusWorkoutSendStatus.sent,
        uncertain = AnimusWorkoutSendStatus.uncertain,
        review = AnimusWorkoutSendStatus.needsReview,
        unsupported = AnimusWorkoutSendStatus.unsupported;
    const failed = AnimusSendMessage.failed,
        failedDetails = AnimusSendMessage.failedDetails,
        staysLocal = AnimusSendMessage.staysLocal;
    // One row: the state, with the HTTP status and server reason of the
    // reply behind its issue, its front message, and whether the button can
    // be pressed while connected, which is where Try again may be offered.
    // [frozen] is false for what `select` refuses with, which freezes
    // nothing. Each status and reason pair is the one the captured cases
    // named in the row's comment were answered with.
    ({
      AnimusWorkoutSendStatus status,
      AnimusWorkoutSendIssue? issue,
      int? http,
      String? reason,
      AnimusSendMessage? message,
      bool enabled,
      bool frozen,
    })
    row(
      AnimusWorkoutSendStatus status,
      AnimusWorkoutSendIssue? issue,
      AnimusSendMessage? message, {
      required bool enabled,
      bool frozen = true,
      int? http,
      String? reason,
    }) => (
      status: status,
      issue: issue,
      http: http,
      reason: reason,
      message: message,
      enabled: enabled,
      frozen: frozen,
    );
    // Every issue, with the states the sender gives it. A new issue must be
    // added here: the mapping test checks that every issue is listed.
    final cases = [
      row(ready, null, null, enabled: true),
      row(sending, null, null, enabled: false),
      row(sent, null, null, enabled: false),
      row(sent, AnimusWorkoutSendIssue.readBackFailed, null, enabled: false),
      row(
        uncertain,
        AnimusWorkoutSendIssue.network,
        AnimusSendMessage.offline,
        enabled: true,
      ),
      row(
        unsupported,
        AnimusWorkoutSendIssue.network,
        AnimusSendMessage.offline,
        enabled: true,
        frozen: false,
      ),
      // Enabled once connected; while disconnected see its own test.
      row(
        review,
        AnimusWorkoutSendIssue.notConnected,
        AnimusSendMessage.signInAgain,
        enabled: true,
      ),
      // The stored issue stays until a new attempt: after the account is
      // changed, Try again must still be pressable.
      row(
        review,
        AnimusWorkoutSendIssue.accessDenied,
        AnimusSendMessage.wrongAccount,
        enabled: true,
      ),
      // 50 (another data space) and 36 (a definition the server does not
      // have): the same 403 and body, so both read as the wrong account.
      row(
        review,
        AnimusWorkoutSendIssue.accessDenied,
        AnimusSendMessage.wrongAccount,
        enabled: true,
        http: 403,
      ),
      // Constructed (no capture holds a 401): Animus refused the sign-in
      // after its one refresh, on an action or on discovery.
      row(
        review,
        AnimusWorkoutSendIssue.accessDenied,
        AnimusSendMessage.signInAgain,
        enabled: true,
        http: 401,
      ),
      row(
        unsupported,
        AnimusWorkoutSendIssue.accessDenied,
        AnimusSendMessage.signInAgain,
        enabled: true,
        frozen: false,
        http: 401,
      ),
      row(
        review,
        AnimusWorkoutSendIssue.differentScope,
        AnimusSendMessage.wrongAccount,
        enabled: true,
      ),
      row(
        unsupported,
        AnimusWorkoutSendIssue.differentScope,
        AnimusSendMessage.wrongAccount,
        enabled: true,
        frozen: false,
      ),
      row(
        review,
        AnimusWorkoutSendIssue.capabilityMissing,
        AnimusSendMessage.needsUpdate,
        enabled: true,
      ),
      // 16, 43.
      row(
        review,
        AnimusWorkoutSendIssue.capabilityMissing,
        AnimusSendMessage.needsUpdate,
        enabled: true,
        http: 422,
        reason: 'unknown_catalog_revision',
      ),
      // 17 to 20, 37.
      row(
        review,
        AnimusWorkoutSendIssue.capabilityMissing,
        AnimusSendMessage.needsUpdate,
        enabled: true,
        http: 400,
        reason: 'catalog_pin_mismatch',
      ),
      row(
        unsupported,
        AnimusWorkoutSendIssue.capabilityMissing,
        AnimusSendMessage.needsUpdate,
        enabled: true,
        frozen: false,
      ),
      // A server refusal of the values: not tried again, Details says why.
      // 21 to 29.
      row(
        review,
        AnimusWorkoutSendIssue.invalidValues,
        failedDetails,
        enabled: false,
        http: 400,
        reason: 'measurement_mismatch',
      ),
      // 34.
      row(
        review,
        AnimusWorkoutSendIssue.invalidValues,
        failedDetails,
        enabled: false,
        http: 422,
        reason: 'definition_not_v2',
      ),
      // 51: a finish refused with no reason.
      row(
        review,
        AnimusWorkoutSendIssue.invalidValues,
        failedDetails,
        enabled: false,
        http: 400,
      ),
      // Refused locally before anything was frozen: refused every time.
      row(
        unsupported,
        AnimusWorkoutSendIssue.invalidValues,
        staysLocal,
        enabled: false,
        frozen: false,
      ),
      row(
        review,
        AnimusWorkoutSendIssue.unsupportedWorkout,
        staysLocal,
        enabled: false,
      ),
      row(
        unsupported,
        AnimusWorkoutSendIssue.unsupportedWorkout,
        staysLocal,
        enabled: false,
      ),
      row(
        unsupported,
        AnimusWorkoutSendIssue.unsupportedWorkout,
        staysLocal,
        enabled: false,
        frozen: false,
      ),
      row(
        unsupported,
        AnimusWorkoutSendIssue.unsupportedDefinition,
        staysLocal,
        enabled: false,
      ),
      row(
        unsupported,
        AnimusWorkoutSendIssue.missingTimeEvidence,
        staysLocal,
        enabled: false,
        frozen: false,
      ),
      // 52.
      row(
        review,
        AnimusWorkoutSendIssue.requestTooLarge,
        staysLocal,
        enabled: false,
        http: 413,
      ),
      row(
        review,
        AnimusWorkoutSendIssue.dependencyFailed,
        failed,
        enabled: true,
      ),
      // 38: a definition refused with no reason; the same bytes may be
      // taken once Animus is fixed.
      row(
        review,
        AnimusWorkoutSendIssue.dependencyFailed,
        failed,
        enabled: true,
        http: 400,
      ),
      // 35 (a deleted definition), 40 (a stale definition revision), 10
      // (an operation reused with other bytes): a 409 that the same bytes
      // meet again. Details, and no Try again.
      row(
        review,
        AnimusWorkoutSendIssue.dependencyFailed,
        failedDetails,
        enabled: false,
        http: 409,
      ),
      row(
        uncertain,
        AnimusWorkoutSendIssue.invalidResponse,
        failed,
        enabled: true,
      ),
      row(
        uncertain,
        AnimusWorkoutSendIssue.localCommitUncertain,
        failed,
        enabled: true,
      ),
      row(uncertain, AnimusWorkoutSendIssue.cancelled, failed, enabled: true),
      // The recovery review comes first: Details holds it.
      row(
        review,
        AnimusWorkoutSendIssue.recoveryBlocked,
        failedDetails,
        enabled: false,
      ),
      row(
        unsupported,
        AnimusWorkoutSendIssue.busy,
        failed,
        enabled: true,
        frozen: false,
      ),
      // The retired native send's attachment: no account change lifts it.
      row(
        unsupported,
        AnimusWorkoutSendIssue.retiredSendRecords,
        staysLocal,
        enabled: false,
        frozen: false,
      ),
      row(
        review,
        AnimusWorkoutSendIssue.retiredSendRecords,
        staysLocal,
        enabled: false,
      ),
      row(uncertain, null, failed, enabled: true),
      row(review, null, failed, enabled: true),
    ];
    AnimusWorkoutSelection selectionOf(
      ({
        AnimusWorkoutSendStatus status,
        AnimusWorkoutSendIssue? issue,
        int? http,
        String? reason,
        AnimusSendMessage? message,
        bool enabled,
        bool frozen,
      })
      c,
    ) => _selection(
      status: c.status,
      issue: c.issue,
      selectionId: c.frozen ? 'original-frozen-selection' : '',
      serverReason: c.reason,
      httpStatus: c.http,
    );
    String where(
      ({
        AnimusWorkoutSendStatus status,
        AnimusWorkoutSendIssue? issue,
        int? http,
        String? reason,
        AnimusSendMessage? message,
        bool enabled,
        bool frozen,
      })
      c,
    ) => '${c.status} ${c.issue} ${c.http} ${c.reason} frozen ${c.frozen}';

    test('one function maps every state to one of the messages', () {
      for (final c in cases) {
        expect(animusSendMessage(selectionOf(c)), c.message, reason: where(c));
        // Try again goes with a message where the button can be pressed.
        if (c.message != null) {
          expect(animusSendOffersRetry(c.message), c.enabled, reason: where(c));
        }
      }
      expect(
        {for (final c in cases) ?c.issue},
        AnimusWorkoutSendIssue.values.toSet(),
        reason: 'every issue has a case',
      );
      // A local read or send error with no durable state is the generic one.
      expect(animusSendMessage(null), isNull);
      expect(
        animusSendMessage(null, localFailure: true),
        AnimusSendMessage.failed,
      );
      expect(
        animusSendMessage(_selection(), localFailure: true),
        AnimusSendMessage.failed,
      );
      expect(
        animusSendMessage(
          _selection(status: sent, verified: true),
          localFailure: true,
        ),
        isNull,
      );
    });

    testWidgets('the front shows only the mapped message and never offers a '
        'Try again it cannot do; the reasons stay under Details', (
      tester,
    ) async {
      await connect();
      final l = lookupAppLocalizations(const Locale('en'));
      for (final c in cases) {
        sender.current = selectionOf(c);
        await tester.pumpWidget(_wrap(sender, connection));
        await _pump(tester);
        final where =
            '${c.status} ${c.issue} ${c.http} ${c.reason} '
            'frozen ${c.frozen}';
        final message = c.message;
        final front = find.byKey(_frontKey);
        final frontText = front.evaluate().isEmpty
            ? ''
            : tester.widget<Text>(front).data!;
        if (message != null) {
          expect(frontText, animusSendMessageText(l, message), reason: where);
        } else if (c.status != sending) {
          expect(front, findsNothing, reason: where);
        }
        expect(find.textContaining('_'), findsNothing, reason: where);
        expect(
          find.byKey(const Key('animus-workout-send-reason')),
          findsNothing,
          reason: where,
        );
        final button = tester.widget<TextButton>(find.byKey(_sendKey));
        final label = tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(_sendKey),
                matching: find.byType(Text),
              ),
            )
            .data!;
        expect(button.onPressed != null, c.enabled, reason: '$where enabled');
        expect(
          label,
          c.status == sent
              ? l.animusSendSent
              : animusSendOffersRetry(message)
              ? l.animusSendRetry
              : l.animusSend,
          reason: where,
        );
        // The rule: Try again, in the message or on the button, only where
        // the button can be pressed.
        final offersRetry =
            label == l.animusSendRetry ||
            frontText.toLowerCase().contains(l.animusSendRetry.toLowerCase());
        if (offersRetry) {
          expect(button.onPressed, isNotNull, reason: '$where: Try again');
        }
        if (!c.enabled && c.status != sending && c.status != sent) {
          expect(label, l.animusSend, reason: '$where: disabled reads Send');
        }
        await _openDetails(tester);
        if (c.issue != null && c.status != sent) {
          expect(
            find.byKey(const Key('animus-workout-send-reason')),
            findsOneWidget,
            reason: where,
          );
        }
        expect(
          find.byKey(const Key('animus-workout-send-server-reason')),
          c.reason == null ? findsNothing : findsOneWidget,
          reason: where,
        );
        if (c.reason case final String reason) {
          expect(
            find.text(l.animusSendServerReason(reason)),
            findsOneWidget,
            reason: where,
          );
        }
        expect(tester.takeException(), isNull, reason: where);
        await tester.pumpWidget(const SizedBox());
      }
      expect(sender.sent, isEmpty);
    });

    testWidgets('an unknown error falls to the generic message and keeps its '
        'text under Details', (tester) async {
      await connect();
      final l = lookupAppLocalizations(const Locale('en'));
      sender.current = _selection(
        status: AnimusWorkoutSendStatus.uncertain,
        issue: AnimusWorkoutSendIssue.invalidResponse,
      );
      await tester.pumpWidget(_wrap(sender, connection));
      await _pump(tester);
      expect(find.text(l.animusSendFailed), findsOneWidget);
      expect(find.text(l.animusSendInvalidResponse), findsNothing);
      expect(
        tester.widget<TextButton>(find.byKey(_sendKey)).onPressed,
        isNotNull,
      );
      await _openDetails(tester);
      expect(find.text(l.animusSendUncertain), findsOneWidget);
      expect(find.text(l.animusSendInvalidResponse), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a workout that stays on this device offers no Try again', (
      tester,
    ) async {
      await connect();
      final l = lookupAppLocalizations(const Locale('en'));
      for (final (status, issue) in [
        // A selection frozen before it was edited in History.
        (
          AnimusWorkoutSendStatus.needsReview,
          AnimusWorkoutSendIssue.unsupportedWorkout,
        ),
        (
          AnimusWorkoutSendStatus.unsupported,
          AnimusWorkoutSendIssue.unsupportedDefinition,
        ),
      ]) {
        sender.current = _selection(status: status, issue: issue);
        await tester.pumpWidget(_wrap(sender, connection));
        await _pump(tester);
        expect(find.text(l.animusSendUnsupported), findsOneWidget);
        expect(find.text(l.animusSendRetry), findsNothing);
        expect(
          tester.widget<TextButton>(find.byKey(_sendKey)).onPressed,
          isNull,
        );
        await _openDetails(tester);
        expect(
          find.text(
            issue == AnimusWorkoutSendIssue.unsupportedWorkout
                ? l.animusSendUnsupportedWorkout
                : l.animusSendUnsupportedDefinition,
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox());
      }
      // Refused by `select` with nothing frozen: the refusal stays shown
      // although the read its notification starts finds no selection.
      sender
        ..current = null
        ..refusal = _selection(
          selectionId: '',
          status: AnimusWorkoutSendStatus.unsupported,
          issue: AnimusWorkoutSendIssue.unsupportedWorkout,
        );
      await tester.pumpWidget(_wrap(sender, connection));
      await _pump(tester);
      await tester.tap(find.byKey(_sendKey));
      await _pump(tester);
      expect(sender.selectedIds, [_session]);
      expect(find.text(l.animusSendConfirmTitle), findsNothing);
      expect(find.text(l.animusSendUnsupported), findsOneWidget);
      expect(find.text(l.animusSendRetry), findsNothing);
      expect(tester.widget<TextButton>(find.byKey(_sendKey)).onPressed, isNull);
      expect(sender.sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a profile holding the retired native send stays on this '
        'device and says why under Details', (tester) async {
      await connect();
      final l = lookupAppLocalizations(const Locale('en'));
      // Refused by `select` with nothing frozen, as the sender does.
      sender
        ..current = null
        ..refusal = _selection(
          selectionId: '',
          status: AnimusWorkoutSendStatus.unsupported,
          issue: AnimusWorkoutSendIssue.retiredSendRecords,
        );
      await tester.pumpWidget(_wrap(sender, connection));
      await _pump(tester);
      await tester.tap(find.byKey(_sendKey));
      await _pump(tester);
      expect(sender.selectedIds, [_session]);
      expect(find.text(l.animusSendConfirmTitle), findsNothing);
      expect(find.byKey(_frontKey), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(_frontKey)).data,
        l.animusSendUnsupported,
      );
      expect(find.text(l.animusSendWrongAccount), findsNothing);
      expect(find.text(l.animusSendRetry), findsNothing);
      final button = tester.widget<TextButton>(find.byKey(_sendKey));
      expect(button.onPressed, isNull);
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(_sendKey),
                matching: find.byType(Text),
              ),
            )
            .data,
        l.animusSend,
      );
      await _openDetails(tester);
      expect(find.text(l.animusSendRetiredSendRecords), findsOneWidget);
      expect(find.text(l.animusSendDifferentScope), findsNothing);
      expect(sender.sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('across every state, Try again is offered only where the '
        'button can be pressed, but for a missing connection', (tester) async {
      final l = lookupAppLocalizations(const Locale('en'));
      final retry = l.animusSendRetry.toLowerCase();
      // Every status x issue x HTTP status x frozen x verified x connected.
      // None is skipped: combinations the sender never produces (a ready or
      // sent state with a refusal issue, a verified unsent state, a status
      // with an issue no reply gives) are checked too, so a new mapping
      // cannot slip through an unlisted state. The HTTP statuses are none
      // and every one the message reads (401, 403, 409).
      const statuses = [null, 401, 403, 409];
      var checked = 0;
      for (final connected in [false, true]) {
        if (connected) await connect();
        expect(connection.confirmed, connected);
        for (final status in AnimusWorkoutSendStatus.values) {
          for (final issue in [null, ...AnimusWorkoutSendIssue.values]) {
            for (final http in statuses) {
              for (final frozen in [false, true]) {
                for (final verified in [false, true]) {
                  final where =
                      '$status $issue $http frozen $frozen verified $verified '
                      'connected $connected';
                  sender.current = _selection(
                    status: status,
                    issue: issue,
                    httpStatus: http,
                    verified: verified,
                    selectionId: frozen ? 'original-frozen-selection' : '',
                  );
                  await tester.pumpWidget(_wrap(sender, connection));
                  await _pump(tester);
                  final front = find.byKey(_frontKey);
                  final frontText = front.evaluate().isEmpty
                      ? ''
                      : tester.widget<Text>(front).data!;
                  final label = tester
                      .widget<Text>(
                        find.descendant(
                          of: find.byKey(_sendKey),
                          matching: find.byType(Text),
                        ),
                      )
                      .data!;
                  final pressable =
                      tester
                          .widget<TextButton>(find.byKey(_sendKey))
                          .onPressed !=
                      null;
                  final offersRetry =
                      label == l.animusSendRetry ||
                      frontText.toLowerCase().contains(retry);
                  if (offersRetry && connected) {
                    expect(pressable, isTrue, reason: where);
                  }
                  expect(sender.sent, isEmpty, reason: where);
                  await tester.pumpWidget(const SizedBox());
                  checked++;
                }
              }
            }
          }
        }
      }
      expect(
        checked,
        2 *
            AnimusWorkoutSendStatus.values.length *
            (AnimusWorkoutSendIssue.values.length + 1) *
            statuses.length *
            2 *
            2,
      );
    });

    testWidgets('sign in again points to Reconnect without the connect note', (
      tester,
    ) async {
      final l = lookupAppLocalizations(const Locale('en'));
      sender.current = _selection(
        status: AnimusWorkoutSendStatus.needsReview,
        issue: AnimusWorkoutSendIssue.notConnected,
      );
      await tester.pumpWidget(_wrap(sender, connection));
      await _pump(tester);
      expect(find.text(l.animusSendSignInAgain), findsOneWidget);
      expect(l.animusSendSignInAgain, contains(l.animusRestore));
      expect(find.text(l.animusSendConnectInProfile), findsNothing);
      expect(tester.widget<TextButton>(find.byKey(_sendKey)).onPressed, isNull);
      expect(auth.calls, 0);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a sent workout shows Sent with no connection and asks for '
      'none; the copy check waits for one', (tester) async {
    final l = lookupAppLocalizations(const Locale('en'));
    for (final selection in [
      _selection(status: AnimusWorkoutSendStatus.sent, verified: true),
      _selection(
        status: AnimusWorkoutSendStatus.sent,
        issue: AnimusWorkoutSendIssue.readBackFailed,
      ),
    ]) {
      sender.current = selection;
      await tester.pumpWidget(_wrap(sender, connection));
      await _pump(tester);
      final where = '${selection.issue}';
      expect(connection.confirmed, isFalse);
      expect(find.text(l.animusSendSent), findsOneWidget, reason: where);
      expect(
        tester.widget<TextButton>(find.byKey(_sendKey)).onPressed,
        isNull,
        reason: where,
      );
      expect(find.byKey(_frontKey), findsNothing, reason: where);
      expect(find.text(l.animusSendConnectInProfile), findsNothing);
      expect(find.text(l.animusSendSignInAgain), findsNothing);
      await _openDetails(tester);
      expect(find.byKey(_verifyKey), findsNothing, reason: where);
      await tester.pumpWidget(const SizedBox());
    }
    // Connected, the copy check that failed is offered under Details.
    await connect();
    await tester.pumpWidget(_wrap(sender, connection));
    await _pump(tester);
    await _openDetails(tester);
    expect(find.byKey(_verifyKey), findsOneWidget);
    expect(auth.calls, 2);
    expect(sender.sent, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  group('a refusal of select', () {
    AnimusWorkoutSelection refused(AnimusWorkoutSendIssue issue) => _selection(
      selectionId: '',
      status: AnimusWorkoutSendStatus.unsupported,
      issue: issue,
    );

    testWidgets('is dropped when the connection changes', (tester) async {
      await connect();
      final l = lookupAppLocalizations(const Locale('en'));
      sender.refusal = refused(AnimusWorkoutSendIssue.network);
      await tester.pumpWidget(_wrap(sender, connection));
      await _pump(tester);
      await tester.tap(find.byKey(_sendKey));
      await _pump(tester);
      expect(find.text(l.animusSendOffline), findsOneWidget);
      await connection.disconnect();
      await _pump(tester);
      expect(find.text(l.animusSendOffline), findsNothing);
      expect(find.byKey(_frontKey), findsNothing);
      // And after a reconnect.
      await connect();
      await _pump(tester);
      await tester.tap(find.byKey(_sendKey));
      await _pump(tester);
      expect(find.text(l.animusSendOffline), findsOneWidget);
      await connection.verify();
      await _pump(tester);
      expect(find.text(l.animusSendOffline), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('is dropped when a send starts or ends', (tester) async {
      await connect();
      final l = lookupAppLocalizations(const Locale('en'));
      sender.refusal = refused(AnimusWorkoutSendIssue.unsupportedWorkout);
      await tester.pumpWidget(_wrap(sender, connection));
      await _pump(tester);
      await tester.tap(find.byKey(_sendKey));
      await _pump(tester);
      expect(find.text(l.animusSendUnsupported), findsOneWidget);
      // Another workout's send starts.
      sender
        ..busy = true
        ..publish(null);
      await _pump(tester);
      expect(find.text(l.animusSendUnsupported), findsNothing);
      // It ends: a refusal kept while it ran no longer holds.
      sender
        ..busy = false
        ..publish(null);
      await _pump(tester);
      expect(find.text(l.animusSendUnsupported), findsNothing);
      await tester.tap(find.byKey(_sendKey));
      await _pump(tester);
      expect(find.text(l.animusSendUnsupported), findsOneWidget);
      expect(sender.sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('the Details toggle is one button node with its expanded state', (
    tester,
  ) async {
    await connect();
    final l = lookupAppLocalizations(const Locale('en'));
    sender.current = _selection();
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_wrap(sender, connection));
    await _pump(tester);
    expect(
      tester.getSemantics(find.byKey(_detailsKey)),
      isSemantics(
        label: l.animusDetails,
        isButton: true,
        hasTapAction: true,
        hasExpandedState: true,
        isExpanded: false,
      ),
    );
    await _openDetails(tester);
    expect(
      tester.getSemantics(find.byKey(_detailsKey)),
      isSemantics(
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

  testWidgets('the recovery review is under Details only after a failed or '
      'uncertain send', (tester) async {
    await connect();
    final review = _Review();
    addTearDown(review.dispose);
    for (final (status, issue, shown) in [
      (AnimusWorkoutSendStatus.ready, null, false),
      (AnimusWorkoutSendStatus.sent, null, false),
      (
        AnimusWorkoutSendStatus.sent,
        AnimusWorkoutSendIssue.readBackFailed,
        false,
      ),
      (
        AnimusWorkoutSendStatus.unsupported,
        AnimusWorkoutSendIssue.unsupportedWorkout,
        false,
      ),
      (AnimusWorkoutSendStatus.uncertain, AnimusWorkoutSendIssue.network, true),
      (
        AnimusWorkoutSendStatus.needsReview,
        AnimusWorkoutSendIssue.recoveryBlocked,
        true,
      ),
    ]) {
      sender.current = _selection(status: status, issue: issue);
      await tester.pumpWidget(_wrap(sender, connection, review: review));
      await _pump(tester);
      final where = '$status $issue';
      expect(
        find.byKey(const Key('animus-recovery-review')),
        findsNothing,
        reason: '$where front',
      );
      await _openDetails(tester);
      expect(
        find.byKey(const Key('animus-recovery-review')),
        shown ? findsOneWidget : findsNothing,
        reason: '$where details',
      );
      await tester.pumpWidget(const SizedBox());
    }
    expect(review.comparisons, 0);
    expect(review.adoptions, isEmpty);
    expect(sender.sent, isEmpty);
  });

  testWidgets('all four locales hold at the layout sizes, Details open', (
    tester,
  ) async {
    await connect();
    for (final width in const [320.0, 412.0]) {
      for (final textScale in const [1.0, 2.0]) {
        setPhone(tester, width: width, textScale: textScale);
        for (final code in ['en', 'de', 'es', 'it']) {
          for (final selection in [
            _selection(
              status: AnimusWorkoutSendStatus.needsReview,
              issue: AnimusWorkoutSendIssue.invalidValues,
              serverReason: 'measurement_mismatch',
            ),
            _selection(
              status: AnimusWorkoutSendStatus.needsReview,
              issue: AnimusWorkoutSendIssue.capabilityMissing,
            ),
            _selection(
              status: AnimusWorkoutSendStatus.unsupported,
              issue: AnimusWorkoutSendIssue.unsupportedWorkout,
            ),
            _selection(
              status: AnimusWorkoutSendStatus.sent,
              issue: AnimusWorkoutSendIssue.readBackFailed,
            ),
          ]) {
            final where =
                '${width.round()}dp ${textScale}x $code '
                '${selection.status.name} ${selection.issue?.name}';
            sender.current = selection;
            await tester.pumpWidget(
              _wrap(sender, connection, locale: Locale(code)),
            );
            await _pump(tester);
            expect(tester.takeException(), isNull, reason: where);
            expectNoSplitWords(
              tester,
              within: find.byKey(const Key('animus-workout-send')),
              where: where,
            );
            await _openDetails(tester);
            expect(tester.takeException(), isNull, reason: '$where details');
            await tester.pumpWidget(const SizedBox());
          }
        }
      }
    }
  });
}
