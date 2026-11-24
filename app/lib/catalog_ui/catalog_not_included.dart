import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/typography.dart';
import '../widgets/fit_label.dart';
import '../widgets/w_dialog.dart';

/// The one state a build without the exercise catalog shows wherever an
/// exercise would be added or chosen. Nothing in it adds or creates an
/// exercise.
class CatalogNotIncluded extends StatelessWidget {
  const CatalogNotIncluded({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.tokens;
    return Semantics(
      key: const Key('catalog-not-included'),
      container: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AlkionIcon(AlkionGlyph.workout, size: 24, color: t.faint),
            ),
            const SizedBox(height: 12),
            FitLabel(
              l.catalogNotIncludedTitle,
              maxLines: 3,
              style: WorkoutType.body(
                size: 16,
                weight: FontWeight.w500,
                color: t.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l.catalogNotIncluded,
              style: WorkoutType.body(size: 14, color: t.dim),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows the not-included state for an add or choose action in a build
/// without the exercise catalog. It only informs; nothing is added.
Future<void> showCatalogNotIncluded(BuildContext context) {
  final l = AppLocalizations.of(context);
  return showWDialog<void>(
    context,
    title: l.catalogNotIncludedTitle,
    message: l.catalogNotIncluded,
    actions: [WDialogAction(label: l.commonOk, value: null)],
  );
}
