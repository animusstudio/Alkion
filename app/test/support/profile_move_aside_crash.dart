import 'dart:io';

import 'package:alkion/recovery/profile_move_aside.dart';

/// Disposable subprocess only, run by `profile_move_aside_test.dart` through
/// `make`. Starts new on an explicit disposable support root and exits at the
/// named move-aside boundary, without finishing or cleaning up anything.
Future<void> main(List<String> args) async {
  if (args.length != 2 ||
      !args[0].contains('/alkion-move-aside-') ||
      !moveAsidePhases.contains(args[1])) {
    throw ArgumentError('Explicit disposable move-aside fixture and cut');
  }
  await ProfileMoveAside(
    Directory(args[0]),
    checkpoint: (phase) async {
      if (phase != args[1]) return;
      stdout.writeln('move-aside-cut:$phase');
      await stdout.flush();
      exit(86);
    },
  ).moveAside();
  throw StateError('Move-aside cut was not reached');
}
