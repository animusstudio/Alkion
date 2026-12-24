# Alkion starts on the iOS simulator

Date: 2026-12-24. Lane: **Standard**. Status: **Approved** by the owner 2026-12-24, with O1.
Parent: [development](../alkion/development.md).
Related: [character body runtime](../alkion/character-body-runtime.md),
[storage](../alkion/storage.md), [licensing](../alkion/licensing.md).
Written on `ee2dcd77`. Branch `feat/ios-first-start-20261224`.

Standard and not full lane: the file code it touches guards real data, but the Android and Linux
paths stay as they are and nobody has an iOS build with data in it.

## Outcome

Alkion builds for iOS and runs on the iOS simulator, on the free Apple silicon machines GitHub
gives public repositories. Every pull request that touches the app shows whether iOS still works,
with screenshots. The 3D body shows its existing fallback. This is the cheapest way to learn what
an iOS version needs before anyone buys a Mac or an Apple developer account.

## What is there today

- No iOS project. The icon files in `docs/flutter_icons/ios/` are the old Reps mark. Flutter 3.44.0 generates the
  project on Linux (tried 2026-12-24): Swift, Swift packages, scene lifecycle.
- The plugins the shared code uses have an Apple implementation, and `sqlite3` 3.5.0 ships a simulator library.
- **The store cannot open on iOS.** Four file functions refuse every system but Linux and Android:
  `flushDirectory`, `ProfileOwnership.acquire`, `claimPrivateDirectory`, `publishExclusive`.
- Other Android-only parts already step aside elsewhere: body figure, workout notification, frame
  rate, power saving, screen awake. Exports use the share sheet. The sync secret store refuses.
- The body figure is drawn by JavaScript in a web view (`CharacterBodyView.kt` hosts it). A later iOS
  version can host the same files in `WKWebView`; the renderer needs no rewrite.

## Decisions

- **D1 Same functions, Apple calls.** The four functions get an Apple branch (iOS and macOS, so
  the existing tests also run on the Mac itself), through `DynamicLibrary.process()`:
  - `open` and `fcntl` take variable arguments, which Apple silicon passes differently. They must be
    declared with `VarArgs`, or the file mode is garbage. `O_CREAT` is `0x200` there, not `0x40`.
  - Directory flush uses `F_FULLFSYNC` and falls back to `fsync`, because plain `fsync` on Apple
    systems does not reach the disk. SQLite gets `fullfsync` and `checkpoint_fullfsync` there.
  - Publishing without replacing uses `renamex_np` with `RENAME_EXCL`, not a hard link.
- **D2 Links in system paths.** On a real iPhone, app folders are under `/var`, a link to
  `/private/var`, and `refuseDirectoryLinks` would refuse them. The simulator does not show this. On iOS
  the folder the system hands out is resolved once, before anything is added to it. Links below it
  are still refused.
- **D3 One development app.** Bundle id `dev.animusstudio.alkion.dev`, name "Alkion Dev", matching
  `AlkionIdentity` for every system but Android. iPhone only, iOS 15 or newer. No signing, team,
  `supported` variant or App Store identity.
- **D4 The check.** New workflow `ios.yml` on `macos-26` (Xcode 26.6), separate from `app-ci`, for
  pull requests and `main` when `app/` or the workflow changes. Standard label only: the `-large`
  and `-xlarge` ones cost money. The token is read-only and no secrets are used.
- **D5 Xcode 27 once.** The App Store is reported to require the iOS 27 SDK from April 2027. One
  trial run on the `xcode-27` label records whether Flutter 3.44.0 builds with it. A failure is a
  finding for the next plan, not a blocker. Done 2026-12-24: it does not build; see
  [iOS](../alkion/development.md#ios).
- **D6 No new package.** The walk through the app is its own program, `integration_test/app_flow.dart`,
  on `flutter_test` alone; `ios_simulator.py` installs it, starts it and judges its result. First built
  with Flutter's `integration_test` package. The review showed that this package would break the Android
  release build, which `app-ci` does not make (changed 2026-12-24).

## Not in this plan

The 3D body on iOS, picking and saving files (so restoring a backup), sign-in and sync, the workout
notification, screen awake, iPad, real iPhones, signing, TestFlight, App Store, speed. The simulator
runs debug builds only and proves nothing about speed, power loss or a real iPhone.

## Acceptance

- **A1** The workflow builds the app for the simulator from a clean checkout with the lock enforced.
- **A2** The app starts on the simulator to the first screen, with no launch failure screen, and is
  still running 30 seconds later.
- **A3** Start on this phone → a workout with one set → finish: the workout is in History, and
  still there after the runtime is closed and opened again.
- **A4** Today, Plan, History, Progress and Profile open without an exception. Where the body figure
  would be, the existing fallback shows.
- **A5** On Apple systems: a second owner of a profile is refused, a lock file has mode 0600, a
  claimed folder 0700, publishing onto an existing name changes nothing, a missing folder fails to flush.
- **A6** A support folder reached through a system link opens; a link below it is refused.
- **A7** Screenshots of the first screen and the five tabs are attached to the run, synthetic data only.
- **A8** Android and Linux behave as before: `app-ci` is green, and the release APK's library list
  does not change.

## Tasks

- [x] **T1 File functions on Apple systems** (D1, D2; A5, A6). Files:
  `lib/identity/directory_durability.dart`, `lib/files/private_directory.dart`,
  `lib/export/exclusive_publish.dart`, `lib/store/local_store.dart` (the two settings),
  `checkedAlkionSupportRoot` in `lib/main.dart`, their existing tests. Standard code. Checks here:
  those tests on Linux, analyze. Their Apple half only runs in T3.
- [x] **T2 The iOS project** (D3). Generate it in an empty folder and copy `app/ios/` in; set id,
  name, iOS 15, iPhone, the Alkion icon from `app/assets/icon/`, rotation allowed as on Android.
  Drop the unused sample test target. Standard code. Checks here: `make -C app get analyze`, and
  the generated settings read back.
- [ ] **T3 The simulator check** (D4 to D6; A1 to A4, A7). `.github/workflows/ios.yml`,
  `app/integration_test/`, two `make` targets. It runs the T1 tests on
  the Mac first (fast), then the simulator. Fixes for what it finds belong here when small; a larger
  one stops the task and comes back as a question. Standard code. Checks: the workflow, `app-ci`.
- [ ] **T4 Record** (A8). Results in [acceptance](../alkion/acceptance.md), the iOS status in
  development and `AGENTS.md` (Android stays the product target), the list for the next plan. `make brand-icons`
  also copies the icon into `app/ios/`, so a new artwork cannot leave iOS behind. Docs.

T1 and T2 are independent; T3 needs both. One review for each of T1, T2 and T3.

## Owner decision

- **O1 Pushes while it is being built.** Given 2026-12-24. iOS code can only be tried on GitHub, so
  each attempt is a public push, and the plan needs several. The approval of this plan also covers pushes to
  this one branch (a draft pull request), never forced, each after the outgoing-range check and only
  for the files named above. Merging still needs its own approval.

## Risks

- A plugin or Flutter 3.44.0 may not build on the runner's Xcode. T3 finds out in its first run;
  a Flutter upgrade would be its own plan.
- The runner has 3 cores and 7 GB of memory, so simulator tests may be slow or fail at random. The check
  is not required for merging until ten runs pass without a random failure.

## After this

In likely order: files and backup restore, sign-in with secrets in the Keychain, the body in
`WKWebView`, the workout notification, then a real iPhone. The last one needs a Mac with Apple
silicon, an iPhone and the Apple developer account.

## Task state

T2 done and reviewed 2026-12-24 (`2cda6315`, `82d73b21`): pass, one low finding, moved to T4. No Mac
has built it yet. T1 done and reviewed (`5f09a3bb`, `fffee23c`): pass with findings, no blocker, 255
focused tests pass on Linux; its Apple half has not run yet. T3 in progress.

For the files and restore plan, from T1 and its review:

- Creating a backup on a real iPhone is refused: `_privateBackupDirectory` in `lib/main.dart` hands out
  the Documents folder with the `/var` link unresolved. It needs the D2 treatment.
- The side connections of a restore, and the one that writes a backup, lack the two SQLite flush settings.
- No test notices if `F_FULLFSYNC` stops working, because the fallback to `fsync` hides it.
