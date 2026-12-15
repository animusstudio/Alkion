import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/alkion_icon.dart';
import '../data/exercise_repository.dart';
import '../data/models.dart';
import '../data/body_workload.dart';
import '../data/body_workload_projection.dart';
import '../catalog/catalog.dart';
import '../catalog_ui/catalog_scope.dart';
import '../ui/body_figure.dart';
import '../data/session_repository.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../units/unit_service.dart';
import '../util/error_message.dart';
import '../widgets/fit_label.dart';
import '../widgets/state_motion.dart';
import '../widgets/pr_badge.dart';
import '../widgets/glyph_loading.dart';
import '../widgets/tag.dart';
import '../widgets/plan_form.dart';
import '../catalog_ui/catalog_set_format.dart';

/// Post-session summary overlay.
///
/// Visual spec: README "Screens → 3. Session summary".
///
/// Shows:
/// - Success check mark
/// - `"{name} · {focus}"` title (from `split_label`)
/// - Stat tiles: Duration, Sets, Volume, PRs
/// - Top sets list with PR badges
/// - "Done" button → pops to the launcher
class SessionSummaryScreen extends StatefulWidget {
  const SessionSummaryScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<SessionSummaryScreen> createState() => _SessionSummaryScreenState();
}

class _SessionSummaryScreenState extends State<SessionSummaryScreen> {
  LocalDatabase? _database;
  StoreToken? _dependencyToken;

  SessionSummaryRow? _session;
  List<ExerciseBlockData>? _blocks;
  Map<String, String> _exerciseNames = {};
  bool _loading = true;
  WorkoutWorkload _workload = WorkoutWorkload.loading(
    WorkoutWorkloadMode.saved,
  );

  CatalogBundle? _bundle;
  bool _started = false;
  int _loadEpoch = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bundle = CatalogScope.maybeOf(context)?.bundle;
    final database = Provider.of<LocalDatabase>(context);
    final token = database.token;
    if (!_started ||
        !identical(bundle, _bundle) ||
        !identical(database, _database) ||
        _dependencyToken?.profileId != token.profileId ||
        _dependencyToken?.generation != token.generation) {
      _started = true;
      _bundle = bundle;
      _database = database;
      _dependencyToken = token;
      _load();
    }
  }

  /// Error state: [_notFound] means the session row was missing; otherwise
  /// [_loadError] (when non-null) carries the failure. It is mapped to a
  /// localized message at build time so the locale is fully available; the
  /// exception text itself is never shown.
  bool _notFound = false;
  Object? _loadError;

  Future<void> _load() async {
    final epoch = ++_loadEpoch;
    final database = context.read<LocalDatabase>();
    final token = database.token;
    final sessionRepo = SessionRepository.local(database);
    final exerciseRepo = ExerciseRepository.local(database);
    _loading = true;
    _loadError = null;
    _notFound = false;
    _workload = WorkoutWorkload.loading(WorkoutWorkloadMode.saved);
    try {
      // Read the session summary row
      final rows = await database.getAll(
        'SELECT * FROM sessions WHERE id = ?',
        [widget.sessionId],
      );
      if (!mounted ||
          epoch != _loadEpoch ||
          !identical(database, context.read<LocalDatabase>())) {
        return;
      }
      requireWorkloadToken(database, token);
      if (rows.isEmpty) {
        setState(() {
          _notFound = true;
          _workload = WorkoutWorkload.unavailable(WorkoutWorkloadMode.saved);
          _loading = false;
        });
        return;
      }
      final session = SessionSummaryRow.fromRow(rows.first);

      // Read and group sets
      final sets = await sessionRepo.setsForSession(widget.sessionId);
      final blocks = sessionRepo.groupIntoBlocks(sets);

      // Load exercise names for display
      final allExercises = await exerciseRepo.all();
      final names = {for (final e in allExercises) e.id: e.name};

      final views = await resolveSavedWorkloads(
        database: database,
        sets: sets,
        exercisesById: {for (final e in allExercises) e.id: e},
        currentBundle: _bundle,
      );
      requireWorkloadToken(database, token);
      if (!mounted ||
          epoch != _loadEpoch ||
          !identical(database, context.read<LocalDatabase>())) {
        return;
      }
      setState(() {
        _workload = views.recorded;
        _session = session;
        _blocks = blocks;
        _exerciseNames = names;
        _loading = false;
      });
    } catch (e) {
      if (!mounted ||
          epoch != _loadEpoch ||
          !identical(database, context.read<LocalDatabase>())) {
        return;
      }
      setState(() {
        _workload = WorkoutWorkload.unavailable(WorkoutWorkloadMode.saved);
        _loadError = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final unit = context.watch<UnitService>();
    final l = AppLocalizations.of(context);

    final loadFailure = _loadError == null ? null : userMessage(l, _loadError!);
    final errorMessage = _notFound
        ? l.summarySessionNotFound
        : loadFailure != null
        ? '${l.summaryLoadFailed}\n${loadFailure.message}'
        : null;

    return Scaffold(
      body: GlyphReveal.builder(
        loading: _loading,
        // The first load of the screen.
        shape: GlyphRevealShape.wave,
        skeleton: const _SummarySkeleton(),
        builder: (context) => errorMessage != null
            ? _ErrorState(
                onWorkload: () =>
                    showBodyWorkloadSheet(context, workload: () => _workload),
                error: errorMessage,
                details: _notFound ? null : loadFailure?.details,
                doneLabel: l.commonDone,
                tokens: tokens,
                onDone: () =>
                    Navigator.of(context).popUntil((route) => route.isFirst),
              )
            : _SummaryBody(
                onWorkload: () =>
                    showBodyWorkloadSheet(context, workload: () => _workload),
                session: _session!,
                blocks: _blocks!,
                exerciseNames: _exerciseNames,
                unit: unit,
                tokens: tokens,
                onDone: () =>
                    Navigator.of(context).popUntil((route) => route.isFirst),
              ),
      ),
    );
  }
}

/// The summary's shape while the finished session loads: the mark, title and
/// date, the stat tiles, then exercise rows.
class _SummarySkeleton extends StatelessWidget {
  const _SummarySkeleton();

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, padding.top + 24, 16, 0),
      child: GlyphSkeleton.blocks(const [
        GlyphBlock(72, width: 72, align: 0),
        GlyphBlock(22, widthFactor: .6, gap: 20, align: 0),
        GlyphBlock(12, widthFactor: .3, gap: 6, align: 0),
        GlyphBlock(64, gap: 24),
        GlyphBlock(14, widthFactor: .55, gap: 24),
        GlyphBlock(12, widthFactor: .8, gap: 10),
        GlyphBlock(14, widthFactor: .48, gap: 20),
        GlyphBlock(12, widthFactor: .72, gap: 10),
      ]),
    );
  }
}

// ── Summary body ──────────────────────────────────────────────────────────────

class _SummaryBody extends StatelessWidget {
  const _SummaryBody({
    required this.onWorkload,
    required this.session,
    required this.blocks,
    required this.exerciseNames,
    required this.unit,
    required this.tokens,
    required this.onDone,
  });

  final VoidCallback onWorkload;
  final SessionSummaryRow session;
  final List<ExerciseBlockData> blocks;
  final Map<String, String> exerciseNames;
  final UnitService unit;
  final WorkoutTokens tokens;
  final VoidCallback onDone;

  int get _totalSets =>
      blocks.fold(0, (n, b) => n + b.sets.where((s) => !s.isWarmup).length);

  CompatibilityCoverage get _coverage =>
      CompatibilityCoverage.sets(blocks.expand((b) => b.sets));

  int get _prCount => blocks.where((b) => b.isPr).length;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final durationMin = session.durationMin;
    final splitLabel = session.splitLabel ?? '';

    // Parse name · focus from the stored split_label (middot separator)
    final parts = splitLabel.split(' · ');
    final title = parts.isNotEmpty ? parts[0] : splitLabel;
    final focus = parts.length > 1 ? parts.sublist(1).join(' · ') : '';

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            16,
            MediaQuery.of(context).padding.top + 24,
            16,
            MediaQuery.of(context).padding.bottom + 24,
          ),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // ── Header (success icon + title + date) ─────────────────
              StaggeredEntrance(
                index: 0,
                child: Column(
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: tokens.surface2,
                        borderRadius: BorderRadius.circular(AppRadius.panel),
                      ),
                      alignment: Alignment.center,
                      child: SuccessMark(
                        key: ValueKey('completed-${session.id}'),
                        event: session.id,
                      ),
                    ),
                    const SizedBox(height: 20),

                    // ── Title ──────────────────────────────────────────
                    FitLabel.rich(
                      TextSpan(
                        style: WorkoutType.display(
                          size: 22,
                          weight: FontWeight.w500,
                          color: tokens.text,
                        ),
                        children: [
                          TextSpan(text: title),
                          if (focus.isNotEmpty) ...[
                            TextSpan(
                              text: ' · $focus',
                              style: WorkoutType.display(
                                size: 22,
                                weight: FontWeight.w500,
                                color: tokens.faint,
                              ),
                            ),
                          ],
                        ],
                      ),
                      maxLines: 3,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),

                    Text(
                      session.date,
                      style: WorkoutType.mono(size: 12, color: tokens.dim),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // ── Stat tiles ───────────────────────────────────────────
              StaggeredEntrance(
                index: 1,
                child: _StatTiles(
                  durationMin: durationMin,
                  totalSets: _totalSets,
                  volumeKg: _coverage.unavailable
                      ? null
                      : _coverage.knownSubtotal,
                  prCount: _prCount,
                  unit: unit,
                  tokens: tokens,
                ),
              ),
              if (!_coverage.complete)
                Text(
                  l.plainWorkoutBasedOn(_coverage.known, _coverage.total),
                  style: WorkoutType.body(size: 12, color: tokens.dim),
                ),
              const SizedBox(height: 32),

              // ── Top sets list ────────────────────────────────────────
              if (blocks.isNotEmpty)
                StaggeredEntrance(
                  index: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        blocks.any((b) => b.catalog != null)
                            ? l.catalogMeasurement
                            : l.summaryTopSets,
                        style: WorkoutType.body(
                          size: 12,
                          weight: FontWeight.w500,
                          color: tokens.dim,
                        ),
                      ),
                      const SizedBox(height: 10),
                      for (final block in blocks)
                        SummaryExerciseRow(
                          block: block,
                          name:
                              exerciseNames[block.exerciseId] ??
                              block.exerciseId,
                          unit: unit,
                          tokens: tokens,
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 32),

              BodyWorkloadButton(
                key: const Key('summary-workload'),
                onPressed: onWorkload,
              ),
              const SizedBox(height: 16),
              // ── Done button ──────────────────────────────────────────
              StaggeredEntrance(
                index: 3,
                child: PrimaryBtn(
                  l.commonDone,
                  enabled: true,
                  onTap: onDone,
                  glitch: true,
                ),
              ),
            ]),
          ),
        ),
      ],
    );
  }
}

// ── Stat tiles ────────────────────────────────────────────────────────────────

class _StatTiles extends StatelessWidget {
  const _StatTiles({
    required this.durationMin,
    required this.totalSets,
    required this.volumeKg,
    required this.prCount,
    required this.unit,
    required this.tokens,
  });

  final int? durationMin;
  final int totalSets;
  final double? volumeKg;
  final int prCount;
  final UnitService unit;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final columns =
            box.maxWidth < 360 ||
                MediaQuery.textScalerOf(context).scale(12) > 18
            ? 2
            : 4;
        final width = (box.maxWidth - (columns - 1) * 12) / columns;
        final tiles = [
          _TileInner(
            label: l.summaryDuration,
            value: durationMin == null ? '—' : '${durationMin}m',
            tokens: tokens,
          ),
          _TileInner(label: l.summarySets, value: '$totalSets', tokens: tokens),
          _TileInner(
            label: l.summaryVolume,
            value: volumeKg == null ? '—' : unit.fmtVol(volumeKg!),
            tokens: tokens,
          ),
          _TileInner(
            label: l.summaryPrs,
            value: '$prCount',
            highlight: prCount > 0,
            tokens: tokens,
          ),
        ];
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final tile in tiles) SizedBox(width: width, child: tile),
          ],
        );
      },
    );
  }
}

/// The tile card content without the [Expanded] wrapper, so it can be reused
/// inside an animated builder.
class _TileInner extends StatelessWidget {
  const _TileInner({
    required this.label,
    required this.value,
    required this.tokens,
    this.highlight = false,
  });

  final String label;
  final String value;
  final WorkoutTokens tokens;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.line)),
      ),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              softWrap: false,
              style: WorkoutType.mono(
                size: 22,
                weight: FontWeight.w400,
                color: highlight ? tokens.accentText : tokens.text,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 2),
          FitLabel(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            style: WorkoutType.body(size: 12, color: tokens.dim),
          ),
        ],
      ),
    );
  }
}

// ── Top set row ───────────────────────────────────────────────────────────────

/// One exercise on the summary: its name and either every set (catalog
/// blocks) or the top set (classic blocks), each with its RIR tag when one was
/// logged.
@visibleForTesting
class SummaryExerciseRow extends StatelessWidget {
  const SummaryExerciseRow({
    super.key,
    required this.block,
    required this.name,
    required this.unit,
    required this.tokens,
  });

  final ExerciseBlockData block;
  final String name;
  final UnitService unit;
  final WorkoutTokens tokens;

  @override
  Widget build(BuildContext context) {
    if (block.sets.first.catalog case final evidence?) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FitLabel(
              evidence.selection.displayLabel,
              maxLines: 3,
              style: WorkoutType.body(size: 16, color: tokens.text),
            ),
            if (evidence.selection.contextLabel.isNotEmpty)
              Text(
                evidence.selection.contextLabel,
                style: WorkoutType.body(size: 14, color: tokens.dim),
              ),
            const SizedBox(height: 8),
            for (final set in block.sets)
              _SummarySetLine(
                values: CatalogSetText(set.catalog!, size: 14),
                rir: _shownRir(set),
              ),
          ],
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FitLabel(
            name,
            maxLines: 2,
            style: WorkoutType.body(
              size: 16,
              weight: FontWeight.w500,
              color: tokens.text,
            ),
          ),
          const SizedBox(height: 8),
          _SummarySetLine(
            values: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: block.coverage.complete
                          ? unit.fmtWt(block.topWeight)
                          : '—',
                      style: WorkoutType.mono(
                        size: 16,
                        weight: FontWeight.w500,
                        color: tokens.text,
                      ),
                    ),
                    TextSpan(
                      text: unit.uLabel,
                      style: WorkoutType.mono(size: 12, color: tokens.dim),
                    ),
                    TextSpan(
                      text: block.coverage.complete
                          ? ' × ${block.topReps}'
                          : ' × —',
                      style: WorkoutType.mono(size: 14, color: tokens.dim),
                    ),
                  ],
                ),
                maxLines: 1,
                softWrap: false,
              ),
            ),
            rir: _topSetRir(block),
            badge: block.isPr
                ? const PRBadge(small: true)
                : Tag(
                    label: AppLocalizations.of(context).plainWorkoutTopSet,
                    tone: TagTone.solid,
                  ),
          ),
        ],
      ),
    );
  }
}

/// The RIR a finished set shows: a logged working set's own value, as stored
/// (even outside `rirMin..rirMax`, like the live set line). A warm-up and a
/// set without one show none.
int? _shownRir(LoggedSet set) => set.isWarmup ? null : set.rir;

/// The RIR of [block]'s top set, found the way `groupSetsIntoBlocks` chose it:
/// the flagged working set, else the one carrying the top weight and reps.
int? _topSetRir(ExerciseBlockData block) {
  final working = block.sets.where((s) => !s.isWarmup);
  final top =
      working.where((s) => s.isTopSet).firstOrNull ??
      working
          .where(
            (s) => s.weightKg == block.topWeight && s.reps == block.topReps,
          )
          .firstOrNull;
  return top == null ? null : _shownRir(top);
}

/// One set's line: the [values] on the left, the RIR tag (when [rir] is set)
/// and any [badge] on the right. The values keep their size and the tags drop
/// under them when the row is too narrow for both, so nothing overflows. The
/// line reads as one piece ("140 kg × 6, RIR 1").
class _SummarySetLine extends StatelessWidget {
  const _SummarySetLine({required this.values, this.rir, this.badge});

  final Widget values;
  final int? rir;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final rirTag = rir == null
        ? null
        : Tag(key: const Key('summary-set-rir'), label: l.sessionRir(rir!));
    if (rirTag == null && badge == null) return values;
    return MergeSemantics(
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          values,
          // The tags stay together, and the top-set tag drops under the RIR
          // tag when even they do not fit one line.
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [?rirTag, ?badge],
          ),
        ],
      ),
    );
  }
}

// ── Error state ───────────────────────────────────────────────────────────────

class _ErrorState extends StatelessWidget {
  const _ErrorState({
    required this.onWorkload,
    required this.error,
    required this.details,
    required this.doneLabel,
    required this.tokens,
    required this.onDone,
  });

  final VoidCallback onWorkload;
  final String error;
  final String? details;
  final String doneLabel;
  final WorkoutTokens tokens;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AlkionIcon(AlkionGlyph.error, size: 48, color: tokens.danger),
            const SizedBox(height: 16),
            Text(
              error,
              style: WorkoutType.body(size: 14, color: tokens.dim),
              textAlign: TextAlign.center,
            ),
            if (details case final code?) ...[
              const SizedBox(height: 6),
              Text(
                code,
                key: const Key('summary-error-details'),
                style: WorkoutType.mono(size: 11, color: tokens.faint),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 24),
            BodyWorkloadButton(
              key: const Key('summary-workload'),
              onPressed: onWorkload,
            ),
            const SizedBox(height: 16),
            PrimaryBtn(doneLabel, enabled: true, onTap: onDone, glitch: true),
          ],
        ),
      ),
    );
  }
}
