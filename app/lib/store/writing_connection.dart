import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../files/native_libc.dart';

/// What every SQLite connection that writes runs before anything else: on
/// Apple systems a plain fsync leaves the bytes in the drive's own cache.
/// Empty on every other system.
final List<String> fullFlushPragmas = [
  if (isApple) ...['PRAGMA fullfsync = ON', 'PRAGMA checkpoint_fullfsync = ON'],
];

/// Opens [path] for writing outside the store's own pool. The caller closes it.
sqlite.Database openSideWriter(String path) {
  final db = sqlite.sqlite3.open(path);
  try {
    fullFlushPragmas.forEach(db.execute);
    return db;
  } catch (_) {
    db.close();
    rethrow;
  }
}
