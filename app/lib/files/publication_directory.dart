import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../identity/alkion_flutter_identity.dart';
import 'document_access.dart';
import 'private_directory.dart';

/// The app support folder of this device, for everything the app keeps in it.
/// Identity is checked before even asking the platform for a storage directory.
///
/// An iPhone hands out a folder under `/var`, a link of the system's own to
/// `/private/var`. On iOS that folder alone is resolved, before anything is
/// added to it; a link below it is still refused by whoever opens it. [isIOS]
/// lets host tests exercise that.
Future<Directory> checkedSupportDirectory({
  Future<AlkionAndroidStorage?> Function()? verifyIdentity,
  Future<Directory> Function()? supportDirectory,
  bool? isIOS,
}) async {
  final storage =
      await (verifyIdentity ?? AlkionFlutterIdentity.verifyPlatformIdentity)();
  var supplied = await (supportDirectory ?? getApplicationSupportDirectory)();
  if (isIOS ?? Platform.isIOS) {
    supplied = Directory(await supplied.resolveSymbolicLinks());
  }
  return storage?.checkedSupportDirectory(supplied) ?? supplied;
}

/// The private folder this device keeps finished backups (`document-backups`)
/// or exports and profile copies (`document-exports`) in, for every caller.
/// Android and iOS keep both in the app support folder; Linux development
/// keeps backups in the documents folder.
Future<Directory> platformPublicationDirectory(
  String child, {
  @visibleForTesting Future<Directory> Function()? supportDirectory,
  @visibleForTesting bool? isIOS,
}) async {
  if (Platform.isAndroid) return checkedAndroidPublicationDirectory(child);
  if (isIOS ?? Platform.isIOS) {
    return _claimedIn(
      await checkedSupportDirectory(
        supportDirectory: supportDirectory,
        isIOS: true,
      ),
      child,
    );
  }
  if (child == 'document-backups') return getApplicationDocumentsDirectory();
  return Directory(
    p.join((await getApplicationSupportDirectory()).path, child),
  ).create(recursive: true);
}

/// Reuse startup's native attestation before path_provider can create filesDir.
/// Only the native OS-owned parent alias is substituted. Reject app-owned
/// support/child links before creating or publishing any document bytes.
Future<Directory> checkedAndroidPublicationDirectory(
  String child, {
  Future<AlkionAndroidStorage?> Function()? verifyIdentity,
  Future<Directory> Function()? supportDirectory,
}) async {
  if (!RegExp(r'^document-(backups|exports)$').hasMatch(child)) {
    throw const DocumentException('document_publication_directory_invalid');
  }
  final storage =
      await (verifyIdentity ?? AlkionFlutterIdentity.verifyPlatformIdentity)();
  if (storage == null) {
    throw const DocumentException('document_storage_unattested');
  }
  final supplied = await (supportDirectory ?? getApplicationSupportDirectory)();
  return _claimedIn(storage.checkedSupportDirectory(supplied), child);
}

Directory _claimedIn(Directory support, String child) {
  refuseDirectoryLinks(support.path);
  if (FileSystemEntity.typeSync(support.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const DocumentException('document_publication_directory_invalid');
  }
  final path = p.join(support.path, child);
  refuseDirectoryLinks(path);
  final type = FileSystemEntity.typeSync(path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return claimPrivateDirectory(path);
  if (type != FileSystemEntityType.directory) {
    throw const DocumentException('document_publication_directory_invalid');
  }
  return Directory(path);
}
