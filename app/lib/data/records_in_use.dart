import '../domain/local_action.dart';

/// Local records that a change from outside the app may not replace now
/// (sync engine plan E8, E-A11, E-A12): a record open in an editor, which
/// holds a [RecordHold] while open, and whatever a registered check names,
/// such as the workout in progress and the exercises it uses. A sync cycle
/// keeps the server's copy of such a record aside and applies it later.
///
/// Holds and checks are in memory only and are never saved.
final class RecordsInUse {
  final _holds = <(RecordKind, String), int>{};
  final _checks = <bool Function(RecordKind kind, String id)>[];

  /// Marks [id] in use until the returned hold is released. Two holds of
  /// one record keep it in use until both are released.
  RecordHold hold(RecordKind kind, String id) {
    final key = (kind, id);
    _holds[key] = (_holds[key] ?? 0) + 1;
    return RecordHold._(this, key);
  }

  /// Adds a check asked for every record; returns its removal.
  void Function() addCheck(bool Function(RecordKind kind, String id) check) {
    _checks.add(check);
    return () => _checks.remove(check);
  }

  bool inUse(RecordKind kind, String id) {
    if (_holds.containsKey((kind, id))) return true;
    for (final check in _checks.toList()) {
      if (check(kind, id)) return true;
    }
    return false;
  }

  void _release((RecordKind, String) key) {
    final count = _holds[key];
    if (count == null) return;
    if (count <= 1) {
      _holds.remove(key);
    } else {
      _holds[key] = count - 1;
    }
  }
}

/// One editor's mark on one record; [release] it when the editor closes.
final class RecordHold {
  RecordHold._(this._owner, this._key);
  final RecordsInUse _owner;
  final (RecordKind, String) _key;
  bool _released = false;

  bool get released => _released;

  /// Ends this hold; a second call does nothing.
  void release() {
    if (_released) return;
    _released = true;
    _owner._release(_key);
  }
}
