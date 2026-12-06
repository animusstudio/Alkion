import '../recovery/backup.dart' show RecoveryCheckpoint;
import '../store/local_store.dart';

/// Kept-generation adoption (store follow-ups spec D1–D3).
///
/// Keep current, after a restore fenced the previous generation, clears the
/// fence but keeps the advanced generation, so `local_state` rows keep the
/// stamp of the generation before the fence and every local-state write
/// refuses them as `stale_local_state`. This restamps those rows to the open
/// store's generation, as a completed restore's selection does: stamps are
/// not work.
///
/// It adopts only when the open generation is writable and `restore_journal`
/// holds an `abandoned` entry whose `from_generation` and `to_generation`
/// both equal it, which proves that a removed fence explains the advance.
/// Without that proof nothing changes and the existing refusal stands.
///
/// A read transaction decides first, so a clean launch writes nothing; one
/// write transaction re-checks and restamps. Only `generation` changes:
/// `revision`, `status`, `payload_bytes` (value and SQLite type) and
/// `updated_at` stay exact. No review, journal row or migration is added.
/// Storage failures propagate unchanged. Returns the number of adopted rows.
///
/// [checkpoint] is a test seam, passed on from `AlkionRuntime.open`'s
/// `openCheckpoint` and null in the app: `adoption-restamped` runs inside
/// the write transaction after the restamp, before its COMMIT.
Future<int> adoptKeptGenerationLocalState(
  LocalDatabase db, {
  RecoveryCheckpoint? checkpoint,
}) async {
  final expected = db.token;
  final owed = await db.readTransaction(_adoptable, expected: expected);
  if (owed == 0) return 0;
  return db.writeTransaction((tx) async {
    final count = await _adoptable(tx);
    if (count == 0) return 0;
    await tx.execute(
      'UPDATE local_state SET generation=? WHERE profile_id=? AND generation<?',
      [tx.token.generation, tx.profileId, tx.token.generation],
    );
    await checkpoint?.call('adoption-restamped');
    return count;
  }, expected: expected);
}

/// How many rows the proof allows to adopt: zero without rows below the
/// open generation or without the proof.
Future<int> _adoptable(LocalRead tx) async {
  final generation = tx.token.generation;
  final below =
      (await tx.get(
            'SELECT COUNT(*) AS n FROM local_state WHERE profile_id=? AND generation<?',
            [tx.profileId, generation],
          ))['n']
          as int;
  if (below == 0) return 0;
  final state = await tx.getOptional(
    'SELECT generation,write_state FROM profile_state WHERE singleton=1 AND profile_id=?',
    [tx.profileId],
  );
  if (state == null ||
      state['generation'] != generation ||
      state['write_state'] != 'writable') {
    return 0;
  }
  final proof = await tx.getOptional(
    "SELECT 1 FROM restore_journal WHERE profile_id=? AND entry_id='abandoned' AND from_generation=? AND to_generation=? LIMIT 1",
    [tx.profileId, generation, generation],
  );
  return proof == null ? 0 : below;
}
