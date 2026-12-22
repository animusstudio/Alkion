# Alkion app development

The account-free Alkion runtime stores local profiles, workouts, settings and
immutable outbox entries in SQLite. Backup/restore preserves original bytes and
uncertain recovery state. Local use requires no backend or account.
An explicitly configured [optional Animus connection](../docs/alkion/animus-connection.md)
provides browser sign-in, a confirmed foreground read-access check and a separate
[manual selected-workout send](../docs/alkion/animus-workout-upload.md). Fresh
startup offers optional sign-in or Go fully offline, then Start new/Restore
backup. Existing profiles open directly; Profile retains connect/disconnect.
Startup performs no connection I/O before an explicit action. Sending confirms
one finished catalog workout and its exercise definitions. Automatic
or background sending, bulk history attachment, replica download and update
transport remain unavailable.

## Toolchain and checks

Flutter is pinned to 3.44.0 in [`.fvmrc`](.fvmrc). Use an existing FVM installation
and run every local Flutter/Dart command through Make from the repository root:

```sh
make -C app get
make -C app alkion-toolchain
make -C app analyze
make -C app test   # full suite as bundles (tool/test_bundles.dart)
make -C app test TEST=test/path/to/focused_test.dart
make -C app format
make -C app build
```

For a fresh machine, install the pinned SDK with FVM from `app/`, then use
`make -C app get-online` from the repository root once to populate dependencies
with the committed lock enforced. See
[continuing development](../docs/alkion/continuing-development.md).

`get` resolves offline with the lock enforced. `format` checks without writing;
`fmt FORMAT_FILES=...` formats explicitly owned files. `build` creates the Linux
bundle. Tests use disposable fixtures, including actual standalone SQLite;
ordinary tests do not need a backend. The separate opt-in real Animus check
uses an explicitly supplied disposable provider/API fixture; see the
[live fixture contract](../docs/alkion/animus-connection.md#real-providerapi-integration).

For a normal development APK, select an explicit disposable Android user
directory for the debug key, with Android SDK and Java 21 configured:

```sh
ANDROID_USER_HOME=/tmp/alkion-debug-user make -C app build-apk
```

The default flavor is `dev` (`dev.animusstudio.alkion.dev`, Alkion Dev);
`ALKION_FLAVOR=supported` selects `dev.animusstudio.alkion`. These commands build
only. They do not select a device, install or launch an app.

For an optimized, private release-mode test APK (dev package, arm64 only), reuse
the **same disposable Android user directory and debug certificate** as the
installed development APK:

```sh
ANDROID_USER_HOME=/tmp/alkion-debug-user ALKION_LOCAL_RELEASE_TEST=1 \
  ANDROID_NDK_DIR=/path/to/ndk/28.2.13676358 \
  make -C app build-apk-local-test-release
```

This opt-in uses release-mode compilation with disposable debug signing.
Gradle permits only `assembleDevRelease` for this route;
supported-flavor release builds and bundles remain blocked. Without the opt-in,
all release tasks remain blocked. Builds never read inherited `key.properties`;
final release identity/signing remain separate owner decisions.

For Flutter's profile mode (the same dev package, arm64 only, signed like a
debug build with the same disposable certificate), use the separate opt-in:

```sh
ANDROID_USER_HOME=/tmp/alkion-debug-user ALKION_LOCAL_PROFILE_TEST=1 \
  make -C app build-apk-local-test-profile
```

Gradle permits only `assembleDevProfile` for this route and blocks every
profile task without the opt-in. The two opt-ins exclude each other.

The new sync connection is compiled in with `ALKION_SYNC=1` (optional
`ALKION_SYNC_DEFAULT_SERVER=<address>`), set on the command line or in the
environment of any of the three routes above, for example
`ANDROID_USER_HOME=/tmp/alkion-debug-user ALKION_SYNC=1 make -C app build-apk`.
Gradle then merges the `src/syncConnection` overlay in every build type,
release mode included: the `INTERNET` permission, cleartext traffic and a
network security config that permits plain HTTP to any host, because the user
types the server address at run time (the app warns first). Without the flag
the manifest, permissions and network config are exactly as before. The flag
cannot be combined with the Animus connection options (`build-apk-animus`,
`ALKION_ANIMUS_*`); the Makefile and Gradle both refuse that. The build-time
Animus release guard is unchanged. Linux needs nothing.

The exercise catalog is bundled in every build from `assets/catalog/`
(CC BY-SA 4.0 data; see its notices and the
[catalog page](../docs/alkion/exercise-catalog.md)). There is no catalog flag,
staging step or private input: `build-apk` and the two local test routes
verify the bundle first and then check the built APK with
`tool/verify_catalog_apk.py`. Check any other APK with:

```sh
make -C app verify-catalog-apk CATALOG_APK=/path/to/app.apk
```

To import a newly approved export (a different approved digest also needs a new
owner approval and updated constants; see the catalog page):

```sh
make -C app import-catalog CATALOG_EXPORT=/absolute/path/to/export
make -C app verify-catalog-bundle
make -C app test-catalog-import
```

The local release test route needs that explicit Flutter-pinned NDK
(`ANDROID_NDK_DIR`) for the APK verifier, which checks its native libraries too;
the profile route's verifier checks the catalog only. Adding
`ALKION_NOTIFICATION_TRACE=1` to either local test route turns on the
`alkion-notif` logcat markers used for the notification-action device check,
`ALKION_TIMING=1` the timing log below, and `ALKION_PRIVATE_BODY_ASSETS=1` adds
the verified staged body models; no other route sets any of them.

### Timing build

`ALKION_TIMING=1` on `build-apk-local-test-release` or
`build-apk-local-test-profile` compiles in `--dart-define=ALKION_TIMING=true`
(`lib/util/timing_log.dart`). It has effect only in the dev flavor. Without it
no timing code runs, no frame callback is registered and nothing is logged.
Use the release build for phone numbers; the profile build adds Flutter's
timeline for DevTools at some cost.

```sh
ANDROID_USER_HOME=/tmp/alkion-debug-user ALKION_LOCAL_RELEASE_TEST=1 ALKION_TIMING=1 \
  ANDROID_NDK_DIR=/path/to/ndk/28.2.13676358 \
  make -C app build-apk-local-test-release
adb logcat -c
adb logcat -v time -s flutter:I | grep --line-buffered alkion-timing
```

Every line starts with `alkion-timing` and holds only durations (milliseconds,
one decimal) and counts:

- `alkion-timing open total=1321.6ms store=1203.0ms catalog=0.6ms catalog-state=61.0ms rest=57.0ms`:
  once per process, when the first runtime open finishes. `store` is the
  profile and store open, `catalog` the open's wait for the bundled catalog
  load and check, `catalog-state` the catalog runtime state, `rest`
  everything else in the open (settings, recovery, sessions, notifications).
  The parts add up to `total`. The catalog load starts in `main` and runs
  while the store opens, so it overlaps `store`: `catalog` counts only what
  was still left of the load when the open needed the catalog, often close
  to zero, and is not the load's cost.
- `alkion-timing started-catalog-load duration=436.8ms`: once per process,
  when the catalog load started in `main` ends. `duration` is the load's own
  time, from its start in `main` to its end: reading and checking the
  bundled catalog. It is logged whether the first open took the load or not
  and whether the load succeeded or failed; nothing of a failure is logged.
  It is not part of the `open` line, so the parts there still add up to
  `total`.
- `alkion-timing shell-first-frame since-main=1442.1ms after-open=95.3ms`:
  once, at the end of the first frame after the app shell is presented,
  counted from the start of `main` and from the end of the open.
- `alkion-timing frames n=58 build-worst=6.1ms build-p90=3.2ms raster-worst=9.8ms raster-p90=5.0ms over-8.3ms=2 over-16.6ms=0`:
  one per second with frames, from the engine's frame timings. `n` is the
  frame count; `build` is the UI thread and `raster` the raster thread
  per frame, as the worst and the nearest-rank 90th percentile;
  `over-8.3ms` and `over-16.6ms` count frames whose build or raster took
  longer than a 120 Hz or a 60 Hz frame. A second with no frames logs nothing.
  The engine sends timings in batches about once a second, so the last
  second of activity appears about two seconds after the screen goes still.
- `alkion-timing frame to=tab-history i=2 build=1.2ms raster=9.4ms vsync-gap=8.3ms`:
  one per frame in the half second after a marked navigation, counted from
  the vsync start of the first frame after the mark. `to` is the
  destination: `tab-` and the tab (`today`, `progress`, `history`, `plan`,
  `profile`), `section-` and the Progress section, `page-backup` (Profile's
  backup page), `workout-open` and `workout-close` (the live workout route).
  `i` counts the frames since the mark from 0; `build` and `raster` are as
  above; `vsync-gap` is the time from the previous frame's vsync start (8.3 ms
  at 120 Hz, 16.7 ms at 60 Hz, a multiple when vsyncs were missed; `-` for the
  first frame seen). A newer mark ends an older one. These lines arrive with
  the engine's batches too, beside the `frames` line of the same second.

The time before `main` (process and engine start) is not in these lines; take
it from `adb shell am start -W`.

## Source map

- `lib/main.dart`, `lib/identity/`: profile identity and selected-generation startup.
- `lib/store/`, `lib/domain/`, `lib/data/`: SQLite admission/recovery,
  revisioned domain actions and immutable local outbox.
- `lib/data/`, `lib/session/`: repositories, drafts, finished workouts and timers.
- `lib/recovery/`, `lib/export/`: backup, restore, quarantine and the history export.
- `lib/animus/`: optional scoped auth, secret storage, foreground read verification
  and the explicit send of one selected catalog workout.
- `lib/ui/`, `lib/shell/`, `lib/widgets/`, `lib/theme/`: application UI.
- `test/`, `tool/`: unit/widget/native-boundary tests and focused local proof tools.

Follow [app agent guidance](AGENTS.md), [current development](../docs/alkion/development.md)
and [integrated acceptance](../docs/alkion/acceptance.md). Driver, store and
backup-verification Make routes require explicit disposable fixture paths. The bespoke
Android campaign tools are retired; use the [manual APK checklist](../docs/alkion/android-smoke.md)
for a small device smoke check. Host tests do not establish device behavior.

## Historical capture evidence

[Retirement disposition](../docs/alkion/legacy-retirement.md) records the old Reps
backend removal and retained non-runtime schema/protocol fixtures. Dated capture
qualification and installation records remain available, as do
`scripts/check-capture-installation.py`, `scripts/verify-capture-rehearsal.py` and
their installation tests. Older capture-production/release commands are not
current app setup instructions. No live import, key access or service operation
is authorized by this guide.
