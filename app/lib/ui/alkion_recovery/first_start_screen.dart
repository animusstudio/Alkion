import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../../animus/connection.dart';
import '../../animus/config.dart';
import '../../animus/contracts.dart';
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
import '../sync/animus_sign_in.dart';
import '../export_failure.dart';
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
    this.prepareConnection,
    this.abandonAuthentication,
    this.confirmConnection,
    this.hasLocalProfile,
    this.continueOffline,
    this.entryConfig,
    this.entryMisconfigured = false,
    this.syncEntry,
  });
  final RestoreService service;
  final FreshRestoreState state;
  final Future<void> Function() startLocal;
  final Future<void> Function() relaunch;
  final DocumentAccess? documents;
  final Future<AnimusConnectionController> Function()? prepareConnection;
  final Future<void> Function()? abandonAuthentication;
  final Future<void> Function()? confirmConnection;
  final bool Function()? hasLocalProfile;
  final Future<void> Function()? continueOffline;
  final AnimusConfig? entryConfig;
  final bool entryMisconfigured;

  /// Only with the sync connection on: First page offers Start on this phone,
  /// Sign in and Restore a backup.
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
      prepareConnection: prepareConnection,
      abandonAuthentication: abandonAuthentication,
      confirmConnection: confirmConnection,
      hasLocalProfile: hasLocalProfile,
      continueOffline: continueOffline,
      entryConfig: entryConfig,
      entryMisconfigured: entryMisconfigured,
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
    this.prepareConnection,
    this.abandonAuthentication,
    this.confirmConnection,
    this.hasLocalProfile,
    this.continueOffline,
    this.entryConfig,
    this.entryMisconfigured = false,
    this.syncEntry,
  });
  final RestoreService service;
  final FreshRestoreState state;
  final Future<void> Function() startLocal;
  final Future<void> Function() relaunch;
  final DocumentAccess? documents;
  final Future<AnimusConnectionController> Function()? prepareConnection;
  final Future<void> Function()? abandonAuthentication;
  final Future<void> Function()? confirmConnection;
  final bool Function()? hasLocalProfile;
  final Future<void> Function()? continueOffline;
  final AnimusConfig? entryConfig;
  final bool entryMisconfigured;
  final SyncEntry? syncEntry;
  @override
  State<FirstStartScreen> createState() => _FirstStartScreenState();
}

class _FirstStartScreenState extends State<FirstStartScreen> {
  final _path = TextEditingController();
  late FreshRestoreState _state = widget.state;
  late final _documents = widget.documents ?? platformDocumentAccess();
  int _authenticationEpoch = 0;
  bool _offline = false;
  AnimusConnectionController? _connection;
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
    _connection?.removeListener(_connectionChanged);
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

  void _connectionChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _chooseOffline() async {
    if (_busy || _done) return;
    _authenticationEpoch++;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      if (widget.hasLocalProfile?.call() ?? false) {
        final continueOffline = widget.continueOffline;
        if (continueOffline == null) {
          throw StateError('entry_continuation_unavailable');
        }
        await continueOffline();
        _done = true;
        return;
      }
      await widget.abandonAuthentication?.call();
      _connection?.removeListener(_connectionChanged);
      _connection = null;
      if (mounted) setState(() => _offline = true);
    } catch (_) {
      if (mounted) setState(() => _failure = 'entry_abandon_failed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _authenticate({bool signUp = false}) async {
    if (_busy || _done || widget.prepareConnection == null) return;
    final epoch = ++_authenticationEpoch;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final connection = await widget.prepareConnection!();
      if (!mounted) return;
      _connection?.removeListener(_connectionChanged);
      _connection = connection..addListener(_connectionChanged);
      setState(() => _busy = false);
      await connection.connect(
        intent: signUp
            ? AnimusAuthIntent.createAccount
            : AnimusAuthIntent.signIn,
      );
    } catch (_) {
      if (mounted && epoch == _authenticationEpoch) {
        setState(() => _failure = 'entry_authentication_failed');
      }
    } finally {
      if (mounted && epoch == _authenticationEpoch) {
        setState(() => _busy = false);
      }
    }
  }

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

  Future<void> _confirm() async {
    if (_busy || _done || widget.confirmConnection == null) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await widget.confirmConnection!();
    } catch (_) {
      if (mounted) setState(() => _failure = 'entry_confirmation_failed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final pending = _state.pending;
    final tokens = context.tokens;
    // With the sync connection on, the first page is the three choices, laid
    // out like the offline step; Start new and Restore keep their actions.
    final syncFirst = widget.syncEntry != null && _state.canStartLocal;
    final offlineChoice = _offline && _state.canStartLocal;
    final offline = _offline || !_state.canStartLocal || syncFirst;
    final failure = _failure == null
        ? null
        : recoveryErrorMessage(l, _failure!);
    final connection = _connection;
    final confirming =
        connection?.state == AnimusConnectionState.awaitingConfirmation;
    final account = connection?.identity;
    final busy = _busy || (connection?.busy ?? false);
    final signInAvailable =
        widget.entryConfig != null &&
        widget.prepareConnection != null &&
        !widget.entryMisconfigured;
    final signUpAvailable =
        signInAvailable && widget.entryConfig!.supportsAccountCreation;
    return PopScope(
      canPop: !busy && !offlineChoice,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !busy) setState(() => _offline = false);
      },
      child: Scaffold(
        backgroundColor: tokens.bg,
        body: WorkoutCanvas(
          child: SafeArea(
            child: AlkionEntryOpening(
              enabled: _state.canStartLocal,
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  // A new step starts at its heading instead of inheriting the
                  // previous step's footer position. Picker cancellation keeps
                  // this key, so it preserves the current offline position.
                  key: ValueKey(offline),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: 560,
                            minHeight: (constraints.maxHeight - 56).clamp(
                              0,
                              double.infinity,
                            ),
                          ),
                          child: IntrinsicHeight(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // The in-app sign-in screens; registered
                                // before the first Connect.
                                if (widget.syncEntry == null)
                                  AnimusSignInHost(
                                    connection: () => _connection,
                                    child: const SizedBox.shrink(),
                                  ),
                                if (offlineChoice) ...[
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton.icon(
                                      key: const Key('first-offline-back'),
                                      style: TextButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: busy
                                          ? null
                                          : () => setState(
                                              () => _offline = false,
                                            ),
                                      icon: const AlkionIcon(AlkionGlyph.back),
                                      label: Text(l.commonBack),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                const Align(
                                  alignment: Alignment.centerLeft,
                                  child: AlkionBrandLockup(
                                    compact: true,
                                    entry: true,
                                  ),
                                ),
                                const SizedBox(height: 40),
                                if (offlineChoice || syncFirst)
                                  const Spacer(flex: 2),
                                Semantics(
                                  header: true,
                                  child: Text(
                                    !_state.canStartLocal
                                        ? l.alkionRestoreInterruptedTitle
                                        : syncFirst
                                        ? l.alkionEntryTitle
                                        : offline
                                        ? l.alkionOfflineTitle
                                        : l.alkionEntryTitle,
                                    style: WorkoutType.display(
                                      size: 32,
                                      weight: FontWeight.w500,
                                      color: tokens.text,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  !_state.canStartLocal
                                      ? _state.canComplete
                                            ? l.alkionFirstResumeBody
                                            : l.alkionFirstReselectBody
                                      : syncFirst
                                      ? l.syncFirstBody
                                      // Without sign-in the entry step
                                      // does not mention it.
                                      : offline || !signInAvailable
                                      ? l.alkionFirstStartBody
                                      : l.alkionEntryBody,
                                  style: WorkoutType.body(
                                    size: 16,
                                    color: tokens.dim,
                                  ),
                                ),
                                if (pending != null) ...[
                                  const SizedBox(height: 12),
                                  _detailsToggle(l, tokens),
                                  if (_details)
                                    Text(
                                      'SHA-256 ${(pending.intent['backup'] as Map)['container_sha256']}',
                                      key: const Key('first-restore-digest'),
                                      style: WorkoutType.mono(
                                        size: 12,
                                        color: tokens.dim,
                                      ),
                                    ),
                                ],
                                if (_failure != null) ...[
                                  const SizedBox(height: 12),
                                  Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      offline
                                          ? l.alkionRestoreFailedBody(
                                              failure!.message,
                                            )
                                          : l.alkionEntryFailed,
                                      style: WorkoutType.body(
                                        size: 14,
                                        color: tokens.danger,
                                      ),
                                    ),
                                  ),
                                  if ((offline ? failure?.details : null)
                                      case final details?)
                                    RecoveryErrorDetails(details),
                                ],
                                if (_progress != null)
                                  BusyRow(
                                    _progress!,
                                    key: const Key('first-restore-progress'),
                                  ),
                                const SizedBox(height: 24),
                                if (!offline) ...[
                                  if (connection != null) ...[
                                    Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        animusEntryStatus(l, connection),
                                        key: const Key('first-animus-status'),
                                        style: WorkoutType.body(
                                          size: 14,
                                          color: tokens.text,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                  ] else if (widget.entryMisconfigured) ...[
                                    // Unconfigured sign-in is simply absent;
                                    // a broken configuration still says that
                                    // local workouts work.
                                    Text(
                                      l.animusMisconfigured,
                                      key: const Key(
                                        'first-animus-unavailable',
                                      ),
                                      style: WorkoutType.body(
                                        size: 14,
                                        color: tokens.dim,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                  ],
                                  if (confirming && account != null) ...[
                                    Text(
                                      l.animusAccount,
                                      style: WorkoutType.body(
                                        size: 12,
                                        color: tokens.dim,
                                      ),
                                    ),
                                    if (account.displayName
                                        case final String name
                                        when name.isNotEmpty)
                                      Text(
                                        name,
                                        style: WorkoutType.body(
                                          size: 16,
                                          color: tokens.text,
                                        ),
                                      ),
                                    Text(
                                      '${account.issuer}\n${account.subject}',
                                      key: const Key('first-animus-account'),
                                      style: WorkoutType.body(
                                        size: 12,
                                        color: tokens.dim,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      l.animusDataSpace,
                                      style: WorkoutType.body(
                                        size: 12,
                                        color: tokens.dim,
                                      ),
                                    ),
                                    Text(
                                      connection!.dataSpaceId ?? '',
                                      key: const Key('first-animus-space'),
                                      style: WorkoutType.body(
                                        size: 14,
                                        color: tokens.text,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      l.animusConfirmBody,
                                      style: WorkoutType.body(
                                        size: 14,
                                        color: tokens.dim,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    FilledButton(
                                      key: const Key('first-animus-confirm'),
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(48, 56),
                                      ),
                                      onPressed: busy ? null : _confirm,
                                      child: Text(l.animusConfirm),
                                    ),
                                    TextButton(
                                      key: const Key('first-animus-cancel'),
                                      style: TextButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : _cancelAuthentication,
                                      child: Text(l.commonCancel),
                                    ),
                                  ] else if (signInAvailable) ...[
                                    FilledButton(
                                      key: const Key('first-animus-sign-in'),
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(48, 56),
                                      ),
                                      onPressed: busy ? null : _authenticate,
                                      child: Text(l.alkionEntrySignIn),
                                    ),
                                    const SizedBox(height: 12),
                                    TextButton(
                                      key: const Key('first-animus-sign-up'),
                                      style: TextButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: busy || !signUpAvailable
                                          ? null
                                          : () => _authenticate(signUp: true),
                                      child: Text(l.alkionEntryJoin),
                                    ),
                                    if (!signUpAvailable)
                                      Text(
                                        l.alkionEntrySignupUnavailable,
                                        textAlign: TextAlign.center,
                                        style: WorkoutType.body(
                                          size: 12,
                                          color: tokens.dim,
                                        ),
                                      ),
                                    if (connection?.busy ?? false)
                                      TextButton(
                                        key: const Key('first-animus-cancel'),
                                        style: TextButton.styleFrom(
                                          minimumSize: const Size(48, 48),
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : _cancelAuthentication,
                                        child: Text(l.commonCancel),
                                      ),
                                  ],
                                  const SizedBox(height: 32),
                                  const Spacer(),
                                  _offlineAction(
                                    l,
                                    tokens,
                                    // With no sign-in, it is the one action
                                    // and carries the primary style.
                                    primary: !signInAvailable,
                                  ),
                                ] else ...[
                                  if (_state.canStartLocal)
                                    FilledButton(
                                      key: const Key('first-start-local'),
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(48, 56),
                                      ),
                                      onPressed: busy
                                          ? null
                                          : () => _run(() async {
                                              await _dropPendingConnection();
                                              final current = await widget
                                                  .service
                                                  .freshState();
                                              if (current == null ||
                                                  !current.canStartLocal) {
                                                // A stable category, so the
                                                // mapped message keeps it.
                                                throw const StoreException(
                                                  'fresh_restore_interrupted',
                                                );
                                              }
                                              await widget.startLocal();
                                              _done = true;
                                            }),
                                      child: Text(
                                        syncFirst
                                            ? l.syncStartOnPhone
                                            : l.alkionFirstStartLocal,
                                      ),
                                    ),
                                  if (syncFirst) ...[
                                    const SizedBox(height: 12),
                                    OutlinedButton(
                                      key: const Key('first-sync-sign-in'),
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(48, 56),
                                      ),
                                      onPressed: busy ? null : _signInToServer,
                                      child: Text(l.syncSignIn),
                                    ),
                                  ],
                                  if (_state.canComplete)
                                    FilledButton(
                                      key: const Key('first-restore-complete'),
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(48, 56),
                                      ),
                                      onPressed: busy
                                          ? null
                                          : () => _run(() async {
                                              setState(
                                                () => _progress =
                                                    l.alkionRestoreRunning,
                                              );
                                              await widget.service
                                                  .completeFresh(
                                                    pending!.restoreId,
                                                  );
                                              _done = true;
                                              await widget.relaunch();
                                            }),
                                      child: Text(l.alkionRestoreComplete),
                                    ),
                                  if (!_state.canComplete) ...[
                                    if (_documents == null) ...[
                                      const SizedBox(height: 24),
                                      Text(
                                        l.alkionBackupPathLabel,
                                        style: WorkoutType.body(
                                          size: 14,
                                          color: tokens.dim,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      TextField(
                                        key: const Key('first-backup-path'),
                                        controller: _path,
                                        decoration: InputDecoration(
                                          labelText: l.alkionBackupPathLabel,
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 12),
                                    OutlinedButton(
                                      key: const Key('first-restore'),
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(48, 56),
                                      ),
                                      onPressed: busy ? null : _restore,
                                      child: Text(
                                        syncFirst
                                            ? l.syncRestoreBackup
                                            : l.alkionFirstRestoreTitle,
                                      ),
                                    ),
                                  ],
                                  if (_state.canStartLocal) ...[
                                    const SizedBox(height: 32),
                                    const Spacer(),
                                  ],
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// "Use without an account" (or "Continue without an account" for an
  /// existing profile): a quiet text action under sign-in, or the primary
  /// button when sign-in is not offered.
  Widget _offlineAction(
    AppLocalizations l,
    WorkoutTokens tokens, {
    required bool primary,
  }) {
    const key = Key('first-go-offline');
    final onPressed = _busy ? null : _chooseOffline;
    final label = Text(
      (widget.hasLocalProfile?.call() ?? false)
          ? l.alkionEntryContinueOffline
          : l.alkionEntryOffline,
    );
    if (primary) {
      return FilledButton(
        key: key,
        style: FilledButton.styleFrom(minimumSize: const Size(48, 56)),
        onPressed: onPressed,
        child: label,
      );
    }
    return TextButton(
      key: key,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 56),
        foregroundColor: tokens.text,
      ),
      onPressed: onPressed,
      child: label,
    );
  }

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
              alignment: AlignmentDirectional.centerStart,
              padding: EdgeInsets.zero,
            ),
            onPressed: () => setState(() => _details = !_details),
            child: Row(
              children: [
                Expanded(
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

  Future<void> _cancelAuthentication() async {
    if (_busy) return;
    _authenticationEpoch++;
    setState(() => _busy = true);
    try {
      await widget.abandonAuthentication?.call();
      _connection?.removeListener(_connectionChanged);
      _connection = null;
    } catch (_) {
      if (mounted) setState(() => _failure = 'entry_abandon_failed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

String animusEntryStatus(
  AppLocalizations l,
  AnimusConnectionController c,
) => switch (c.state) {
  AnimusConnectionState.disabled => l.alkionEntryUnavailable,
  AnimusConnectionState.misconfigured => l.animusMisconfigured,
  AnimusConnectionState.disconnected =>
    c.issue == AnimusConnectionIssue.serverSignOutUnconfirmed
        ? l.animusSignOutUnconfirmed
        : l.animusDisconnected,
  AnimusConnectionState.authenticating =>
    c.browserSignIn ? l.animusAuthenticating : l.animusSignInRunning,
  AnimusConnectionState.awaitingConfirmation => l.animusAwaitingConfirmation,
  AnimusConnectionState.verifying => l.animusVerifying,
  AnimusConnectionState.verified => l.animusVerified,
  AnimusConnectionState.accessDenied => l.animusAccessDenied,
  AnimusConnectionState.cancelled => l.animusCancelled,
  AnimusConnectionState.timedOut => l.animusSignInTimedOut,
  AnimusConnectionState.unavailable => switch (c.issue) {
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
    AnimusConnectionIssue.signInUnsupported => l.animusSignInUnsupportedStatus,
    _ => l.animusUnavailable,
  },
};
