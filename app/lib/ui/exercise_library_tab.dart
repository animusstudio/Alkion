import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../catalog_ui/catalog_not_included.dart';
import '../catalog_ui/catalog_picker.dart';
import '../catalog_ui/catalog_scope.dart';
import '../data/exercise_repository.dart';
import '../data/models.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/tokens.dart';
import '../widgets/w_toast.dart';

/// The Exercises sub-tab: the catalog browser over the stored catalog and
/// custom exercises. Without the exercise catalog it shows the not-included
/// state, and nothing here can add or create an exercise.
///
/// [onOpenEditor] is called with the id of a custom exercise to edit.
class LibraryTab extends StatefulWidget {
  const LibraryTab({
    super.key,
    required this.onOpenEditor,
    this.browserController,
  });

  final CatalogBrowserController? browserController;

  /// Called with the id of the exercise to edit.
  final void Function(String id) onOpenEditor;

  @override
  State<LibraryTab> createState() => _LibraryTabState();
}

class _LibraryTabState extends State<LibraryTab> {
  late final ExerciseRepository _repo = ExerciseRepository.local(
    context.read<LocalDatabase>(),
  );
  late final Stream<List<Exercise>> _catalogStream = _repo.watchCatalog();
  late final _browserController =
      widget.browserController ?? CatalogBrowserController();

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogScope.maybeOf(context);
    if (catalog == null) {
      return ListView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, bottomNavInset(context)),
        children: const [CatalogNotIncluded()],
      );
    }
    return StreamBuilder<List<Exercise>>(
      stream: _catalogStream,
      builder: (context, snap) => CatalogBrowser(
        state: catalog,
        ownedExercises: snap.data ?? const <Exercise>[],
        controller: _browserController,
        onEditOwned: widget.onOpenEditor,
        onCreateChoice: (choice) async {
          try {
            await catalog.materialize(
              choice,
              _repo,
              locale: Localizations.localeOf(context).languageCode,
            );
          } catch (_) {
            if (context.mounted) {
              showWToast(
                context,
                AppLocalizations.of(context).catalogSaveFailed,
                error: true,
              );
            }
          }
        },
      ),
    );
  }
}
