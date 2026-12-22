import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../../files/android_documents.dart';
import '../../files/document_access.dart';
import '../../identity/alkion_identity.dart';
import '../../l10n/app_localizations.dart';
import '../../recovery/backup.dart';
import '../../recovery/restore.dart';
import '../../store/local_store.dart';
import '../../theme/alkion_icon.dart';
import '../../theme/app_theme.dart';
import '../../theme/workout_canvas.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../widgets/alkion_brand.dart';
import '../../widgets/alkion_entry_opening.dart';
import '../../widgets/busy_row.dart';
import '../../widgets/w_dialog.dart';
import '../export_failure.dart';
import '../sync/sign_in_frame.dart';
import '../sync/sync_entry.dart';
import '../sync/sync_sign_in_screen.dart';
import 'recovery_app.dart' show RecoveryErrorDetails;

/// Optional sign-in or account-free setup before a writable runtime exists.
class AlkionFirstStartApp extends StatelessWidget {
  const AlkionFirstStartApp({
    super.key,
    required this.service,
    required this.state,
    required this.startLocal,
    required this.relaunch,
    this.documents,
    this.syncEntry,
  });
  final RestoreService service;
  final FreshRestoreState state;
  final Future<void> Function() startLocal;
  final Future<void> Function() relaunch;
  final DocumentAccess? documents;

  /// First page offers Start on this phone, Sign in and Restore a backup.
  /// Without it (a test) Sign in is not offered.
  final SyncEntry? syncEntry;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: AlkionIdentity.displayName,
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
    home: FirstStartScreen(
      service: service,
      state: state,
      startLocal: startLocal,
      relaunch: relaunch,
      documents: documents,
      syncEntry: syncEntry,
    ),
  );
}

class FirstStartScreen extends StatefulWidget {
  const FirstStartScreen({
    super.key,
    required this.service,
    required this.state,
    required this.startLocal,
    required this.relaunch,
    this.documents,
    this.syncEntry,
  });
  final RestoreService service;
  final FreshRestoreState state;
  final Future<void> Function() startLocal;
  final Future<void> Function() relaunch;
  final DocumentAccess? documents;
  final SyncEntry? syncEntry;
  @override
  State<FirstStartScreen> createState() => _FirstStartScreenState();
}

class _FirstStartScreenState extends State<FirstStartScreen> {
  final _path = TextEditingController();
  late FreshRestoreState _state = widget.state;
  late final _documents = widget.documents ?? platformDocumentAccess();
  bool _busy = false;
  bool _done = false;

  /// Whether the interrupted restore's collapsed Details are open.
  bool _details = false;

  /// The running restore step's label; null when no restore step runs.
  String? _progress;

  /// The failed action's error; shown through the recovery mapper.
  Object? _failure;
  @override
  void dispose() {
    widget.syncEntry?.controller.dispose();
    _path.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!mounted || _busy || _done) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() => _failure = error);
      }
    } finally {
      if (mounted) {
        setState(() => _progress = null);
        try {
          final current = await widget.service.freshState();
          if (mounted && current != null) setState(() => _state = current);
        } catch (error) {
          if (mounted) {
            setState(() {
              _state = const FreshRestoreState(canStartLocal: false);
              _failure = error;
            });
          }
        }
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _restore() => _run(() async {
    final documents = _documents;
    final selected = documents == null
        ? null
        : await documents.open(
            maxBytes: maxBackupBytes,
            mimeTypes: const ['*/*'],
          );
    if (documents != null && selected == null) return;
    final path = selected?.path ?? _path.text.trim();
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    setState(() => _progress = l.alkionBackupChecking);
    final verified = await verifyBackupFile(File(path));
    verified.requireWriterVariant();
    if (!mounted) return;
    setState(() => _progress = null);
    final confirmed = await showWConfirm(
      context,
      title: l.alkionFirstRestoreTitle,
      message: l.alkionFirstRestoreConfirm,
      confirmLabel: l.alkionRestoreConfirm,
    );
    if (confirmed != true || !mounted) return;
    setState(() => _progress = l.alkionRestoreRunning);
    await _dropPendingConnection();
    await widget.service.restore(File(path));
    _done = true;
    await widget.relaunch();
  });

  /// Sign in on the first page: the connection is made first, with nothing
  /// stored in a profile; Done then starts the profile with it.
  Future<void> _signInToServer() async {
    final entry = widget.syncEntry;
    if (entry == null || _busy || _done) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncSignInScreen(
          controller: entry.controller,
          onDone: () {
            Navigator.of(context).pop();
            unawaited(
              _run(() async {
                try {
                  await entry.start();
                } catch (_) {
                  // No profile took the connection: its tokens go.
                  await _dropPendingConnection();
                  rethrow;
                }
                _done = true;
              }),
            );
          },
        ),
      ),
    );
  }

  /// A connection made on this page belongs to no profile yet. Whatever else
  /// is chosen, or when the profile could not start, its tokens are removed;
  /// a failure to remove them is shown, not swallowed.
  Future<void> _dropPendingConnection() async {
    final controller = widget.syncEntry?.controller;
    if (controller == null || controller.connection?.signedIn != true) return;
    await controller.disconnect();
    if (controller.connection?.signedIn == true) {
      throw const StoreException('entry_abandon_failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // The first page is the three choices: Start on this phone, Sign in and
    // Restore a backup. An interrupted restore shows its own step instead.
    final firstPage = _state.canStartLocal;
    final armWidth = firstPage ? 216.0 : CentredArmPage.formArm;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: tokens.bg,
        body: WorkoutCanvas(
          child: SafeArea(
            child: AlkionEntryOpening(
              enabled: firstPage,
              child: CentredArmPage(
                arm: AlkionEntryArm(width: armWidth),
                armWidth: armWidth,
                keyboard: MediaQuery.viewInsetsOf(context).bottom,
                children: [
                  SizedBox(height: firstPage ? 22 : AppSpacing.pad),
                  AlkionBrandName(size: firstPage ? 40 : 24),
                  AlkionEntryReveal(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: firstPage ? _choices() : _interrupted(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _choices() {
    final l = AppLocalizations.of(context);
    return [
      const SizedBox(height: 20),
      Semantics(
        header: true,
        child: Text(
          l.alkionEntryTitle,
          textAlign: TextAlign.center,
          style: WorkoutType.body(size: 17, color: context.tokens.dim),
        ),
      ),
      ..._outcome(l),
      const SizedBox(height: 36),
      SignInButton(
        l.syncStartOnPhone,
        buttonKey: const Key('first-start-local'),
        onPressed: _busy ? null : _startLocal,
      ),
      if (widget.syncEntry != null) ...[
        const SizedBox(height: AppSpacing.md),
        SignInButton(
          l.syncSignIn,
          buttonKey: const Key('first-sync-sign-in'),
          kind: SignInButtonKind.outlined,
          onPressed: _busy ? null : _signInToServer,
        ),
      ],
      ..._backupPath(l),
      const SizedBox(height: AppSpacing.sm),
      SignInButton(
        l.syncRestoreBackup,
        buttonKey: const Key('first-restore'),
        kind: SignInButtonKind.text,
        onPressed: _busy ? null : _restore,
      ),
    ];
  }

  List<Widget> _interrupted() {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final pending = _state.pending;
    return [
      const SizedBox(height: AppSpacing.lg),
      Semantics(
        header: true,
        child: Text(
          l.alkionRestoreInterruptedTitle,
          textAlign: TextAlign.center,
          style: WorkoutType.display(size: 28, color: tokens.text),
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      Text(
        _state.canComplete
            ? l.alkionFirstResumeBody
            : l.alkionFirstReselectBody,
        textAlign: TextAlign.center,
        style: WorkoutType.body(color: tokens.dim),
      ),
      if (pending != null) ...[
        const SizedBox(height: AppSpacing.sm),
        _detailsToggle(l, tokens),
        if (_details)
          Text(
            'SHA-256 ${(pending.intent['backup'] as Map)['container_sha256']}',
            key: const Key('first-restore-digest'),
            textAlign: TextAlign.center,
            style: WorkoutType.mono(size: 12, color: tokens.dim),
          ),
      ],
      ..._outcome(l),
      if (_state.canComplete) ...[
        const SizedBox(height: AppSpacing.lg),
        SignInButton(
          l.alkionRestoreComplete,
          buttonKey: const Key('first-restore-complete'),
          onPressed: _busy ? null : () => _complete(pending!),
        ),
      ] else ...[
        ..._backupPath(l),
        const SizedBox(height: AppSpacing.lg),
        SignInButton(
          l.syncRestoreBackup,
          buttonKey: const Key('first-restore'),
          kind: SignInButtonKind.outlined,
          onPressed: _busy ? null : _restore,
        ),
      ],
    ];
  }

  /// What the last action ended in, and the step that runs.
  List<Widget> _outcome(AppLocalizations l) {
    final failure = _failure == null
        ? null
        : recoveryErrorMessage(l, _failure!);
    return [
      if (failure != null) ...[
        const SizedBox(height: AppSpacing.md),
        Semantics(
          liveRegion: true,
          child: Text(
            l.alkionRestoreFailedBody(failure.message),
            textAlign: TextAlign.center,
            style: WorkoutType.body(size: 14, color: context.tokens.danger),
          ),
        ),
        if (failure.details case final details?)
          Center(child: RecoveryErrorDetails(details)),
      ],
      if (_progress != null)
        BusyRow(_progress!, key: const Key('first-restore-progress')),
    ];
  }

  /// Where the platform has no file picker, the backup's path is typed.
  List<Widget> _backupPath(AppLocalizations l) => [
    if (_documents == null) ...[
      const SizedBox(height: AppSpacing.lg),
      TextField(
        key: const Key('first-backup-path'),
        controller: _path,
        decoration: InputDecoration(labelText: l.alkionBackupPathLabel),
      ),
    ],
  ];

  Future<void> _startLocal() => _run(() async {
    await _dropPendingConnection();
    final current = await widget.service.freshState();
    if (current == null || !current.canStartLocal) {
      // A stable category, so the mapped message keeps it.
      throw const StoreException('fresh_restore_interrupted');
    }
    await widget.startLocal();
    _done = true;
  });

  Future<void> _complete(PendingRestore pending) => _run(() async {
    final l = AppLocalizations.of(context);
    setState(() => _progress = l.alkionRestoreRunning);
    await widget.service.completeFresh(pending.restoreId);
    _done = true;
    await widget.relaunch();
  });

  /// The collapsed Details of an interrupted restore; closed on every visit.
  /// Merged, so the one focusable node is the button with its label and
  /// expanded state.
  Widget _detailsToggle(AppLocalizations l, WorkoutTokens tokens) =>
      MergeSemantics(
        child: Semantics(
          expanded: _details,
          child: TextButton(
            key: const Key('first-restore-details'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: tokens.text,
              padding: EdgeInsets.zero,
            ),
            onPressed: () => setState(() => _details = !_details),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    l.plainRecoveryDetails,
                    style: WorkoutType.body(
                      size: 14,
                      weight: FontWeight.w500,
                      color: tokens.text,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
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
