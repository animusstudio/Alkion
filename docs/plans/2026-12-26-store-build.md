# Store build and the final app ID

2026-12-26 · Standard lane · **Done** 2026-12-28 (PR #96), released as 1.0.0. **Approved** by the owner 2026-12-26. Branch `feat/store-build-20261226` from `6a9ae598`. `lib/`, `test/` and `android/` paths are relative to `app/`.
Parent: [app README](../../app/README.md). Related: [sync protocol](../alkion/sync-protocol.md), [exercise media](../alkion/exercise-media.md).

## Outcome

One command makes a signed Alkion app bundle for a store, and a signed APK of the same version. Until now every release build except a private test APK is blocked.

## Decisions

- **D1** The `supported` flavor becomes `com.animusbase.alkion`. The `dev` flavor keeps `dev.animusstudio.alkion.dev`, so installed development apps update in place. Kotlin package, channel names and stored keys stay as they are.
- **D2** The browser sign-in of the store version returns to `com.animusbase.alkion:/oauth2redirect`. It changes now, because after a release every operator of a server would have to change it. The development address stays.
- **D3** Signing data comes only from a properties file outside the repository, named by one environment variable. Nothing is read from an inherited `key.properties`. APK and bundle can use different keys: the app key for the APK, an upload key for the bundle.
- **D4** The guards stay strict: a store build runs only through its own route, only for `supported`, and never together with the private test routes.
- **D5** The server address stays empty in the store build. The app sends nothing before the user types an address.
- **D6** Android 14 and later refuse exact alarms to a new installation, and then the rest alert comes late with the screen off (52 s after a 90 s rest). The app offers Android's switch once, before a workout starts and after the notification question. Both questions belong to one installation: a restore keeps the answers of the installation it runs on and never brings another one's. The version is 1.0.0, build 38.

## Acceptance

- **A1** From a clean checkout one command builds the signed bundle, another the signed APK. Without the signing file, with a missing key, with a path inside the repository or with the debug certificate they stop with a clear message.
- **A2** The development, local release and local profile routes behave as before. Every other release task stays blocked.
- **A3** No password appears in a log, in the arguments of a process or in the repository.
- **A4** Store version and development version run side by side. A backup of the development version restores in the store version with the same workouts, sets, plans, goals and own exercises.
- **A5** The store version signs in through the browser at a server that knows its address; a server that doesn't refuses with the existing message. The development version keeps working.
- **A6** With nothing typed, the store version shows an empty server address and sends no network request.
- **A7** The build checks ID, version, signature, permissions, 16 KB alignment and the library notices of what it made.
- **A8** Profile links the privacy policy next to the licenses. It opens `https://animusbase.com/alkion/privacy` in the system browser, or shows that address when no browser opens. The app requests nothing itself.
- **A9** No store file can name the person who built it: the check of the made file fails on a path in a home folder, on a mounted disk or in a checkout whose path holds the builder's login name, in any entry, and such a checkout is refused before the build. Only a file that passed every check stays, in `app/build/store/` under its version.
- **A10** The offer appears once, only when notifications are allowed and Android says exact alarms are not, also for someone who answered the notification question earlier. No answer holds up the workout, and nothing about it is synced. With the switch on, the alert comes on time with the screen off. After a restore on a new phone, or from the development into the store version, both questions come again if Android still needs them; an older backup of the same installation and an update ask nothing twice.

## Not in this plan

Uploading, publishing, exercise media, a signed or store build for iOS, real signing keys.

## Tasks

| Task | State |
| --- | --- |
| T1 Store build, guards, checks, README (A1–A4, A6, A7) | Done 2026-12-26 (`30570228`, `11d3dbb5`, `03287d44`), reviewed |
| T2 Return address in app and documents (A5) | Done 2026-12-26 (`51876b78`), reviewed |
| T3 Privacy policy in Profile (A8) | Done 2026-12-26 (`9f561c45`), reviewed |
| T4 No personal folder in a store file (A9) | Done 2026-12-26 (`e42042f0`, `3393c0a7`, after the review `7ac6680a`, `7136fd6d`) |
| T5 Exact alarms offered once, version 1.0.0 (D6, A10) | Done 2026-12-27 (`5220ada5`, `6d874757`) |
| T6 An unsigned iPhone file for people who want to try it ([how](../alkion/development.md#ios)) | Written 2026-12-28; the first build runs with the pull request |

Checks: the guard cases of A1 and A2 as a script in CI without a real key, focused Flutter tests, one local bundle and APK with a throwaway key, a restore on an emulator, `make -C app` checks named in the README.

## Evidence

2026-12-26, with throwaway keys and synthetic data only.

- **A1, A2, A3** `make -C app test-release-guards` -> 37 cases (dry runs, 30 s): 3 store and 4 development builds allowed, 30 refused with their message, no password in any output. With three guards weakened, 6 cases fail.
- **A1, A7** Clean clone: `make -C app build-store-bundle` -> 342,752,950 bytes (arm64, x86_64), `make -C app build-store-apk` -> 317,361,527 bytes (arm64); every check passed on both. No password in the logs or the build folder.
- **A4** Restoring across the two versions was refused (`backup_foreign_variant`), also when resuming an interrupted restore. Now the store version takes a development backup, nothing else changes: `test/alkion/recovery/store_version_restore_test.dart`. Emulator (Android 16, x86_64), the bundle's APKs next to the development app: 182 workouts, 4,032 sets, 13 days, 9 goals and one own exercise restored; every table equal except the restore's own records and generation number.
- **A5** Emulator, synthetic server with a browser sign-in: it refused the store address until it was registered, then both versions signed in and each returned to itself. While the browser shows a refusal, the app waits as before, with Cancel.
- **A6** Emulator: the server address is empty; 0 packets from the app through first start, sign-in screen and restore.
- **A8** `test/ui/profile_privacy_policy_test.dart` -> 7 pass: the link in all four languages, exactly that address, and the address in a dialog when the browser refuses or fails. The browser launcher moved to `lib/util/browser_launcher.dart`; it stays the only place the app opens a page itself outside the browser sign-in.
- **A9** `make -C app test-store-build` -> 13 pass, with made-up paths in libraries, two-byte text, an unpacked `NOTICES.Z` and entry names. A real bundle and a real APK from a checkout in a home folder fail. From a clean clone outside one, with pub cache and SDKs still in a home folder, both pass; the only path of the computer in them is that of the clone, so the pub cache and the SDKs may stay where they are. No harmless exception was needed. `make -C app build-store-bundle` in a home folder -> stops at once.
- **A10** Emulator (Android 16, development debug build 1.0.0+38, screen off, on battery). Fresh install: notification question, offer, Android's page, switch on, back in the running workout; the alert due at 20:15:49.000 came at 20:15:49.007. With notifications already allowed: the offer alone; "Not now" -> alarm with a 63 s window, and no second offer after a restart. Switch turned on during a rest -> back in the app the same alarm went from a 66 s window to exact. `test/shell/notification_explainer_test.dart` -> 12 pass, with the texts at 320 dp and double size in four languages.
- **A10, restore** `test/alkion/recovery/installation_questions_restore_test.dart` -> 5 pass: update, development to store version, new installation, same installation with an older backup and with an unreadable store. Emulator (Android 16): both questions answered in the development version, backup saved to Downloads, restored at the first start of the store version (debug build): the next workout start showed the notification question, then the offer.
- **Full suite** 2026-12-27, alone -> 6,708 passed, 5 skipped, none failed. Again 2026-12-28 at `08d6e802`, with the iOS body figure of `main` -> 6,714 passed, 5 skipped, none failed; APK and bundle of that commit, signed with the owner's keys, passed every check, and the APK installed beside the development app on an Android 17 phone.
- **After the review** `test-store-build` -> 17 pass: the folder rules with made-up names, and the two Make targets with stand-ins for Flutter, Gradle and the checks (a passed file moves to `build/store/`; after a failure of any step neither a new nor an older file of that version stays). The wider rules find nothing else in a real bundle and APK (4,379 entries). A real incremental build of each after its outputs were removed -> made again, every check before the folder check passed, then refused for the home folder. Not run: a real build that passes and moves.
- Focused tests (133), `analyze`, `format`, `test-store-build`, `test-catalog-apk`, `test-body-models`, `verify-android-libraries` pass.

Not proven: the new CI job (it has not run yet), the privacy page itself (the address did not answer on 2026-12-26), a real key, a store's own checks, a phone.

Found on the way:

- A phone would download 301.6 MB (bundletool), of which 282 MB are the exercise pictures. Google's [size limits](https://support.google.com/googleplay/android-developer/answer/9859372) allowed 500 MB for the base of an app on 2026-12-26; another Google page still names 200 MB. Only an upload shows which holds.
- The compiled code names the folder it was built in; Flutter 3.44.0 has no working option against it. So a store file is built in a neutral folder (A9). A name in the path that is neither a home, a mounted disk nor the builder's login name would pass.
- A bundle built after the APK in the same folder lacked the compiled x86_64 code, and the catalog check refused it: Gradle took its library merge for up to date. A store build now always runs that merge; bundle, APK, bundle in one folder -> all pass, both bundles identical.
