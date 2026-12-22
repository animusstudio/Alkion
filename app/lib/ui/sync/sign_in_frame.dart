import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/alkion_icon.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../theme/workout_canvas.dart';
import '../../widgets/alkion_brand.dart';
import '../../widgets/fit_label.dart';
import '../profile_rows.dart' show profileInset;

/// The one frame of every sign-in page and state: Back at the top left, then
/// the arm, a centred [title], at most one short [line] and the form, as one
/// block in the middle of the screen.
///
/// [children] run to 8 dp from the screen edges, so a list row's press
/// highlight reaches past its text; everything else is inset by
/// [profileInset], as [SignInButton] and the rows are.
class SignInFrame extends StatelessWidget {
  const SignInFrame({
    super.key,
    required this.title,
    this.line,
    this.lineKey,
    this.backKey,
    this.onBack,
    this.foot,
    required this.children,
  });

  final String title;
  final String? line;
  final Key? lineKey;
  final Key? backKey;

  /// Null on a page that is only left by its own action.
  final VoidCallback? onBack;

  /// What comes and goes under the block, as [CentredArmPage.foot].
  final Widget? foot;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final line = this.line;
    final onBack = this.onBack;
    return Scaffold(
      backgroundColor: tokens.bg,
      body: WorkoutCanvas(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Always there, so the block stays put when Back goes.
              SizedBox(
                height: AppSpacing.touch,
                child: onBack == null
                    ? null
                    : Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: AppSpacing.xs,
                          ),
                          child: IconButton(
                            key: backKey,
                            tooltip: AppLocalizations.of(context).commonBack,
                            onPressed: onBack,
                            color: tokens.text,
                            icon: const AlkionIcon(AlkionGlyph.back),
                          ),
                        ),
                      ),
              ),
              Expanded(
                child: CentredArmPage(
                  arm: const AlkionArm(width: CentredArmPage.formArm),
                  armWidth: CentredArmPage.formArm,
                  above: AppSpacing.touch,
                  // The view's own insets: the scaffold's body has none.
                  keyboard: MediaQuery.viewInsetsOf(context).bottom,
                  padding: AppSpacing.lg - profileInset,
                  foot: foot,
                  children: [
                    const SizedBox(height: AppSpacing.lg),
                    SignInInset(child: SignInTitle(title)),
                    if (line != null)
                      SignInInset(
                        top: AppSpacing.sm,
                        child: Center(
                          child: ConstrainedBox(
                            // A short measure, so two lines stay even.
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.textScalerOf(
                                context,
                              ).scale(320),
                            ),
                            child: Text(
                              line,
                              key: lineKey,
                              textAlign: TextAlign.center,
                              style: WorkoutType.body(color: tokens.dim),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: AppSpacing.xl),
                    ...children,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A page's heading, centred. A word too long for a narrow phone at the
/// largest text shrinks the whole title, as far as its size at normal text,
/// rather than split.
class SignInTitle extends StatelessWidget {
  const SignInTitle(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: FitLabel(
      title,
      maxLines: 4,
      minScale: .5,
      textAlign: TextAlign.center,
      style: WorkoutType.display(size: 28, color: context.tokens.text),
    ),
  );
}

/// A field's label. In an empty field it stands at the text's full size, so a
/// long one shrinks rather than be cut.
class SignInFieldLabel extends StatelessWidget {
  const SignInFieldLabel(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) =>
      FitLabel(label, minScale: .5, style: const TextStyle());
}

/// A part of a page with the text's side insets.
class SignInInset extends StatelessWidget {
  const SignInInset({super.key, this.top = 0, required this.child});
  final double top;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(profileInset, top, profileInset, 0),
    child: child,
  );
}

/// How loud a [SignInButton] is.
enum SignInButtonKind { filled, outlined, text }

/// A page's action, as wide as the form.
class SignInButton extends StatelessWidget {
  const SignInButton(
    this.label, {
    super.key,
    required this.buttonKey,
    required this.onPressed,
    this.kind = SignInButtonKind.filled,
  });

  final String label;
  final Key buttonKey;
  final VoidCallback? onPressed;
  final SignInButtonKind kind;

  @override
  Widget build(BuildContext context) {
    final textStyle = WorkoutType.body(size: 16, weight: FontWeight.w500);
    // A long word at the largest text shrinks rather than split.
    final child = FitLabel(
      label,
      maxLines: 3,
      textAlign: TextAlign.center,
      style: textStyle,
    );
    const tall = Size(48, 56);
    const padding = EdgeInsets.symmetric(
      horizontal: AppSpacing.pad,
      vertical: AppSpacing.sm,
    );
    return switch (kind) {
      SignInButtonKind.filled => FilledButton(
        key: buttonKey,
        style: FilledButton.styleFrom(
          minimumSize: tall,
          padding: padding,
          textStyle: textStyle,
        ),
        onPressed: onPressed,
        child: child,
      ),
      SignInButtonKind.outlined => OutlinedButton(
        key: buttonKey,
        style: OutlinedButton.styleFrom(
          minimumSize: tall,
          padding: padding,
          textStyle: textStyle,
        ),
        onPressed: onPressed,
        child: child,
      ),
      SignInButtonKind.text => TextButton(
        key: buttonKey,
        style: TextButton.styleFrom(padding: padding, textStyle: textStyle),
        onPressed: onPressed,
        child: child,
      ),
    };
  }
}

/// Shows or hides the password of the field it sits in.
class SignInPasswordEye extends StatelessWidget {
  const SignInPasswordEye({
    super.key,
    required this.visible,
    required this.onPressed,
  });

  final bool visible;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return IconButton(
      tooltip: visible
          ? l.animusSignInHidePassword
          : l.animusSignInShowPassword,
      onPressed: onPressed,
      icon: AlkionIcon(
        visible ? AlkionGlyph.eyeClosed : AlkionGlyph.eye,
        size: 22,
        color: context.tokens.dim,
      ),
    );
  }
}

/// A one-time code as it is typed: spaced digits in the middle of the field.
TextStyle signInCodeStyle(Color color) =>
    WorkoutType.mono(size: 22, color: color, letterSpacing: 22 * .35);

/// The arm over [children], centred as one block in the page, which scrolls
/// when the block does not fit.
///
/// The arm gives way before the form does: it shrinks from [armWidth] to
/// [compactArm] as the space gets tight or the [keyboard] opens, and with the
/// keyboard open it is left out when the form needs its place too.
class CentredArmPage extends StatelessWidget {
  const CentredArmPage({
    super.key,
    required this.arm,
    required this.armWidth,
    this.above = 0,
    required this.keyboard,
    this.padding = AppSpacing.lg,
    this.foot,
    required this.children,
  });

  /// The arm's width on a sign-in page.
  static const formArm = 112.0;

  /// Its smallest width.
  static const compactArm = 72.0;

  /// The keyboard's height from which the arm has its smallest width. Below
  /// it the arm follows the keyboard as it opens.
  static const _keyboardOpen = 160.0;

  final Widget arm;
  final double armWidth;

  /// The height of what the screen shows over this page. The block is centred
  /// in both together.
  final double above;

  /// How much of the screen the keyboard covers.
  final double keyboard;

  /// The space at the block's sides.
  final double padding;

  /// A status that comes and goes under the block. It has no part in the
  /// centring, so the block never moves for it.
  final Widget? foot;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: box.maxHeight,
          minWidth: box.maxWidth,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: padding),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 440,
                minHeight: box.maxHeight,
              ),
              child: _ArmBlock(
                above: above,
                maxArm: lerpDouble(
                  armWidth,
                  compactArm,
                  (keyboard / _keyboardOpen).clamp(0.0, 1.0),
                )!,
                mayDrop: keyboard > 0,
                arm: arm,
                body: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
                foot: foot ?? const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

enum _ArmBlockSlot { arm, body, foot }

class _ArmBlock
    extends SlottedMultiChildRenderObjectWidget<_ArmBlockSlot, RenderBox> {
  const _ArmBlock({
    required this.above,
    required this.maxArm,
    required this.mayDrop,
    required this.arm,
    required this.body,
    required this.foot,
  });

  final double above, maxArm;
  final bool mayDrop;
  final Widget arm, body, foot;

  @override
  Iterable<_ArmBlockSlot> get slots => _ArmBlockSlot.values;

  @override
  Widget childForSlot(_ArmBlockSlot slot) => switch (slot) {
    _ArmBlockSlot.arm => arm,
    _ArmBlockSlot.body => body,
    _ArmBlockSlot.foot => foot,
  };

  @override
  _RenderArmBlock createRenderObject(BuildContext context) =>
      _RenderArmBlock(above, maxArm, mayDrop);

  @override
  void updateRenderObject(BuildContext context, _RenderArmBlock renderObject) =>
      renderObject.update(above, maxArm, mayDrop);
}

/// Lays the body out first, gives the arm what is left of the page's height,
/// and centres both. The foot goes under them.
class _RenderArmBlock extends RenderBox
    with SlottedContainerRenderObjectMixin<_ArmBlockSlot, RenderBox> {
  _RenderArmBlock(this._above, this._maxArm, this._mayDrop);

  double _above, _maxArm;
  bool _mayDrop;

  void update(double above, double maxArm, bool mayDrop) {
    if (above == _above && maxArm == _maxArm && mayDrop == _mayDrop) return;
    _above = above;
    _maxArm = maxArm;
    _mayDrop = mayDrop;
    markNeedsLayout();
  }

  /// The least space over the block, more where nothing is above the page,
  /// and under it.
  double get _over => _above > 0 ? AppSpacing.sm : AppSpacing.lg;
  static const _under = AppSpacing.lg;

  RenderBox get _arm => childForSlot(_ArmBlockSlot.arm)!;
  RenderBox get _body => childForSlot(_ArmBlockSlot.body)!;
  RenderBox get _foot => childForSlot(_ArmBlockSlot.foot)!;

  /// The place kept for the foot: its tallest so far at this width. Without
  /// it a page scrolled to its end would move when the foot goes.
  double _footPlace = 0, _footWidth = 0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! BoxParentData) child.parentData = BoxParentData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth, page = constraints.minHeight;
    final arm = _arm, body = _body;
    body.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
    final free = page - body.size.height - _over - _under;
    final fits = free / AlkionArm.heightRatio;
    final armWidth = _mayDrop && fits < CentredArmPage.compactArm
        ? 0.0
        : fits.clamp(CentredArmPage.compactArm, _maxArm);
    final armHeight = armWidth * AlkionArm.heightRatio;
    arm.layout(BoxConstraints.tight(Size(armWidth, armHeight)));
    final block = armHeight + body.size.height;
    final top = math.max(_over, (_above + page - block) / 2 - _above);
    (arm.parentData! as BoxParentData).offset = Offset(
      (width - armWidth) / 2,
      top,
    );
    (body.parentData! as BoxParentData).offset = Offset(0, top + armHeight);
    final foot = _foot;
    foot.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
    (foot.parentData! as BoxParentData).offset = Offset(0, top + block);
    if (width != _footWidth) _footPlace = 0;
    _footWidth = width;
    _footPlace = math.max(_footPlace, foot.size.height);
    size = constraints.constrain(
      Size(width, top + block + math.max(_under, _footPlace + _over)),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in [_arm, _body, _foot]) {
      if (child.size.isEmpty) continue;
      context.paintChild(
        child,
        offset + (child.parentData! as BoxParentData).offset,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [_foot, _body]) {
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as BoxParentData).offset,
        position: position,
        hitTest: (result, position) =>
            child.hitTest(result, position: position),
      );
      if (hit) return true;
    }
    return false;
  }
}
