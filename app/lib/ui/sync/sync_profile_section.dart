import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../sync/connection.dart';
import '../../widgets/w_action_sheet.dart';
import '../../widgets/w_dialog.dart';
import '../../theme/app_theme.dart';
import '../../theme/typography.dart';
import '../profile_rows.dart';
import 'sync_activity_rows.dart';
import 'sync_copy.dart';
import 'sync_sign_in_screen.dart';

/// Profile's connection group; nothing when no sync controller is in the tree.
class ProfileConnectionSection extends StatelessWidget {
  const ProfileConnectionSection({super.key});

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SyncConnectionController?>();
    if (sync == null) return const SizedBox.shrink();
    return SyncProfileGroup(controller: sync);
  }
}

enum _ManageAction { signInAgain, disconnect, changeServer }

/// One row with the server, the account and the state; a tap opens Disconnect
/// and Change server, or the Sign in screen when there is no connection. While
/// signed in, the label line carries the sync state ([SyncGroupLabel]) and
/// what needs the user shows under the row ([SyncActivityRows]).
class SyncProfileGroup extends StatelessWidget {
  const SyncProfileGroup({super.key, required this.controller});

  final SyncConnectionController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final l = AppLocalizations.of(context);
      final record = controller.connection;
      final phase = controller.phase;
      final connected = phase == SyncConnectionPhase.connected;
      final signInAgain = phase == SyncConnectionPhase.signInAgain;
      final known = record != null;
      // A Disconnect (or a read at open) that failed says so; a connection
      // whose tokens could not be removed is still a connection.
      final error = phase == SyncConnectionPhase.failed
          ? controller.error
          : null;
      final stillSignedIn = error != null && record?.signedIn == true;
      return ProfileGroup(
        key: const Key('sync-profile-group'),
        label: l.syncGroup,
        heading: record?.signedIn == true ? SyncGroupLabel(l.syncGroup) : null,
        children: [
          ProfileRow(
            key: const Key('sync-profile-row'),
            title: known ? record.serverName : l.syncRowNone,
            sub: !known
                ? l.syncRowNoneSub
                : syncAccountLabel(record.accountName, record.accountId),
            value: connected || stillSignedIn
                ? l.syncStateConnected
                : signInAgain
                ? l.syncSignInAgainTitle
                : l.syncStateNotConnected,
            opens: true,
            onTap: () =>
                _open(context, connected || signInAgain || stillSignedIn),
          ),
          if (record?.signedIn == true)
            SyncActivityRows(
              onSignInAgain: () => _signInAgain(context),
              onChangeServer: () => _changeServer(context),
              onDisconnect: () => _disconnect(context),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                profileInset,
                12,
                profileInset,
                12,
              ),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  syncErrorSentence(l, error, address: controller.addressError),
                  key: const Key('sync-profile-error'),
                  style: WorkoutType.body(
                    size: 14,
                    color: context.tokens.danger,
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  Future<void> _open(BuildContext context, bool manage) async {
    if (!manage) {
      await _signIn(context);
      return;
    }
    final l = AppLocalizations.of(context);
    final record = controller.connection;
    final choice = await showWActionSheet<_ManageAction>(
      context,
      title: record?.serverName ?? l.syncGroup,
      actions: [
        if (controller.phase == SyncConnectionPhase.signInAgain)
          WSheetAction(
            label: l.syncSignInAgainTitle,
            value: _ManageAction.signInAgain,
          ),
        WSheetAction(
          label: l.syncChangeServer,
          value: _ManageAction.changeServer,
        ),
        WSheetAction(
          label: l.syncDisconnect,
          value: _ManageAction.disconnect,
          destructive: true,
        ),
      ],
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case _ManageAction.signInAgain:
        await _signInAgain(context);
      case _ManageAction.changeServer:
        await _changeServer(context);
      case _ManageAction.disconnect:
        await _disconnect(context);
    }
  }

  Future<void> _signInAgain(BuildContext context) async {
    final address = controller.connection?.address.toString();
    if (address != null) unawaited(controller.connect(address));
    await _push(context, initialAddress: address);
  }

  Future<void> _changeServer(BuildContext context) async {
    controller.changeServer();
    await _push(context, openAddress: true);
  }

  Future<void> _disconnect(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showWConfirm(
      context,
      title: l.syncDisconnect,
      message: l.syncDisconnectBody(controller.connection?.serverName ?? ''),
      confirmLabel: l.syncDisconnect,
    );
    if (confirmed == true) await controller.disconnect();
  }

  Future<void> _signIn(BuildContext context) async {
    // A failure left from an earlier attempt is not this one's.
    if (controller.phase == SyncConnectionPhase.failed) {
      await controller.cancel();
    }
    if (!context.mounted) return;
    await _push(
      context,
      initialAddress: controller.connection?.address.toString(),
    );
  }

  Future<void> _push(
    BuildContext context, {
    String? initialAddress,
    bool openAddress = false,
  }) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SyncSignInScreen(
        controller: controller,
        initialAddress: initialAddress,
        openAddress: openAddress,
      ),
    ),
  );
}
