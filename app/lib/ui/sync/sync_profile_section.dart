import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../sync/connection.dart';
import '../../widgets/w_action_sheet.dart';
import '../../widgets/w_dialog.dart';
import '../animus_connection_panel.dart';
import '../profile_rows.dart';
import 'sync_copy.dart';
import 'sync_sign_in_screen.dart';

/// Profile's connection group. With no sync controller in the tree (the flag
/// is off, which is the default) it is today's Animus connection, unchanged.
class ProfileConnectionSection extends StatelessWidget {
  const ProfileConnectionSection({super.key});

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SyncConnectionController?>();
    if (sync == null) return const AnimusConnectionPanel();
    return SyncProfileGroup(controller: sync);
  }
}

enum _ManageAction { signInAgain, disconnect, changeServer }

/// One row with the server, the account and the state; a tap opens Disconnect
/// and Change server, or the Sign in screen when there is no connection.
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
      return ProfileGroup(
        key: const Key('sync-profile-group'),
        label: l.syncGroup,
        children: [
          ProfileRow(
            key: const Key('sync-profile-row'),
            title: known ? record.serverName : l.syncRowNone,
            sub: !known
                ? l.syncRowNoneSub
                : syncAccountLabel(record.accountName, record.accountId),
            value: connected
                ? l.syncStateConnected
                : signInAgain
                ? l.syncSignInAgainTitle
                : l.syncStateNotConnected,
            opens: true,
            onTap: () => _open(context, connected || signInAgain),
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
        final address = record?.address.toString();
        if (address != null) unawaited(controller.connect(address));
        await _push(context);
      case _ManageAction.changeServer:
        controller.changeServer();
        await _push(context, openAddress: true);
      case _ManageAction.disconnect:
        final confirmed = await showWConfirm(
          context,
          title: l.syncDisconnect,
          message: l.syncDisconnectBody(record?.serverName ?? ''),
          confirmLabel: l.syncDisconnect,
        );
        if (confirmed == true) await controller.disconnect();
    }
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
