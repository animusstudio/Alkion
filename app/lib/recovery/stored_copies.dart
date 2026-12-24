import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../files/publication_directory.dart';
import 'stored_copy_sizes.dart';

export 'stored_copy_sizes.dart';

/// This device's stored-copy roots, resolved through the Flutter platform
/// plugins. The Flutter-free sizes and backup-name helpers live in
/// `stored_copy_sizes.dart`, so command-line tools can import them.

/// The native document staging root, a sibling of the publication directories
/// under the checked support folder (`AndroidDocuments.kt`; the iOS side uses
/// the same name).
const documentStagingName = 'alkion-documents';

/// This device's roots, resolved without creating anything. Android and iOS
/// use the checked support folder; Linux development keeps backups in the
/// documents directory and has no picker staging.
Future<StoredCopyRoots> platformStoredCopyRoots({
  @visibleForTesting Future<Directory> Function()? supportDirectory,
  @visibleForTesting bool? isIOS,
}) async {
  try {
    final support = (await checkedSupportDirectory(
      supportDirectory: supportDirectory,
      isIOS: isIOS,
    )).path;
    final exports = Directory(p.join(support, 'document-exports'));
    if (Platform.isAndroid || (isIOS ?? Platform.isIOS)) {
      return StoredCopyRoots(
        backups: Directory(p.join(support, 'document-backups')),
        exports: exports,
        staging: Directory(p.join(support, documentStagingName)),
      );
    }
    return StoredCopyRoots(
      backups: await getApplicationDocumentsDirectory(),
      exports: exports,
    );
  } on Object {
    return const StoredCopyRoots();
  }
}
