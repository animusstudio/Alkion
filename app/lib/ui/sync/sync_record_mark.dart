import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../catalog_ui/catalog_scope.dart';
import '../../domain/local_action.dart';
import '../../l10n/app_localizations.dart';
import '../../sync/engine/sync_engine.dart';
import '../../sync/engine/sync_storage.dart';
import '../../theme/alkion_icon.dart';
import '../../theme/app_theme.dart';
import '../../theme/press_feedback.dart';
import '../../theme/typography.dart';
import '../../units/unit_service.dart';
import '../../widgets/fit_label.dart';
import '../../widgets/w_action_sheet.dart';
import '../../widgets/w_dialog.dart';
import '../../widgets/w_toast.dart';
import '../today_labels.dart';
import 'sync_activity.dart';
import 'sync_clash_lines.dart';
import 'sync_clash_list.dart';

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
    this.editing = false,
  });

  final RecordKind kind;
  final String id;

  /// The record is open in an editor here, which holds it: Use mine and Keep
  /// could not run, so a clash is left to the mark in the record's list.
  final bool editing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    var notes = context.select<SyncActivity?, SyncRecordNotes?>(
      (a) => a?.notesFor(kind, id),
    );
    if (editing) notes = notes?.withoutClash;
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
    final quiet = headline.kind == SyncNoteKind.changedElsewhere;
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
  SyncNoteKind.changedElsewhere => l.syncMarkChangedElsewhere,
};

/// One plain sentence per note; none for a clash, whose list says it
/// ([SyncClashList]).
String? syncNoteSentence(AppLocalizations l, SyncNote note) =>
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
      SyncNoteKind.changedElsewhere => null,
    };

enum _Action { useServer, useMine, keepCurrent, sendAgain }

/// The one sheet for a record's notes: what happened in plain words, the
/// server's own text when it sent one, and the actions that resolve it. For a
/// clash it lists what differs ([SyncClashList]) over Use mine and Keep
/// what's there now, which answer the whole list; the list is the
/// confirmation.
///
/// The notes can be read again while the sheet is open, and the mark that
/// opened it be gone. So nothing after the sheet needs [context]: an answer
/// always runs, and why it changed nothing is always told.
Future<void> showSyncRecordSheet(
  BuildContext context,
  SyncRecordNotes notes,
) async {
  final activity = context.read<SyncActivity?>();
  if (activity == null) return;
  final host = Navigator.of(context).context;
  final l = AppLocalizations.of(context);
  final tokens = context.tokens;
  final rejected = notes.of(SyncNoteKind.rejected);
  final kept = notes.of(SyncNoteKind.keptAside);
  final canUseServer =
      rejected != null ||
      (kept != null && kept.reason == KeptAsideReason.localWork.name);
  final clashed = notes.of(SyncNoteKind.changedElsewhere) != null;
  final browse = CatalogScope.maybeOf(context)?.bundle.browse;
  final lines = switch (notes.clashes) {
    final clashes? when clashed => syncClashLines(
      clashes,
      l: l,
      units: Provider.of<UnitService?>(context, listen: false) ?? UnitService(),
      muscle: (key) => volumeGroupLabel(context, key, browse),
    ),
    _ => const <SyncClashLine>[],
  };
  final said = [
    for (final note in notes.notes)
      if (syncNoteSentence(l, note) case final sentence?) (note, sentence),
  ];
  final choice = await showWActionSheet<_Action>(
    host,
    pinActions: clashed,
    tall: lines.length > 3,
    title: syncNoteLabel(l, notes.headline.kind),
    content: Column(
      key: const Key('sync-record-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (said.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (note, sentence) in said) ...[
                  Text(
                    sentence,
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
                // The title is about another note then.
                if (clashed)
                  Text(
                    l.syncMarkChangedElsewhere,
                    style: WorkoutType.body(size: 14, color: tokens.text),
                  ),
              ],
            ),
          ),
        if (lines.isNotEmpty) SyncClashList(lines: lines),
      ],
    ),
    actions: [
      if (canUseServer)
        WSheetAction(label: l.syncUseServerVersion, value: _Action.useServer),
      if (clashed) ...[
        WSheetAction(label: l.syncUseMine, value: _Action.useMine),
        WSheetAction(label: l.syncKeepCurrent, value: _Action.keepCurrent),
      ],
      if (notes.of(SyncNoteKind.missing) != null)
        WSheetAction(
          label: l.syncSendEverythingAgain,
          value: _Action.sendAgain,
        ),
    ],
  );
  if (choice == null) return;
  if (choice == _Action.sendAgain) {
    if (host.mounted) await confirmSendEverythingAgain(host, activity);
    return;
  }
  if (choice == _Action.useServer) {
    // The phone's version is replaced: ask first, and say it comes back.
    if (!host.mounted) return;
    final confirmed = await showWConfirm(
      host,
      title: l.syncUseServerVersionTitle,
      message: l.syncUseServerVersionBody,
      confirmLabel: l.syncUseServerVersion,
    );
    if (confirmed != true) return;
  }
  SyncRecordActionOutcome outcome;
  try {
    outcome = switch (choice) {
      _Action.useServer => await activity.useServerVersion(notes),
      _Action.keepCurrent => await activity.keepCurrent(notes),
      _ => await activity.useMine(notes),
    };
  } catch (_) {
    // Sync stopped meanwhile, or the store needs recovery.
    outcome = SyncRecordActionOutcome.failed;
  }
  final text = syncOutcomeText(
    l,
    outcome,
    notes.local.kind,
    clash: choice != _Action.useServer,
  );
  if (text != null && host.mounted) showWToast(host, text, error: true);
}

/// Why an action on a record of [kind] changed nothing, in plain words; null
/// when it was done. [clash] is an answer to the list of a clash, whose
/// words leave sync and the server out.
String? syncOutcomeText(
  AppLocalizations l,
  SyncRecordActionOutcome outcome,
  SyncLocalKind kind, {
  required bool clash,
}) => switch (outcome) {
  SyncRecordActionOutcome.done => null,
  SyncRecordActionOutcome.noServerRecord => l.syncActionNoServerRecord,
  SyncRecordActionOutcome.refused => l.syncActionRefused,
  SyncRecordActionOutcome.nothingToUse => l.syncActionNothingToUse,
  SyncRecordActionOutcome.changedSinceShown => l.syncActionChangedSince,
  SyncRecordActionOutcome.placeTaken => switch (kind) {
    SyncLocalKind.bodyweight => l.syncActionWeighInTaken,
    SyncLocalKind.muscleTarget => l.syncActionGoalTaken,
    _ => l.syncActionFailed,
  },
  SyncRecordActionOutcome.unknownRecord ||
  SyncRecordActionOutcome.failed => l.syncActionFailed,
  // A change without an answer, a cycle running, or the record open in an
  // editor or a workout: it can be done a little later.
  SyncRecordActionOutcome.pendingChange =>
    clash ? l.syncActionInUse : l.syncActionBusy,
};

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
