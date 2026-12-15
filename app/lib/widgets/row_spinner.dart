import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// The small busy mark at the trailing edge of a row. Under reduced motion it
/// is a still dot, because the framework's spinner keeps turning whatever the
/// system setting says.
class RowSpinner extends StatelessWidget {
  const RowSpinner({super.key});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return SizedBox.square(
        dimension: 14,
        child: Center(
          child: SizedBox.square(
            dimension: 6,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.tokens.dim,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: context.tokens.dim,
      ),
    );
  }
}
