import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/body_workload.dart' show WorkloadAvailability;
import '../data/progress_sets.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import 'bodyweight_view.dart';
import 'progress_exercise.dart';
import 'progress_heatmap.dart' show ProgressBodySurfaceBuilder;
import 'progress_muscles.dart';
import 'progress_overview.dart';
import 'progress_segments.dart';

/// The sentinel value used to represent the Bodyweight target.
const String bwId = '__bodyweight__';

/// Progress's sections, in switcher order. Overview is the default.
enum ProgressSection { overview, muscles, exercise, bodyweight }

/// Progress tab: one switcher over the Overview, Muscles, Exercise and
/// Bodyweight sections (A1).
///
/// Opens on Overview. An [initialTarget] (a row on Today) opens on its
/// section instead: [bwId] opens Bodyweight, anything else is an exercise id
/// the Exercise section opens on. Each new [targetRequest] applies the
/// current [initialTarget] again, so a repeated tap on the same Today row
/// still lands on it. The target never pins the screen: the switcher reaches
/// every section afterwards.
///
/// [visible] is whether the Progress tab is the shell's current tab. Nothing
/// is built and nothing is read until it is first true (the shell's
/// IndexedStack builds every tab at launch). A section is then built the
/// first time it is shown and kept, with its own period, role, region, metric
/// and scroll choices, while another section is shown. The Muscles body is
/// mounted only while [visible] is true AND Muscles is shown.
///
/// Overview and Muscles share one snapshot stream over one window. It is
/// created when one of them is first shown and created again (rebuilding both
/// sections over it) when:
/// - Overview or Muscles is shown after the last snapshot was unavailable or
///   the stream ended, so a store that recovers is read again;
/// - the tab becomes visible in a later week than the window's newest week.
class ProgressScreen extends StatefulWidget {
  const ProgressScreen({
    super.key,
    this.initialTarget,
    this.targetRequest = 0,
    this.visible = true,
    this.now,
    this.clock,
    this.bodySurface,
    this.watchSnapshots,
  }) : assert(now == null || clock == null, 'Pass now or clock, not both');

  final String? initialTarget;
  final int targetRequest;
  final bool visible;

  /// A fixed day the Overview, Muscles and Bodyweight windows end on (tests).
  /// Null reads [clock], or [DateTime.now], each time a window is made.
  final DateTime? now;

  /// The current time, read each time a window is made; defaults to
  /// [DateTime.now] (tests move it across a week).
  final DateTime Function()? clock;

  /// Replaces the Muscles native body (tests).
  @visibleForTesting
  final ProgressBodySurfaceBuilder? bodySurface;

  /// Replaces the local [ProgressSetsRepository.watch] behind Overview and
  /// Muscles (tests). Called once per shared stream; the result must be
  /// re-listenable.
  @visibleForTesting
  final Stream<ProgressSetsSnapshot> Function(ProgressWindow window)?
  watchSnapshots;

  @override
  State<ProgressScreen> createState() => _ProgressScreenState();
}

ProgressSection? _sectionFor(String? target) => switch (target) {
  null => null,
  bwId => ProgressSection.bodyweight,
  _ => ProgressSection.exercise,
};

bool _readsSnapshots(ProgressSection section) =>
    section == ProgressSection.overview || section == ProgressSection.muscles;

class _ProgressScreenState extends State<ProgressScreen>
    with SingleTickerProviderStateMixin {
  late ProgressSection _section;
  final _built = <ProgressSection>{};

  /// The exercise the Exercise section opens on, and a generation that
  /// rebuilds it fresh for each new exercise target.
  String? _exerciseTarget;
  int _exerciseGeneration = 0;

  late final AnimationController _fade;

  // Shared by Overview and Muscles; null until one of them is first shown.
  // [_connect] replaces all three together and bumps [_snapshotGeneration],
  // which keys both sections so they subscribe to the new stream.
  ProgressWindow? _window;
  SharedLatest<ProgressSetsSnapshot>? _snapshots;
  ProgressOverviewSource? _overview;
  int _snapshotGeneration = 0;

  DateTime _clock() => widget.now ?? widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(vsync: this, value: 1);
    _section = ProgressSection.overview;
    _applyTarget();
    if (widget.visible) _show();
  }

  void _applyTarget() {
    final target = widget.initialTarget;
    _section = _sectionFor(target) ?? _section;
    if (target != null && target != bwId) {
      _exerciseTarget = target;
      _exerciseGeneration++;
    }
  }

  /// Builds the current section and connects or reconnects the shared
  /// snapshots it needs. [returning] is a hidden-to-visible change, the only
  /// time the window may move to a new week.
  void _show({bool returning = false}) {
    _built.add(_section);
    final shared = _snapshots;
    if (shared == null) {
      if (_readsSnapshots(_section)) _connect();
      return;
    }
    final moved =
        returning &&
        ProgressWindow.ending(_clock()).lastWeek != _window!.lastWeek;
    if (moved || (_readsSnapshots(_section) && _failed(shared))) _connect();
  }

  static bool _failed(SharedLatest<ProgressSetsSnapshot> shared) =>
      shared.ended ||
      shared.errored ||
      shared.latest?.availability == WorkloadAvailability.unavailable;

  /// A new window, one new upstream watch and a new Overview source over it.
  void _connect() {
    final now = _clock();
    final window = ProgressWindow.ending(now);
    final db = context.read<LocalDatabase>();
    final shared = SharedLatest(
      widget.watchSnapshots?.call(window) ??
          ProgressSetsRepository.local(db).watch(window),
    );
    _window = window;
    _snapshots = shared;
    _overview = ProgressOverviewSource.local(
      db,
      now: now,
      window: window,
      snapshots: shared.stream,
    );
    _snapshotGeneration++;
  }

  @override
  void didUpdateWidget(ProgressScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final targeted =
        widget.initialTarget != null &&
        (widget.targetRequest != oldWidget.targetRequest ||
            widget.initialTarget != oldWidget.initialTarget);
    final returning = widget.visible && !oldWidget.visible;
    final from = _section;
    if (targeted) _applyTarget();
    if (widget.visible && (targeted || returning)) {
      _show(returning: returning);
    }
    if (_section != from) _playFade();
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  void _playFade() {
    final duration = Motion.of(context, Motion.fast);
    if (duration == Duration.zero) {
      _fade.value = 1;
      return;
    }
    _fade.duration = duration;
    _fade.forward(from: .35);
  }

  void _select(ProgressSection section) {
    final from = _section;
    setState(() {
      _section = section;
      _show();
    });
    if (section != from) _playFade();
  }

  String _label(AppLocalizations l, ProgressSection section) =>
      switch (section) {
        ProgressSection.overview => l.progressSectionOverview,
        ProgressSection.muscles => l.progressSectionMuscles,
        ProgressSection.exercise => l.progressSectionExercise,
        ProgressSection.bodyweight => l.progressSectionBodyweight,
      };

  /// Overview and Muscles do not scroll by themselves.
  Widget _scrolling(BuildContext context, Widget child) =>
      SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, bottomNavInset(context)),
        child: child,
      );

  Widget _child(BuildContext context, ProgressSection section) {
    if (!_built.contains(section)) return const SizedBox.shrink();
    return switch (section) {
      ProgressSection.overview => _scrolling(
        context,
        ProgressOverviewSection(
          key: ValueKey('progress-overview-$_snapshotGeneration'),
          source: _overview,
        ),
      ),
      ProgressSection.muscles => _scrolling(
        context,
        ProgressMusclesSection(
          key: ValueKey('progress-muscles-$_snapshotGeneration'),
          window: _window,
          snapshots: _snapshots?.stream,
          visible: widget.visible && _section == ProgressSection.muscles,
          bodySurface: widget.bodySurface,
        ),
      ),
      ProgressSection.exercise => ProgressExerciseSection(
        key: ValueKey('progress-exercise-$_exerciseGeneration'),
        initialExerciseId: _exerciseTarget,
      ),
      ProgressSection.bodyweight => BodyweightView(
        now: widget.now ?? widget.clock?.call(),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, top + 8, 16, 8),
          child: ProgressSegments(
            key: const Key('progress-sections'),
            label: l.progressSectionsLabel,
            options: [
              for (final section in ProgressSection.values)
                (
                  key: ValueKey('progress-section-${section.name}'),
                  label: _label(l, section),
                  selected: section == _section,
                  onTap: () => _select(section),
                ),
            ],
          ),
        ),
        Expanded(
          // The switcher above already holds the status-bar inset; the
          // Exercise and Bodyweight lists pad by it themselves.
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: FadeTransition(
              opacity: _fade,
              child: IndexedStack(
                index: _section.index,
                children: [
                  for (final section in ProgressSection.values)
                    KeyedSubtree(
                      key: ValueKey('progress-section-body-${section.name}'),
                      child: _child(context, section),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One upstream subscription shared by every listener of [stream], with the
/// latest value replayed to a new one.
///
/// The upstream starts with the first listener and is cancelled when the last
/// one leaves. When the upstream ends, every listener is closed; a later
/// listener starts it again, so the source must be re-listenable (as
/// [ProgressSetsRepository.watch] is). [ended] and [errored] tell the owner
/// that the stream needs replacing rather than another listen: a closed
/// listener (a StreamBuilder) does not listen again by itself.
@visibleForTesting
final class SharedLatest<T extends Object> {
  SharedLatest(this._source);

  final Stream<T> _source;
  final _listeners = <MultiStreamController<T>>{};
  StreamSubscription<T>? _upstream;
  T? _latest;
  bool _ended = false, _errored = false;

  /// The shared stream; listen to it as often as needed.
  late final Stream<T> stream = Stream.multi(_listen);

  /// The newest value the upstream sent, kept across upstream restarts.
  T? get latest => _latest;

  /// The upstream ended (done) and has not been started again.
  bool get ended => _ended;

  /// The upstream's last event was an error.
  bool get errored => _errored;

  void _listen(MultiStreamController<T> controller) {
    final cached = _latest;
    if (cached != null) controller.add(cached);
    _listeners.add(controller);
    _upstream ??= _start();
    controller.onCancel = () {
      // Already gone when the upstream ended and closed it.
      if (!_listeners.remove(controller) || _listeners.isNotEmpty) return null;
      final sub = _upstream;
      _upstream = null;
      return sub?.cancel();
    };
  }

  StreamSubscription<T> _start() {
    _ended = false;
    return _source.listen(
      (value) {
        _latest = value;
        _errored = false;
        for (final listener in [..._listeners]) {
          listener.add(value);
        }
      },
      onError: (Object error, StackTrace stack) {
        _errored = true;
        for (final listener in [..._listeners]) {
          listener.addError(error, stack);
        }
      },
      onDone: () {
        _upstream = null;
        _ended = true;
        final closing = [..._listeners];
        _listeners.clear();
        for (final listener in closing) {
          listener.close();
        }
      },
    );
  }
}
