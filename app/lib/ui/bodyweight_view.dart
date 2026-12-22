import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../data/bodyweight_repository.dart';
import '../data/models.dart';
import '../settings/bodyweight_goal.dart';
import '../settings/settings_service.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_format.dart';
import '../units/unit_service.dart';
import '../util/dates.dart';
import '../widgets/fit_label.dart';
import '../widgets/line_chart.dart';
import '../widgets/log_row.dart';
import '../widgets/section_label.dart';
import '../widgets/stat_band.dart';
import 'add_weight_sheet.dart';
import 'progress_change.dart';
import '../domain/local_action.dart';
import 'sync/sync_record_mark.dart';

/// Progress's Bodyweight section: its own section, never an exercise, so it
/// has no exercise picker and appears in none.
///
/// Shows a trend chart, Current / 30-day-delta / Lowest stats,
/// a "Log today's weight" button, and the history: the newest 24 entries, then
/// "Show all N", with signed deltas, accent-coloured only when they move
/// toward the Profile goal (cut: loss, bulk: gain, maintain: never). Every row
/// with an available date opens the sheet to edit or delete that entry.
class BodyweightView extends StatefulWidget {
  const BodyweightView({super.key, this.now});

  /// The day the 30-day window ends on; defaults to [DateTime.now] (tests
  /// fix it).
  final DateTime? now;

  @override
  State<BodyweightView> createState() => _BodyweightViewState();
}

class _BodyweightViewState extends State<BodyweightView> {
  late final BodyweightRepository _bwRepo;
  late final Stream<List<BodyweightEntry>> _seriesStream = _bwRepo
      .watchSeriesAsc();

  /// "Show all N" was tapped. Held here, not on the card, so the lazy list
  /// recycling the card cannot collapse it again.
  bool _showAll = false;

  @override
  void initState() {
    super.initState();
    _bwRepo = BodyweightRepository.local(context.read<LocalDatabase>());
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild on unit change.
    final unitService = context.watch<UnitService>();
    final goal = context.select<SettingsService, BodyweightGoal>(
      (s) => s.bodyweightGoal,
    );
    final l = AppLocalizations.of(context);

    return StreamBuilder<List<BodyweightEntry>>(
      stream: _seriesStream,
      builder: (context, snap) {
        final allEntries = snap.data ?? <BodyweightEntry>[];
        final entries = allEntries.where((e) => e.weightKg != null).toList();
        final unit = unitService.uLabel;

        // Map to display-unit values.
        final series = entries
            .map(
              (e) => (
                date: e.date,
                value: UnitService.fromKg(e.weightKg!, unitService.unit),
                reps: 0,
              ),
            )
            .toList();

        return Material(
          type: MaterialType.transparency,
          child: ListView(
            // Status-bar inset, mirroring the Progress screen's list padding.
            // Rows reach the screen edges; everything else is inset 16 dp.
            padding: EdgeInsets.fromLTRB(
              0,
              4 + MediaQuery.paddingOf(context).top,
              0,
              bottomNavInset(context),
            ),
            children: [
              // What this section tracks; not a picker.
              _BodyweightSummary(
                title: l.bodyweightTitle,
                // One count everywhere: every stored entry, readable or not.
                subtitle: l.bodyweightEntriesCount(allEntries.length),
              ),
              const _Hairline(),
              const SizedBox(height: 16),

              // Chart, on the page.
              _inset(
                Stack(
                  alignment: Alignment.center,
                  children: [
                    LineChart(
                      key: ValueKey('bw-$unit'),
                      series: series,
                      height: 210,
                      unit: unit,
                      showReps: false,
                      formatValue: fmtBodyweight,
                    ),
                    if (series.length < 2)
                      FitLabel(
                        allEntries.isEmpty
                            ? l.bodyweightEmpty
                            : series.isEmpty
                            ? l.bodyweightUnavailable
                            : l.bodyweightTrendNeedsMore,
                        maxLines: 4,
                        textAlign: TextAlign.center,
                        style: WorkoutType.body(
                          size: 14,
                          color: context.tokens.dim,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              if (allEntries.any((entry) => !entry.dateAvailable)) ...[
                _inset(
                  FitLabel(
                    l.plainHistoryUndatedEntries(
                      allEntries.where((entry) => !entry.dateAvailable).length,
                    ),
                    maxLines: 4,
                    style: WorkoutType.body(
                      size: 12,
                      color: context.tokens.faint,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              // Figures
              _inset(
                _BwStats(
                  series: series,
                  unit: unit,
                  goal: goal,
                  now: widget.now,
                  currentAvailable:
                      allEntries.isNotEmpty &&
                      allEntries.last.weightKg != null &&
                      allEntries.every((entry) => entry.dateAvailable),
                ),
              ),
              const SizedBox(height: 16),

              // Log today's weight button
              _inset(_LogTodayButton(repo: _bwRepo)),
              const SizedBox(height: 24),

              // History section
              _inset(SectionLabel(label: l.plainHistoryEntries)),
              const SizedBox(height: 4),
              if (allEntries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 32,
                  ),
                  child: Center(
                    child: FitLabel(
                      l.bodyweightEmpty,
                      maxLines: 3,
                      textAlign: TextAlign.center,
                      style: WorkoutType.body(
                        size: 14,
                        color: context.tokens.faint,
                      ),
                    ),
                  ),
                )
              else
                BodyweightHistoryCard(
                  entries: allEntries,
                  unit: unitService.unit,
                  goal: goal,
                  today: widget.now,
                  expanded: _showAll,
                  onShowAll: () => setState(() => _showAll = true),
                  onEdit: (entry) =>
                      showAddWeightSheet(context, selected: entry),
                ),
            ],
          ),
        );
      },
    );
  }
}

Widget _inset(Widget child) =>
    Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: child);

/// A 1 dp `line` rule inset 16 dp.
class _Hairline extends StatelessWidget {
  const _Hairline();

  @override
  Widget build(BuildContext context) => _inset(
    SizedBox(height: 1, child: ColoredBox(color: context.tokens.line)),
  );
}

// ── Header and figures ───────────────────────────────────────────────────────

/// The section's header: the scale glyph, "Bodyweight" and the entry count,
/// on the page. Static, because Bodyweight is a section, not a chosen
/// exercise.
class _BodyweightSummary extends StatelessWidget {
  const _BodyweightSummary({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      key: const Key('bodyweight-summary'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Row(
        children: [
          AlkionIcon(AlkionGlyph.scale, color: tokens.text, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FitLabel(
                  title,
                  maxLines: 2,
                  style: WorkoutType.body(
                    size: 16,
                    weight: FontWeight.w400,
                    color: tokens.text,
                  ),
                ),
                const SizedBox(height: 4),
                FitLabel(
                  subtitle,
                  maxLines: 2,
                  style: WorkoutType.body(size: 12, color: tokens.dim),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Current, the 30-day change and Lowest, in the shared stat band.
class _BwStats extends StatelessWidget {
  const _BwStats({
    required this.series,
    required this.unit,
    required this.goal,
    required this.currentAvailable,
    this.now,
  });

  final List<LineChartPoint> series;
  final String unit;
  final BodyweightGoal goal;
  final bool currentAvailable;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    const key = Key('bodyweight-stats');
    if (series.isEmpty) {
      return StatBand(
        key: key,
        cells: [
          for (final label in [
            l.bodyweightStatCurrent,
            l.bodyweightStat30Day,
            l.bodyweightStatLowest,
          ])
            StatCell(label: label, value: '—', unit: unit),
        ],
      );
    }

    // Rounded to what the figures show, so the delta is the change they read.
    final last = roundBodyweight(series.last.value);
    final lowest = roundBodyweight(
      series.map((s) => s.value).reduce((a, b) => a < b ? a : b),
    );

    final baseline = bodyweightMonthBaseline(series, now: now);
    final delta30 = baseline == null
        ? null
        : last - roundBodyweight(baseline.value);
    final delta30Label = delta30 == null
        ? '—'
        : signedChange(delta30, fmtBodyweight, l);
    final delta30Shown = currentAvailable && delta30 != null;

    return StatBand(
      key: key,
      cells: [
        StatCell(
          label: l.bodyweightStatCurrent,
          value: currentAvailable ? fmtBodyweight(last) : '—',
          unit: unit,
        ),
        StatCell(
          label: l.bodyweightStat30Day,
          value: delta30Shown ? delta30Label : '—',
          unit: delta30Shown && delta30Label != l.progressSame ? unit : null,
          accent:
              delta30Shown &&
              bodyweightDeltaTone(displayedBodyweightDelta(delta30), goal) ==
                  DeltaTone.good,
        ),
        StatCell(
          label: l.bodyweightStatLowest,
          value: fmtBodyweight(lowest),
          unit: unit,
        ),
      ],
    );
  }
}

/// The 30-day change's baseline: the earliest entry of [series] (ascending by
/// date) dated within the 30 calendar days up to [now], other than the
/// current one (`series.last`). Null when there is none, so the change reads
/// "—" instead of reaching outside the window. [now] defaults to
/// [DateTime.now].
LineChartPoint? bodyweightMonthBaseline(
  List<LineChartPoint> series, {
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final today = DateTime(clock.year, clock.month, clock.day);
  // Calendar arithmetic, not a 30 × 24 h Duration, so DST cannot move it.
  final cutoff = DateTime(today.year, today.month, today.day - 30);
  for (var i = 0; i < series.length - 1; i++) {
    final day = qualifiedCalendarDate(series[i].date);
    if (day == null || day.isBefore(cutoff) || day.isAfter(today)) continue;
    return series[i];
  }
  return null;
}

// ── LogTodayButton ────────────────────────────────────────────────────────────

class _LogTodayButton extends StatelessWidget {
  const _LogTodayButton({required this.repo});

  final BodyweightRepository repo;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SizedBox(
      width: double.infinity,
      child: TextButton(
        style: TextButton.styleFrom(
          backgroundColor: tokens.action,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          minimumSize: const Size(48, 52),
        ),
        onPressed: () => showAddWeightSheet(context),
        child: Text(
          AppLocalizations.of(context).bodyweightLogToday,
          style: WorkoutType.body(
            size: 16,
            weight: FontWeight.w500,
            color: tokens.onAction,
          ),
        ),
      ),
    );
  }
}

// ── Entries ──────────────────────────────────────────────────────────────────

/// The bodyweight entries, newest first, as flat rows between hairlines:
/// the date, the weight and the signed change from the previous readable
/// entry. Rows reach their parent's edges; content is inset 16 dp.
class BodyweightHistoryCard extends StatefulWidget {
  const BodyweightHistoryCard({
    super.key,
    required this.entries,
    required this.unit,
    required this.goal,
    this.today,
    this.expanded = false,
    this.onShowAll,
    this.onEdit,
  });

  /// Rows shown before "Show all N".
  static const collapsedRows = 24;

  /// Every stored entry, oldest first, readable or not.
  final List<BodyweightEntry> entries;
  final Unit unit;
  final BodyweightGoal goal;

  /// Today, for the dates: one from an earlier year carries its year.
  /// Defaults to [DateTime.now].
  final DateTime? today;

  /// Shows every row instead of the newest [collapsedRows].
  final bool expanded;
  final VoidCallback? onShowAll;

  /// Opens an entry for editing. Rows whose date is unavailable stay
  /// read-only: the store cannot address them by day.
  final ValueChanged<BodyweightEntry>? onEdit;

  @override
  State<BodyweightHistoryCard> createState() => _BodyweightHistoryCardState();
}

class _BodyweightHistoryCardState extends State<BodyweightHistoryCard> {
  /// The date column, measured again only when the dates change.
  final _dateColumn = LogDateColumn();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l = AppLocalizations.of(context);
    final localeName = Localizations.localeOf(context).toLanguageTag();
    final unitLabel = widget.unit == Unit.lb ? 'lb' : 'kg';

    // Rounded to what the rows show, so a delta is the change between two
    // displayed weights. Each readable row compares with the previous
    // readable entry, which may lie outside the visible rows.
    final shown = <double?>[];
    final previous = <double?>[];
    double? last;
    for (final entry in widget.entries) {
      final kg = entry.weightKg;
      final value = kg == null
          ? null
          : roundBodyweight(UnitService.fromKg(kg, widget.unit));
      shown.add(value);
      previous.add(last);
      if (value != null) last = value;
    }

    // Newest first.
    final collapsed =
        !widget.expanded &&
        widget.entries.length > BodyweightHistoryCard.collapsedRows;
    final count = collapsed
        ? BodyweightHistoryCard.collapsedRows
        : widget.entries.length;
    final day = widget.today ?? DateTime.now();
    String dateOf(BodyweightEntry entry) => entry.dateAvailable
        ? fmtDateInYear(entry.date, localeName, today: day, weekday: true)
        : l.plainTodayNoDate;
    final dates = [
      for (var i = 0; i < count; i++)
        dateOf(widget.entries[widget.entries.length - 1 - i]),
    ];
    final dateWidth = _dateColumn.width(context, dates);
    final rows = <Widget>[];
    for (var i = 0; i < count; i++) {
      final index = widget.entries.length - 1 - i;
      rows.add(
        _row(
          context,
          entry: widget.entries[index],
          date: dates[i],
          dateWidth: dateWidth,
          value: shown[index],
          prevValue: previous[index],
          unitLabel: unitLabel,
          tokens: tokens,
          l: l,
        ),
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...rows,
          if (collapsed)
            TextButton(
              key: const Key('bodyweight-show-all'),
              onPressed: widget.onShowAll,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                shape: const RoundedRectangleBorder(),
              ),
              child: Text(
                l.bodyweightShowAll(widget.entries.length),
                style: WorkoutType.body(
                  size: 14,
                  weight: FontWeight.w500,
                  color: tokens.text,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context, {
    required BodyweightEntry entry,
    required String date,
    required double dateWidth,
    required double? value,
    required double? prevValue,
    required String unitLabel,
    required WorkoutTokens tokens,
    required AppLocalizations l,
  }) {
    final diff = value != null && prevValue != null ? value - prevValue : null;
    final editable =
        widget.onEdit != null &&
        entry.dateAvailable &&
        entry.id != null &&
        entry.localRevision != null;
    final row = LogRow(
      date: date,
      dateWidth: dateWidth,
      value: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: value == null ? '—' : fmtBodyweight(value),
                style: WorkoutType.mono(
                  size: 14,
                  weight: FontWeight.w400,
                  color: tokens.text,
                ),
              ),
              if (value != null)
                TextSpan(
                  text: unitLabel,
                  style: WorkoutType.mono(size: 12, color: tokens.faint),
                ),
            ],
          ),
          maxLines: 1,
          softWrap: false,
        ),
      ),
      change: value == null
          ? Text(
              l.bodyweightUnavailable,
              textAlign: TextAlign.end,
              style: WorkoutType.body(size: 12, color: tokens.faint),
            )
          : diff != null
          ? FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                signedChange(diff, fmtBodyweight, l),
                maxLines: 1,
                softWrap: false,
                style: WorkoutType.mono(
                  size: 12,
                  weight: FontWeight.w400,
                  color:
                      bodyweightDeltaTone(
                            displayedBodyweightDelta(diff),
                            widget.goal,
                          ) ==
                          DeltaTone.good
                      ? tokens.accentText
                      : tokens.dim,
                ),
              ),
            )
          : null,
      onTap: editable ? () => widget.onEdit!(entry) : null,
      onTapHint: editable ? l.bodyweightEditTitle : null,
    );
    final id = entry.id;
    if (id == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        row,
        SyncRecordMark(
          kind: RecordKind.bodyweight,
          id: id,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
        ),
      ],
    );
  }
}
