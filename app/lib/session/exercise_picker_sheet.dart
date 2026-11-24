import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../catalog_ui/catalog_not_included.dart';
import '../catalog_ui/catalog_picker.dart';
import '../catalog_ui/catalog_scope.dart';
import '../data/exercise_repository.dart';
import '../data/models.dart';
import '../domain/catalog_execution.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../widgets/w_toast.dart';

/// Lets the user pick an exercise for the live workout from the catalog
/// picker, and returns the stored [Exercise] for the choice (creating it on
/// first use), or null if dismissed.
///
/// Without the exercise catalog it shows the not-included state and returns
/// null: nothing can be added.
Future<Exercise?> showExercisePicker(
  BuildContext context, {
  ValueChanged<CatalogChoice>? onCatalogChoice,
  ValueChanged<CatalogSelectionEvidence>? onExecutionSelection,
  Set<String> inDayChoiceKeys = const {},
}) async {
  final catalog = CatalogScope.maybeOf(context);
  if (catalog == null) {
    await showCatalogNotIncluded(context);
    return null;
  }
  final locale = Localizations.localeOf(context).languageCode;
  final repo = ExerciseRepository.local(context.read<LocalDatabase>());
  final picked = await showCatalogPicker(
    context,
    state: catalog,
    immediateSelection: true,
    inDayChoiceKeys: inDayChoiceKeys,
  );
  if (picked == null || picked.isEmpty) return null;
  onCatalogChoice?.call(picked.single);
  try {
    final exercise = await catalog.materialize(
      picked.single,
      repo,
      locale: locale,
    );
    if (!context.mounted || !catalog.active) return null;
    if (catalog.selectionFor(picked.single) case final selection?) {
      onExecutionSelection?.call(selection);
    }
    return exercise;
  } catch (_) {
    if (context.mounted) {
      showWToast(
        context,
        AppLocalizations.of(context).catalogSaveFailed,
        error: true,
      );
    }
    return null;
  }
}
