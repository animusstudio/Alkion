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
one supported native workout and its required exercise definitions. Automatic
or background sending, bulk history attachment, replica download and update
transport remain unavailable.

## Toolchain and checks

Flutter is pinned to 3.44.0 in [`.fvmrc`](.fvmrc). Use an existing FVM installation
and run every local Flutter/Dart command through Make from the repository root:

```sh
make -C app get
make -C app alkion-toolchain
make -C app analyze
make -C app test TEST=--concurrency=2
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

The exercise catalog is bundled in every build from `assets/catalog/`
(CC BY-SA 4.0 data; see its notices and the
[catalog page](../docs/alkion/exercise-catalog.md)). There is no catalog flag,
staging step or private input: `build-apk` and `build-apk-local-test-release`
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
(`ANDROID_NDK_DIR`) for the APK verifier. Adding `ALKION_NOTIFICATION_TRACE=1` to that
route turns on the `alkion-notif` logcat markers used for the notification-action
device check, and `ALKION_PRIVATE_BODY_ASSETS=1` adds the verified staged body
models; no other route sets either.

## Source map

- `lib/main.dart`, `lib/identity/`: profile identity and selected-generation startup.
- `lib/store/`, `lib/domain/`, `lib/data/`: SQLite admission/recovery,
  revisioned domain actions and immutable local outbox.
- `lib/data/`, `lib/session/`: repositories, drafts, finished workouts and timers.
- `lib/recovery/`, `lib/export/`: backup, restore, quarantine and the history export.
- `lib/animus/`: optional scoped auth, secret storage, foreground read verification
  and explicit selected-native-workout transport.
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
