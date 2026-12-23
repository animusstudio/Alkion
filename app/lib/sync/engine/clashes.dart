import 'canonical_json.dart';
import 'sync_storage.dart';

// The one rule for a clash (use my values plan, D1): which of the user's
// values the server's current record replaced on this phone. The mark, the
// sheet and the two answers all read [recordClashes].

/// What a row says about its own writing and never about the user's data:
/// when it was written, the slug each phone makes from a name and its own
/// row ID, and the labels that number the revisions of an exercise's binding
/// and setups, also inside the selection a row holds. Two phones that took
/// the same catalog exercise each on its own differ in these alone.
const _bookkeeping = {
  'created_at',
  'updated_at',
  'slug',
  'binding_revision',
  'bindingRevision',
  'contextRevision',
};

/// The columns that hold a measured value as the text it was typed as. In a
/// set's evidence that is the `raw` of a quantity (`state`, `raw`, `unit`).
const _measured = {'weight_kg', 'base_weight_kg', 'plate_step_kg'};

final _number = RegExp(r'^\s*([+-]?)0*(\d+)(?:[.,](\d*?)0*)?\s*$');

/// A measured value as the number it is ("81", "81.0" and "81,0" are one),
/// or itself when it is none.
Object? _quantity(Object? value) {
  final match = _number.firstMatch('$value');
  if (match == null) return value;
  final fraction = match[3] ?? '';
  final digits = '${match[2]}${fraction.isEmpty ? '' : '.$fraction'}';
  return match[1] == '-' && digits != '0' ? '-$digits' : digits;
}

/// What [value], the field [key] of a row, says, as text to compare: without
/// the bookkeeping inside it and with a measured value as its number.
String _said(String key, Object? value) {
  Object? plain(Object? value) => switch (value) {
    {'state': _, 'raw': final Object raw, 'unit': final Object? unit}
        when _number.hasMatch('$raw') =>
      {'raw': _quantity(raw), 'unit': unit},
    final double number when number == number.truncateToDouble() =>
      number.toInt(),
    final Map map => {
      for (final MapEntry(:key, :value) in map.entries)
        if (!_bookkeeping.contains(key) &&
            // No drops: left out, null and an empty list are the same.
            (key != 'drops' ||
                (value is List ? value.isNotEmpty : value != null)))
          key: plain(value),
    },
    final List list => [for (final entry in list) plain(entry)],
    _ => value,
  };
  return canonicalJson(
    _measured.contains(key) ? _quantity(value) : plain(value),
    strict: false,
  );
}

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
  /// changes except the row's bookkeeping (times, revision labels, slug);
  /// empty when one side removed the row.
  final Set<String> changed;
  final SyncRowPlace place;
}

/// The supersets of a day or workout, each the names of its exercises in
/// their order (null for one the store has no name for): [now] as the phone
/// shows them, [yours] as they are once the user's values are back.
typedef SyncSupersets = ({List<List<String?>> now, List<List<String?>> yours});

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
    this.current = const [],
    this.supersets,
    this.supersetIds = const {},
  });
  final SyncCollection collection;
  final String wireId;
  final SyncLocalRecord local;

  /// Never empty; in the order of the record's stored rows.
  final List<SyncClash> rows;

  /// Every row Use mine brings back, with the revision it goes back to:
  /// those of [rows], with [recordRemoved] every row that removal took, and
  /// a row whose superset ID alone differs while its superset is the same.
  final Map<LocalRevision, int> returns;

  /// The server's version deleted a record that was edited here: it comes
  /// back whole.
  final bool recordRemoved;

  /// When the server's version was adopted.
  final DateTime? since;

  /// Every stored row of the record at the revision this was worked out
  /// from: what a return compares before it writes.
  final List<LocalRevision> current;

  /// The record's supersets when Use mine changes them. A row's
  /// `superset_id` says nothing on its own: `changed` names it only then.
  final SyncSupersets? supersets;

  /// The `superset_id` that Use mine gives a row, for [supersets] to be as
  /// they are shown: of every item and set of [returns] that is live then,
  /// and of others whose superset changes or whose ID joins nothing.
  final Map<LocalRevision, String?> supersetIds;

  /// Whether [other] names the same revisions on both sides, so an answer
  /// to one is an answer to the other.
  bool sameAs(SyncRecordClashes other) =>
      collection == other.collection &&
      wireId == other.wireId &&
      local == other.local &&
      returns.length == other.returns.length &&
      returns.entries.every((e) => other.returns[e.key] == e.value) &&
      supersetIds.length == other.supersetIds.length &&
      supersetIds.entries.every(
        (e) =>
            other.supersetIds.containsKey(e.key) &&
            other.supersetIds[e.key] == e.value,
      );
}

/// Whether two contents of a row say the same thing: both removed, or live
/// with no field that differs.
bool sameContent(SyncRowContent a, SyncRowContent b) =>
    a.deleted == b.deleted && (a.deleted || _changed(a, b).isEmpty);

/// The fields that a return from [now] to [yours] would change, apart from
/// the bookkeeping. A field [yours] does not hold at all was not known when
/// it was written and stays as it is.
Set<String> _changed(SyncRowContent now, SyncRowContent yours) => {
  for (final MapEntry(:key, :value) in yours.fields.entries)
    if (!_bookkeeping.contains(key) &&
        _said(key, value) != _said(key, now.fields[key]))
      key,
};

/// The clashes of the record [state] stands for under [key] in [epoch], or
/// null. A row clashes when the server record whose version the phone holds
/// now wrote its current revision directly over one of the user's own, the
/// server never held that one ([SyncRecordState.matched]), its content
/// differs from the current, and it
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
  final moved = <String>{};
  for (final row in written) {
    final LocalRevision(:kind, :id) = row.row;
    final mine = held[(kind, id)];
    // Held at the current revision: both sides met with it.
    if (!row.overOwn || (mine != null && mine >= row.previous)) continue;
    final now = await sync.contentOf(row.row);
    final yours = await sync.contentOf(LocalRevision(kind, id, row.previous));
    if (now == null || yours == null || sameContent(now, yours)) continue;
    // What the server last held of the row before. A setting written by a
    // server since is not that: its history does not say in which epoch.
    final served = row.served;
    final before = mine != null && (served == null || served < mine)
        ? mine
        : kind == 'setting'
        ? null
        : served;
    final base = before == null
        ? null
        : await sync.contentOf(LocalRevision(kind, id, before));
    if (base != null && sameContent(base, yours)) continue;
    if (yours.fields[_superset] != base?.fields[_superset]) moved.add(id);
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
  final returns = {
    if (removed)
      for (final row in written)
        if (row.removed) row.row: row.previous,
    for (final clash in rows) clash.row: clash.yours.revision,
  };
  final previous = {for (final row in written) row.row: row.previous};
  final (listed, supersets, supersetIds) =
      await _withSupersets(
        sync,
        current,
        returns,
        rows,
        was: {
          for (final row in current)
            row:
                previous[row] ??
                // Nothing before it: a row that version added.
                (row.revision == 1 && await sync.originOf(row) != null
                    ? null
                    : row.revision),
        },
        moved: moved,
      ) ??
      (rows, null, const <LocalRevision, String?>{});
  if (listed.isEmpty) return null;
  return SyncRecordClashes(
    collection: state.collection,
    wireId: state.wireId,
    local: local,
    rows: List.unmodifiable(listed),
    returns: Map.unmodifiable(returns),
    recordRemoved: removed,
    since: state.settledAt,
    current: current,
    supersets: supersets,
    supersetIds: Map.unmodifiable(supersetIds),
  );
}

const _superset = 'superset_id';

/// The supersets of the record once [returns] are written, worked out over
/// all its rows, and [rows] as they are listed for it. A row names its
/// `superset_id` in `changed` only when its exercise is then in another
/// superset; one that differs in nothing else leaves the list. [was] is the
/// revision each row had before the server's version, null for one that
/// version added; [moved] are the rows whose ID the user had changed.
/// Null when a row cannot be read: each row then says what it holds.
Future<(List<SyncClash>, SyncSupersets?, Map<LocalRevision, String?>)?>
_withSupersets(
  SyncStorageReader sync,
  List<LocalRevision> current,
  Map<LocalRevision, int> returns,
  List<SyncClash> rows, {
  required Map<LocalRevision, int?> was,
  required Set<String> moved,
}) async {
  final parts = [
    for (final row in current)
      if (row.kind == 'trainingSlot' || row.kind == 'workoutSet') row,
  ];
  if (parts.isEmpty) return (rows, null, const <LocalRevision, String?>{});
  final known = <(String, int), SyncRowContent?>{
    for (final clash in rows) ...{
      (clash.row.id, clash.row.revision): clash.now,
      (clash.row.id, clash.yours.revision): clash.yours,
    },
  };
  Future<List<(String, SyncRowContent)>?> at(
    int? Function(LocalRevision row) revision,
  ) async {
    final contents = <(String, SyncRowContent)>[];
    for (final row in parts) {
      final to = revision(row);
      if (to == null) continue;
      final content = known[(row.id, to)] ??= await sync.contentOf(
        LocalRevision(row.kind, row.id, to),
      );
      if (content == null) return null;
      contents.add((row.id, content));
    }
    return contents;
  }

  final here = await at((row) => row.revision);
  final before = await at((row) => was[row]);
  final after = await at((row) => returns[row] ?? row.revision);
  if (here == null || before == null || after == null) return null;
  final result = sync.supersetsAfter(
    was: before,
    now: here,
    after: after,
    returning: {for (final row in returns.keys) row.id},
    moved: moved,
  );
  SyncSupersets? supersets;
  if (result.differ) {
    final names = (await sync.placeOf(parts.first, [
      for (final (_, content) in [...here, ...after]) content,
    ])).exercises;
    List<List<String?>> named(List<List<Object?>> supersets) => [
      for (final superset in supersets)
        [for (final exercise in superset) names[exercise]],
    ];
    supersets = (now: named(result.now), yours: named(result.after));
  }
  return (
    [
      for (final clash in rows)
        if (!clash.changed.contains(_superset) ||
            result.changed.contains(clash.row.id))
          clash
        else if (clash.changed.length > 1)
          SyncClash(
            row: clash.row,
            now: clash.now,
            yours: clash.yours,
            changed: {...clash.changed}..remove(_superset),
            place: clash.place,
          ),
    ],
    supersets,
    {
      for (final row in parts)
        if (result.ids.containsKey(row.id)) row: result.ids[row.id],
    },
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
