import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';
import '../widgets/w_dialog.dart';

/// The one discard prompt of History's editors: "Discard unsaved changes?"
/// with Keep editing and a destructive Discard.
///
/// [unsavedSets], when given and above zero, adds the body "N sets aren't
/// saved yet."; leave it null where a set count means nothing (a bodyweight
/// entry, a whole owed write). Completes with true only when Discard was
/// tapped; Keep editing and a barrier dismiss both complete with false, so
/// the caller keeps the editor and its data unless this returns true.
Future<bool> showHistoryDiscardDialog(
  BuildContext context, {
  int? unsavedSets,
}) async {
  final l = AppLocalizations.of(context);
  final count = unsavedSets;
  final discard = await showWConfirm(
    context,
    title: l.plainHistoryDiscardTitle,
    message: count != null && count > 0 ? l.plainHistoryDiscardSets(count) : '',
    cancelLabel: l.commonKeepEditing,
    confirmLabel: l.commonDiscard,
    destructive: true,
  );
  return discard == true;
}
