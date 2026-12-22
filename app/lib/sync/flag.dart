/// The sync connection of plan 2026-12-21-sync-connection (D2). Off unless the
/// app is built with `--dart-define=ALKION_SYNC=1`. This is the only place the
/// flag is read; with it off nothing reaches `lib/sync/`.
const alkionSyncEnabled = String.fromEnvironment('ALKION_SYNC') == '1';

/// The server address the sign-in screen starts with (plan D8), from
/// `--dart-define=ALKION_SYNC_DEFAULT_SERVER=...`. Empty when the build names
/// none; the screen then shows the address field directly.
const alkionSyncDefaultServer = String.fromEnvironment(
  'ALKION_SYNC_DEFAULT_SERVER',
);
