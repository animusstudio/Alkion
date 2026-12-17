import 'package:alkion/data/exercise_repository.dart' show catalogBytesRequired;
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/catalog_history_editor.dart'
    show historyWriteIsPermanent;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a History write the store refuses for good is not retried', () {
    for (final category in [
      // The row would hold no catalog bytes: refused on every retry.
      catalogBytesRequired,
      'not_found',
      'deleted_target',
      'missing_reference',
      'set_order_review_required',
      'invalid_projection_field',
      'operation_id_reuse',
      'prepared_action_mismatch',
      'revision_conflict',
      'stale_revision',
    ]) {
      expect(
        historyWriteIsPermanent(StoreException(category)),
        isTrue,
        reason: category,
      );
    }
  });

  test('recovery refusals and other errors keep retrying', () {
    for (final category in [
      'recovery_required',
      'stale_generation',
      'profile_fenced',
      'database_locked',
    ]) {
      expect(
        historyWriteIsPermanent(StoreException(category)),
        isFalse,
        reason: category,
      );
    }
    expect(historyWriteIsPermanent(StateError('synthetic')), isFalse);
  });
}
