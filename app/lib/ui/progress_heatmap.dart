import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/body_workload.dart';
import '../data/progress_period_bins.dart';
import '../l10n/app_localizations.dart';
import '../settings/settings_service.dart';
import '../theme/app_theme.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';
import 'body_figure.dart' show BodyFigure;
import 'character_body.dart';

/// What the heatmap asks its body surface to draw.
@immutable
final class ProgressBodySurface {
  const ProgressBodySurface({
    required this.scores,
    required this.size,
    required this.background,
    this.selected,
  });

  /// Period-bin scores per region ([progressPeriodScore]).
  final Map<WorkloadMuscle, double> scores;

  /// The chosen A3 region, accented on the body.
  final WorkloadMuscle? selected;
  final Size size;
  final Color background;
}

/// Builds the body surface. The default draws the native [CharacterBody];
/// widget tests inject a plain stand-in so no WebView is needed.
typedef ProgressBodySurfaceBuilder =
    Widget Function(BuildContext context, ProgressBodySurface surface);

/// The Muscles period heatmap (A4): the body coloured by period set counts,
/// and a legend of the period bins.
///
/// The caller decides the empty state: mount this only when the view has
/// attributed sets, so a period without them never shows a cold body.
///
/// [visible] follows Today's split card: while false (another tab or
/// Progress section is showing), the body surface is not mounted at all and
/// a same-size placeholder keeps the layout, so the hidden Progress tab adds
/// no live native surface to the tab stack. Each time it turns true the
/// surface mounts again and draws once for that visit.
class ProgressHeatmap extends StatelessWidget {
  const ProgressHeatmap({
    super.key,
    required this.counts,
    required this.weeks,
    required this.visible,
    this.selected,
    this.background,
    this.surface,
  });

  /// The colour of the surface the body sits on; null is the screen
  /// background, `tokens.bg`.
  final Color? background;

  /// Distinct sets per region over the period: the same counts as the A3
  /// chart for that period. Never summed.
  final Map<WorkloadMuscle, int> counts;
  final int weeks;
  final bool visible;
  final WorkloadMuscle? selected;
  final ProgressBodySurfaceBuilder? surface;

  /// The artwork's widest size; it keeps the figure's 4:7 aspect.
  static const double maxWidth = 200;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    return Column(
      key: const Key('progress-heatmap'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final width = math.min(box.maxWidth, maxWidth);
            final size = Size(width, BodyFigure.artHeightFor(width));
            final request = ProgressBodySurface(
              scores: {
                for (final region in WorkloadMuscle.values)
                  region: progressPeriodScore(counts[region] ?? 0, weeks),
              },
              selected: selected,
              size: size,
              background: background ?? t.bg,
            );
            return Center(
              child: SizedBox.fromSize(
                size: size,
                child: visible
                    ? (surface ?? _liveSurface)(context, request)
                    : const SizedBox.expand(
                        key: Key('progress-heatmap-hidden'),
                      ),
              ),
            );
          },
        ),
        const SizedBox(height: 16),
        ProgressHeatmapLegend(weeks: weeks),
        const SizedBox(height: 8),
        FitLabel(
          l.progressHeatmapLegendNote(weeks),
          key: const Key('progress-heatmap-legend-note'),
          maxLines: 4,
          style: WorkoutType.body(size: 12, color: t.dim),
        ),
      ],
    );
  }
}

Widget _liveSurface(BuildContext context, ProgressBodySurface surface) =>
    _LiveBodySurface(surface: surface);

/// The six period bins in the renderer's ink ramp, laid out like the body
/// sheet's per-workout legend: one row, or two rows of three when the widest
/// label cannot fit a sixth of the row.
class ProgressHeatmapLegend extends StatelessWidget {
  const ProgressHeatmapLegend({super.key, required this.weeks});
  final int weeks;

  static const _gap = 4.0;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, l = AppLocalizations.of(context);
    final labels = progressPeriodBinLabels(weeks);
    final style = WorkoutType.mono(size: 12, color: t.text);
    final scaler = MediaQuery.textScalerOf(context);
    var widest = 0.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    final last = labels.length - 1;
    Widget cell(int i) => Expanded(
      child: Column(
        children: [
          Container(
            height: 8,
            color: Color.lerp(t.text, t.accentText, i / last),
          ),
          const SizedBox(height: 4),
          FitLabel(
            labels[i],
            key: ValueKey('progress-heatmap-bin-$i'),
            maxLines: 1,
            textAlign: TextAlign.center,
            style: style,
          ),
        ],
      ),
    );
    Widget row(int from, int to) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = from; i < to; i++) ...[
          if (i > from) const SizedBox(width: _gap),
          cell(i),
        ],
      ],
    );
    return Semantics(
      container: true,
      label: '${l.progressHeatmapLegendNote(weeks)} ${labels.join(', ')}',
      excludeSemantics: true,
      child: LayoutBuilder(
        key: const Key('progress-heatmap-legend'),
        builder: (context, box) {
          final count = labels.length;
          final cellWidth = (box.maxWidth - _gap * (count - 1)) / count;
          if (widest <= cellWidth) return row(0, count);
          final half = (count / 2).ceil();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(0, half),
              const SizedBox(height: 8),
              row(half, count),
            ],
          );
        },
      ),
    );
  }
}

/// The native body for the heatmap. It opens still (no intro turn) and turns
/// only by horizontal drag or the Front/Back buttons, so it draws once on
/// mount and then only for changes.
///
/// Its [CharacterBody.visible] also covers what the mount decision cannot:
/// the enclosing scroll viewport, a covering route and a disabled ticker.
class _LiveBodySurface extends StatefulWidget {
  const _LiveBodySurface({required this.surface});
  final ProgressBodySurface surface;

  @override
  State<_LiveBodySurface> createState() => _LiveBodySurfaceState();
}

class _LiveBodySurfaceState extends State<_LiveBodySurface> {
  late final CharacterBodyController _controller;
  final _artKey = GlobalKey();
  final _scrollables = <ScrollableState>[];
  Animation<double>? _entry, _cover;
  bool _checkQueued = false;
  bool _inViewport = false;
  CharacterBodyStatus _status = CharacterBodyStatus.loading;

  @override
  void initState() {
    super.initState();
    _controller = CharacterBodyController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(route?.animation, _entry)) {
      _entry?.removeListener(_queueCheck);
      _entry = route?.animation?..addListener(_queueCheck);
    }
    if (!identical(route?.secondaryAnimation, _cover)) {
      _cover?.removeStatusListener(_coverChanged);
      _cover = route?.secondaryAnimation?..addStatusListener(_coverChanged);
    }
    for (final scroll in _scrollables) {
      scroll.position.removeListener(_queueCheck);
    }
    _scrollables.clear();
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        _scrollables.add(element.state as ScrollableState);
      }
      return true;
    });
    for (final scroll in _scrollables) {
      scroll.position.addListener(_queueCheck);
    }
    _queueCheck();
  }

  @override
  void didUpdateWidget(_LiveBodySurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A rotation or text-size change resizes the artwork in place.
    if (oldWidget.surface.size != widget.surface.size) _queueCheck();
  }

  void _coverChanged(AnimationStatus _) {
    _queueCheck();
    WidgetsBinding.instance.scheduleFrame();
  }

  void _queueCheck() {
    if (_checkQueued) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      _checkViewport();
    });
  }

  void _checkViewport() {
    if (!mounted) return;
    final box = _artKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    var viewport = Offset.zero & MediaQuery.sizeOf(context);
    for (final scroll in _scrollables) {
      final scrollBox = scroll.context.findRenderObject();
      if (scrollBox is RenderBox && scrollBox.hasSize) {
        viewport = viewport.intersect(
          scrollBox.localToGlobal(Offset.zero) & scrollBox.size,
        );
      }
    }
    final inside = rect.overlaps(viewport);
    if (inside != _inViewport) setState(() => _inViewport = inside);
  }

  @override
  void dispose() {
    _entry?.removeListener(_queueCheck);
    _cover?.removeStatusListener(_coverChanged);
    for (final scroll in _scrollables) {
      scroll.position.removeListener(_queueCheck);
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), t = context.tokens;
    final settings = context.watch<SettingsService?>();
    final surface = widget.surface;
    final visible =
        _inViewport &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    final fallback = Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: FitLabel(
          _status == CharacterBodyStatus.loading
              ? l.bodyLoadingArtwork
              : l.bodyArtworkUnavailable,
          maxLines: 4,
          textAlign: TextAlign.center,
          style: WorkoutType.body(size: 12, color: t.dim),
        ),
      ),
    );
    return Stack(
      children: [
        Positioned.fill(
          child: ExcludeSemantics(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) => _controller.pause(),
              onHorizontalDragUpdate: (details) =>
                  _controller.rotateBy(details.delta.dx * .009),
              child: SizedBox(
                key: _artKey,
                child: CharacterBody(
                  style: settings?.bodyStyle == 'female'
                      ? CharacterBodyStyle.female
                      : CharacterBodyStyle.male,
                  scores: surface.scores,
                  selectedRegion: surface.selected,
                  neutral: t.text,
                  accent: t.accentText,
                  background: surface.background,
                  brightness: Theme.of(context).brightness,
                  visible: visible,
                  reducedMotion: MediaQuery.disableAnimationsOf(context),
                  compact: true,
                  controller: _controller,
                  fallback: fallback,
                  onStatus: (status) {
                    if (mounted && status != _status) {
                      setState(() => _status = status);
                    }
                  },
                ),
              ),
            ),
          ),
        ),
        if (_status == CharacterBodyStatus.ready)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: _ViewButton(
                    label: l.bodyViewFront,
                    onTap: _controller.front,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: _ViewButton(
                    label: l.bodyViewBack,
                    onTap: _controller.back,
                  ),
                ),
              ],
            ),
          )
        else if (_status == CharacterBodyStatus.error)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Center(
              child: TextButton(
                onPressed: _controller.retry,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(l.bodyRetryArtwork, textAlign: TextAlign.center),
              ),
            ),
          ),
      ],
    );
  }
}

class _ViewButton extends StatelessWidget {
  const _ViewButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: t.surface2,
        foregroundColor: t.text,
        shape: const StadiumBorder(),
      ),
      child: FitLabel(
        label,
        maxLines: 1,
        style: WorkoutType.body(size: 12, color: t.text),
      ),
    );
  }
}
