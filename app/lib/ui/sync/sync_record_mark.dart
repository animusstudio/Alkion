import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../domain/local_action.dart';
import '../../l10n/app_localizations.dart';
import '../../sync/engine/sync_engine.dart';
import '../../sync/engine/sync_storage.dart';
import '../../theme/alkion_icon.dart';
import '../../theme/app_theme.dart';
import '../../theme/press_feedback.dart';
import '../../theme/typography.dart';
import '../../widgets/fit_label.dart';
import '../../widgets/w_action_sheet.dart';
import '../../widgets/w_dialog.dart';
import '../../widgets/w_toast.dart';
import 'sync_activity.dart';

/// The one mark a synced record carries where it is listed and opened
/// (sync engine plan E-A31, E-A18): a small glyph and a few words, only
/// when the record's change was not accepted, a server copy waits, the
/// server lost it, its change waited more than a day, or what shows came
/// from the server after both sides changed it. A tap opens
/// [showSyncRecordSheet]. With sync off, or nothing to say, it takes no
/// space.
class SyncRecordMark extends StatelessWidget {
  const SyncRecordMark({
    super.key,
    required this.kind,
    required this.id,
    this.padding = const EdgeInsets.only(top: 4),
  });

  final RecordKind kind;
  final String id;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final notes = context.select<SyncActivity?, SyncRecordNotes?>(
      (a) => a?.notesFor(kind, id),
    );
    if (notes == null) return const SizedBox.shrink();
    return SyncNotesMark(
      key: ValueKey('sync-mark-${kind.name}-$id'),
      notes: notes,
      padding: padding,
    );
  }
}

/// [SyncRecordMark] for notes already looked up (settings).
class SyncNotesMark extends StatelessWidget {
  const SyncNotesMark({
    super.key,
    required this.notes,
    this.padding = const EdgeInsets.only(top: 4),
  });

  final SyncRecordNotes notes;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final headline = notes.headline;
    final quiet = headline.kind == SyncNoteKind.updatedFromServer;
    final color = quiet ? tokens.dim : tokens.caution;
    return Padding(
      padding: padding,
      child: Semantics(
        button: true,
        label: syncNoteLabel(l, headline.kind),
        excludeSemantics: true,
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            alignment: Alignment.centerLeft,
            shape: const RoundedRectangleBorder(),
          ).copyWith(overlayColor: pressOverlay(tokens)),
          onPressed: () => showSyncRecordSheet(context, notes),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AlkionIcon(AlkionGlyph.cloud, size: 14, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: FitLabel(
                  syncNoteLabel(l, headline.kind),
                  maxLines: 2,
                  style: WorkoutType.body(size: 12, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The mark's few words.
String syncNoteLabel(AppLocalizations l, SyncNoteKind kind) => switch (kind) {
  SyncNoteKind.rejected => l.syncMarkRejected,
  SyncNoteKind.missing => l.syncMarkMissing,
  SyncNoteKind.keptAside => l.syncMarkKeptAside,
  SyncNoteKind.heldBack || SyncNoteKind.waitingLong => l.syncMarkWaiting,
  SyncNoteKind.updatedFromServer => l.syncMarkUpdated,
};

/// One plain sentence per note.
String syncNoteSentence(AppLocalizations l, SyncNote note) =>
    switch (note.kind) {
      SyncNoteKind.rejected => switch (note.reason) {
        'duplicate' => l.syncNoteRejectedDuplicate,
        'missing_reference' => l.syncNoteRejectedMissing,
        'not_allowed' => l.syncNoteRejectedNotAllowed,
        'too_large' => l.syncNoteRejectedTooLarge,
        'invalid_body' => l.syncNoteRejectedUnreadable,
        _ => l.syncNoteRejected,
      },
      SyncNoteKind.missing => l.syncNoteMissing,
      SyncNoteKind.keptAside => switch (note.reason) {
        'localWork' => l.syncNoteKeptEdited,
        'missingDependency' => l.syncNoteKeptWaitsFor,
        'unknownBody' => l.syncNoteKeptNewerApp,
        _ => l.syncNoteKeptUnreadable,
      },
      SyncNoteKind.heldBack => l.syncNoteHeldBack,
      SyncNoteKind.waitingLong => l.syncNoteWaitingLong,
      SyncNoteKind.updatedFromServer => l.syncNoteUpdated,
    };

enum _Action { useServer, useMine, sendAgain }

/// The one sheet for a record's notes: what happened in plain words, the
/// server's own text when it sent one, and the actions that resolve it.
Future<void> showSyncRecordSheet(
  BuildContext context,
  SyncRecordNotes notes,
) async {
  final activity = context.read<SyncActivity?>();
  if (activity == null) return;
  final l = AppLocalizations.of(context);
  final tokens = context.tokens;
  final rejected = notes.of(SyncNoteKind.rejected);
  final kept = notes.of(SyncNoteKind.keptAside);
  final canUseServer =
      rejected != null ||
      (kept != null && kept.reason == KeptAsideReason.localWork.name);
  final choice = await showWActionSheet<_Action>(
    context,
    title: syncNoteLabel(l, notes.headline.kind),
    content: Padding(
      key: const Key('sync-record-sheet'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final note in notes.notes) ...[
            Text(
              syncNoteSentence(l, note),
              style: WorkoutType.body(size: 14, color: tokens.text),
            ),
            if (note.serverText case final text?) ...[
              const SizedBox(height: 4),
              Text(
                l.syncNoteServerSays(text),
                key: const Key('sync-record-server-text'),
                style: WorkoutType.body(size: 13, color: tokens.dim),
              ),
            ],
            const SizedBox(height: 10),
          ],
        ],
      ),
    ),
    actions: [
      if (canUseServer)
        WSheetAction(label: l.syncUseServerVersion, value: _Action.useServer),
      if (notes.of(SyncNoteKind.updatedFromServer) != null)
        WSheetAction(label: l.syncRestoreMyVersion, value: _Action.useMine),
      if (notes.of(SyncNoteKind.missing) != null)
        WSheetAction(
          label: l.syncSendEverythingAgain,
          value: _Action.sendAgain,
        ),
    ],
  );
  if (choice == null || !context.mounted) return;
  if (choice == _Action.sendAgain) {
    await confirmSendEverythingAgain(context, activity);
    return;
  }
  if (choice == _Action.useServer) {
    // The phone's version is replaced: ask first, and say it comes back.
    final confirmed = await showWConfirm(
      context,
      title: l.syncUseServerVersionTitle,
      message: l.syncUseServerVersionBody,
      confirmLabel: l.syncUseServerVersion,
    );
    if (confirmed != true || !context.mounted) return;
  }
  final outcome = choice == _Action.useServer
      ? await activity.useServerVersion(notes)
      : await activity.useMine(notes);
  if (context.mounted) _outcome(context, outcome);
}

void _outcome(BuildContext context, SyncRecordActionOutcome outcome) {
  final l = AppLocalizations.of(context);
  final text = switch (outcome) {
    SyncRecordActionOutcome.done => null,
    SyncRecordActionOutcome.noServerRecord => l.syncActionNoServerRecord,
    SyncRecordActionOutcome.refused => l.syncActionRefused,
    SyncRecordActionOutcome.nothingToUse ||
    SyncRecordActionOutcome.changedSinceShown => l.syncActionNothingToRestore,
    SyncRecordActionOutcome.placeTaken ||
    SyncRecordActionOutcome.unknownRecord ||
    SyncRecordActionOutcome.failed => l.syncActionFailed,
    // A change without an answer, a cycle running, or the record open in
    // an editor or a workout: it can be done a little later.
    _ => l.syncActionBusy,
  };
  if (text != null) showWToast(context, text, error: true);
}

/// Send everything again, after a confirmation that says what it does.
Future<void> confirmSendEverythingAgain(
  BuildContext context,
  SyncActivity activity,
) async {
  final l = AppLocalizations.of(context);
  final confirmed = await showWConfirm(
    context,
    title: l.syncSendEverythingAgain,
    message: l.syncSendEverythingAgainBody,
    confirmLabel: l.syncSendEverythingAgainConfirm,
  );
  if (confirmed == true) await activity.sendEverythingAgain();
}
