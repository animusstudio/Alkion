/// The server address the sign-in screen starts with (sync connection plan
/// D8), from `--dart-define=ALKION_SYNC_DEFAULT_SERVER=...`. Empty when the
/// build names none; the screen then shows the address field directly. This
/// is the only place the define is read.
const alkionSyncDefaultServer = String.fromEnvironment(
  'ALKION_SYNC_DEFAULT_SERVER',
);
