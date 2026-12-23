/// Two or more neighbouring exercises done in turns. [number] is its place
/// among the supersets of its day or workout, from 1.
final class Superset<B extends Object> {
  const Superset({
    required this.id,
    required this.number,
    required this.blocks,
  });

  final String id;
  final int number;

  /// Its exercises, in order.
  final List<B> blocks;
}

/// The supersets of one day or workout (supersets and drop sets S3), the one
/// reading of the shared `superset_id`.
///
/// [parts] are the plan items, sets or live exercises in their order. An
/// exercise is its [block], at the place of its first part. Neighbouring
/// exercises with the same ID are a superset when there are at least two. Any
/// other ID means nothing, and an exercise whose parts disagree has none.
List<Superset<B>> readSupersets<T, B extends Object>(
  Iterable<T> parts, {
  required B Function(T part) block,
  required String? Function(T part) supersetId,
}) {
  final ids = <B, String?>{};
  for (final part in parts) {
    final key = block(part);
    final id = supersetId(part);
    if (!ids.containsKey(key)) {
      ids[key] = id;
    } else if (ids[key] != id) {
      ids[key] = null;
    }
  }
  final supersets = <Superset<B>>[];
  var run = <B>[];
  String? current;
  void close() {
    if (current != null && run.length > 1) {
      supersets.add(
        Superset(
          id: current,
          number: supersets.length + 1,
          blocks: List.unmodifiable(run),
        ),
      );
    }
    run = [];
  }

  for (final MapEntry(key: key, value: id) in ids.entries) {
    if (id != current) close();
    current = id;
    run.add(key);
  }
  close();
  return supersets;
}

extension SupersetsByBlock<B extends Object> on Iterable<Superset<B>> {
  /// The superset of each exercise that is in one.
  Map<B, Superset<B>> get byBlock => {
    for (final superset in this)
      for (final block in superset.blocks) block: superset,
  };
}
