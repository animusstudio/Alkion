import 'dart:io';

/// A fresh disposable directory whose path holds no link. The system's own
/// temporary folder is behind one on macOS (`/var`), and Alkion storage
/// refuses every link in a path.
Future<Directory> linkFreeTemp(String prefix) async => Directory(
  await (await Directory.systemTemp.createTemp(prefix)).resolveSymbolicLinks(),
);
