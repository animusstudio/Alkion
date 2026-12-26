import 'package:flutter/widgets.dart';

import '../catalog_ui/catalog_choice_details.dart';
import '../catalog_ui/catalog_picker.dart' show catalogMetricLabel;
import '../catalog_ui/catalog_runtime_state.dart';
import '../catalog_ui/catalog_scope.dart' show CatalogChoice;
import '../l10n/app_localizations.dart';

/// The exercise page, read-only: no actions and no favourite star, so nothing
/// here writes.
Future<void> showExerciseDetails(
  BuildContext context, {
  required CatalogRuntimeState catalog,
  required CatalogChoice choice,
  required String title,
}) async {
  if (!catalog.active) return;
  final l = AppLocalizations.of(context);
  await showCatalogChoiceDetails(
    context,
    title: title,
    index: catalog.index(Localizations.localeOf(context).languageCode),
    variant: catalog.bundle.variants[choice.variantId],
    metrics: [
      for (final metric in catalog.measurement(choice).requiredMetrics)
        catalogMetricLabel(l, metric),
    ],
    actions: const [],
  );
}
