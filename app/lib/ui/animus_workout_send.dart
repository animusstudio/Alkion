import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../animus/connection.dart';
import '../animus/contracts.dart';
import '../animus/recovery_review.dart';
import '../animus/workout_send.dart';
import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';
import '../widgets/w_dialog.dart';
import 'animus_recovery_review.dart';

/// What the front of a History send says when it did not go through: five
/// failures that another try may fix, one that it does not, and a workout
/// that can never be sent.
enum AnimusSendMessage {
  /// Animus could not be reached; trying again may work.
  offline,

  /// The connection is not confirmed, or Animus refused the sign-in after
  /// its one refresh (401): Reconnect in Profile.
  signInAgain,

  /// Another account or space, or access was taken away: nothing more is
  /// sent from this workout.
  wrongAccount,

  /// Animus does not take this workout yet; the same request is sent again
  /// after it is updated.
  needsUpdate,

  /// Anything else, unknown errors included. The reason stays under Details.
  failed,

  /// A failure another try does not fix, such as values the server refused,
  /// a conflict with what the server holds (409) or a recovery review that
  /// must come first: Details says why.
  failedDetails,

  /// Refused before any request, and refused again on every try: the
  /// workout stays on this device. Never offered as something to try again.
  staysLocal,
}

/// Whether [selection] can be sent or tried again, a connection aside.
bool animusSendRetryable(AnimusWorkoutSelection? selection) =>
    selection == null ||
    selection.issue != AnimusWorkoutSendIssue.recoveryBlocked &&
        (selection.selectionId.isEmpty || selection.canRetry);

/// Whether [message] is one that another try may fix, so the front offers
/// Try again.
bool animusSendOffersRetry(AnimusSendMessage? message) =>
    message != null &&
    message != AnimusSendMessage.staysLocal &&
    message != AnimusSendMessage.failedDetails;

/// The one mapping from a send's state to its front message, or null when
/// there is nothing to report ([selection] ready, sending or sent).
/// [localFailure] is a local read or send error with no durable state. A
/// failure that cannot be tried again never reads as one that can.
///
/// A server refusal reads by its stored issue and HTTP status
/// (`httpStatus`); the issue already holds what a stable `reason` says
/// (`serverReason`). The captured refusals tell these apart:
/// - 401 that survived the one token refresh: sign in again, not another
///   account;
/// - 403: another account or space, or access taken away. A definition the
///   server does not have answers the same 403 with the same body as
///   another data space, so it reads the same;
/// - 409: the frozen bytes conflict with what the server holds (a deleted
///   definition, a stale definition revision, an operation reused with
///   other bytes), and a retry sends the same bytes: Details, no Try again.
AnimusSendMessage? animusSendMessage(
  AnimusWorkoutSelection? selection, {
  bool localFailure = false,
}) {
  final status = selection?.status;
  if (selection == null ||
      status == AnimusWorkoutSendStatus.ready && selection.issue == null) {
    return localFailure ? AnimusSendMessage.failed : null;
  }
  if (status == AnimusWorkoutSendStatus.sending ||
      status == AnimusWorkoutSendStatus.sent) {
    return null;
  }
  final message = switch (selection.issue) {
    AnimusWorkoutSendIssue.network => AnimusSendMessage.offline,
    AnimusWorkoutSendIssue.notConnected => AnimusSendMessage.signInAgain,
    AnimusWorkoutSendIssue.accessDenied when selection.httpStatus == 401 =>
      AnimusSendMessage.signInAgain,
    AnimusWorkoutSendIssue.accessDenied ||
    AnimusWorkoutSendIssue.differentScope => AnimusSendMessage.wrongAccount,
    AnimusWorkoutSendIssue.capabilityMissing => AnimusSendMessage.needsUpdate,
    AnimusWorkoutSendIssue.unsupportedWorkout ||
    AnimusWorkoutSendIssue.unsupportedDefinition ||
    AnimusWorkoutSendIssue.missingTimeEvidence ||
    AnimusWorkoutSendIssue.requestTooLarge ||
    AnimusWorkoutSendIssue.retiredSendRecords => AnimusSendMessage.staysLocal,
    // Refused locally before anything was frozen: refused again every time.
    AnimusWorkoutSendIssue.invalidValues
        when status == AnimusWorkoutSendStatus.unsupported =>
      AnimusSendMessage.staysLocal,
    AnimusWorkoutSendIssue.dependencyFailed when selection.httpStatus == 409 =>
      AnimusSendMessage.failedDetails,
    _ => AnimusSendMessage.failed,
  };
  return animusSendOffersRetry(message) && !animusSendRetryable(selection)
      ? AnimusSendMessage.failedDetails
      : message;
}

String animusSendMessageText(AppLocalizations l, AnimusSendMessage message) =>
    switch (message) {
      AnimusSendMessage.offline => l.animusSendOffline,
      AnimusSendMessage.signInAgain => l.animusSendSignInAgain,
      AnimusSendMessage.wrongAccount => l.animusSendWrongAccount,
      AnimusSendMessage.needsUpdate => l.animusSendNeedsUpdate,
      AnimusSendMessage.failed => l.animusSendFailed,
      AnimusSendMessage.failedDetails => l.animusSendFailedDetails,
      AnimusSendMessage.staysLocal => l.animusSendUnsupported,
    };

/// One expanded History workout. Reading its status is local-only; sending
/// always passes through one confirmation. The front shows Send, Sent or
/// Try again and one plain message; the account, the reason, the copy check
/// and the recovery review are under Details.
class AnimusWorkoutSendPanel extends StatefulWidget {
  const AnimusWorkoutSendPanel({
    super.key,
    required this.sessionId,
    this.onOpenProfile,
  });

  final String sessionId;
  final VoidCallback? onOpenProfile;

  @override
  State<AnimusWorkoutSendPanel> createState() => _AnimusWorkoutSendPanelState();
}

class _AnimusWorkoutSendPanelState extends State<AnimusWorkoutSendPanel> {
  AnimusWorkoutSendPort? _sender;
  AnimusConnectionController? _connection;
  AnimusWorkoutSelection? _selection;

  /// The last refusal of `select`: nothing was frozen, so no later read
  /// returns it; shown while no frozen selection exists, until the
  /// connection changes or a send starts or ends.
  AnimusWorkoutSelection? _refusal;

  /// What the last notifications showed, to see a change in them.
  bool? _senderBusy;
  Object? _connectionSeen;
  bool _working = false;
  bool _localFailure = false;
  bool _details = false;
  int _readEpoch = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sender = context.read<AnimusWorkoutSendPort?>();
    final connection = context.read<AnimusConnectionController?>();
    if (identical(sender, _sender) && identical(connection, _connection)) {
      return;
    }
    _sender?.removeListener(_senderChanged);
    _connection?.removeListener(_connectionChanged);
    _sender = sender;
    _connection = connection;
    _sender?.addListener(_senderChanged);
    _connection?.addListener(_connectionChanged);
    _selection = null;
    _refusal = null;
    _senderBusy = sender?.busy;
    _connectionSeen = _connectionState(connection);
    _refresh();
  }

  static Object? _connectionState(AnimusConnectionController? connection) => (
    connection?.state,
    connection?.confirmed,
    connection?.identity?.issuer,
    connection?.identity?.subject,
  );

  /// A send started or ended: a refusal from before it no longer holds. The
  /// notification that ends this panel's own `select` comes before its
  /// refusal is kept, and the sender was not seen busy before it.
  void _senderChanged() {
    final busy = _sender?.busy;
    if (busy != _senderBusy) {
      _senderBusy = busy;
      _refusal = null;
    }
    _refresh();
  }

  /// A connect, disconnect or another account: a refusal such as "Can't
  /// reach Animus" no longer holds.
  void _connectionChanged() {
    final seen = _connectionState(_connection);
    if (seen != _connectionSeen) {
      _connectionSeen = seen;
      _refusal = null;
    }
    _refresh();
  }

  Future<void> _refresh() async {
    final sender = _sender;
    final epoch = ++_readEpoch;
    if (sender == null) return;
    try {
      final selection = await sender.selectionFor(widget.sessionId);
      if (!mounted || epoch != _readEpoch) return;
      setState(() {
        _selection = selection;
        _localFailure = false;
      });
    } catch (_) {
      if (mounted && epoch == _readEpoch) {
        setState(() => _localFailure = true);
      }
    }
  }

  Future<void> _send() async {
    final sender = _sender;
    final connection = _connection;
    if (_working ||
        sender == null ||
        sender.busy ||
        connection == null ||
        connection.busy ||
        !connection.confirmed ||
        connection.identity == null) {
      return;
    }
    setState(() => _working = true);
    try {
      // A nonempty ID is durable. Retry never selects current mutable history.
      var selection = _selection;
      if (selection == null || selection.selectionId.isEmpty) {
        selection = await sender.select(widget.sessionId);
      } else {
        selection = await sender.selectionFor(widget.sessionId) ?? selection;
      }
      if (!mounted) return;
      final frozen = selection.selectionId.isNotEmpty;
      setState(() {
        if (frozen) _selection = selection;
        _refusal = frozen ? null : selection;
        _localFailure = false;
      });
      if (!selection.canRetry) return;
      final account = connection.identity;
      if (account == null || !connection.confirmed) return;
      final l = AppLocalizations.of(context);
      final verifyingCopy = selection.status == AnimusWorkoutSendStatus.sent;
      final confirmed = await showWConfirm(
        context,
        title: verifyingCopy
            ? l.animusSendVerifyCopy
            : l.animusSendConfirmTitle,
        message: verifyingCopy
            ? l.animusSendVerifyConfirmBody(
                _accountLabel(account),
                connection.dataSpaceId ?? '',
                _scope(l, selection).join('\n'),
              )
            : l.animusSendConfirmBody(_what(l, selection)),
        confirmLabel: verifyingCopy ? l.animusSendVerifyCopy : l.animusSend,
      );
      if (confirmed != true || !mounted) return;
      // The sender rechecks the frozen binding and connection epoch as well.
      if (!connection.confirmed ||
          connection.identity?.sameAccount(account) != true) {
        return;
      }
      await sender.send(selection);
      await _refresh();
    } catch (_) {
      // Raw exceptions can contain transport/internal details. Durable status
      // remains the source of truth; local failure never claims a remote result.
      if (mounted) {
        await _refresh();
        if (mounted) setState(() => _localFailure = true);
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  void dispose() {
    ++_readEpoch;
    _sender?.removeListener(_senderChanged);
    _connection?.removeListener(_connectionChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sender = _sender;
    final connection = _connection;
    final review = context.watch<AnimusRecoveryReviewPort?>();
    if (sender == null ||
        connection == null ||
        connection.state == AnimusConnectionState.disabled) {
      return const SizedBox.shrink();
    }
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final selection = _selection ?? _refusal;
    final status = selection?.status;
    final account = connection.identity;
    final connected = connection.confirmed && account != null;
    final busy =
        _working || sender.busy || connection.busy || review?.busy == true;
    final message = animusSendMessage(selection, localFailure: _localFailure);
    final sent = status == AnimusWorkoutSendStatus.sent;
    final allowed = connected && !busy && animusSendRetryable(selection);
    final canSend =
        allowed &&
        !sent &&
        message != AnimusSendMessage.staysLocal &&
        message != AnimusSendMessage.failedDetails;
    final front = status == AnimusWorkoutSendStatus.sending
        ? l.animusSendSending
        : message == null
        ? null
        : animusSendMessageText(l, message);
    final dim = WorkoutType.body(size: 12, color: tokens.dim);
    final body = WorkoutType.body(size: 14, color: tokens.text);
    return Column(
      key: const Key('animus-workout-send'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l.animusSavedLocally,
          key: const Key('animus-saved-locally'),
          style: dim,
        ),
        if (_working && selection == null)
          Text(l.animusSendPreparing, style: body),
        if (front != null)
          Semantics(
            liveRegion: true,
            child: Text(
              front,
              key: const Key('animus-workout-send-status'),
              style: body,
            ),
          ),
        if (sender.busy &&
            !_working &&
            status != AnimusWorkoutSendStatus.sending)
          Text(l.animusSendBusy, style: dim),
        // Sent stays Sent with no connection; nothing asks to connect.
        if (!connected && !sent && message != AnimusSendMessage.signInAgain)
          Text(l.animusSendConnectInProfile, style: dim),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('animus-workout-send-action'),
            onPressed: canSend ? _send : null,
            style: _buttonStyle(tokens),
            child: Text(
              sent
                  ? l.animusSendSent
                  : animusSendOffersRetry(message)
                  ? l.animusSendRetry
                  : l.animusSend,
              style: WorkoutType.body(size: 14),
            ),
          ),
        ),
        if (!connected && !sent && widget.onOpenProfile != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('animus-send-open-profile'),
              onPressed: widget.onOpenProfile,
              child: Text(l.animusSendOpenProfile),
            ),
          ),
        if (connected || selection != null || _localFailure) ...[
          _detailsToggle(l, tokens),
          Fold(
            open: _details,
            child: _details
                ? _detailsBody(
                    l,
                    selection,
                    connected ? account : null,
                    connection.dataSpaceId,
                    verify:
                        allowed &&
                        sent &&
                        !selection!.readBackVerified &&
                        selection.canRetry,
                  )
                : null,
          ),
        ],
      ],
    );
  }

  ButtonStyle _buttonStyle(WorkoutTokens tokens) => TextButton.styleFrom(
    minimumSize: const Size(48, 48),
    foregroundColor: tokens.text,
    disabledForegroundColor: tokens.dim,
  );

  /// Merged, so the one focusable node is the button with its label and
  /// expanded state.
  Widget _detailsToggle(AppLocalizations l, WorkoutTokens tokens) => Align(
    alignment: Alignment.centerLeft,
    child: MergeSemantics(
      child: Semantics(
        expanded: _details,
        child: TextButton(
          key: const Key('animus-workout-send-details'),
          onPressed: () => setState(() => _details = !_details),
          style: _buttonStyle(tokens),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: FitLabel(
                  l.animusDetails,
                  maxLines: 2,
                  style: WorkoutType.body(size: 14),
                ),
              ),
              const SizedBox(width: 8),
              FoldChevron(
                open: _details,
                turns: Directionality.of(context) == TextDirection.rtl
                    ? -0.25
                    : 0.25,
                child: AlkionIcon(
                  AlkionGlyph.chevronRight,
                  size: 16,
                  color: tokens.dim,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// The technical side: the state and its reason, the server's reason, the
  /// account and space, what the selection holds, the copy check and, after
  /// a failed or uncertain send, the recovery review.
  Widget _detailsBody(
    AppLocalizations l,
    AnimusWorkoutSelection? selection,
    AnimusIdentity? account,
    String? space, {
    required bool verify,
  }) {
    final tokens = context.tokens;
    final dim = WorkoutType.body(size: 12, color: tokens.dim);
    final body = WorkoutType.body(size: 12, color: tokens.text);
    final state = selection == null ? null : _detailState(l, selection);
    final issue = selection?.issue;
    final reason = selection?.serverReason;
    final status = selection?.status;
    return Column(
      key: const Key('animus-workout-send-details-body'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state != null)
          Text(
            state,
            key: const Key('animus-workout-send-state'),
            style: WorkoutType.body(size: 14, color: tokens.text),
          ),
        if (issue != null)
          Text(
            _issue(l, issue),
            key: const Key('animus-workout-send-reason'),
            style: dim,
          ),
        if (reason != null)
          Text(
            l.animusSendServerReason(reason),
            key: const Key('animus-workout-send-server-reason'),
            style: dim,
          ),
        if (_localFailure &&
            issue != AnimusWorkoutSendIssue.localCommitUncertain)
          Text(l.animusSendLocalUnavailable, style: dim),
        if (account != null) ...[
          const SizedBox(height: 8),
          Text(l.animusAccount, style: dim),
          if (account.displayName case final String name when name.isNotEmpty)
            Text(name, style: body),
          Text(
            _accountIdentity(account),
            key: const Key('animus-workout-send-account'),
            style: dim,
          ),
          Text(l.animusDataSpace, style: dim),
          Text(
            space ?? '',
            key: const Key('animus-workout-send-space'),
            style: body,
          ),
        ],
        if (selection != null && selection.selectionId.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            _scope(l, selection).join('\n'),
            key: const Key('animus-workout-send-scope'),
            style: dim,
          ),
        ],
        if (verify)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('animus-workout-send-verify'),
              onPressed: _send,
              style: _buttonStyle(tokens),
              child: FitLabel(
                l.animusSendVerifyCopy,
                maxLines: 2,
                style: WorkoutType.body(size: 14),
              ),
            ),
          ),
        if (status == AnimusWorkoutSendStatus.uncertain ||
            status == AnimusWorkoutSendStatus.needsReview)
          AnimusRecoveryReviewPanel(sessionId: widget.sessionId),
      ],
    );
  }
}

/// The short "what is sent" line of the confirmation.
String _what(AppLocalizations l, AnimusWorkoutSelection selection) => [
  [
    if (selection.workoutLabel.isNotEmpty) selection.workoutLabel,
    if (selection.savedDay.isNotEmpty) selection.savedDay,
  ].join(' · '),
  l.animusSendScope(selection.exerciseCount, selection.setCount),
].where((line) => line.isNotEmpty).join('\n');

/// The whole frozen selection, its exercises included.
List<String> _scope(AppLocalizations l, AnimusWorkoutSelection selection) => [
  if (selection.workoutLabel.isNotEmpty) selection.workoutLabel,
  if (selection.savedDay.isNotEmpty) selection.savedDay,
  l.animusSendScope(selection.exerciseCount, selection.setCount),
  ...selection.exerciseNames,
];

String _accountIdentity(AnimusIdentity account) =>
    '${account.issuer}\n${account.subject}';

String _accountLabel(AnimusIdentity account) => [
  if (account.displayName?.isNotEmpty == true) account.displayName!,
  _accountIdentity(account),
].join('\n');

/// The state as Details names it; the front already says ready, sending
/// and a workout that stays on this device.
String? _detailState(AppLocalizations l, AnimusWorkoutSelection selection) =>
    switch (selection.status) {
      AnimusWorkoutSendStatus.ready ||
      AnimusWorkoutSendStatus.sending ||
      AnimusWorkoutSendStatus.unsupported => null,
      AnimusWorkoutSendStatus.sent =>
        selection.readBackVerified ? l.animusSendSentVerified : null,
      AnimusWorkoutSendStatus.uncertain => l.animusSendUncertain,
      AnimusWorkoutSendStatus.needsReview => l.animusSendNeedsReview,
    };

String _issue(
  AppLocalizations l,
  AnimusWorkoutSendIssue issue,
) => switch (issue) {
  AnimusWorkoutSendIssue.notConnected => l.animusSendConnectInProfile,
  AnimusWorkoutSendIssue.differentScope => l.animusSendDifferentScope,
  AnimusWorkoutSendIssue.missingTimeEvidence => l.animusSendMissingTime,
  AnimusWorkoutSendIssue.unsupportedWorkout => l.animusSendUnsupportedWorkout,
  AnimusWorkoutSendIssue.unsupportedDefinition =>
    l.animusSendUnsupportedDefinition,
  AnimusWorkoutSendIssue.invalidValues => l.animusSendInvalidValues,
  AnimusWorkoutSendIssue.capabilityMissing => l.animusSendCapabilityMissing,
  AnimusWorkoutSendIssue.recoveryBlocked => l.animusSendRecoveryBlocked,
  AnimusWorkoutSendIssue.accessDenied => l.animusSendAccessDenied,
  AnimusWorkoutSendIssue.dependencyFailed => l.animusSendDependencyFailed,
  AnimusWorkoutSendIssue.network => l.animusSendNetwork,
  AnimusWorkoutSendIssue.invalidResponse => l.animusSendInvalidResponse,
  AnimusWorkoutSendIssue.localCommitUncertain => l.animusSendLocalUnavailable,
  AnimusWorkoutSendIssue.readBackFailed => l.animusSendReadBackFailed,
  AnimusWorkoutSendIssue.cancelled => l.animusSendCancelled,
  AnimusWorkoutSendIssue.requestTooLarge => l.animusSendTooLarge,
  AnimusWorkoutSendIssue.busy => l.animusSendBusy,
  AnimusWorkoutSendIssue.retiredSendRecords => l.animusSendRetiredSendRecords,
};
