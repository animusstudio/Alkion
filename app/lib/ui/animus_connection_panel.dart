import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../animus/connection.dart';
import '../animus/workout_send.dart';
import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../widgets/w_dialog.dart';
import 'sync/animus_sign_in.dart';
import 'profile_rows.dart';

/// Optional, foreground-only connection controls. Absent providers keep legacy
/// local screen harnesses and the account-free Profile unchanged.
///
/// The front is one status row ("Connected as …" or the sign-in state), then
/// Disconnect when an account is connected, or Connect, with Reconnect for a
/// saved connection while disconnected. The account and space, the access
/// check and the remaining actions are under Details. While a sign-in waits
/// for confirmation, its account and space stay on the front.
class AnimusConnectionPanel extends StatefulWidget {
  const AnimusConnectionPanel({super.key});

  @override
  State<AnimusConnectionPanel> createState() => _AnimusConnectionPanelState();
}

class _AnimusConnectionPanelState extends State<AnimusConnectionPanel> {
  bool _details = false;

  @override
  Widget build(BuildContext context) {
    final connection = context.watch<AnimusConnectionController?>();
    if (connection == null) return const SizedBox.shrink();
    final sender = context.watch<AnimusWorkoutSendPort?>();
    return ListenableBuilder(
      listenable: Listenable.merge([connection, if (sender != null) sender]),
      builder: (context, _) {
        if (connection.state == AnimusConnectionState.disabled) {
          return const SizedBox.shrink();
        }
        final l = AppLocalizations.of(context);
        final tokens = context.tokens;
        final state = connection.state;
        final confirming = state == AnimusConnectionState.awaitingConfirmation;
        final account = connection.identity;
        final connected =
            account != null &&
            connection.confirmed &&
            state == AnimusConnectionState.verified;
        final note = WorkoutType.body(size: 12, color: tokens.dim);
        final actions = <Widget>[
          if (confirming) ...[
            _Action(
              label: l.animusConfirm,
              onTap: connection.busy ? null : connection.confirm,
            ),
            _Action(label: l.commonCancel, onTap: connection.cancel),
          ] else if (connection.busy) ...[
            _Action(label: l.commonCancel, onTap: connection.cancel),
          ] else if (account != null) ...[
            _Action(
              label: l.animusDisconnect,
              onTap: () => _disconnect(connection),
            ),
          ] else ...[
            _Action(label: l.animusConnect, onTap: connection.connect),
            // A saved connection is restored only on this tap.
            if (state == AnimusConnectionState.disconnected)
              _Action(label: l.animusRestore, onTap: connection.restore),
          ],
        ];
        // A labelled group, as Profile's settings are: the status as text
        // inset 16 dp, then the actions as hairline rows.
        return Column(
          key: const Key('animus-connection-panel'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The in-app sign-in screens, registered next to Connect.
            AnimusSignInHost(
              connection: () => connection,
              child: const SizedBox.shrink(),
            ),
            const ProfileGroupLabel('Animus'),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                profileInset,
                12,
                profileInset,
                12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      connected
                          ? _connectedAs(l, connection)
                          : _status(l, connection),
                      key: const Key('animus-status'),
                      style: WorkoutType.body(size: 14, color: tokens.text),
                    ),
                  ),
                  if (confirming && account != null) ...[
                    _AccountAndSpace(connection),
                    const SizedBox(height: 8),
                    Text(
                      l.animusConfirmBody,
                      style: WorkoutType.body(size: 14, color: tokens.dim),
                    ),
                  ],
                ],
              ),
            ),
            if (state != AnimusConnectionState.misconfigured) ...[
              const ProfileHairline(),
              ...actions,
              if (sender?.busy == true)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    profileInset,
                    12,
                    profileInset,
                    12,
                  ),
                  child: Text(l.animusSendConnectionBusy, style: note),
                ),
              if (!confirming) ...[
                _detailsToggle(l, tokens),
                Fold(
                  open: _details,
                  child: _details
                      ? _detailsBody(l, connection, connected: connected)
                      : null,
                ),
              ],
            ],
          ],
        );
      },
    );
  }

  Future<void> _disconnect(AnimusConnectionController connection) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showWConfirm(
      context,
      title: l.animusDisconnect,
      message: l.animusDisconnectBody,
      confirmLabel: l.animusDisconnect,
    );
    if (confirmed == true && mounted) await connection.disconnect();
  }

  /// Merged, so the one focusable node is the row with its label and
  /// expanded state.
  Widget _detailsToggle(AppLocalizations l, WorkoutTokens tokens) =>
      MergeSemantics(
        child: Semantics(
          expanded: _details,
          child: ProfileRow(
            key: const Key('animus-details'),
            title: l.animusDetails,
            onTap: () => setState(() => _details = !_details),
            trailing: FoldChevron(
              open: _details,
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
      );

  /// The account and space, the result of the access check, the check
  /// itself, a change of account, and what sending does.
  Widget _detailsBody(
    AppLocalizations l,
    AnimusConnectionController connection, {
    required bool connected,
  }) {
    final tokens = context.tokens;
    final account = connection.identity;
    final note = WorkoutType.body(size: 12, color: tokens.dim);
    return Column(
      key: const Key('animus-details-body'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (account != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              profileInset,
              12,
              profileInset,
              12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The front says "Connected as"; the check's result is here.
                if (connected)
                  Text(
                    _status(l, connection),
                    key: const Key('animus-access'),
                    style: WorkoutType.body(size: 14, color: tokens.text),
                  ),
                _AccountAndSpace(connection),
              ],
            ),
          ),
        if (!connection.busy) ...[
          if (account != null) ...[
            _Action(label: l.animusVerify, onTap: connection.verify),
            _Action(label: l.animusChangeAccount, onTap: connection.connect),
          ] else
            // Also revokes a saved connection that was not restored.
            _Action(
              label: l.animusDisconnect,
              onTap: () => _disconnect(connection),
            ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(
            profileInset,
            12,
            profileInset,
            12,
          ),
          child: Text(l.animusReadOnly, style: note),
        ),
      ],
    );
  }
}

/// The account's name, its issuer and subject, and the data space. Trusted
/// issuer and subject remain visible even when a provider label is absent,
/// duplicated or misleading.
class _AccountAndSpace extends StatelessWidget {
  const _AccountAndSpace(this.connection);
  final AnimusConnectionController connection;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final account = connection.identity!;
    final text = WorkoutType.body(size: 14, color: tokens.text);
    final note = WorkoutType.body(size: 12, color: tokens.dim);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Text(l.animusAccount, style: note),
        if (account.displayName case final String name when name.isNotEmpty)
          Text(name, style: text),
        Text(
          '${account.issuer}\n${account.subject}',
          key: const Key('animus-account-identity'),
          style: note,
        ),
        const SizedBox(height: 8),
        Text(l.animusDataSpace, style: note),
        Text(
          connection.dataSpaceId ?? '',
          key: const Key('animus-data-space'),
          style: WorkoutType.body(size: 12, color: tokens.text),
        ),
      ],
    );
  }
}

String _connectedAs(AppLocalizations l, AnimusConnectionController connection) {
  final name = connection.identity?.displayName;
  return name == null || name.isEmpty
      ? l.animusConnected
      : l.animusConnectedAs(name);
}

String _status(AppLocalizations l, AnimusConnectionController connection) {
  return switch (connection.state) {
    AnimusConnectionState.disabled => '',
    AnimusConnectionState.misconfigured => l.animusMisconfigured,
    AnimusConnectionState.disconnected =>
      connection.issue == AnimusConnectionIssue.serverSignOutUnconfirmed
          ? l.animusSignOutUnconfirmed
          : l.animusDisconnected,
    AnimusConnectionState.authenticating =>
      connection.browserSignIn ? l.animusAuthenticating : l.animusSignInRunning,
    AnimusConnectionState.awaitingConfirmation => l.animusAwaitingConfirmation,
    AnimusConnectionState.verifying => l.animusVerifying,
    AnimusConnectionState.verified => l.animusVerified,
    AnimusConnectionState.accessDenied => l.animusAccessDenied,
    AnimusConnectionState.cancelled => l.animusCancelled,
    AnimusConnectionState.timedOut => l.animusSignInTimedOut,
    AnimusConnectionState.unavailable => switch (connection.issue) {
      AnimusConnectionIssue.secureStorageUnavailable =>
        l.animusSecureStorageUnavailable,
      AnimusConnectionIssue.accountChanged => l.animusAccountChanged,
      AnimusConnectionIssue.differentAccount => l.animusDifferentAccount,
      AnimusConnectionIssue.sessionExpired => l.animusSessionExpired,
      AnimusConnectionIssue.offline => l.animusOffline,
      AnimusConnectionIssue.timeout => l.animusTimeout,
      AnimusConnectionIssue.serviceUnavailable => l.animusServiceUnavailable,
      AnimusConnectionIssue.verificationUnavailable =>
        l.animusVerificationUnavailable,
      AnimusConnectionIssue.invalidResponse ||
      AnimusConnectionIssue.invalidAuthentication => l.animusInvalidResponse,
      AnimusConnectionIssue.signInRefused => l.animusSignInRefusedStatus,
      AnimusConnectionIssue.signInUnsupported =>
        l.animusSignInUnsupportedStatus,
      _ => l.animusUnavailable,
    },
  };
}

/// One connection action: a hairline row with the shared press state.
class _Action extends StatelessWidget {
  const _Action({required this.label, required this.onTap});
  final String label;
  final Future<void> Function()? onTap;
  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    return ProfileRow(
      title: label,
      onTap: onTap == null ? null : () => onTap(),
    );
  }
}
