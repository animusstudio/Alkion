import 'canonical_json.dart';
import 'sync_storage.dart';

// The one rule for a clash (use my values plan, D1): which of the user's
// values the server's current record replaced on this phone. The mark, the
// sheet and the two answers all read [recordClashes].

/// The columns that say when a row was written, not what it says.
const _stamps = {'created_at', 'updated_at'};

/// One stored row where the server's value replaced one of the user's.
final class SyncClash {
  const SyncClash({
    required this.row,
    required this.now,
    required this.yours,
    required this.changed,
    this.place = const SyncRowPlace(),
  });

  /// The row's current revision; its `kind` says what the row is
  /// (`workoutSet`, `trainingSlot`, `setting`, …).
  final LocalRevision row;

  /// What the phone shows, and the user's value it replaced. A side whose
  /// `deleted` is true has no value: that side removed the row.
  final SyncRowContent now;
  final SyncRowContent yours;

  /// The fields the two sides differ in, everything a return of [yours]
  /// changes except the time stamps; empty when one side removed the row.
  final Set<String> changed;
  final SyncRowPlace place;
}

/// What one record lost to the server's current version of it.
final class SyncRecordClashes {
  const SyncRecordClashes({
    required this.collection,
    required this.wireId,
    required this.local,
    required this.rows,
    required this.returns,
    required this.recordRemoved,
    this.since,
  });
  final SyncCollection collection;
  final String wireId;
  final SyncLocalRecord local;

  /// Never empty; in the order of the record's stored rows.
  final List<SyncClash> rows;

  /// Every row Use mine writes, with the revision it goes back to: those of
  /// [rows], and with [recordRemoved] every row that removal took.
  final Map<LocalRevision, int> returns;

  /// The server's version deleted a record that was edited here: it comes
  /// back whole.
  final bool recordRemoved;

  /// When the server's version was adopted.
  final DateTime? since;

  /// Whether [other] names the same revisions on both sides, so an answer
  /// to one is an answer to the other.
  bool sameAs(SyncRecordClashes other) =>
      collection == other.collection &&
      wireId == other.wireId &&
      local == other.local &&
      returns.length == other.returns.length &&
      returns.entries.every((e) => other.returns[e.key] == e.value);
}

/// Whether two contents of a row say the same thing: both removed, or live
/// with no field that differs.
bool _same(SyncRowContent a, SyncRowContent b) =>
    a.deleted == b.deleted && (a.deleted || _changed(a, b).isEmpty);

/// The fields that a return from [now] to [yours] would change, apart from
/// the stamps. A field [yours] does not hold at all was not known when it
/// was written and stays as it is.
Set<String> _changed(SyncRowContent now, SyncRowContent yours) => {
  for (final MapEntry(:key, :value) in yours.fields.entries)
    if (!_stamps.contains(key) &&
        canonicalJson(value, strict: false) !=
            canonicalJson(now.fields[key], strict: false))
      key,
};

/// The clashes of the record [state] stands for under [key] in [epoch], or
/// null. A row clashes when the server record whose version the phone holds
/// now wrote its current revision directly over one of the user's own, the
/// server never held that one, its content differs from the current, and it
/// differs from what the server last held of the row before: a save that
/// wrote a row again without changing it lost nothing. No change may be
/// open for the record, and nothing may have been edited since the record
/// was adopted.
Future<SyncRecordClashes?> recordClashes(
  SyncStorageReader sync,
  SyncAccountKey key,
  String? epoch,
  SyncRecordState state,
) async {
  final local = state.local;
  final version = state.serverVersion;
  final settled = state.settled;
  if (epoch == null || local == null || version == null || settled == null) {
    return null;
  }
  final written = await sync.rowsWrittenBy(
    key,
    local,
    collection: state.collection,
    wireId: state.wireId,
    serverVersion: version,
    epoch: epoch,
  );
  if (!written.any((row) => row.overOwn)) return null;
  // The user or another account wrote the record since: the offer is over.
  final current = await sync.revisionsOf(local);
  if (current.length != settled.length ||
      !settled.toSet().containsAll(current)) {
    return null;
  }
  if (await sync.openChange(key, state.collection, state.wireId) != null) {
    return null;
  }
  final removed =
      local.kind != SyncLocalKind.setting && state.serverDeleted == true;
  if (removed &&
      !written.any(
        (row) =>
            row.removed &&
            row.row.kind == local.kind.name &&
            row.row.id == local.id,
      )) {
    // Deleted on both sides: its values show nowhere.
    return null;
  }
  final held = {
    for (final own in state.matched ?? const <LocalRevision>[])
      (own.kind, own.id): own.revision,
  };
  final rows = <SyncClash>[];
  for (final row in written) {
    final LocalRevision(:kind, :id) = row.row;
    final mine = held[(kind, id)];
    if (!row.overOwn || mine == row.previous) continue;
    final now = await sync.contentOf(row.row);
    final yours = await sync.contentOf(LocalRevision(kind, id, row.previous));
    if (now == null || yours == null || _same(now, yours)) continue;
    // What the server last held of the row before. A setting written by a
    // server since is not that: its history does not say in which epoch.
    final served = row.served;
    final before = mine != null && (served == null || served < mine)
        ? mine
        : kind == 'setting'
        ? null
        : served;
    if (before != null) {
      final base = await sync.contentOf(LocalRevision(kind, id, before));
      if (base != null && _same(base, yours)) continue;
    }
    rows.add(
      SyncClash(
        row: row.row,
        now: now,
        yours: yours,
        changed: now.deleted || yours.deleted ? const {} : _changed(now, yours),
        place: await sync.placeOf(row.row, [now, yours]),
      ),
    );
  }
  if (rows.isEmpty) return null;
  return SyncRecordClashes(
    collection: state.collection,
    wireId: state.wireId,
    local: local,
    rows: List.unmodifiable(rows),
    returns: Map.unmodifiable({
      if (removed)
        for (final row in written)
          if (row.removed) row.row: row.previous,
      for (final clash in rows) clash.row: clash.yours.revision,
    }),
    recordRemoved: removed,
    since: state.settledAt,
  );
}

/// [held] ([SyncRecordState.matched]) with [own] added: one entry per
/// stored row, its newest. Null when there is none.
List<LocalRevision>? heldWith(
  List<LocalRevision>? held,
  Iterable<LocalRevision> own,
) {
  final newest = <(String, String), LocalRevision>{};
  for (final revision in [...?held, ...own]) {
    final row = (revision.kind, revision.id);
    final known = newest[row];
    if (known == null || known.revision < revision.revision) {
      newest[row] = revision;
    }
  }
  return newest.isEmpty ? null : newest.values.toList();
}
