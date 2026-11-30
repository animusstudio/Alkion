import 'dart:io';

import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';

/// Disposable subprocess only, run by `compat_view_removal_test.dart` through
/// `make`. Opens an explicit version-7 fixture with the production registry
/// and exits without closing SQLite inside the uncommitted migration-8 write
/// transaction, at the named cut.
Future<void> main(List<String> args) async {
  if (args.length != 2 ||
      !args[0].contains('/alkion-compat-view-') ||
      !const [
        'migration-8-statement-1',
        'migrations-before-commit',
      ].contains(args[1])) {
    throw ArgumentError('Explicit disposable migration fixture and cut');
  }
  final profile = await AlkionProfile.open(supportRoot: Directory(args[0]));
  await LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
    migrationCheckpoint: (phase, tx) async {
      if (phase != args[1]) return;
      stdout.writeln('migration-cut:$phase');
      await stdout.flush();
      exit(86);
    },
  );
  throw StateError('Migration cut was not reached');
}
