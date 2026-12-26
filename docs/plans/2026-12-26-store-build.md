# Store build and the final app ID

2026-12-26 · Standard lane · **Approved** by the owner 2026-12-26. Branch `feat/store-build-20261226` from `6a9ae598`. `lib/`, `test/` and `android/` paths are relative to `app/`.
Parent: [app README](../../app/README.md). Related: [sync protocol](../alkion/sync-protocol.md), [exercise media](../alkion/exercise-media.md).

## Outcome

One command makes a signed Alkion app bundle for a store, and a signed APK of the same version. Until now every release build except a private test APK is blocked.

## Decisions

- **D1** The `supported` flavor becomes `com.animusbase.alkion`. The `dev` flavor keeps `dev.animusstudio.alkion.dev`, so installed development apps update in place. Kotlin package, channel names and stored keys stay as they are.
- **D2** The browser sign-in of the store version returns to `com.animusbase.alkion:/oauth2redirect`. It changes now, because after a release every operator of a server would have to change it. The development address stays.
- **D3** Signing data comes only from a properties file outside the repository, named by one environment variable. Nothing is read from an inherited `key.properties`. APK and bundle can use different keys: the app key for the APK, an upload key for the bundle.
- **D4** The guards stay strict: a store build runs only through its own route, only for `supported`, and never together with the private test routes.
- **D5** The server address stays empty in the store build. The app sends nothing before the user types an address.

## Acceptance

- **A1** From a clean checkout one command builds the signed bundle, another the signed APK. Without the signing file, with a missing key, with a path inside the repository or with the debug certificate they stop with a clear message.
- **A2** The development, local release and local profile routes behave as before. Every other release task stays blocked.
- **A3** No password appears in a log, in the arguments of a process or in the repository.
- **A4** Store version and development version run side by side. A backup of the development version restores in the store version with the same workouts, sets, plans, goals and own exercises.
- **A5** The store version signs in through the browser at a server that knows its address; a server that doesn't refuses with the existing message. The development version keeps working.
- **A6** With nothing typed, the store version shows an empty server address and sends no network request.
- **A7** The build checks ID, version, signature, permissions, 16 KB alignment and the library notices of what it made.

## Not in this plan

Uploading, publishing, exercise media, iOS, real signing keys.

## Tasks

| Task | State |
| --- | --- |
| T1 Store build, guards, checks, README (A1–A4, A6, A7) | Done 2026-12-26 (`30570228`, `11d3dbb5`, `03287d44`), review open |
| T2 Return address in app and documents (A5) | Done 2026-12-26 (`51876b78`), review open |

Checks: the guard cases of A1 and A2 as a script in CI without a real key, focused Flutter tests, one local bundle and APK with a throwaway key, a restore on an emulator, `make -C app` checks named in the README.

## Evidence

2026-12-26, with throwaway keys and synthetic data only.

- **A1, A2, A3** `make -C app test-release-guards` -> 37 cases (dry runs, 30 s): 3 store and 4 development builds allowed, 30 refused with their message, no password in any output. With three guards weakened, 6 cases fail.
- **A1, A7** Clean clone: `make -C app build-store-bundle` -> 342,752,950 bytes (arm64, x86_64), `make -C app build-store-apk` -> 317,361,527 bytes (arm64); every check passed on both. No password in the logs or the build folder.
- **A4** Restoring across the two versions was refused (`backup_foreign_variant`), also when resuming an interrupted restore. Now the store version takes a development backup, nothing else changes: `test/alkion/recovery/store_version_restore_test.dart`. Emulator (Android 16, x86_64), the bundle's APKs next to the development app: 182 workouts, 4,032 sets, 13 days, 9 goals and one own exercise restored; every table equal except the restore's own records and generation number.
- **A5** Emulator, synthetic server with a browser sign-in: it refused the store address until it was registered, then both versions signed in and each returned to itself. While the browser shows a refusal, the app waits as before, with Cancel.
- **A6** Emulator: the server address is empty; 0 packets from the app through first start, sign-in screen and restore.
- Focused tests (133), `analyze`, `format`, `test-store-build`, `test-catalog-apk`, `test-body-models`, `verify-android-libraries` pass.

Not proven: the new CI job (it has not run yet), a real key, a store's own checks, a phone.

Found on the way:

- A phone would download 301.6 MB (bundletool), of which 282 MB are the exercise pictures. Google's [size limits](https://support.google.com/googleplay/android-developer/answer/9859372) allowed 500 MB for the base of an app on 2026-12-26; another Google page still names 200 MB. Only an upload shows which holds.
- The compiled code names the folder it was built in; Flutter 3.44.0 has no working option against it. The README says to build in a neutral folder.
