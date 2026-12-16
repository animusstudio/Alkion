import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../theme/motion.dart';

/// The clock of a change among ordered destinations (the shell's tabs, a
/// screen's sections): where the marker is, and how far the content still
/// has to settle. Its value is the marker's position in slots, fractional
/// while it moves.
///
/// A change cuts the content to its new destination at once. The content
/// then settles from [Motion.settleDistance] dp on the side it came from (a
/// move to a later slot enters from the later side), and the marker travels
/// from where it is to the new slot, both on [Motion.curve] over the
/// duration given to [moveTo]. A second change mid-way takes the marker on
/// from where it is; the content of the new destination starts again from
/// its own side.
///
/// It holds one ticker and runs it only while something moves: nothing is
/// scheduled at rest, and a zero duration (reduced motion, or a change the
/// user cannot see) reaches the final state in one notification.
class SettleClock extends ChangeNotifier implements ValueListenable<double> {
  SettleClock({required TickerProvider vsync, int slot = 0})
    : _slot = slot,
      _from = slot.toDouble(),
      _controller = AnimationController(vsync: vsync, value: 1) {
    _controller.addListener(notifyListeners);
  }

  final AnimationController _controller;
  int _slot;
  double _from;
  double _direction = 0;

  /// The destination the clock is moving to, or rests on.
  int get slot => _slot;

  /// Whether the marker or the content is still moving.
  bool get moving => _controller.isAnimating;

  double get _eased => Motion.curve.transform(_controller.value);

  /// The marker's position in slots.
  @override
  double get value => _from + (_slot - _from) * _eased;

  /// The content's offset in dp: positive while it still sits on the later
  /// side of where it rests.
  double get offset => _direction * Motion.settleDistance * (1 - _eased);

  /// Moves to [slot] over [duration]; a zero duration cuts. A move to the
  /// slot already shown does nothing.
  void moveTo(int slot, {Duration duration = Duration.zero}) {
    if (slot == _slot) return;
    final from = value;
    _direction = slot > _slot ? 1 : -1;
    _slot = slot;
    if (duration == Duration.zero) {
      snap();
      return;
    }
    _from = from;
    _controller.duration = duration;
    _controller.forward(from: 0);
  }

  /// Reaches the final state now and stops the ticker.
  void snap() {
    _from = _slot.toDouble();
    _direction = 0;
    // Setting the value stops the ticker and notifies.
    _controller.value = 1;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

/// Hands the shell's tab [SettleClock] to what the tabs build, for native
/// work that waits while a tab change moves (the character body's update).
/// A screen's section clocks are not handed down.
class SettleScope extends InheritedWidget {
  const SettleScope({super.key, required this.clock, required super.child});

  final SettleClock clock;

  /// The nearest scope's clock, or null outside the shell; [context]
  /// depends on it.
  static SettleClock? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettleScope>()?.clock;

  @override
  bool updateShouldNotify(SettleScope oldWidget) =>
      !identical(clock, oldWidget.clock);
}

/// Shifts [child] sideways by [SettleClock.offset], flipped under a
/// right-to-left [Directionality]. Only a transform: [child] is neither
/// rebuilt nor laid out while it settles, it is painted from a layer of its
/// own at a new offset, and hit tests follow what is shown.
class SettleTransform extends StatelessWidget {
  const SettleTransform({super.key, required this.clock, required this.child});

  final SettleClock clock;
  final Widget child;

  @override
  Widget build(BuildContext context) => _SettleShift(
    clock: clock,
    textDirection: Directionality.of(context),
    child: RepaintBoundary(child: child),
  );
}

class _SettleShift extends SingleChildRenderObjectWidget {
  const _SettleShift({
    required this.clock,
    required this.textDirection,
    required super.child,
  });

  final SettleClock clock;
  final TextDirection textDirection;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSettleShift(clock, textDirection);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSettleShift renderObject,
  ) {
    renderObject
      ..clock = clock
      ..textDirection = textDirection;
  }
}

class _RenderSettleShift extends RenderProxyBox {
  _RenderSettleShift(this._clock, this._textDirection);

  SettleClock _clock;
  TextDirection _textDirection;

  set clock(SettleClock value) {
    if (identical(value, _clock)) return;
    if (attached) _clock.removeListener(_moved);
    _clock = value;
    if (attached) _clock.addListener(_moved);
    _moved();
  }

  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  double _shown = 0;

  /// Repaints at the new offset. The semantics rectangles of the content
  /// follow the transform only when told to, so they are told once, as the
  /// content comes to rest: they are exact at rest and not rebuilt in every
  /// frame of the settle.
  void _moved() {
    final dx = _dx;
    markNeedsPaint();
    if (dx == _shown) return;
    final atRest = dx == 0;
    _shown = dx;
    if (atRest) markNeedsSemanticsUpdate();
  }

  double get _dx =>
      _clock.offset * (_textDirection == TextDirection.rtl ? -1 : 1);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _clock.addListener(_moved);
  }

  @override
  void detach() {
    _clock.removeListener(_moved);
    super.detach();
  }

  final _layer = LayerHandle<TransformLayer>();

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    _layer.layer = context.pushTransform(
      needsCompositing,
      offset,
      Matrix4.translationValues(_dx, 0, 0),
      super.paint,
      oldLayer: _layer.layer,
    );
  }

  @override
  void dispose() {
    _layer.layer = null;
    super.dispose();
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: Offset(_dx, 0),
        position: position,
        hitTest: (result, position) =>
            child?.hitTest(result, position: position) ?? false,
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(_dx, 0, 0, 1);
  }
}
