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
  });

  /// Period-bin scores per region ([progressPeriodScore]).
  final Map<WorkloadMuscle, double> scores;

  final Size size;
  final Color background;
}

/// Builds the body surface. The default draws the native [CharacterBody];
/// widget tests inject a plain stand-in so no WebView is needed.
typedef ProgressBodySurfaceBuilder =
    Widget Function(BuildContext context, ProgressBodySurface surface);

/// The Muscles period heatmap (A4): the body coloured by period set counts,
/// a row of small toggles along the bottom of the figure, and a legend of the
/// period bins.
///
/// The caller decides the empty state: mount this only when the view has
/// attributed sets, so a period without them never shows a cold body.
///
/// [visible] follows Today's split card: while false (another tab or
/// Progress section is showing), the body surface is not mounted at all and
/// a same-size placeholder keeps the layout, so the hidden Progress tab adds
/// no live native surface to the tab stack. Each time it turns true the
/// surface mounts again and draws once for that visit.
///
/// [trailing] sits at the end of the toggle row in every body state (the
/// Muscles section puts its role choice there); the native body adds its
/// Front and Back pair at the start once its artwork is ready. When both do
/// not fit one line they stack, each ending at the row's end.
class ProgressHeatmap extends StatelessWidget {
  const ProgressHeatmap({
    super.key,
    required this.counts,
    required this.weeks,
    required this.visible,
    this.background,
    this.surface,
    this.trailing,
  });

  /// The colour of the surface the body sits on; null is the screen
  /// background, `tokens.bg`.
  final Color? background;

  /// Distinct sets per region over the period: the same counts as the ranked
  /// list for that period. Never summed.
  final Map<WorkloadMuscle, int> counts;
  final int weeks;
  final bool visible;
  final ProgressBodySurfaceBuilder? surface;
  final Widget? trailing;

  /// The artwork's widest size; it keeps the figure's 4:7 aspect.
  static const double maxWidth = 200;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      key: const Key('progress-heatmap'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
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
              size: size,
              background: background ?? t.bg,
            );
            final surface = this.surface;
            if (visible && surface == null) {
              return _LiveBodySurface(surface: request, trailing: trailing);
            }
            return _FigureArea(
              size: size,
              body: visible
                  ? surface!(context, request)
                  : const SizedBox.expand(key: Key('progress-heatmap-hidden')),
              trailing: trailing,
            );
          },
        ),
        const SizedBox(height: 12),
        ProgressHeatmapLegend(weeks: weeks),
      ],
    );
  }
}

/// The body, centred at [size], over the toggle row.
class _FigureArea extends StatelessWidget {
  const _FigureArea({
    required this.size,
    required this.body,
    this.leading,
    this.trailing,
  });

  final Size size;
  final Widget body;
  final Widget? leading, trailing;

  @override
  Widget build(BuildContext context) {
    final leading = this.leading, trailing = this.trailing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: SizedBox.fromSize(size: size, child: body),
        ),
        if (leading != null || trailing != null)
          ProgressFigureControls(leading: leading, trailing: trailing),
      ],
    );
  }
}

/// The figure's toggle row: [leading] at the start and [trailing] at the end
/// on one line, or stacked when they do not fit, each ending at the row's
/// end so the trailing toggle keeps its place.
class ProgressFigureControls extends StatelessWidget {
  const ProgressFigureControls({super.key, this.leading, this.trailing});

  final Widget? leading, trailing;

  @override
  Widget build(BuildContext context) {
    final leading = this.leading, trailing = this.trailing;
    if (leading == null || trailing == null) {
      return Align(
        alignment: leading == null
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: leading ?? trailing,
      );
    }
    return OverflowBar(
      key: const Key('progress-heatmap-controls'),
      alignment: MainAxisAlignment.spaceBetween,
      overflowAlignment: OverflowBarAlignment.end,
      spacing: 8,
      children: [leading, trailing],
    );
  }
}

/// One option of [ProgressPillToggle].
class ProgressPillOption<T> {
  const ProgressPillOption({
    required this.value,
    required this.label,
    this.key,
    this.semanticsLabel,
  });

  final T value;
  final String label;
  final Key? key;

  /// Spoken instead of [label].
  final String? semanticsLabel;
}

/// A small pill of two or more options for the figure: a `surface2` track
/// about 32 dp tall, the chosen option on `surface3` in `text`, the others in
/// `dim`, 12 sp labels. Each option's target is at least 48 × 48 dp and
/// reaches past the track; the press highlight stays on the option's pill.
///
/// With [selected] null no option is chosen and the options are plain
/// actions. Assistive technology hears a group named [label] whose options
/// carry their selected state.
class ProgressPillToggle<T> extends StatelessWidget {
  const ProgressPillToggle({
    super.key,
    required this.label,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final List<ProgressPillOption<T>> options;
  final T? selected;

  /// Called with an option's value when an option that is not chosen is
  /// tapped.
  final ValueChanged<T> onSelected;

  /// Space between an option's target and its pill, above and below.
  static const double targetBleed = 10;

  /// The track's ring around an option's pill.
  static const double ring = 2;

  /// The smallest pill of one option.
  static const double pillHeight = 28;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      // A local material: the track and the chosen pill are ink, so a press
      // highlight shows above them.
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: targetBleed - ring,
                ),
                child: Ink(
                  decoration: ShapeDecoration(
                    color: t.surface2,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: ring),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final option in options)
                    Flexible(
                      child: _PillOption<T>(
                        key: option.key,
                        option: option,
                        isSelected: option.value == selected,
                        onTap: () {
                          if (option.value != selected) {
                            onSelected(option.value);
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PillOption<T> extends StatelessWidget {
  const _PillOption({
    super.key,
    required this.option,
    required this.isSelected,
    required this.onTap,
  });

  final ProgressPillOption<T> option;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final semanticsLabel = option.semanticsLabel;
    return Semantics(
      container: true,
      button: true,
      selected: isSelected,
      inMutuallyExclusiveGroup: true,
      label: semanticsLabel,
      child: InkWell(
        onTap: onTap,
        customBorder: const _InsetStadium(ProgressPillToggle.targetBleed),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: ProgressPillToggle.targetBleed,
            ),
            child: Ink(
              decoration: ShapeDecoration(
                color: isSelected ? t.surface3 : const Color(0x00000000),
                shape: const StadiumBorder(),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: ProgressPillToggle.pillHeight,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  child: Align(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: ExcludeSemantics(
                      excluding: semanticsLabel != null,
                      child: FitLabel(
                        option.label,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        style: WorkoutType.body(
                          size: 12,
                          weight: FontWeight.w500,
                          color: isSelected ? t.text : t.dim,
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
}

/// A stadium inset [vertical] from the top and bottom of its rect: the press
/// highlight of an option whose target is taller than its pill.
class _InsetStadium extends ShapeBorder {
  const _InsetStadium(this.vertical);

  final double vertical;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  Rect _pill(Rect rect) => Rect.fromLTRB(
    rect.left,
    rect.top + vertical,
    rect.right,
    math.max(rect.top + vertical, rect.bottom - vertical),
  );

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final pill = _pill(rect);
    return Path()..addRRect(
      RRect.fromRectAndRadius(pill, Radius.circular(pill.height / 2)),
    );
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => _InsetStadium(vertical * t);

  @override
  bool operator ==(Object other) =>
      other is _InsetStadium && other.vertical == vertical;

  @override
  int get hashCode => vertical.hashCode;
}

/// The six period bins in the renderer's ink ramp: a small swatch before
/// each label, spread over one row, or two rows of three when the six do not
/// fit one row at full size (a row that still does not fit shares its width
/// equally and its labels shrink). It speaks what the shading means.
class ProgressHeatmapLegend extends StatelessWidget {
  const ProgressHeatmapLegend({super.key, required this.weeks});
  final int weeks;

  static const _gap = 4.0;

  /// The least space between cells on a single row.
  static const _rowGap = 10.0;
  static const _swatch = 8.0;
  static const _swatchGap = 5.0;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, l = AppLocalizations.of(context);
    final labels = progressPeriodBinLabels(weeks);
    final style = WorkoutType.mono(size: 12, color: t.dim);
    final scaler = MediaQuery.textScalerOf(context);
    // Each cell's natural width: swatch, gap and label at full size.
    final widths = <double>[];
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
      widths.add(_swatch + _swatchGap + painter.width.ceilToDouble());
      painter.dispose();
    }
    final last = labels.length - 1;
    Widget cell(int i, {required bool fill}) {
      final label = FitLabel(
        labels[i],
        key: ValueKey('progress-heatmap-bin-$i'),
        maxLines: 1,
        style: style,
      );
      final content = Row(
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: _swatch,
            child: ColoredBox(
              color: Color.lerp(t.text, t.accentText, i / last)!,
            ),
          ),
          const SizedBox(width: _swatchGap),
          fill ? Flexible(child: label) : label,
        ],
      );
      return fill ? Expanded(child: content) : content;
    }

    // Cells that fit at full size spread across the row, ends on its
    // edges; cells that do not share it equally and their labels shrink.
    Widget row(int from, int to, double width) {
      var natural = _gap * (to - from - 1);
      for (var i = from; i < to; i++) {
        natural += widths[i];
      }
      final fill = natural > width;
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = from; i < to; i++) ...[
            if (i > from) const SizedBox(width: _gap),
            cell(i, fill: fill),
          ],
        ],
      );
    }

    return Semantics(
      container: true,
      label: '${l.progressHeatmapLegendNote(weeks)} ${labels.join(', ')}',
      excludeSemantics: true,
      child: LayoutBuilder(
        key: const Key('progress-heatmap-legend'),
        builder: (context, box) {
          final count = labels.length;
          final width = box.maxWidth;
          // One row while every label fits at full size with room between.
          final natural =
              widths.fold<double>(0, (a, w) => a + w) + _rowGap * (count - 1);
          if (natural <= width) return row(0, count, width);
          final half = (count / 2).ceil();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(0, half, width),
              const SizedBox(height: 8),
              row(half, count, width),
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
  const _LiveBodySurface({required this.surface, this.trailing});
  final ProgressBodySurface surface;
  final Widget? trailing;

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
    final body = Stack(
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
        if (_status == CharacterBodyStatus.error)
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
    return _FigureArea(
      size: surface.size,
      body: body,
      leading: _status == CharacterBodyStatus.ready
          ? ProgressBodyViewToggle(controller: _controller)
          : null,
      trailing: widget.trailing,
    );
  }
}

/// The body's Front and Back pair. The option the body faces is chosen; a
/// drag that turns the body away from both leaves neither chosen, so the
/// state is always what the figure shows.
class ProgressBodyViewToggle extends StatelessWidget {
  const ProgressBodyViewToggle({super.key, required this.controller});

  final CharacterBodyController controller;

  /// How far, in radians, the body may sit from a held view and still face
  /// it (the renderer reports its angle back with rounding).
  static const double tolerance = .02;

  /// The held view [yaw] faces, or null between them.
  static ProgressBodyView? viewOf(double yaw) {
    bool near(double target) {
      final d = (yaw - target).abs() % (2 * math.pi);
      return math.min(d, 2 * math.pi - d) <= tolerance;
    }

    if (near(0)) return ProgressBodyView.front;
    if (near(math.pi)) return ProgressBodyView.back;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => ProgressPillToggle<ProgressBodyView>(
        key: const Key('progress-heatmap-views'),
        label: l.progressMusclesBodyView,
        options: [
          ProgressPillOption(
            key: const ValueKey('progress-heatmap-view-front'),
            value: ProgressBodyView.front,
            label: l.bodyViewFront,
          ),
          ProgressPillOption(
            key: const ValueKey('progress-heatmap-view-back'),
            value: ProgressBodyView.back,
            label: l.bodyViewBack,
          ),
        ],
        selected: viewOf(controller.yaw),
        onSelected: (view) => switch (view) {
          ProgressBodyView.front => controller.front(),
          ProgressBodyView.back => controller.back(),
        },
      ),
    );
  }
}

/// The views [ProgressBodyViewToggle] holds.
enum ProgressBodyView { front, back }
