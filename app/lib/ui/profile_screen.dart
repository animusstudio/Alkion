import 'dart:async';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../data/bodyweight_repository.dart';
import '../data/models.dart';
import '../data/session_repository.dart';
import '../data/session_writer.dart';
import '../data/stats_repository.dart';
import '../export/export_service.dart';
import '../files/document_access.dart';
import '../identity/alkion_identity.dart';
import '../l10n/app_localizations.dart';
import '../settings/app_languages.dart';
import '../settings/bodyweight_goal.dart';
import '../settings/settings_service.dart';
import '../store/local_store.dart';
import '../session/session_manager.dart';
import '../widgets/pending_input.dart';
import '../widgets/row_spinner.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/motion.dart';
import '../theme/press_feedback.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../util/browser_launcher.dart';
import '../util/dates.dart';
import '../util/error_message.dart';
import '../util/timing_log.dart';
import '../widgets/alkion_brand.dart';
import '../widgets/fit_label.dart';
import '../widgets/plan_form.dart';
import '../widgets/stat_band.dart';
import '../widgets/text_tabs.dart';
import '../widgets/w_action_sheet.dart';
import '../widgets/w_dialog.dart';
import '../widgets/w_toast.dart';
import '../recovery/recovery_host.dart';
import 'alkion_recovery/recovery_format.dart';
import 'alkion_recovery/recovery_screen.dart';
import 'sync/sync_profile_section.dart';
import 'licenses_page.dart';
import 'profile_rows.dart';
import 'training_preferences_sheet.dart';

/// The privacy policy, on the web: the app shows no copy of its own.
final Uri alkionPrivacyPolicy = Uri.parse(
  'https://animusbase.com/alkion/privacy',
);

// ── Quick-stats band ──────────────────────────────────────────────────────────

/// Whether a figure's source is read.
enum _StatsState {
  /// Not yet: the figure is a `—` spoken as loading.
  loading,

  /// The read failed: the figure is a `—` spoken, and shown, as not loaded.
  failed,

  /// Read: the figure.
  read,
}

/// Quick-stats band (workouts / PRs / bodyweight).
///
/// A StatefulWidget so its DB watch-streams are created ONCE in field
/// initializers and cached — never in `build()`. Creating a single-subscription
/// stream in `build()` re-subscribes it when the profile list recycles/keeps
/// this row alive on scroll, throwing "Stream has already been listened to";
/// in a release build that uncaught error renders as a gray ErrorWidget over
/// the top of the screen (the reported "infinite gray box").
class _QuickStats extends StatefulWidget {
  const _QuickStats({this.sessions, this.bodyweight});

  final Stream<List<HistorySessionRow>>? sessions;
  final Stream<List<BodyweightEntry>>? bodyweight;

  @override
  State<_QuickStats> createState() => _QuickStatsState();
}

class _QuickStatsState extends State<_QuickStats> {
  late final Stream<List<HistorySessionRow>> _sessions =
      widget.sessions ??
      SessionRepository.local(
        context.read<LocalDatabase>(),
      ).watchSessionStats();
  late final Stream<List<BodyweightEntry>> _bodyweight =
      widget.bodyweight ??
      BodyweightRepository.local(
        context.read<LocalDatabase>(),
      ).watchSeriesAsc();

  static _StatsState _stateOf(AsyncSnapshot<Object?> snap) => snap.hasError
      ? _StatsState.failed
      : snap.hasData
      ? _StatsState.read
      : _StatsState.loading;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final unitService = context.watch<UnitService>();

    return StreamBuilder<List<HistorySessionRow>>(
      stream: _sessions,
      builder: (context, sessionSnap) {
        final sessionState = _stateOf(sessionSnap);
        final sessions = sessionSnap.data ?? const <HistorySessionRow>[];

        return StreamBuilder<List<BodyweightEntry>>(
          stream: _bodyweight,
          builder: (context, bwSnap) {
            final bwState = _stateOf(bwSnap);
            final bwEntries = bwSnap.data ?? const <BodyweightEntry>[];
            final uncertainDay = bwEntries
                .where((e) => !e.dateAvailable)
                .firstOrNull;
            final current = bwEntries.isEmpty || uncertainDay != null
                ? null
                : bwEntries.last.weightKg;
            final bwKnown = current != null && current.isFinite;

            // Spoken instead of an unread figure's `—`.
            String? unread(_StatsState state) => switch (state) {
              _StatsState.loading => l.todayStatLoading,
              _StatsState.failed => l.plainTodayCouldntLoad,
              _StatsState.read => null,
            };

            StatCell count(int i, String label, _StatsState state, int value) {
              final read = state == _StatsState.read;
              return StatCell(
                key: ValueKey('profile-stat-$i'),
                label: label,
                value: read ? '$value' : '—',
                semanticsLabel: unread(state),
              );
            }

            final bwRead = bwState == _StatsState.read;
            final bwDetail = bwRead && !bwKnown && bwEntries.isNotEmpty
                ? uncertainDay != null ||
                          qualifiedCalendarDate(bwEntries.last.date) == null
                      ? l.plainTodayNoDate
                      : l.alkionUnavailableOn(
                          fmtDate(bwEntries.last.date, l.localeName),
                        )
                : null;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                UnitSwap(
                  unitKey: unitService.unit,
                  child: StatBand(
                    key: const ValueKey('profile-stats-band'),
                    cells: [
                      count(
                        0,
                        l.profileStatSessions,
                        sessionState,
                        sessions.length,
                      ),
                      count(
                        1,
                        l.profileStatPrs,
                        sessionState,
                        sessions.fold<int>(0, (sum, s) => sum + s.prCount),
                      ),
                      StatCell(
                        key: const ValueKey('profile-stat-2'),
                        label: l.profileStatBodyweight,
                        value: bwRead && bwKnown
                            ? unitService.fmtBw(current)
                            : '—',
                        unit: bwRead && bwKnown ? unitService.uLabel : null,
                        // An unknown figure speaks why: the detail line says
                        // it for a dated entry; none yet says so here.
                        semanticsLabel:
                            unread(bwState) ??
                            (bwKnown
                                ? null
                                : bwDetail != null
                                ? ''
                                : l.bodyweightEmpty),
                        detail: bwDetail,
                      ),
                    ],
                  ),
                ),
                if (sessionState == _StatsState.failed ||
                    bwState == _StatsState.failed) ...[
                  const SizedBox(height: 8),
                  FitLabel(
                    l.plainTodayCouldntLoad,
                    key: const ValueKey('profile-stats-unavailable'),
                    maxLines: 2,
                    style: WorkoutType.body(size: 12, color: tokens.dim),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

// ── Training line ─────────────────────────────────────────────────────────────

/// The Profile header's second line, or null to hide it.
///
/// "Since" is the month of the first logged workout, dropped when
/// [firstSessionDate] is null or doesn't parse; the split is the number of
/// the user's own training days, dropped when [dayCount] is null or 0.
String? profileTrainingLine(
  AppLocalizations l,
  String localeName, {
  String? firstSessionDate,
  int? dayCount,
}) {
  final month = fmtMonthYear(firstSessionDate, localeName);
  final parts = [
    if (month != null) l.profileTrainingSince(month),
    if (dayCount != null && dayCount > 0) l.profileSplitDays(dayCount),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

// ── ProfileScreen ─────────────────────────────────────────────────────────────

/// The export failure dialog's text for [error]: the [userMessage] (a
/// document failure, or a store-side export verification failure after the
/// external copy was written, adds that any external copy may be incomplete)
/// with its category as details.
/// Never the exception text.
UserMessage exportFailureMessage(AppLocalizations l, Object error) {
  final mapped = userMessage(l, error);
  final externalCopyMayBeIncomplete =
      error is DocumentException ||
      (error is StoreException &&
          error.category == 'export_verification_failed');
  return externalCopyMayBeIncomplete
      ? UserMessage(
          mapped.bucket,
          l.alkionDocumentFailureMessage(mapped.message),
          details: mapped.details,
        )
      : mapped;
}

/// A quiet link at the foot of the page.
class _FooterLink extends StatelessWidget {
  const _FooterLink({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Semantics(
      button: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: AppSpacing.touch,
          minHeight: AppSpacing.touch,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            label,
            style: WorkoutType.body(size: 12, color: context.tokens.dim),
          ),
        ),
      ),
    ),
  );
}

/// Profile & Settings, the shell's Profile destination.
///
/// Exposes:
///   • Editable profile name → SettingsService
///   • Training line (first workout month · training days) from the local DB
///   • Quick stats (Workouts / PRs / Bodyweight) from the local DB
///   • Weight unit tabs (kg / lb) → UnitService
///   • Theme tabs (Dark / Light) and all stored accent choices
///   • Backup/restore and workout-history sharing
///
/// The title scrolls with the page; settings are labelled groups of hairline
/// rows (`profile_rows.dart`).
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.onClose,
    this.onLogout,
    this.auth,
    @visibleForTesting this.statSessions,
    @visibleForTesting this.statBodyweight,
    @visibleForTesting this.exportDelivery,
    @visibleForTesting this.openInBrowser = launchInBrowser,
  });

  /// Kept for the shell's call; Profile draws no back control of its own.
  final VoidCallback onClose;
  final Future<void> Function()? onLogout;
  final Object? auth;

  /// Replace the quick stats' own watch streams.
  final Stream<List<HistorySessionRow>>? statSessions;
  final Stream<List<BodyweightEntry>>? statBodyweight;

  /// Replaces the platform's delivery of an exported file.
  final ExportDelivery? exportDelivery;

  /// Opens the privacy policy; false when no browser could.
  final Future<bool> Function(Uri url) openInBrowser;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  // Name editing state
  bool _editingName = false;
  late final TextEditingController _nameCtrl;

  // Data export state
  HistoryFileFormat? _exporting;
  bool _pickingExportRange = false;

  // Update-check state (Android only).

  // Runtime app version (footer; reused by the Updates group).
  String _version = '';

  // The header's training line data; null until the first value arrives, and
  // the header shows no line until then. Held here, not in the header: the
  // header is a ListView child swapped out while the name is edited, and a
  // stream it owned would re-query on every remount and make the line blink.
  ({String? firstSessionDate, int dayCount})? _training;
  StreamSubscription<({String? firstSessionDate, int dayCount})>? _trainingSub;

  // The Backup row's subtitle: the newest backup's creation time, read from
  // the backup file names by the recovery host. Unknown until loaded, and
  // always unknown without a host.
  DateTime? _lastBackup;
  bool _lastBackupKnown = false;

  @override
  void initState() {
    super.initState();
    final settings = context.read<SettingsService>();
    _nameCtrl = TextEditingController(text: settings.profileName);
    PackageInfo.fromPlatform().then((i) {
      if (mounted) {
        setState(() => _version = i.version);
      }
    });
    // onError hides the line rather than leaving it stale; the subscription
    // stays open, so the next emission brings it back.
    _trainingSub = StatsRepository.local(context.read<LocalDatabase>())
        .watchTrainingSummary()
        .listen(
          (t) {
            if (mounted) {
              setState(() => _training = t);
            }
          },
          onError: (Object e, StackTrace st) {
            debugPrint('profile: training summary stream error: $e');
            if (mounted) {
              setState(() => _training = null);
            }
          },
        );
    _loadLastBackup();
  }

  /// Reads the newest backup's creation time; nothing is written.
  Future<void> _loadLastBackup() async {
    final host = context.read<RecoveryHost?>();
    if (host == null) return;
    try {
      final last = await host.lastBackupCreated();
      if (mounted) {
        setState(() {
          _lastBackup = last;
          _lastBackupKnown = true;
        });
      }
    } on Object {
      // Read-only: when it cannot be read the row keeps its plain subtitle.
    }
  }

  @override
  void dispose() {
    _trainingSub?.cancel();
    _nameCtrl.dispose();
    super.dispose();
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  void _submitName(SettingsService settings) {
    final trimmed = _nameCtrl.text.trim();
    if (trimmed.isNotEmpty) {
      showWriteFailures(context, settings.setProfileName(trimmed));
    }
    setState(() => _editingName = false);
  }

  // ── Language picker ─────────────────────────────────────────────────────────

  // The language in its own name, as the sheet lists it; null, or a code the
  // UI can't write, reads as the system default.
  String _languageLabel(BuildContext context, String? code) {
    for (final lang in appLanguages) {
      if (lang.code == code) {
        return lang.name;
      }
    }
    return AppLocalizations.of(context).languageSystem;
  }

  Future<void> _pickLanguage(
    BuildContext context,
    SettingsService settings,
  ) async {
    final choice = await showLanguageSheet(
      context,
      current: settings.localeOverride,
    );
    if (choice == null) {
      return;
    } // dismissed
    if (!context.mounted) {
      return;
    }
    showWriteFailures(
      context,
      settings.setLocaleOverride(choice == 'system' ? null : choice),
    );
  }

  Future<void> _pickBodyStyle(SettingsService settings) async {
    final l = AppLocalizations.of(context);
    final choice = await showWActionSheet<String>(
      context,
      title: l.bodyArtworkStyle,
      actions: [
        WSheetAction(
          label: l.bodyMaleArtwork,
          value: 'male',
          selected: settings.bodyStyle == 'male',
        ),
        WSheetAction(
          label: l.bodyFemaleArtwork,
          value: 'female',
          selected: settings.bodyStyle == 'female',
        ),
      ],
    );
    if (choice != null && mounted) {
      showWriteFailures(context, settings.setBodyStyle(choice));
    }
  }

  // ── Bodyweight goal picker ──────────────────────────────────────────────

  String _goalLabel(AppLocalizations l, BodyweightGoal g) => switch (g) {
    BodyweightGoal.cut => l.goalCut,
    BodyweightGoal.bulk => l.goalBulk,
    BodyweightGoal.maintain => l.goalMaintain,
  };

  Future<void> _pickGoal(BuildContext context, SettingsService settings) async {
    final l = AppLocalizations.of(context);
    final picked = await showWActionSheet<BodyweightGoal>(
      context,
      title: l.profileGoal,
      actions: [
        for (final g in BodyweightGoal.values)
          WSheetAction(
            label: _goalLabel(l, g),
            value: g,
            icon: AlkionGlyph.target,
            selected: g == settings.bodyweightGoal,
          ),
      ],
    );
    if (picked != null && context.mounted) {
      showWriteFailures(context, settings.setBodyweightGoal(picked));
    }
  }

  Future<void> _flushBoundary() async {
    commitPendingInput();
    await UnsavedEditors.instance.drainOrThrow();
    if (!mounted) {
      throw const StoreException('boundary_unmounted');
    }
    await context.read<SessionManager>().flushPersistence();
    if (!mounted) {
      throw const StoreException('boundary_unmounted');
    }
    await context.read<SettingsService>().flushPersistence();
    if (!mounted) {
      throw const StoreException('boundary_unmounted');
    }
    await context.read<UnitService>().flushPersistence();
  }

  Future<void> _exportHistory(HistoryFileFormat format) async {
    // One export at a time, also before the date picker is up.
    if (_pickingExportRange || _exporting != null) return;
    _pickingExportRange = true;
    final DateTimeRange? range;
    try {
      range = await _pickExportRange();
    } finally {
      _pickingExportRange = false;
    }
    if (range == null || !mounted) {
      return;
    }

    setState(() => _exporting = format);
    try {
      await _flushBoundary();
      if (!mounted) {
        return;
      }
      final result = await ExportService(
        context.read<LocalDatabase>(),
        delivery: widget.exportDelivery,
      ).exportHistory(from: range.start, to: range.end, format: format);
      if (mounted) {
        await _reportExport(result);
      }
    } catch (e) {
      if (mounted) {
        await _exportError(e);
      }
    } finally {
      if (mounted) {
        setState(() => _exporting = null);
      }
    }
  }

  Future<DateTimeRange?> _pickExportRange() async {
    // Earliest session date bounds the picker; fall back to one year back.
    final row = await context.read<LocalDatabase>().getOptional(
      'SELECT MIN(date) AS d FROM sessions',
    );
    final now = DateTime.now();
    var first =
        DateTime.tryParse((row?['d'] as String?) ?? '') ??
        now.subtract(const Duration(days: 365));
    if (first.isAfter(now)) {
      first = now;
    }
    if (!mounted) {
      return null;
    }

    return showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: now,
      initialDateRange: DateTimeRange(start: first, end: now),
    );
  }

  Future<void> _reportExport(ExportResult result) async {
    final l = AppLocalizations.of(context);
    switch (result.outcome) {
      case ExportOutcome.shared:
        await showWDialog<bool>(
          context,
          title: l.alkionDocumentShared,
          message: l.alkionDocumentSharedMessage,
          actions: [WDialogAction(label: l.commonOk, value: true)],
        );
      case ExportOutcome.providerVerified:
        await showWDialog<bool>(
          context,
          title: l.alkionDocumentSaved,
          message: l.alkionDocumentSavedMessage(
            documentLabel(result.path ?? ''),
          ),
          actions: [WDialogAction(label: l.commonOk, value: true)],
        );
      case ExportOutcome.cancelled:
        await showWDialog<bool>(
          context,
          title: l.alkionDocumentCancelled,
          message: l.alkionDocumentCancelledMessage,
          actions: [WDialogAction(label: l.commonOk, value: true)],
        );
      case ExportOutcome.saved:
        await showWDialog<bool>(
          context,
          title: l.exportSavedTitle,
          message: l.exportSavedMessage(result.path ?? ''),
          actions: [WDialogAction(label: l.commonOk, value: true)],
        );
      case ExportOutcome.empty:
        showWToast(context, l.exportNoSessionsInRange);
    }
  }

  Future<void> _exportError(Object e) async {
    final l = AppLocalizations.of(context);
    final text = exportFailureMessage(l, e);
    await showWDialog<bool>(
      context,
      title: l.exportFailedTitle,
      message: text.message,
      details: text.details,
      actions: [WDialogAction(label: l.commonOk, value: true)],
    );
  }

  /// Opens the privacy policy in the browser, or shows its address.
  Future<void> _openPrivacyPolicy() async {
    var opened = false;
    try {
      opened = await widget.openInBrowser(alkionPrivacyPolicy);
    } catch (e) {
      debugPrint('privacy policy: $e');
    }
    if (opened || !mounted) return;
    final l = AppLocalizations.of(context);
    await showWDialog<bool>(
      context,
      title: l.privacyPolicyFailedTitle,
      message: l.privacyPolicyFailedMessage('$alkionPrivacyPolicy'),
      actions: [WDialogAction(label: l.commonOk, value: true)],
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Only the settings this page shows. The training preferences (rest,
    // rep entry, RIR, muscle targets) are shown and changed in their own
    // sheet, so a change there does not rebuild the page.
    context.select<
      SettingsService,
      (String, String, Color, String, BodyweightGoal, String?)
    >(
      (s) => (
        s.profileName,
        s.mode,
        s.accent,
        s.bodyStyle,
        s.bodyweightGoal,
        s.localeOverride,
      ),
    );
    final settings = Provider.of<SettingsService>(context, listen: false);
    final unitService = context.watch<UnitService>();
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);

    Widget inset(Widget child, {double top = 0}) => Padding(
      padding: EdgeInsets.fromLTRB(profileInset, top, profileInset, 0),
      child: child,
    );

    // No horizontal padding: settings rows run edge to edge so their press
    // highlight does; everything else, hairlines included, is inset 16 dp.
    // The title scrolls with the page, as History's does.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          0,
          8 + MediaQuery.paddingOf(context).top,
          0,
          bottomNavInset(context),
        ),
        children: [
          inset(
            Text(
              l.profileTitle,
              key: const Key('profile-title'),
              style: WorkoutType.display(size: 28, color: tokens.text),
            ),
          ),

          // ── Name and training line ──────────────────────────────────────
          inset(_buildProfileHeader(settings, tokens), top: 8),

          // ── Quick stats ─────────────────────────────────────────────────
          inset(
            _QuickStats(
              sessions: widget.statSessions,
              bodyweight: widget.statBodyweight,
            ),
            top: 24,
          ),

          // ── Bodyweight ──────────────────────────────────────────────────
          ProfileGroup(
            label: l.profileGroupBodyweight,
            children: [
              ProfileRow(
                key: const Key('profile-goal'),
                title: l.profileGoal,
                value: _goalLabel(l, settings.bodyweightGoal),
                opens: true,
                onTap: () => _pickGoal(context, settings),
              ),
            ],
          ),

          // ── Appearance ──────────────────────────────────────────────────
          ProfileGroup(
            label: l.profileGroupAppearance,
            children: [
              ProfileTabsRow<Unit>(
                key: const Key('profile-weight-unit'),
                title: l.profileWeightUnit,
                tabs: TextTabs<Unit>(
                  semanticsLabel: l.profileWeightUnit,
                  options: [
                    for (final u in Unit.values)
                      TextTab(
                        key: ValueKey('profile-unit-${u.name}'),
                        value: u,
                        label: u == Unit.kg ? 'kg' : 'lb',
                      ),
                  ],
                  selected: unitService.unit,
                  onSelected: (u) =>
                      showWriteFailures(context, unitService.setUnit(u)),
                  // The chosen unit again writes again: a retry after a
                  // failed write.
                  onReselected: (u) =>
                      showWriteFailures(context, unitService.setUnit(u)),
                ),
              ),
              ProfileTabsRow<String>(
                key: const Key('profile-theme'),
                title: l.profileTheme,
                tabs: TextTabs<String>(
                  semanticsLabel: l.profileTheme,
                  style: TextTabStyle.word,
                  options: [
                    TextTab(
                      key: const ValueKey('profile-theme-dark'),
                      value: 'dark',
                      label: l.profileThemeDark,
                    ),
                    TextTab(
                      key: const ValueKey('profile-theme-light'),
                      value: 'light',
                      label: l.profileThemeLight,
                    ),
                  ],
                  selected: settings.mode,
                  onSelected: (m) =>
                      showWriteFailures(context, settings.setMode(m)),
                  onReselected: (m) =>
                      showWriteFailures(context, settings.setMode(m)),
                ),
              ),
              _buildAccent(settings, tokens),
              ProfileRow(
                key: const Key('profile-body-style'),
                title: l.bodyArtworkStyle,
                value: settings.bodyStyle == 'female'
                    ? l.bodyFemaleArtwork
                    : l.bodyMaleArtwork,
                opens: true,
                onTap: () => _pickBodyStyle(settings),
              ),
              ProfileRow(
                key: const Key('profile-language'),
                title: l.settingsLanguage,
                value: _languageLabel(context, settings.localeOverride),
                opens: true,
                onTap: () => _pickLanguage(context, settings),
              ),
            ],
          ),

          // ── Training ────────────────────────────────────────────────────
          ProfileGroup(
            label: l.profileGroupTraining,
            children: [
              ProfileRow(
                key: const Key('profile-training-preferences'),
                title: l.trainingPreferences,
                sub: l.plainProfileTrainingHint,
                opens: true,
                onTap: () => showTrainingPreferencesSheet(context, settings),
              ),
            ],
          ),

          const ProfileConnectionSection(),

          // ── Data ────────────────────────────────────────────────────────
          ProfileGroup(
            key: const Key('profile-data-actions'),
            label: l.profileGroupData,
            children: [
              ProfileRow(
                key: const Key('profile-backup'),
                title: l.alkionBackupRestore,
                sub: !_lastBackupKnown
                    ? l.alkionBackupRestoreSub
                    : _lastBackup == null
                    ? l.alkionBackupNone
                    : l.alkionBackupLast(
                        fmtRecoveryDateTime(_lastBackup!, l.localeName),
                      ),
                opens: true,
                onTap: () {
                  if (timingLogEnabled) markTimingNavigation('page-backup');
                  Navigator.of(context)
                      .push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              AlkionRecoveryScreen(flush: _flushBoundary),
                        ),
                      )
                      .then((_) => _loadLastBackup());
                },
              ),
              ProfileRow(
                key: const Key('profile-export'),
                title: l.exportHistory,
                sub: l.exportHistorySub,
                trailing: _exporting == HistoryFileFormat.json
                    ? const RowSpinner()
                    : null,
                onTap: _exporting != null
                    ? null
                    : () => _exportHistory(HistoryFileFormat.json),
              ),
              ProfileRow(
                key: const Key('profile-export-csv'),
                title: l.exportSpreadsheet,
                sub: l.exportSpreadsheetSub,
                trailing: _exporting == HistoryFileFormat.csv
                    ? const RowSpinner()
                    : null,
                onTap: _exporting != null
                    ? null
                    : () => _exportHistory(HistoryFileFormat.csv),
              ),
            ],
          ),

          // ── Version footer ───────────────────────────────────────────────
          inset(
            Column(
              children: [
                const AlkionBrandLockup(compact: true),
                const SizedBox(height: 8),
                // No version text while it loads: never a bare "Alkion v".
                if (_version.isNotEmpty)
                  Text(
                    l.plainProfileVersion(_version),
                    key: const Key('profile-version'),
                    textAlign: TextAlign.center,
                    style: WorkoutType.body(size: 12, color: tokens.dim),
                  ),
                // The build type is for support, not the front page.
                WDetailsDisclosure(
                  alignment: CrossAxisAlignment.center,
                  child: Text(
                    l.plainProfileBuild(AlkionIdentity.displayName),
                    key: const Key('profile-build'),
                    style: WorkoutType.body(size: 12, color: tokens.dim),
                  ),
                ),
                _FooterLink(
                  key: const Key('profile-licenses'),
                  label: l.licensesTitle,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AlkionLicensesPage(),
                    ),
                  ),
                ),
                _FooterLink(
                  key: const Key('profile-privacy-policy'),
                  label: l.privacyPolicyTitle,
                  onTap: _openPrivacyPolicy,
                ),
              ],
            ),
            top: 32,
          ),
        ],
      ),
    );
  }

  // ── Sub-builders ──────────────────────────────────────────────────────────

  /// The name, editable in place, over the training line.
  Widget _buildProfileHeader(SettingsService settings, WorkoutTokens tokens) {
    final l = AppLocalizations.of(context);
    final training = _training;
    final trainingLine = training == null
        ? null
        : profileTrainingLine(
            l,
            Localizations.localeOf(context).toLanguageTag(),
            firstSessionDate: training.firstSessionDate,
            dayCount: training.dayCount,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_editingName)
          TextInput(
            controller: _nameCtrl,
            placeholder: l.profileNamePlaceholder,
            onChanged: (_) => setState(() {}),
          )
        else
          TextButton(
            key: const Key('profile-name'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: EdgeInsets.zero,
              alignment: Alignment.centerLeft,
            ),
            onPressed: () => setState(() => _editingName = true),
            child: Semantics(
              label: l.profileEditName,
              excludeSemantics: true,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    Flexible(
                      child: FitLabel(
                        settings.profileName,
                        maxLines: 2,
                        style: WorkoutType.display(
                          size: 20,
                          weight: FontWeight.w500,
                          color: tokens.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AlkionIcon(AlkionGlyph.edit, size: 16, color: tokens.faint),
                  ],
                ),
              ),
            ),
          ),
        if (_editingName) ...[
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _submitName(settings),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: tokens.text,
              ),
              child: FitLabel(
                l.profileSaveName,
                maxLines: 2,
                style: WorkoutType.body(
                  size: 14,
                  weight: FontWeight.w500,
                  color: tokens.text,
                ),
              ),
            ),
          ),
        ] else if (trainingLine != null)
          Text(
            trainingLine,
            key: const Key('profile-training-line'),
            style: WorkoutType.body(size: 14, color: tokens.dim),
          ),
      ],
    );
  }

  /// The accent label, then the swatches: 28 dp dots in 48 dp targets with
  /// no box around them; the chosen one carries the check.
  Widget _buildAccent(SettingsService settings, WorkoutTokens tokens) {
    final l = AppLocalizations.of(context);
    return Column(
      key: const Key('profile-accent'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(profileInset, 16, profileInset, 0),
          child: FitLabel(
            l.profileAccent,
            maxLines: 2,
            style: profileRowTitleStyle(context),
          ),
        ),
        Padding(
          // Each 48 dp target reaches past its 28 dp dot by [_swatchBleed],
          // into the inset, so the dots line up with the text edge.
          padding: const EdgeInsets.fromLTRB(
            profileInset - _swatchBleed,
            4,
            profileInset - _swatchBleed,
            8,
          ),
          child: Wrap(
            children: [
              for (final (i, color) in accents.indexed)
                _swatch(
                  n: i + 1,
                  color: color,
                  selected: settings.accent == color,
                  label: l.profileAccentOption(i + 1),
                  onTap: () =>
                      showWriteFailures(context, settings.setAccent(color)),
                  tokens: tokens,
                ),
            ],
          ),
        ),
        const ProfileHairline(),
      ],
    );
  }

  Widget _swatch({
    required int n,
    required Color color,
    required bool selected,
    required String label,
    required VoidCallback onTap,
    required WorkoutTokens tokens,
  }) => Semantics(
    button: true,
    selected: selected,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: IconButton(
      key: ValueKey('profile-accent-$n'),
      onPressed: onTap,
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        fixedSize: const Size(48, 48),
        padding: const EdgeInsets.all(_swatchBleed),
        shape: const CircleBorder(),
      ).copyWith(overlayColor: pressOverlay(tokens)),
      icon: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        child: selected
            ? AlkionIcon(
                AlkionGlyph.check,
                size: 18,
                color: color.computeLuminance() > 0.179
                    ? const Color(0xFF000000)
                    : const Color(0xFFFFFFFF),
              )
            : null,
      ),
    ),
  );
}

/// Space between an accent dot and the edge of its 48 dp target.
const double _swatchBleed = (48 - 28) / 2;
