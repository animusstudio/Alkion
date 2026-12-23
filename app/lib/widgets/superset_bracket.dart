import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';

/// Holds the exercises of a superset together: a bracket down the leading
/// side of [child], from the first exercise to the last. Decorative; the
/// label above names the superset.
///
/// Where each exercise is a row of its own, each draws its piece: only the
/// [first] and the [last] close the bracket.
class SupersetBracket extends StatelessWidget {
  const SupersetBracket({
    super.key,
    required this.start,
    this.inset = 40,
    this.first = true,
    this.last = true,
    required this.child,
  });

  /// How far in the bracket's line stands; negative in the page margin.
  final double start;

  /// How far below the top and above the bottom of [child] it stands: the
  /// middle of the first and of the last row's artwork.
  final double inset;
  final bool first;
  final bool last;
  final Widget child;

  static const width = 7.0;

  @override
  Widget build(BuildContext context) {
    final side = BorderSide(color: context.tokens.dim);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        PositionedDirectional(
          start: start,
          top: first ? inset : 0,
          bottom: last ? inset : 0,
          width: width,
          child: IgnorePointer(
            child: DecoratedBox(
              key: const Key('superset-bracket'),
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: side,
                  top: first ? side : BorderSide.none,
                  bottom: last ? side : BorderSide.none,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
