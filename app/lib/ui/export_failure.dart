import '../l10n/app_localizations.dart';
import '../recovery/backup.dart' show backupLegacyProfile;
import '../util/error_message.dart';

/// The backup, restore and first-start text for [error]: the [userMessage]
/// with its category as details, except where these screens know a more
/// accurate sentence (an open editor, a running workout, an interrupted
/// restore at either start, a profile that already has data, a staging copy
/// that changed, a backup from an older version that this one would refuse
/// to open). Never the exception text.
UserMessage recoveryErrorMessage(AppLocalizations l, Object error) {
  final mapped = userMessage(l, error);
  final category = errorCategory(error);
  final specific = switch (category) {
    'unsaved_editor_input' => l.alkionBackupCloseEditor,
    'workout_active' => l.alkionRestoreWorkoutActive,
    'restore_interrupted' ||
    'fresh_restore_interrupted' => l.alkionRestoreInterruptedError,
    'restore_target_not_empty' => l.alkionRestoreTargetNotEmpty,
    backupLegacyProfile => l.alkionRestoreBackupFromOlderApp,
    final String c when c.startsWith('restore_staging_') =>
      l.alkionRestoreStagingChanged,
    _ => null,
  };
  return specific == null
      ? mapped
      : UserMessage(mapped.bucket, specific, details: category);
}
