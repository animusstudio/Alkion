import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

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
/// A section is built the first time it is shown and then kept, with its own
/// period, role, region, metric and scroll choices, while another section is
/// shown. Overview and Muscles share one snapshot stream over one window.
/// [visible] is whether the Progress tab is the shell's current tab; the
/// Muscles body is mounted only while it is true AND Muscles is shown.
class ProgressScreen extends StatefulWidget {
  const ProgressScreen({
    super.key,
    this.initialTarget,
    this.targetRequest = 0,
    this.visible = true,
    this.now,
    this.bodySurface,
  });

  final String? initialTarget;
  final int targetRequest;
  final bool visible;

  /// The day the Overview, Muscles and Bodyweight windows end on; defaults to
  /// [DateTime.now] at first use (tests fix it).
  final DateTime? now;

  /// Replaces the Muscles native body (tests).
  @visibleForTesting
  final ProgressBodySurfaceBuilder? bodySurface;

  @override
  State<ProgressScreen> createState() => _ProgressScreenState();
}

ProgressSection? _sectionFor(String? target) => switch (target) {
  null => null,
  bwId => ProgressSection.bodyweight,
  _ => ProgressSection.exercise,
};

class _ProgressScreenState extends State<ProgressScreen>
    with SingleTickerProviderStateMixin {
  late ProgressSection _section;
  final _built = <ProgressSection>{};

  /// The exercise the Exercise section opens on, and a generation that
  /// rebuilds it fresh for each new exercise target.
  String? _exerciseTarget;
  int _exerciseGeneration = 0;

  late final AnimationController _fade;

  // Created once, on first use by Overview or Muscles, and shared by both.
  late final DateTime _now = widget.now ?? DateTime.now();
  late final ProgressWindow _window = ProgressWindow.ending(_now);
  late final Stream<ProgressSetsSnapshot> _snapshots = _shareLatest(
    ProgressSetsRepository.local(context.read<LocalDatabase>()).watch(_window),
  );
  late final ProgressOverviewSource _overview = ProgressOverviewSource.local(
    context.read<LocalDatabase>(),
    now: _now,
    window: _window,
    snapshots: _snapshots,
  );

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(vsync: this, value: 1);
    _applyTarget();
  }

  void _applyTarget() {
    final target = widget.initialTarget;
    _section = _sectionFor(target) ?? ProgressSection.overview;
    if (target != null && target != bwId) {
      _exerciseTarget = target;
      _exerciseGeneration++;
    }
    _built.add(_section);
  }

  @override
  void didUpdateWidget(ProgressScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.targetRequest != oldWidget.targetRequest ||
        widget.initialTarget != oldWidget.initialTarget) {
      final from = _section;
      if (widget.initialTarget != null) _applyTarget();
      if (_section != from) _playFade();
    }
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
    if (section == _section) return;
    setState(() {
      _section = section;
      _built.add(section);
    });
    _playFade();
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
        ProgressOverviewSection(source: _overview),
      ),
      ProgressSection.muscles => _scrolling(
        context,
        ProgressMusclesSection(
          window: _window,
          snapshots: _snapshots,
          visible: widget.visible && _section == ProgressSection.muscles,
          bodySurface: widget.bodySurface,
        ),
      ),
      ProgressSection.exercise => ProgressExerciseSection(
        key: ValueKey('progress-exercise-$_exerciseGeneration'),
        initialExerciseId: _exerciseTarget,
      ),
      ProgressSection.bodyweight => BodyweightView(now: widget.now),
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

/// One upstream subscription shared by every listener, with the latest
/// value replayed to a new one. The upstream starts with the first listener
/// and is cancelled when the last one leaves; [source] must be re-listenable
/// (as [ProgressSetsRepository.watch] is) so a later listener can restart it.
Stream<T> _shareLatest<T extends Object>(Stream<T> source) {
  final listeners = <MultiStreamController<T>>{};
  StreamSubscription<T>? upstream;
  T? last;
  return Stream.multi((controller) {
    final cached = last;
    if (cached != null) controller.add(cached);
    listeners.add(controller);
    upstream ??= source.listen(
      (value) {
        last = value;
        for (final listener in [...listeners]) {
          listener.add(value);
        }
      },
      onError: (Object error, StackTrace stack) {
        for (final listener in [...listeners]) {
          listener.addError(error, stack);
        }
      },
      onDone: () {
        upstream = null;
        for (final listener in [...listeners]) {
          listener.close();
        }
        listeners.clear();
      },
    );
    controller.onCancel = () {
      listeners.remove(controller);
      if (listeners.isNotEmpty) return null;
      final sub = upstream;
      upstream = null;
      return sub?.cancel();
    };
  });
}
