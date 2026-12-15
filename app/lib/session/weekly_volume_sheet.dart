import 'dart:async';

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/muscle_target_repository.dart';
import '../ui/today_labels.dart';
import '../data/stats_repository.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../util/calendar_keys.dart';
import '../widgets/glyph_loading.dart';
import '../widgets/volume_bars.dart';
import 'active_session_controller.dart';
import 'live_weekly_volume.dart';
import '../widgets/w_sheet.dart';

/// Opens the live workout's weekly volume: this week's finished sets plus
/// the workout in progress, updating while the sheet is open.
///
/// The sheet's height follows its rows, and a sheet keeps one height while
/// it slides, so it opens once the first counts are read, or after
/// [Motion.grace] with its loading lines if the read takes longer.
Future<void> showWeeklyVolumeSheet(
  BuildContext context, {
  required ActiveSessionController controller,
  required LocalDatabase? database,
}) {
  // One week boundary and one read per open sheet, made here and never in
  // build (re-listen rule).
  final week = weekStart(DateTime.now());
  return showWeeklyVolumeSheetFor(
    context,
    controller: controller,
    weekStart: week,
    volume: database == null
        ? null
        : StatsRepository.local(
            database,
          ).watchWeeklyVolumeByMuscle(weekStart: week),
    targets: database == null
        ? null
        : MuscleTargetRepository.local(database).watchTargets(),
  );
}

/// The controllers whose sheet is waiting for its first counts: a second
/// call meanwhile opens nothing.
final _waiting = <ActiveSessionController>{};

/// [showWeeklyVolumeSheet] over [volume] and [targets], each listened to
/// once: the wait and the open sheet share that one read. Null streams open
/// the sheet at once, saying volume is unavailable.
@visibleForTesting
Future<void> showWeeklyVolumeSheetFor(
  BuildContext context, {
  required ActiveSessionController controller,
  required DateTime weekStart,
  required Stream<WeeklyMuscleVolume>? volume,
  required Stream<List<MuscleTarget>>? targets,
}) async {
  if (!_waiting.add(controller)) return;
  final Future<void> shown;
  try {
    final read = volume == null || targets == null
        ? null
        : WeeklyVolumeRead(volume, targets);
    await read?.knownWithin(Motion.grace);
    if (!context.mounted) {
      read?.dispose();
      return;
    }
    shown = showWSheet<void>(
      context,
      // A populated week reaches about half the screen.
      tall: true,
      builder: (_) => WeeklyVolumeSheet(
        controller: controller,
        weekStart: weekStart,
        read: read,
      ),
    );
  } finally {
    _waiting.remove(controller);
  }
  await shown;
}

/// One read of this week's counts and the targets: a single listener on
/// each stream, held from before the sheet opens until it closes.
class WeeklyVolumeRead extends ChangeNotifier {
  WeeklyVolumeRead(
    Stream<WeeklyMuscleVolume> volume,
    Stream<List<MuscleTarget>> targets,
  ) {
    _volume = volume.listen(
      (v) => _set(() => this.volume = _data(v)),
      onError: (Object e, StackTrace s) =>
          _set(() => this.volume = _error(e, s)),
    );
    _targets = targets.listen(
      (v) => _set(() => this.targets = _data(v)),
      onError: (Object e, StackTrace s) =>
          _set(() => this.targets = _error(e, s)),
    );
  }

  late final StreamSubscription<WeeklyMuscleVolume> _volume;
  late final StreamSubscription<List<MuscleTarget>> _targets;
  final _known = Completer<void>();

  AsyncSnapshot<WeeklyMuscleVolume> volume = const AsyncSnapshot.waiting();
  AsyncSnapshot<List<MuscleTarget>> targets = const AsyncSnapshot.waiting();

  /// Both values are in, or one of them failed.
  bool get known =>
      volume.hasError || targets.hasError || volume.hasData && targets.hasData;

  static AsyncSnapshot<T> _data<T>(T value) =>
      AsyncSnapshot.withData(ConnectionState.active, value);
  static AsyncSnapshot<T> _error<T>(Object error, StackTrace stack) =>
      AsyncSnapshot.withError(ConnectionState.active, error, stack);

  void _set(VoidCallback change) {
    change();
    if (known && !_known.isCompleted) _known.complete();
    notifyListeners();
  }

  /// Completes once [known], or after [grace], whichever comes first.
  Future<void> knownWithin(Duration grace) =>
      _known.future.timeout(grace, onTimeout: () {});

  @override
  void dispose() {
    _volume.cancel();
    _targets.cancel();
    super.dispose();
  }
}

class WeeklyVolumeSheet extends StatefulWidget {
  const WeeklyVolumeSheet({
    super.key,
    required this.controller,
    required this.weekStart,
    required this.read,
  });

  final ActiveSessionController controller;

  /// The Monday the [read] counts from; the draft counts against it.
  final DateTime weekStart;

  /// This week's counts and the targets, which the sheet ends when it
  /// closes. Null when no store is open: the sheet then says volume is
  /// unavailable.
  final WeeklyVolumeRead? read;

  @override
  State<WeeklyVolumeSheet> createState() => _WeeklyVolumeSheetState();
}

class _WeeklyVolumeSheetState extends State<WeeklyVolumeSheet> {
  @override
  void dispose() {
    widget.read?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .9,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          key: const Key('weekly-volume-sheet'),
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l.todayWeeklyVolume,
                      style: WorkoutType.display(size: 22, color: t.text),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: l.commonDone,
                    onPressed: () => Navigator.pop(context),
                    icon: const AlkionIcon(AlkionGlyph.close),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              switch (widget.read) {
                null => _message(l.todayVolumeUnavailable),
                final read => ListenableBuilder(
                  listenable: read,
                  builder: (context, _) =>
                      _content(context, read.volume, read.targets),
                ),
              },
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    AsyncSnapshot<WeeklyMuscleVolume> volume,
    AsyncSnapshot<List<MuscleTarget>> targets,
  ) {
    final l = AppLocalizations.of(context);
    if (volume.hasError || targets.hasError) {
      return _message(l.todayVolumeUnavailable);
    }
    if (!volume.hasData || !targets.hasData) {
      return Semantics(
        label: l.todayVolumeLoading,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: GlyphSkeleton.lines(
            widths: const [.9, .72, .8, .5],
            lineHeight: 10,
            gap: 10,
          ),
        ),
      );
    }
    final targetMap = {for (final t in targets.data!) t.muscle: t.targetSets};
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final draft = widget.controller.draftOrNull;
        final catalog = catalogVolumeAttribution(context);
        final attributed = volume.data!.attribute(catalog.targets);
        final combined = LiveWeeklyVolume.combine(
          volume: attributed.groups,
          unknownSets: attributed.unknownSets,
          targets: targetMap,
          draft: draft == null
              ? null
              : DraftVolume.of(
                  draft,
                  weekStart: widget.weekStart,
                  now: DateTime.now(),
                  targets: catalog.targets,
                ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (combined.unknownSets > 0) ...[
              _message(l.todayVolumeUnknown(combined.unknownSets)),
              const SizedBox(height: 10),
            ],
            if (combined.rows.isNotEmpty)
              VolumeBars(
                rows: [
                  for (final r in combined.rows)
                    (
                      muscle: volumeGroupLabel(
                        context,
                        r.muscle,
                        catalog.browse,
                      ),
                      sets: r.sets,
                      target: r.target,
                    ),
                ],
                live: combined.live,
              )
            else if (combined.unknownSets == 0)
              _message(l.todayNoSetsLogged),
          ],
        );
      },
    );
  }

  Widget _message(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: WorkoutType.body(size: 12, color: context.tokens.dim),
    ),
  );
}
