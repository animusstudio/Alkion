import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../files/android_documents.dart';
import '../../files/document_access.dart';
import '../../files/publication_directory.dart';
import '../../identity/alkion_identity.dart';
import '../../l10n/app_localizations.dart';
import '../../recovery/backup.dart';
import '../../recovery/profile_move_aside.dart';
import '../../recovery/restore.dart';
import '../../store/local_store.dart';
import '../../theme/alkion_icon.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../theme/workout_canvas.dart';
import '../../util/error_message.dart';
import '../../widgets/busy_row.dart';
import '../../widgets/fit_label.dart';
import '../../widgets/w_dialog.dart';
import '../export_failure.dart';
import 'recovery_app.dart';
import 'recovery_format.dart';

/// Why the stored data cannot be opened.
enum LegacyProfileReason {
  /// The profile holds data from before the catalog (spec D1, D2).
  olderData,

  /// A restore an older build began uses a backup this build cannot restore
  /// (spec D7): a leftover first-start preparation, or a pending restore
  /// whose launch abandonment was refused.
  olderRestore,
}

/// Whether a pending restore's backup is one [service]'s build restores
/// (spec D7). A pending restore that is not is never offered for completion.
bool pendingRestorable(RestoreService service, PendingRestore pending) =>
    restorableUserVersionFor(
      service.schema,
      (pending.intent['backup'] as Map?)?['schema_user_version'],
    );

enum _Kind { refusal, setAside }

/// Shown at launch while no store is open: the stored data can't be opened
/// here (spec D2), or an unfinished restore from an older version was just
/// set aside (spec D7). It follows the system theme and device language,
/// since no settings can be read. The front is plain; the stable category
/// and the technical reason sit behind a collapsed Details section.
///
/// The refusal offers Start new (spec D3: the whole support root moves aside
/// and the normal first start follows), Restore backup (spec D4: Start new,
/// then the first-start fresh restore; never a replace) and Save a copy
/// (spec D9: a raw archive of the stored files to a place the owner picks).
class AlkionLegacyProfileApp extends StatelessWidget {
  const AlkionLegacyProfileApp({
    super.key,
    required Directory this.supportRoot,
    required this.relaunch,
    required void Function(Widget app) this.present,
    this.reason = LegacyProfileReason.olderData,
    this.service,
    this.pending,
    this.documents,
    this.copyDirectory,
  }) : _kind = _Kind.refusal,
       restoreIds = const [];

  /// The notice that [restoreIds], pending restores an older version began,
  /// were abandoned at this launch and not completed. Continue relaunches.
  const AlkionLegacyProfileApp.setAside({
    super.key,
    required this.relaunch,
    required this.restoreIds,
  }) : _kind = _Kind.setAside,
       supportRoot = null,
       present = null,
       reason = LegacyProfileReason.olderRestore,
       service = null,
       pending = null,
       documents = null,
       copyDirectory = null;

  final _Kind _kind;
  final Directory? supportRoot;

  /// Re-runs the whole launch: after Start new it reaches the first start.
  final Future<void> Function() relaunch;

  /// Replaces the app, for a restore that fails after the move.
  final void Function(Widget app)? present;
  final LegacyProfileReason reason;

  /// With [pending]: a restore that stays pending because its abandonment
  /// was refused. Complete is never offered; Keep current data retries the
  /// abandonment.
  final RestoreService? service;
  final PendingRestore? pending;
  final List<String> restoreIds;

  /// The document picker and saver; the platform's when null (none on
  /// Linux, where a path field and the documents directory stand in).
  final DocumentAccess? documents;

  /// Where Save a copy writes its archive before handing it to [documents].
  final Future<Directory> Function()? copyDirectory;

  bool get isSetAside => _kind == _Kind.setAside;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: AlkionIdentity.displayName,
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light, accents[0]),
    darkTheme: buildTheme(Brightness.dark, accents[0]),
    themeMode: ThemeMode.system,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: _LegacyProfileBody(app: this),
  );
}

class _LegacyProfileBody extends StatefulWidget {
  const _LegacyProfileBody({required this.app});
  final AlkionLegacyProfileApp app;
  @override
  State<_LegacyProfileBody> createState() => _LegacyProfileBodyState();
}

class _LegacyProfileBodyState extends State<_LegacyProfileBody> {
  final _path = TextEditingController();
  late final DocumentAccess? _documents =
      widget.app.documents ?? platformDocumentAccess();
  bool _busy = false;
  bool _details = false;
  String? _progress;
  Object? _failure;

  AlkionLegacyProfileApp get _app => widget.app;
  Directory get _root => _app.supportRoot!;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(AppLocalizations l) action) async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await action(l);
    } catch (error) {
      if (mounted) setState(() => _failure = error);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  void _step(String? label) {
    if (mounted) setState(() => _progress = label);
  }

  Future<void> _tell(String title, String message) async {
    if (!mounted) return;
    _step(null);
    await showWDialog<bool>(
      context,
      title: title,
      message: message,
      actions: [
        WDialogAction(
          label: AppLocalizations.of(context).commonOk,
          value: true,
        ),
      ],
    );
  }

  Future<void> _startNew() => _run((l) async {
    final confirmed = await showWConfirm(
      context,
      title: l.alkionLegacyProfileStartConfirmTitle,
      message: l.alkionLegacyProfileStartConfirmBody,
      confirmLabel: l.alkionLegacyProfileStartNew,
    );
    if (confirmed != true || !mounted) return;
    _step(l.alkionLegacyProfileSettingAside);
    await ProfileMoveAside(_root).moveAside();
    await _app.relaunch();
  });

  /// The chosen backup: picked through the documents provider, or typed as
  /// a path where there is none. Null when nothing was chosen.
  Future<({String path, String name})?> _chooseBackup() async {
    final documents = _documents;
    if (documents == null) {
      final path = _path.text.trim();
      return path.isEmpty ? null : (path: path, name: p.basename(path));
    }
    final file = await documents.open(
      maxBytes: maxBackupBytes,
      mimeTypes: const ['*/*'],
    );
    return file == null
        ? null
        : (path: file.path, name: documentLabel(file.name));
  }

  Future<void> _restore() => _run((l) async {
    final chosen = await _chooseBackup();
    if (chosen == null || !mounted) return;
    _step(l.alkionBackupChecking);
    // Checked before anything moves: an older backup, and one holding data
    // this version would refuse to open (backupLegacyProfile), are refused
    // here, with the message the other restore screens show.
    final verified = await verifyBackupFile(File(chosen.path));
    verified.requireWriterVariant();
    _step(null);
    if (!mounted) return;
    final confirmed = await showWConfirm(
      context,
      title: l.alkionLegacyProfileRestoreConfirmTitle,
      message: l.alkionLegacyProfileRestoreConfirmBody(
        chosen.name,
        fmtRecoveryInstant(verified.createdAt, l.localeName),
      ),
      confirmLabel: l.alkionLegacyProfileRestore,
    );
    if (confirmed != true || !mounted) return;
    _step(l.alkionLegacyProfileSettingAside);
    await ProfileMoveAside(_root).moveAside();
    _step(l.alkionRestoreRunning);
    try {
      // The root is now empty: the first-start fresh restore, never a
      // replace. An interruption resumes through the first start.
      final service = RestoreService(_root);
      final fresh = await service.freshState();
      if (fresh == null || !fresh.canStartLocal) {
        throw const StoreException('restore_target_not_empty');
      }
      await service.restore(File(chosen.path));
    } catch (error) {
      // The old data is already set aside; this screen no longer applies.
      _app.present!(
        AlkionRecoveryApp.failed(relaunch: _app.relaunch, error: error),
      );
      return;
    }
    await _app.relaunch();
  });

  static Future<Directory> _platformCopyDirectory() async {
    if (Platform.isAndroid) {
      return (await checkedAndroidPublicationDirectory(
        'document-exports',
      )).createTemp('profile-copy-');
    }
    return getApplicationDocumentsDirectory();
  }

  Future<void> _saveCopy() => _run((l) async {
    _step(l.alkionLegacyProfileSaving);
    final directory = await (_app.copyDirectory ?? _platformCopyDirectory)();
    final copy = await writeProfileCopy(supportRoot: _root, into: directory);
    final documents = _documents;
    if (documents == null) {
      return _tell(
        l.alkionLegacyProfileCopySavedTitle,
        l.alkionLegacyProfileCopySavedBody(copy.path),
      );
    }
    final saved = await documents.save(
      File(copy.path),
      filename: copy.name,
      maxBytes: copy.length,
      mimeType: 'application/x-tar',
    );
    if (saved == null) {
      return _tell(
        l.alkionLegacyProfileCopyCancelledTitle,
        l.alkionLegacyProfileCopyCancelledBody,
      );
    }
    if (saved.readback.length != copy.length ||
        saved.readback.sha256 != copy.sha256) {
      throw DocumentException(
        'document_readback_mismatch',
        originalPath: copy.path,
      );
    }
    await _tell(
      l.alkionLegacyProfileCopySavedTitle,
      l.alkionLegacyProfileCopySavedBody(documentLabel(saved.readback.name)),
    );
  });

  Future<void> _keepCurrent() => _run((l) async {
    await _app.service!.abandon(_app.pending!.restoreId);
    await _app.relaunch();
  });

  Future<void> _continue() => _run((l) => _app.relaunch());

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final app = _app;
    final (title, body, technical, code) = app.isSetAside
        ? (
            l.alkionLegacyProfileSetAsideTitle,
            l.alkionLegacyProfileSetAsideBody,
            l.alkionLegacyProfileSetAsideDetailsBody,
            unrestorableAbandonReason,
          )
        : switch (app.reason) {
            LegacyProfileReason.olderData => (
              l.alkionLegacyProfileTitle,
              l.alkionLegacyProfileBody,
              l.alkionLegacyProfileDetailsBody,
              legacyProfilePreserved,
            ),
            LegacyProfileReason.olderRestore => (
              l.alkionLegacyProfileRestoreTitle,
              l.alkionLegacyProfileRestoreBody,
              l.alkionLegacyProfileRestoreDetailsBody,
              backupTooOld,
            ),
          };
    final failure = _failure == null ? null : _message(l, _failure!);
    Widget action(
      String label,
      Key key,
      Future<void> Function() onPressed, {
      bool primary = false,
    }) {
      const size = Size(AppSpacing.touch, 56);
      final child = Text(label, textAlign: TextAlign.center);
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: primary
            ? FilledButton(
                key: key,
                style: FilledButton.styleFrom(minimumSize: size),
                onPressed: _busy ? null : onPressed,
                child: child,
              )
            : OutlinedButton(
                key: key,
                style: OutlinedButton.styleFrom(minimumSize: size),
                onPressed: _busy ? null : onPressed,
                child: child,
              ),
      );
    }

    final ids = [
      ...app.restoreIds,
      if (app.pending case final pending?) pending.restoreId,
    ];
    return Scaffold(
      backgroundColor: tokens.bg,
      body: WorkoutCanvas(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 48, 24, 32),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ColoredBox(
                  color: tokens.bg,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          key: const Key('legacy-title'),
                          style: WorkoutType.display(
                            size: 28,
                            weight: FontWeight.w500,
                            color: tokens.text,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        body,
                        key: const Key('legacy-body'),
                        style: WorkoutType.body(size: 16, color: tokens.dim),
                      ),
                      if (failure != null) ...[
                        const SizedBox(height: 12),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            failure.message,
                            key: const Key('legacy-failure'),
                            style: WorkoutType.body(
                              size: 14,
                              color: tokens.danger,
                            ),
                          ),
                        ),
                        if (failure.details case final details?)
                          RecoveryErrorDetails(details),
                      ],
                      if (_progress case final progress?)
                        BusyRow(progress, key: const Key('legacy-progress')),
                      const SizedBox(height: 12),
                      if (app.isSetAside)
                        action(
                          l.alkionLegacyProfileContinue,
                          const Key('legacy-continue'),
                          _continue,
                          primary: true,
                        )
                      else ...[
                        if (app.pending != null && app.service != null)
                          action(
                            l.alkionRestoreKeepCurrent,
                            const Key('legacy-keep-current'),
                            _keepCurrent,
                            primary: true,
                          ),
                        action(
                          l.alkionLegacyProfileStartNew,
                          const Key('legacy-start-new'),
                          _startNew,
                          primary: app.pending == null,
                        ),
                        if (_documents == null) ...[
                          // Linux development only: a phone picks the file.
                          const SizedBox(height: 16),
                          Text(
                            l.alkionBackupPathLabel,
                            style: WorkoutType.body(
                              size: 14,
                              color: tokens.dim,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Semantics(
                            label: l.alkionBackupPathLabel,
                            child: TextField(
                              key: const Key('legacy-backup-path'),
                              controller: _path,
                              enabled: !_busy,
                            ),
                          ),
                        ],
                        action(
                          l.alkionLegacyProfileRestore,
                          const Key('legacy-restore'),
                          _restore,
                        ),
                        action(
                          l.alkionLegacyProfileSaveCopy,
                          const Key('legacy-save-copy'),
                          _saveCopy,
                        ),
                      ],
                      const SizedBox(height: AppSpacing.lg),
                      _detailsToggle(l, tokens),
                      if (_details) ...[
                        Text(
                          technical,
                          key: const Key('legacy-details-body'),
                          style: WorkoutType.body(size: 14, color: tokens.dim),
                        ),
                        for (final id in ids) RecoveryErrorDetails(id),
                        RecoveryErrorDetails(code),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The one collapsed section, closed on every visit. Merged, so the one
  /// focusable node is the button with its label and expanded state.
  Widget _detailsToggle(AppLocalizations l, WorkoutTokens tokens) =>
      MergeSemantics(
        child: Semantics(
          expanded: _details,
          child: TextButton(
            key: const Key('legacy-details'),
            style: TextButton.styleFrom(
              minimumSize: const Size(AppSpacing.touch, AppSpacing.touch),
              foregroundColor: tokens.text,
              alignment: AlignmentDirectional.centerStart,
              padding: EdgeInsets.zero,
            ),
            onPressed: () => setState(() => _details = !_details),
            child: Row(
              children: [
                Expanded(
                  child: FitLabel(
                    l.plainRecoveryDetails,
                    style: WorkoutType.body(
                      size: 16,
                      weight: FontWeight.w500,
                      color: tokens.text,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                AlkionIcon(
                  _details ? AlkionGlyph.chevronUp : AlkionGlyph.chevronDown,
                  size: 18,
                  color: tokens.dim,
                ),
              ],
            ),
          ),
        ),
      );
}

/// This screen's words for [error]: a pending sign-in and an older backup
/// get their own sentence; everything else reads as on the other recovery
/// screens. Never the exception text.
UserMessage _message(AppLocalizations l, Object error) =>
    switch (errorCategory(error)) {
      'entry_profile_conflict' => UserMessage(
        ErrorBucket.busy,
        l.alkionLegacyProfileSignInOpen,
        details: 'entry_profile_conflict',
      ),
      backupTooOld => UserMessage(
        ErrorBucket.foreignBackup,
        l.alkionLegacyProfileBackupTooOld,
        details: backupTooOld,
      ),
      _ => recoveryErrorMessage(l, error),
    };
