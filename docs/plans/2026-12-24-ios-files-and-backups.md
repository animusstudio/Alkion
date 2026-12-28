# Files and backups on iOS

Date: 2026-12-24. Lane: **Standard**. Status: **Done** 2026-12-25 (PR #89). Before that: **Approved** by the owner 2026-12-24, with O1; **Done** the same day, not merged.
Parent: [development](../alkion/development.md#ios).
Related: [first start on iOS](2026-12-24-ios-first-start.md), [backup](../alkion/backup.md),
[recovery](../alkion/recovery.md), [exports](../alkion/exports.md).
Written on `8fba349b`. Branch `feat/ios-files-20261224`.

Standard and not full lane, for the same reason as the first iOS plan: it touches code that guards real
data, but Android and Linux keep their behavior and nobody has an iOS build with data in it. T1, which
touches restore, is still implemented and reviewed at the full lane's level.

## Outcome

On an iPhone, someone can save a backup with the system's own file dialog, install the app again, choose
that file and have their workouts back. The history export saves the same way. The simulator check does this
on every pull request that touches the app, by tapping through the real dialogs.

## What is there today

- **No dialog.** `platformDocumentAccess()` returns nothing on iOS, so the backup screens show the path
  field meant for Linux development. Nobody can use that on a phone.
- **Backups refused on a real iPhone.** The backup folder is Documents, behind the system's `/var` link, and
  `rejectLinkedPath` refuses links. The simulator does not show this.
- **Weaker writes.** On Apple systems a plain `fsync` leaves bytes in the drive's cache. The store itself
  and `flushDirectory` already ask for more. These do not:
  - the five side connections that write: the backup's snapshot and its clean-up, and three in `restore.dart`;
  - files flushed by Dart, which is reported to use plain `fsync` there. It matters where a new file then
    replaces an old one, such as the marker that says which store is current.
- **A silent fallback.** If `F_FULLFSYNC` stopped working, `flushDirectory` would use `fsync` and no test would say so.
- The Android side is small: `AndroidDocuments.kt` (321 lines) behind the `DocumentAccess` interface. Its Dart
  half checks every receipt again and has nothing that is specific to Android.

## Decisions

- **D1 Same contract, Swift behind it.** `IosDocuments.swift` answers the same channel, with the same three
  calls, receipts and error names as Android. The Dart class serves both and gets a neutral name.
  No new package.
- **D2 Opening** uses `UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)`: the system
  downloads a file from iCloud if needed and hands over a copy. That copy goes into a private folder,
  with a size limit and a checksum, before anything reads it. Swiping the dialog away counts as cancel.
- **D3 Saving** uses the export dialog, then reads the saved file back and compares it, as on Android. Apple's
  documentation, as far as found, does not say whether an app may read the file back. T2 tries that
  first. **If it may not**, saving asks for a folder instead and the app writes the file there itself, which
  allows the check. "Saved" never appears for a copy that was not checked. Result 2026-12-24: iOS 26.5 allows
  it, so the folder is not needed.
- **D4 The same private folders as on Android.** Backups and exports go to `document-backups` and
  `document-exports` in the app's support folder, no longer to Documents. On iOS that folder is resolved
  once, as at start. Links below it are still refused. One function gives all callers their folder.
- **D5 Full flush.** One helper gives a writing SQLite side connection the two Apple settings. Another fully
  flushes a file just before it replaces or becomes a named one. Both do nothing on Android and Linux.
  A test on the Mac asks for `F_FULLFSYNC` itself, without the fallback.
- **D6 Real taps in the check.** A small Xcode test project of its own in `app/integration_test/ios_files/`
  drives the installed app and the system dialogs from outside. The app's own project stays as it is
  and Android is not involved. Others report this working on the same Xcode 26.6 and iOS 26.5.

## Not in this plan

Sign-in and sync, the body figure, notifications, a real iPhone, signing, iPad. Opening a backup by tapping it
in Files, and a share sheet for exports. Removing `share_plus`, which no supported system uses after this:
it changes the Android build, so it is its own small change.

**To decide before the first real iPhone:** whether the phone's own iCloud backup includes Alkion's data. iOS
includes it unless told otherwise; Android is told not to. Including it helps someone who changes phones,
but could leave two phones with one installation identity.

## Acceptance

- **A1** On the simulator: a workout, a backup saved through the dialog, the app removed and installed again,
  the file chosen on the first screen, and the workout is in History.
- **A2** Cancelling either dialog changes nothing, shows no error, and the dialog can be opened again.
- **A3** A backup is reported as saved only after the saved file was read back and matched.
- **A4** A file over the limit, or one whose bytes do not match its receipt, is refused with the same error names
  as on Android, and the original is unchanged.
- **A5** With a support folder behind a system link, creating a backup works; with a link below it, it is refused.
- **A6** On Apple systems every SQLite connection that writes has both settings on, and `F_FULLFSYNC` is accepted for a
  file and for a folder.
- **A7** The path field no longer appears on iOS. The history export and the last-backup date work there.
- **A8** Android and Linux behave as before: `app-ci` is green, and nothing under `app/android` changes.

## Tasks

- [x] **T1 Folders and flush** (D4, D5; A5, A6). `lib/files/publication_directory.dart`,
  `lib/identity/directory_durability.dart`, the side connections in `lib/recovery/{backup,restore}.dart` and
  `lib/store/local_store.dart`, the places in `lib/` that rename a freshly written file, the four callers that
  pick a folder (`main.dart`, `stored_copies.dart`, `export_service.dart`, `legacy_profile_screen.dart`), their
  tests. Full-lane code. Checks here: `test/alkion/{files,identity,recovery,export,store}`, analyze. The Mac step in
  `ios.yml` also runs the backup, restore and move-aside tests.
- [x] **T2 The dialogs** (D1 to D3; A2 to A4, A7). `ios/Runner/IosDocuments.swift` and its registration, the project
  file, `lib/files/android_documents.dart` renamed with its users, `export_service.dart`, their tests. The first
  push only answers D3's question. Standard code. Checks here: `test/alkion/{files,export,recovery}`, analyze.
- [x] **T3 The check with real taps** (D6; A1, A2). The Xcode test project, `ios_simulator.py`, one `make` target,
  `ios.yml`. It reuses the workout the first check makes and the app the second one builds, so no app is
  built a third time. Pictures of both dialogs are kept. Standard code. Checks: the workflow.
- [x] **T4 Record.** Results in [acceptance](../alkion/acceptance.md); the iOS parts of development, backup, recovery,
  exports and `app/AGENTS.md`; the list of what is missing. Docs.

T1 comes first, because T2 uses its folders. T2's question needs a first version of T3's test project. One
review for each of T1, T2 and T3.

## Owner decision

- **O1 Pushes while it is being built.** Given 2026-12-24, as in the first iOS plan. iOS code can only be tried on GitHub, so approving
  this plan also covers pushes to this one public branch (a draft pull request), never forced, each after the
  outgoing-range check and only within the files named above. Merging needs its own approval.

## Risks

- **The dialogs belong to Apple**, so a new iOS version can break the taps without a fault in Alkion. The step has
  its own name and pictures, so such a failure can be told apart.
- **A longer check.** The simulator job took 16 minutes on 2026-12-24; this adds an estimated 5. GitHub's free
  Macs were short that day.
- **What a simulator cannot show:** the `/var` link (a test on the Mac stands in for it), a power cut, iCloud Drive and
  other storage apps. These wait for a real iPhone.

## Result

All four tasks done. T1, T2 and T3 reviewed without a blocking finding; their small findings
fixed where they mattered. Results:
[acceptance](../alkion/acceptance.md). The green run took 27 minutes, the two new steps about 6 of them.

Next: the owner's approval to merge, then sign-in with its secrets in the Keychain.
