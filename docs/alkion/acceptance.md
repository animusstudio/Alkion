---
app: alkion
stage: development
observed: 2026-11-11
---

# Alkion integrated acceptance

## A running workout outside the app, on the iOS simulator, 2026-12-28

[Plan](../plans/2026-12-28-iphone-ready-for-testing.md) T1 to T7, branch `feat/iphone-ready-20261228`
(baseline `1053675b`, code `1306528a`).

- `ios.yml` run 52214446678 (macOS 26 on Apple silicon, iPhone 17 with iOS 26.5, debug, unsigned): pass.
  Real taps through Apple's test tool; the pictures were looked at.
- The explanation comes before iOS' question.
- The rest counts down in the Dynamic Island, small and opened, and in the lock screen's list, with the next exercise.
  At its end both say "Rest finished", and so does the alert on the home screen: seen 2 s after the end in one run, 7 s in
  the other, slower one. How much of that is the test's own delay is not known.
- **+30s** moved the clock and the alert without opening the app. With the app's process ended it added 30 seconds
  once, and **Skip rest** took the rest and its alert away. A tap on the Live Activity then opened the workout, with the
  same rest.
- Finish removed the Live Activity, and no alert came afterwards.
- The screen stays on in an open workout, the data folder is marked as not part of the iPhone's backup, and the app
  reads the iPhone's Reduce Motion switch (seen in its widget tree; what then stands still is covered by the Dart tests).
- `app-ci` run 52214446644 on the same commit: `analyze` and the full suite pass. Nothing under `app/android` changed.
- The run before failed on the test program: it tapped the line right above the buttons, which iOS gives to **+30s**. Its picture
  also showed the opened Dynamic Island cutting off corners; fixed.
- Again with release 1.0.0 (`791f10ef`) taken in, at `71189b21`: `ios.yml` run 52270564046 and `app-ci` run 52270564048 pass, and the
  pictures look the same.
- That run also built the file for a real iPhone: unsigned, release mode, arm64, 104 MB, version 1.0.0 (38). The workout
  for the lock screen is inside, with the app's own version. It has not been installed anywhere.
- `ios.yml` run 52287747685 at `12c86775`, which changed documents only, failed: **Skip rest** opened the app. The test had
  ended the app in front, about 5 s after a change of the rest, and more than ten seconds later iOS still showed the old time, dim and
  under a spinner; until that is gone it takes no button. While the app lives, a change was drawn within about 2 s. The test now ends the
  app in the background, once the lock screen's list shows the change.
- `ios.yml` run 52298268133 at `f67ca401`: all nine parts of the workout passed in tries 3 and 4, yet both tries failed elsewhere. Try 3:
  the simulator gave no picture within 120 s; it now gets a second try. Try 4: after the tap in the sign-in window the app waited more than
  20 s and said "Couldn't reach the server". The cause is not known: this step had passed in the 14 runs before, the app's sign-in is the
  one of public main, and 12,000 such requests to the same server program on Linux were answered within 0.05 s. The program now writes down each call,
  so another case shows whether the request arrived.
- Known: of two taps right behind each other the second can count as the same one, as on Android.
- Not checked: that no alert comes with the workout on screen (Dart tests only); a real iPhone, so neither vibration, a locked phone, a Focus nor signing with a free account; a process
  ended by hand in the app switcher; iOS 15 to 26.4. The list for it: [iPhone check](iphone-check.md).

## The body figure on the iOS simulator, 2026-12-27

[Plan](../plans/2026-12-27-ios-body-figure.md) T1 to T3, branch `feat/ios-body-figure-20261227`
(baseline `48cfca1f`, code `cfa787cf`).

- `ios.yml` run 52161748127 (macOS 26 on Apple silicon, Xcode 26.6, iPhone 17 with iOS 26.5, debug): pass.
- The figure shows in Explore, Today and Progress. In Explore a tap on the chest, the core or the thighs
  selects that muscle and a drag turns the figure, also after the app was in the background. A logged set
  colours the chest on Today while the workout runs and in Progress after it. The pictures were looked at.
- The process of the figure's page was ended on purpose, once in front and once in the background: the
  figure loaded again by itself and answered a tap.
- A real finger, through Apple's test tool, selected the chest and turned the figure.
- The built app holds exactly the approved figure files.
- `app-ci` run 52161748169 on the same commit: `analyze` and the full suite pass. Nothing under `app/android`
  or `app/assets/character_body` changed, and Android's widgets around the figure are the same.
- The first run failed: the app asked the page for an answer before the page's modules had run, and showed
  "Artwork unavailable". It now waits for them.
- After that run, a page that iOS ends more than once while the figure is out of sight no longer counts as failed.
- Known: after such a reload the slow first turn on Today can play once more. If only the system's graphics
  process ends, the page reports an error, as on Android.
- Not checked: a real iPhone, so neither speed nor memory; iOS 15 to 26.4; a missing file on iOS.

## New exercise pictures and films: host, emulators and phone, 2026-12-26

[Plan](../plans/2026-12-26-exercise-films.md) T1 to T7, branch `feat/exercise-films-20261226`
(baseline `6a9ae598`, code `f3161124`, stills and films `ea3e1ac4`).

- The set fits the bundled catalog exactly: 453 stills and 453 films, checked against their table in
  the source tree and again inside the APK. The cut of all 453 list pictures was looked at; the person
  is whole in each.
- `analyze` and `format`: clean. Full suite with the set in the working copy (`0ae6f243`): 6,645 passed,
  5 skipped.
- Release APK at `b13e60c9`: 121.5 MB instead of 317.4 MB, with the same permissions.
- Android emulator with OpenGL ES, debug and release build: the film takes over from the still without a
  flash or a jump and repeats. It pauses on a tap, under a dialog, in the background and with the screen
  locked, and goes on. With battery saver or reduced motion it waits for a tap. Every player made was let
  go. "Show exercise" in a workout left a typed weight as it was. No error in the log.
- Phone, the same APK over the version before it: films play, no crash and no error of the app in the
  log. The owner looked at it and approved the set and its publication the same day.
- iOS simulator, `ios.yml` run 51963989795 at `5f518533` (macOS 26 on Apple silicon, Xcode 26.6, iPhone 17
  with iOS 26.5, debug): pass. The exercise page opened from a workout and its film played there, with the
  same colours and pattern as on Android. The pictures were looked at.
- `app-ci` run 51963989797 on the same commit: `analyze` and the full suite pass.
- Review found that a film stayed stopped on a phone locked twice in a row; fixed, with a test that fails
  without the fix.
- Not measured, on the owner's decision: how soon a film starts, lost pictures, and scrolling next to the
  version before (A9).
- Not checked: a phone whose films cannot go through the shader, a real iPhone, battery use. On iOS the app
  reads neither reduced motion nor Low Power Mode yet, so a film always starts there. No automated test
  covers the shader on a film, because it needs Impeller.

## Sign-in and sync on the iOS simulator, 2026-12-26

[Plan](../plans/2026-12-25-ios-sign-in-and-sync.md) T1 to T4, branch `feat/ios-sign-in-20261225`
(baseline `6a9ae598`, code `2c861725`).

- `ios.yml` run 51952699871 (macOS 26 on Apple silicon, Xcode 26.6, iPhone 17 with iOS 26.5, debug): pass.
- With real taps, synthetic data and stand-in servers on the Mac: sign in with name and password from
  Profile, the workout arrives at the server, the app closed and opened is still signed in and syncs again.
  Then a new installation: the system's sign-in window closed once without an error, opened again, its page
  used, and the workout is in History. The pictures were looked at.
- In the real Keychain: write, overwrite, read and delete; an entry of an earlier installation is gone after
  the first screen and one under another name is not; with a profile there, an entry stays; a sign-in is not
  found as one that may move to another phone.
- `app-ci` run 51952699883 on the same commit: `analyze` and the full suite pass. Nothing under
  `app/android` changed, and the secret-store options of Android and Linux are the same.
- On the host, with a stand-in for the system's window: an answer after the time limit or to another
  address is refused, and a Keychain that refuses ends in the "secure storage" message.
- Two runs failed on the taps, not the app: they missed the window's close button, and asked whether a tab
  was selected while the app was still loading.
- Known: the Keychain package overwrites by deleting and adding. An app killed between the two has to
  sign in again.
- Not checked: a real iPhone, a locked phone, the question about the local network, a phone set up from
  another one's backup. The cover in the app switcher was only reviewed; no check sees it.

## Files and backups on the iOS simulator, 2026-12-24

[Plan](../plans/2026-12-24-ios-files-and-backups.md) T1 to T4, branch `feat/ios-files-20261224`
(baseline `8fba349b`, code `f783c935`).

- `ios.yml` run 51687227212 (macOS 26 on Apple silicon, Xcode 26.6, iPhone 17 with iOS 26.5, debug): pass.
  On the Mac itself, the file, identity, store, backup, restore and move-aside tests: 145 passed,
  4 skipped as Linux-only. `F_FULLFSYNC` is accepted for a file and for a folder.
- On the simulator, with real taps and synthetic data: a workout, a backup saved through the system's
  dialog to "On My iPhone" and read back ("Copy saved and checked"), the app removed and installed
  again, that file chosen on the first screen, the workout in History. The save dialog was cancelled
  once and the open dialog swiped away once, both without an error. The six pictures were looked at.
- `app-ci` on the same commit: `analyze` and the full suite pass. Nothing under `app/android` changed.
- Tests seen to fail without the change: the folders behind a system link, the flush before a file gets
  its name, a read-back that is the app's own copy.
- The first run (51684929804) found a fault in the app: a check that the dialog had opened ran too early
  and reported a failure behind the open dialog. The check is gone.
- Not checked: a real iPhone with its `/var` link and a power cut, iCloud Drive and other storage apps,
  the history export with real taps (same dialog, host tests only), Android on a phone.

## The iOS simulator: first start, 2026-12-24

[Plan](../plans/2026-12-24-ios-first-start.md) T1 to T4, branch `feat/ios-first-start-20261224`
(baseline `ee2dcd77`, code `31564a03`). What is missing on iOS: [development](development.md#ios).

- `ios.yml` run 51669842871 (macOS 26 on Apple silicon, Xcode 26.6, iPhone 17 with iOS 26.5, debug): pass.
  On the Mac itself, the file, identity and store tests: 44 passed, 4 skipped as Linux-only.
- On the simulator, with synthetic data: first start, a bench press workout with one set, the workout
  in History, the runtime closed and opened again with the workout still there, the five tabs. No
  exception, no error state, no refused write. The six pictures were looked at; the body figure's
  fallback shows on Today.
- The plain app, freshly installed: running after 30 seconds, on its first screen, no exception logged.
- `app-ci` run 51669842878: `analyze` and the full suite pass.
- Android: `pubspec.yaml`, its lock and `app/android` equal the baseline. The Android branches of the
  file functions were compared by reading. No APK was built or tried on a phone.
- Review found that a first version with Flutter's `integration_test` package should break the Android
  release build; the package is gone.
- Two runs failed on the test program, not the app: it could not tell the simulator from an iPhone, and
  it counted accessibility, which Flutter turns on by itself on every simulator, as its own.
- Not checked: a real iPhone, a release build, speed, power loss. The `/var` link of a real iPhone is
  tested only through a stand-in link on Linux and the Mac.

## Four small features before launch: host and emulator checks, 2026-12-23

[Plan](../plans/2026-12-23-small-features.md) T1 to T4, branch `feat/small-features-20261223`
(baseline `51489ba8`, code `7b6a7a69`): the screen stays on during a workout, the history as a
spreadsheet, how long ago each muscle was trained, and the last year as a grid of days.

- `analyze` and `format`: clean. The l10n, boundary, shell, theme, settings, util, Progress, Profile,
  training preferences and export tests: 1,046 passed, 2 skipped.
- Review found that Progress kept calling yesterday "Today" when the app came back on another day;
  fixed, with a test that fails without the fix.
- Android 16 emulator, debug build, screen timeout 15 s: the screen went off on Today and stayed on
  for 28 s with a workout open; the window flag ended when the workout was minimized and came back
  when it was reopened. A recreated activity was checked by reading only.
- Not checked on a phone, nor the Android save picker with `text/csv`.

## Start after a large save: host checks, 2026-12-23

[Plan](../plans/2026-12-23-start-after-large-save.md), branch `fix/wal-start-refusal-20261223`
(baseline `51489ba8`, code `ad565b15`).

- The start check no longer refuses a log that SQLite cut to its size limit, one whose last frame is
  incomplete, or one that holds an unfinished save. Damage to a committed save still refuses, also
  when a lost disk block hides the frames behind it.
- `test/alkion/store/wal_leftovers_test.dart`: 17 passed, on logs written by SQLite. The tests for
  A1, A2, A5, A6 and A7 fail with the published check, the lost-block test with the first version.
- Reviewer's comparison over 9,378 copies of synthetic logs: the published check refused 3,551, the
  new one none, with no wrong read.
- `test/alkion/store` and `test/alkion/recovery`: passed. `alkion-store-recovery`: 36 cases PASS.
- Not checked on a phone.

## One new body figure in every build: host checks, 2026-12-23

[Plan](../plans/2026-12-23-body-figure-replacement.md) T1 to T4, branch
`feat/new-body-figure-20261223` (baseline `ecf0d0fe`).

- PASS on the host: `node app/tool/check_character_body.mjs`,
  `check_character_body_material.mjs`, `check_character_body_bridge.py`,
  `make -C app test-body-models verify-body-models`, `flutter analyze`, the 99 focused body
  tests, and a release-mode APK with the same file check on the finished APK.
- What was checked: the figure is drawn as exported in both themes and in the compact size (F1);
  every triangle reads its own group, both sides match, hands, feet and head stay neutral (F2);
  the files are 6.0 MB (F5); terms of all sources read at the source (F6).
- After the owner's first look on the phone (liked), wider arms and soft muscle borders (F8): points
  at one place hold the same shares of their groups, so no border has a step; at its
  best point every group keeps at least 90 % of its color (the small abductors; the others 99 %).
  Averaged over their area the abductors hold 68 %, so they look paler. The GPU and CPU paths
  differ by at most 18/255 at single pixels in 16 views.
- On a phone, 2026-12-23: installed twice and looked at by the owner, who picked this version.
- Limits: first picture time and frame times on the phone were not measured (T5).
  The BodyParts3D credit is on the [licenses page](#licenses-page-host-checks-2026-12-23).

## Licenses page: host checks, 2026-12-23

A small "Licenses" link at the foot of Profile opens a page with one row for each part of the
app: who made it and under which license. A row opens the full notice, which ships with the app
and needs no connection. The record is the pull request.

- PASS on the host: `flutter analyze`, `make -C app format`, and `licenses_page_test.dart`:
  every credit whole at 320 and 412 dp, text sizes 1 and 2, in English, German and Italian,
  and in Spanish at the tightest of these; every
  row opens its text; the bundled license copies equal the repository files; no word is lost
  when fixed line breaks are joined.
- "Software packages" lists the Dart and Flutter packages, "Android libraries" every
  Android library of the release app, checked against Gradle's own list on each release-mode
  build, and the Rust code inside the database library, which no check covers.
- Limits: looked at in rendered pictures only. Licenses are the ones each library states in its
  Maven entry; code borrowed inside a library was looked up only for Kotlin, DataStore and Tink.

## Day editor without cards: host checks, 2026-12-23

[Plan](../plans/2026-12-23-day-editor-lines.md) T1, branch `feat/day-editor-lines-20261223`, on the
supersets branch below; code at `4590a563`.

- PASS on the host at `4590a563`: `make -C app test` (6,325 passed, 4 skipped),
  `make -C app analyze`, `make -C app format`.
- PASS on the host at `baeeeef6`, with *Use my values* and the superset rules for it merged in:
  the whole suite in two shards (6,438 passed, 4 skipped), analyze and format.
- What was checked: no fill, outline or gap and exactly one hairline between neighbours in both
  themes (A1, A2, A6); artwork in one line and the values on one line at 412 dp in English (A3;
  the other languages can take two); dragging up and down with long and short rows, and no row
  above moving while an exercise is edited (A4); four languages at 320 and 412 dp, text 1.0 and
  2.0 (A5).
- On a phone, 2026-12-23: installed and looked at by the owner, nothing to change.
- Limits: the checks above are host only; TalkBack and the real drag shadow were not checked. At 320 dp and
  2.0 text the names of a superset are cut while it is dragged, as before.

## Use my values after a sync clash: host checks, 2026-12-23

[Plan](../plans/2026-12-23-use-my-values.md), branch `fix/use-my-values-20261223` (baseline
`26ee17ca`), code at `b32cbd3d`. It replaces Restore my version, which deleted rows that had only
arrived by sync.

- PASS on the host at `b32cbd3d`: the whole suite in two shards (6,059 passed, 4 skipped),
  `make -C app analyze`, `make -C app format`.
- What was checked, with two profiles and the reference server: only values a sync really
  replaced are listed and written back, for workouts, days, custom exercises, weigh-ins, goals and
  settings (A1 to A6); Keep ends the mark without a write or a send (A7); a change between the
  list and the tap, a running cycle, an interrupted write and a lost answer (A8, A9); a server that
  went back (A10); the sheet at 320 and 412 dp, text 1.0 and 2.0, in four languages (A11).
- Limits: host only; no phone, screen reader or server other than the reference one. The known
  limits are in the plan.

## Supersets and drop sets: host checks, 2026-12-23

[Specification](../specs/2026-12-22-supersets-and-drop-sets.md) and
[plan](../plans/2026-12-22-supersets-and-drop-sets.md) T1 to T6, branch
`feat/supersets-drop-sets-20261222` (baseline `390fd3f8`), code at `aa7a70db`. Commits and
reviews per task are in the plan's task state.

- PASS on the host at `aa7a70db`: `make -C app test` (6,281 passed, 4 skipped),
  `make -C app analyze`, `make -C app format`, `make -C app alkion-store-recovery` (36
  cases), `node docs/alkion/sync-protocol/validate.cjs` (76 examples, 20 schemas).
  With main at `26ee17ca` merged in, at `96f19218`: the four shards of the suite (6,292
  passed, 4 skipped), analyze and format PASS.
- What was checked: drops stay inside their set and count as one set, and lifted weight adds
  them or is unknown (A1 to A5); the order by round, one rest per round and the waiting
  round, with Undo, delete, join, leave and split (A6 to A10); how a drop opens, where it is
  offered, and that a workout without either behaves as before (A8, A11, A12); superset
  changes and reordering in the live workout and in the day editor (A13, A14, A16); no
  overflow at 320 dp and 2.0 text in English, German, Spanish and Italian (A15); History,
  the summary, the export and Resume (A17); two devices through the reference server, and
  the baseline's sync code keeping the new records aside whole (A18 to A20).
- On a phone, 2026-12-23: installed over the earlier version, opened without an error in the
  log, and looked at by the owner. Not yet used in a real workout.
- Limits: the checks above are host only; TalkBack was not tried, and the light theme was not
  checked. A build from before migration 11 refuses the newer store. Another
  device needs this version before the first superset or drop reaches it; until then it keeps
  that day or workout aside.

## A centred first page and sign-in, and a one-row Server group: host checks, 2026-12-22

[Plan](../plans/2026-12-22-sign-in-and-server-look.md) T1 and T2, branch
`feat/sign-in-look-20261222` (baseline `fc855e4d`), code at `d48f0b57`.

- PASS on the host at `d48f0b57`: `make -C app test` (5,944 passed, 4 skipped),
  `make -C app analyze`, `make -C app format`.
- What was checked: the logo, title and form are centred on the first page and every sign-in
  page, stay whole at 320 dp and 2.0 text in English, Italian, German and Spanish, and keep
  the form in reach with the keyboard open; the form does not move when the countdown or
  the progress row comes or goes; the first page's choices, the interrupted restore and the
  sign-in steps behave as before (A1 to A4). Profile's Server group is its label line and one
  row; the line shows each sync state, the refresh starts one sync at a time, its icon rests
  in a hidden tab, and Send everything again is only in the sheet of a record missing on the
  server (A5 to A7).
- The check for split words missed splits in display text. Corrected, it also found the
  shared dialog title, Plan's editor header and the Workload title; all are fixed.
- With main merged in (`212d429e`): `make -C app test` (5,973 passed, 4 skipped), analyze and
  format PASS. The owner used that release-mode build on their phone and accepted it.
- Limits: the first page shows only on a new install, so it was not seen on the phone, and
  the username and code pages were not recorded as checked there. No password manager or
  screen reader was tried.

## Common exercises, shorter names and saved data across bundles: host checks, 2026-12-22

Plans: [common exercises and shorter names](../plans/2026-12-22-catalog-basics-names.md) and
[saved data across catalog bundles](../plans/2026-12-22-saved-data-across-catalogs.md), branch
`feat/catalog-basics-names-final-20261222` (baseline `e2a9e113`). Contract and counts:
[exercise catalog](exercise-catalog.md).

- The bundle now holds 453 variants in 131 families, 21 variants more, pinned to the export digest
  `9055c07639a9f488355afa3c1fe100f9765abbacc9fbdd730c9ebc299f4fe61d` and manifest SHA-256
  `65d98d9922fd2a98541503bb3318e2be1e0f5aa15e5b3f21289048363fed11ea`. The owner approved the
  pair on 2026-12-22; it ships with the merge of the branch.
- PASS on the host at `c25e3f8e`: `make -C app test` (5,891 passed, 3 skipped),
  `make -C app analyze`, `make -C app format`, `make -C app test-catalog-import` and
  `make -C app verify-catalog-bundle`. Later commits change the search leads, tests and docs.
- PASS: the bundle pair check from the bundle before to this one, over a synthetic history of
  four years (835 workouts, 16,700 sets): all 432 earlier exercises continue, with their last
  values, best loads, progress lines, favourites and recents, and no earlier row changes.
- PASS: two phones with different bundles, through the in-process reference server that merges.
- UNRUN: APK size, load time, any check on a device, and two phones with a server that keeps
  whatever arrives last.

## Clear live exercises, a new ruler, a flat Today hero and the waves: host checks, 2026-12-22

[Plan](../plans/2026-12-22-live-today-waves.md) T1 to T4, branch
`feat/live-today-waves-20261222` (baseline `a8ee89a4`), code at `73a3246c`. Commits and
reviews per task are in the plan's task state.

- PASS on the host at `73a3246c`, the final code with main merged in: `make -C app test`
  (5,911 passed, 3 skipped), `make -C app analyze`, `make -C app format`. Before the owner's
  last changes, at `be44306f`: 5,904 passed, 3 skipped.
- What was checked: live exercises are told apart by a hairline of at least 1.7:1 with no
  fill, and the header is see-through with nothing scrolling behind it (A1 to A3); Today
  shows no card, "Est. time" or "Last", and up to four muscles as dot bars (A4, A5); no
  overflow at 320 dp and 2.0 text in English, Italian, German and Spanish (A6); one
  background on every screen of A7; the default accent, normal and dim text keep 4.5:1 over
  the brightest dot, and reduced motion holds the waves still (A8); the ruler's labels change
  without a jump, its marks are real values, the unit shows once, and the change since last
  time is shown for working sets only (A10, A11).
- On the owner's phone, release-mode builds before and after: no tab change draws fewer
  frames (A9); figures, method and gaps are in the plan's phone record. The waves cost about
  16 % of one low-clocked core at rest on Today.
- Limits: battery drain, battery saver, the light theme on a device, the live list against
  the build before, and the recovery of a lost image on resume are not checked.

## Live workout fixes from the first real workout: host checks, 2026-12-21

[Plan](../plans/2026-12-18-live-workout-usability.md) T1 to T3, branch
`feat/live-workout-usability-20261218` (baseline `a7cf9cb8`), code at `1aa1b6c4`
(`42ea1a51` only corrects a test comment). Contract: the
[live set focus design](../superpowers/specs/2026-09-24-live-set-focus-design.md), addendum of
2026-12-21. Commits and checks per task are in the plan's task state.

- PASS on the host at `1aa1b6c4`: `make -C app test TEST=--concurrency=2` (5,939 passed,
  6 skipped), `make -C app test TEST='test/session test/layout test/theme test/l10n'`
  (1,274 passed), `make -C app test TEST='test/shell test/alkion test/widgets
  test/catalog_ui test/data'` (2,575 passed, 1 skipped), `make -C app analyze`,
  `make -C app format`.
- What was checked: a set with no plan or history value opens seeded (the plan's low rep
  end or 8, a load of 0 in the displayed unit, required measurements only) and logs
  without the "required" notice; a log carries its valid values to the untouched pending
  sets of its kind and to sets added later, while plan, history and touched values stay;
  prefills from the plan or history are unchanged; a draft from `a7cf9cb8` resumes with
  its values, order and open exercises unchanged (A1 to A3, A17). The header shows the
  artwork or the neutral tile, the count or the all-done check; the exercise menu has the
  five rows in order; any exercise closes and stays closed after a resume (A6, A7, A9).
  Pending rows show their values dimmed and read them with "not done"; the first-time
  line; the open set is flat with the accent rail, closes on its title row and folds on
  `Fold`; Delete set and Mark as not done at its foot confirm and undo as the menu rows
  did; the bar names the values only when they are not on screen and logs exactly them;
  the rest row names the same set and values; no overflow at 320 dp and 2.0 text in
  English, Italian, German and Spanish (A4, A5, A8, A10 to A15).
- Limits: host only; nothing was checked on a device, and host PASS is not device
  qualification. The rail's 3:1 contrast is a token check, not a measured render.
  Known limits are listed in `app/AGENTS.md` (live workout known limits).

## Today, Plan volume and the workout summary in the shared look: host checks, 2026-12-17

[Plan](../plans/2026-12-17-today-ui.md) T1, T2, T4 and T5, branch `feat/today-ui-20261217`
(baseline `2287537e`), code at `25a7c4a4`; the live workout (T6) merged at `2f4d3a10`.

- PASS on the host at `25a7c4a4`: `make -C app test TEST=--concurrency=2` (5,812 passed, 6 skipped),
  `make -C app test TEST='test/ui test/layout test/widgets
  test/session/weekly_volume_live_test.dart'` (1,864 passed, 3 skipped),
  `make -C app test TEST='test/session test/data'` (1,159 passed), `make -C app analyze`,
  `make -C app format`.
- What was checked: Today holds no box but the two heroes and its weekly volume is flat dot
  bars with the same groups, values, targets and live segments, its loading, empty, partial
  and failed states kept (`ui/today_shared_look_test.dart`, `widgets/volume_bars_test.dart`,
  `session/weekly_volume_live_test.dart`); the bars stay within the dot chart's draw calls,
  two at rest and three live (`widgets/volume_bars_test.dart`); the stat row is the shared
  band with the same figures (`ui/today_stat_tiles_test.dart`); two PR sets on one exercise
  and machine in one workout count one PR on Today, History and Progress, two machines two
  (`data/one_pr_rule_test.dart`); a volume row reads group, value and target and each band
  cell label and value; nothing on Today, Plan's volume block or the summary overflows at
  320 dp and 2.0 text in English, Italian, German and Spanish, and Today's tap targets are
  at least 48 dp (`ui/today_shared_look_test.dart`, `widgets/today_layout_test.dart`,
  `ui/split_volume_card_test.dart`, `session/session_summary_layout_test.dart`); Plan's
  volume block has no card and the day view's list draws no bars; the summary shows its
  figures in the band with the PR accent.
- T6, host only, at `58176aca` (`make -C app test TEST=--concurrency=2`: 5,814 passed,
  6 skipped): the live workout's exercises are flat sections closed by a hairline, the live
  set is the one box among them and Add exercise is a flat row of at least 48 dp
  (`session/live_flat_sections_test.dart`), with no overflow at 320 dp and 2.0 text
  (`layout/live_layout_test.dart`); no device claim.
- T7 (D11, U12; owner, 2026-12-18), host only, at `1417b12f` (`make -C app test
  TEST=--concurrency=2`: 5,816 passed, 6 skipped; `1debd2b1` only drops an unused test
  import): Today has no recent PR list. With PRs stored, no Recent PRs
  label, row or placeholder shows in English, Italian, German or Spanish, and the weekly
  volume follows the stat band at the 24 dp section spacing, while the PR cell keeps this
  week's count and the latest PR's "last <date>" line (`ui/today_no_recent_prs_test.dart`,
  which fails in all four languages with the section put back); the line's day now comes
  from its own one-row read (`StatsRepository.watchLatestPrDate`).
- Limits: host only, no device check; the owner looks at it on the phone. Host renders show
  no body figure (a native view). Which PR sets qualify did not change: Today's week still
  runs from the local Monday with no end, where Progress buckets ISO weeks, so a workout
  dated in the future counts on Today only. Before this change the counts differed only for
  planted or older data, since the writer marks one PR set per exercise and machine per
  workout.

## Catalog send follow-ups: host checks, 2026-12-17

[Plan](../plans/2026-12-17-catalog-send-follow-ups.md), branch
`chore/catalog-send-follow-ups-20261217` (baseline `1b299c55`), code at `d87fdf06`.
Contracts: [storage](storage.md#legacy-profile-gate), [backup](backup.md#version-floor),
[catalog workout send](animus-workout-upload.md#rejections). Commits, review verdicts and
mutation checks per task are in the plan's task state.

- PASS on the host at `d87fdf06`: `make -C app test TEST=--concurrency=2` (5,781 passed,
  6 skipped), `make -C app test TEST='test/alkion test/layout test/l10n'` (1,271 passed),
  `make -C app test TEST='test/animus test/ui/animus_workout_send_test.dart'` (676 passed,
  3 skipped: the opt-in live checks), `make -C app analyze`, `make -C app format`,
  `python3 -m unittest discover -s tests -p 'test_*.py'` (51 passed),
  `make -C app alkion-store-recovery` (36 cases). One review per task.
- What was checked: tests run on the current schema with the write refusal active, and
  the fixture store refuses a row without catalog data unless a test opts out by name
  (F1, F2, F5); the live workout, resume, History, the day view and Today refuse a block
  or set without a selection before anything is stored, and the unused builders are gone
  (F3, F4); in-app restore refuses a backup the open-time legacy gate would refuse,
  through Profile restore, first-use restore and the legacy profile screen, with the
  support root unchanged byte for byte, and the host verifier reports that refusal
  (F6 to F8); the 401, 409 and 403 messages follow the stored status, also for a reply
  met on another workout's definition write (F9); the captured null start finish (case
  57) and its replay (58) are replayed and the app's own bytes equal case 57 (F10).
- Limits: no live check against an Animus server and no device check; host PASS is not
  device qualification. A definition the server does not have answers the same 403 as
  another data space, so it reads "Wrong Animus account" until the server gives a
  distinct reason. Details shows no server reason for a 409. The tap-target and 320 dp
  layout checks of the History catalog editor and the 5 lb ruler step of a catalog load
  lost their tests with the native History sheet and have no catalog twin. Seen and not
  changed: a set added in History to an exercise that is not last in the workout reads
  back as a second block of that exercise; owed History writes live in memory only.

## Catalog workout send: host checks, 2026-12-17

[Plan](../plans/2026-11-23-catalog-workout-send.md), branch `feat/catalog-workout-send-20261216`
(baseline `7b628076`), code at `556b598f`. Contract: [catalog workout send](animus-workout-upload.md);
Profile front: [connection](animus-connection.md#profile-controls). Commits and review
verdicts per task are in the plan's task state.

- PASS on the host at `556b598f`: `make -C app test TEST=--concurrency=2` (5,852 passed, 6 skipped),
  `make -C app test TEST=test/animus` (644 passed, 3 skipped: the opt-in live checks),
  `make -C app analyze`, `make -C app format`, `python3 -m unittest discover -s tests -p
  'test_*.py'` (51 passed); at `5877d9e0` `make -C app test TEST='test/data test/alkion
  test/session'` (2,234 passed). One review per task with the fixes re-checked; the final
  review PASS with minors, the minors closed.
- Where each criterion is proved (test paths under `app/test/`). Captured evidence is a
  reply the disposable server gave, replayed by the fake server; constructed evidence was
  built for the test and no server gave it:

| Criterion | Evidence |
| --- | --- |
| C1 send and read-back | `animus/workout_send_test.dart` (C1 tests: definitions then the pinned finish, optional metrics absent, missing and empty and a zero load, custom exercises edited and pinned); `animus/workout_translation_test.dart` (every captured request's canonical size, hash and budget; decimal text, units, warm-ups, RIR null versus 0; normalised form compared by canonical JSON). Captured: the discovery reply 00, the definition replies 01 to 03, the finish replies 05 and 30 and the read 06. Constructed: the app's start-less form of each captured finish request |
| C2 refusals | `workout_send_test.dart` (C2: discovery without the capability or v2 versions, `unknown_catalog_revision` and `catalog_pin_mismatch` retried with the same bytes after the update, `measurement_mismatch` and `definition_not_v2` kept and not sent again, the deleted (35) and missing (36) definition refusals kept and retried with the same bytes, 413, over budget with nothing sent). Captured: the finish refusals 17, 21, 34, 35, 36, 43 and 52 (17 and 21 answer constructed requests). Constructed: the discovery replies 00a and 00b, the definition refusals built from finish refusals, the local oversize |
| C3 retry and replay | `workout_send_test.dart` (C3: lost acknowledgement, double tap, restart and replay with the same bytes and ids; a failed read-back keeps Sent; a frozen finish retried as frozen; dependency denial then retry; the read-back minutes of elapsed seconds that are not whole minutes); the 13 formerly skipped reopen tests run on catalog workouts. Captured: the replays 09, 14 and 48 and their reads. Constructed: the lost replies of the fake server, the changed records, the elapsed seconds of the minute rounding |
| C4 wrong account | `workout_send_test.dart` (C4: a data space the account does not hold; another account cannot retarget an attempt; a revoked write grant). Captured: the data space refusal 50. Constructed: the revoked grant, the other account |
| C5 native send removed | `workout_send_test.dart` (C5: a native selection or attempt is never sent or retried; a profile holding the native attachment of the same account stays local, of another account shows the wrong account); the native send code, fixtures and checker are deleted; persisted native names kept on purpose are listed in the [contract](animus-workout-upload.md#what-stays-local). Constructed: every native attachment and attempt state |
| C6 Profile and recovery | `animus/profile_test.dart`, `ui/profile_lines_test.dart`, `ui/animus_workout_send_test.dart` (recovery review under Details only after a failed or uncertain send); `animus/recovery_review_test.dart`, `animus/remote_recovery_repository_test.dart`, `animus/paired_recovery_integration_test.dart` (its opt-in live case skips); no skipped send test. Constructed: the native attachment and attempt states the recovery tests hold; no action was captured under enforced recovery |
| C7 wording | `ui/animus_workout_send_test.dart` (one mapping to the front messages, no raw error on the front, Try again only where the button can be pressed across every send state, four locales at the layout sizes), `animus/profile_test.dart` (four locales), `l10n/`. Constructed: every send state the panels show |
| C8 synthetic fixtures | `tests/test_animus_catalog_workout_upload_fixtures.py` over `app/test/fixtures/animus_catalog_workout_upload/` (84 cases). Captured, but for the cases the manifest marks constructed |
| C9 cases | `workout_translation_test.dart` (a warm-up with RIR and a warm-up after working sets, a custom exercise from its store); `workout_send_test.dart` (`definition_not_v2`); `remote_recovery_repository_test.dart` (binding round-trip with the catalog translation). Captured: the refusal 34. Constructed: the translation inputs |
| C10 two digests | `workout_translation_test.dart` and `workout_send_test.dart` (two setups of one exercise on two digests share one definition and read back; the first finish replays unchanged after the binding upgrade). Captured: 11 to 15 |
| Writer refusals (T2b) | `data/catalog_bytes_refusal_test.dart` (refusal, normal use, schema boundary), `ui/history_write_permanent_test.dart`; see [storage](storage.md#legacy-profile-gate) |

- Limits: no live check against an Animus server (fixtures and constructed cases only);
  no deployment; no device qualification. Host PASS is not device qualification; the
  phone check is a separate owner step after both repositories merge. No capture holds
  the app's finish form, a null start with nonzero elapsed seconds: whether the server
  takes it and records it as the same workout is the first thing to check in any live
  check.

## Frame cost on the tab screens: host checks and phone record, 2026-12-16

[Plan](../plans/2026-12-15-frame-cost.md), branch `perf/frame-cost-20261215`, code at `d8f91aa8`.

- PASS on the host at `d8f91aa8`: `make -C app test` (5,675 passed, 19 skipped),
  `make -C app analyze`, `make -C app format`. One review per task, the last fix re-checked.
  The rebuild and store call budgets of the fast navigation plan hold unchanged.
- Cause, from a phone probe with run-time switches (three runs per case): the display rests
  at 60 Hz between taps and did not rise for a tap, because the app stated no frame rate;
  on Today and Plan the body's update message during the change cost further frames.
- Phone record: Android 17 phone, the synthetic year, local release builds with the timing
  flag, the build of `8e751e1a` against the build before these changes, three runs each
  from a cold start, taps 1.2 s apart, the display mode logged with every run. Frames shown
  in the 120 ms of a change, median: to Progress 15 (was 9), to Profile 14 (was 12), to
  History on its first visit 11 (was 7), to Today 9 (was 6), to Plan 10 (was 5), the
  Overview section 14 (was 9), the Muscles section 8 (was 5). The usual gap between frames
  is 8.3 ms on every repeat change. The surface states 120 Hz from the tap and nothing at
  rest. No crash, ANR or error screen.
- The look is unchanged: the ambient canvas and the dot charts are equal byte for byte on
  the host renderers; on the phone Progress at rest is equal pixel for pixel and History
  differs in eight pixels on one icon's edge by at most 3 of 255.
- Known: the plan's A3 (every frame of a change within 8.3 ms) is not met on Today and
  Plan, which show 9 and 10 of 14 frames because of the body's native view; the
  first visit to a tab or section after launch is slower (Profile builds for 44 ms); the
  other way of composing native views ends the app inside the system WebView on this phone
  and is not used. The body's update on the tab being entered arrives when the change ends.
- Not checked on a device: the three-second cap on long-running motion (host tests only),
  a pushed page and the workout route, a 60 Hz or 90 Hz display, the frame rate after the
  app returns from the background.

## Motion: host checks and owner comparison, 2026-12-15

[Plan](../plans/2026-12-14-motion.md), branch `feat/motion-20261214`, code at `30471cf2`.

- PASS on the host at `e8449d1f`: `make -C app test` (5,621 passed, 19 skipped),
  `make -C app analyze`, `make -C app format`; at `30471cf2` the settle tests and analyze.
  One review per task (T1 to T8) with the fixes re-checked. Rebuild budgets of the fast
  navigation plan hold unchanged.
- Owner comparison on the Android 17 phone, private build of `a54c02bb` with three
  switches: sections open on the spring, the loading reveal steps once per tick, tab
  changes settle. The other variants are removed.
- Known, from the same comparison: the settle on a tab change does not look smooth. The
  phone shows 7 to 9 frames in its 120 ms, most over 8.3 ms on the raster side. The cost
  is in drawing the tab screens, not in the settle, and has its own plan.
- Not checked on a device after the removal commit (it changes no chosen behaviour); the
  body figure's native surface under the settle transform; the open items in the plan's
  notes.

## Startup and draft saving: host checks and phone record, 2026-12-15

[Plan](../plans/2026-12-14-startup-draft-saving.md) and
[specification](../specs/2026-12-14-startup-draft-saving.md), branch
`perf/startup-draft-saving-20261214`, code at `7d47975f`. Host checks (Linux, synthetic stores and
the bundled catalog) and a phone record of the cold start and the ruler drag.

- Phone record: Android 17 phone at 120 Hz, the synthetic year, local release builds with
  the timing flag, four cold starts each. The open of the runtime takes a median of 842 ms
  (797 to 887), was 2,295; the store check 208 ms, was 1,043; the first frame since `main`
  931 ms, was 2,391; the launch time reported by Android 451 ms, was 1,282. The catalog
  load takes 817 ms on its own and is what the open now waits for. The store opened
  through the copy and both checkpoints on every launch. A 3 s ruler drag has a worst
  build of 4.9 ms, the same as before this change (three scripted runs each); the fewer
  draft saves do not show in frame times. No crash, ANR or error screen.

- PASS: `make -C app test` (5,415 passed, 19 skipped), `make -C app alkion-store-recovery`,
  `make -C app analyze`, `make -C app format`. One review per task and a final review of the
  whole range; the specification's A1 to A18 each have a test that matches their words.
- Store open (A1 to A8): the synthetic year (27 MB) opens in 92 to 134 ms, median 109 (was
  621 to 684); a 61 MB synthetic store in a median of 106 ms (was 1,266). A byte, length,
  file type or presence change of the main file, WAL or SHM at either checkpoint, and a
  changed, missing or unreadable capture, all refuse with the store bytes untouched and no
  inspection copy left. Comparing a 500 MiB store does not allocate its size.
- Catalog (A9 to A12): each file is hashed and decoded once per load; the load takes a
  median of 292 ms (was 352 to 376); 50 accepted catalogs and 488 refusals equal the record
  taken on the unchanged loader. The load starts at process start and the first open waits
  for it; a relaunch, Try again and a restore load afresh.
- Draft saving (A13 to A18): a ten second drag of 100 ruler ticks makes 10 draft saves and
  no notification post (was 100 and 100); every listed immediate event is written at once; a
  logged set is unchanged (3 saves, 1 post); a failed timed save is reported, stays owed
  and is retried.
- Known and accepted: an end of the process during a drag can lose up to about one second
  of edits on a set that is not logged, plus one write; typed values, removing an optional
  metric and the effort chip on such a set share that window. WAL validation still reads
  the captured WAL whole. A full or trimmed temporary directory refuses the open and
  leaves the store untouched.
- Not checked on the host: where Android puts the temporary directory and whether the
  system trims it during an open; a killed process (the tests close and reopen the store).
- Not checked on the phone: the number of draft saves during a drag (counted on the host
  only); a trimmed or full temporary directory; an end of the process during a drag.

## Fast navigation: host checks and phone record, 2026-12-15

[Plan](../plans/2026-12-14-fast-navigation.md), branch `perf/fast-navigation-20261214` @
`3cae0ec1`.

- PASS on the host: `make -C app test` (5,109 passed, 19 skipped), `make -C app analyze`,
  `make -C app format`. One review per task. Rebuild and store call budgets are asserted
  by host tests (plan A2 to A8).
- Phone record (plan A11): Android 17 phone at 120 Hz, the synthetic year, local release
  builds with the timing flag at `5af254ac` (before) and `863f284f` (after). Worst build,
  median of three scripted runs: workout start 165.0 ms before, 52.1 after; ruler drag
  36.1 ms before, 4.9 after; set log 47.7 ms before, 16.9 after. One pass: History 34.0 ms
  before, 17.8 after; Progress sections 114.7 ms before, 51.0 after. No crash, ANR or
  error screen.
- Unchanged by this plan: cold start (open total about 2.3 s on both builds) and raster
  times, which miss the 8.3 ms of a 120 Hz frame on the tab screens (9 to 20 ms). The
  50 ms build on a tab change is the first visit to Profile after a launch.
- Limits: one pass for the steps outside the live workout; the phone ran some live
  workout runs at 60 Hz and the mode was not logged per run, so frame counts are not
  compared.

## History and Progress UI — 2026-12-15

[Plan](../plans/2026-12-11-history-progress-ui.md), branch `feat/history-progress-ui-20261211`,
code at `457c58b5`.

- PASS on the host at `457c58b5`: `make -C app analyze`, `make -C app format`,
  `make -C app test` (5,027 passed, 19 skipped). One review per task (T1 to T8) with the fixes
  re-checked.
- PASS, owner device check on the Android 17 phone, private dev APKs over the synthetic year:
  History, Progress, press feedback and the shared band at `36505556` on 2026-12-14; Profile at
  `e049b4bb` on 2026-12-15.
- Limits: the plan's UI consistency review lists what is left (rows on plain gesture detectors
  have no pressed state; Progress is tight at 320 dp with the largest text; Today counts PR
  sets where History and Progress count one per exercise and machine per workout).

## Wave 3 complete APK device check — 2026-12-11

One owner-authorized phone check replaced the per-plan device checks of the store follow-ups,
storage footprint, startup muscle resolution, catalog History volume and public catalog plans.
Build `feat/cleanup-wave3a-20261206` @ `1f698e73`, local release test APK, Android 17 phone,
fresh install, the synthetic public-catalog mock year restored. Driven over adb; timings from
screen recordings.

- PASS (20 of 22): first use with no Dev gate; restore of the 3.4 MB year in about 10 s with
  no ANR; three cold launches with a 2.4–2.7 s loading screen (was 3.6–7.5 s) and no visible
  freeze (longest still 107–148 ms on Today's first frame, the rest of the reveal ≤ 101 ms);
  weekly muscle volume and the rounded core and glute zones; Plan, History and Progress open
  with stills of 18–74 ms; public catalog search, Explore, images and details; catalog
  workouts counted in History volume (a new workout's summary equals Σ load × reps of its
  working sets, warm-up excluded, and the 4-week tile moved by the same amount); PRs, top
  sets, a barbell load chart and the 44-session EZ-bar curl chart; the PR row gone from the
  exercise editor; rest notification shown while backgrounded and updated in place by the
  in-app actions; a 3.4 MB backup saved and verified (container v3, schema 9); relaunch keeps
  the profile and the new workout. No ANR or crash.
- FAIL (pre-existing, unchanged since `main`): cancelling the backup save picker still
  updates "Last backup created", because the app's internal copy is kept.
- UNRUN: +30s and Skip rest from the notification shade (the shade could not be driven
  without capturing other apps' notifications).
- Observed outside the checklist, none introduced by wave 3: a deleted custom exercise stays
  listed in the exercise library; contradictory Muscles coverage text; a mislabelled
  Equipment heading and empty load/repetition labels on the exercise detail sheet;
  duplicated equipment in some picker accessibility labels; a 12-week change shown for an
  exercise with no recent sessions; the rest notification keeps its countdown after a
  backgrounded rest ends. These go to a follow-up plan.

## Public catalog bundle — 2026-12-06

Implements part B of the [public catalog bundle plan](../plans/2026-11-23-public-catalog-bundle.md)
on branch `feat/public-catalog-bundle-20261206`: wave 3 integration, not yet
published and not on `main`. Contract and counts: [exercise catalog](exercise-catalog.md);
licence: [licensing](licensing.md#exercise-catalog-data).

- The approved public catalog is shipped in every build on this branch: 13 files in
  `app/assets/catalog/` (432 variants in 129 families, with their search terms,
  browse groups and muscle profiles), pinned to the export digest
  `a8d847744b53799167da880939018c4f2ad2df300b54b536b540059c19f33e28` and manifest SHA-256
  `074a1e5117b03b12c34de834c543552e33f3e2e85cf62bd5a9a558e8df5479ed`. Every launch loads
  it and verifies it against that pair; a refused bundle shows the catalog-unavailable state
  and local startup continues.
- The private Dev gate, its environment flags, the staged catalog folder and the staging
  and Dev build routes are gone; the catalog is no longer limited to private use. Data licence CC BY-SA 4.0 to the extent rights exist, attribution
  psychonaut0, separate from the software and the artwork. The bundle's data is labelled
  unreviewed editorial content in its `PROVENANCE.md`.
- APK size (A7, release route, no private body assets, measured at `c0019051`; later
  commits change only a few Dart lines): 314002983 to 314670788 bytes,
  growth 667805 bytes. The 13 catalog entries are 600161 bytes compressed (4349800 raw);
  `libapp.so` grows 65536 bytes (about 64 KiB: the reader code and the embedded schemas it
  now reaches); the rest is ZIP headers and the asset manifest.
- Load time (host, Dart AOT, median of 15): verifying the bundle takes 304 ms, off the UI
  isolate; building the search index takes 31 ms per locale. Four data files are decoded
  twice (about 45 ms); not optimised.
- Synthetic year: the mock-year generator builds from the bundled catalog and writes version 3
  muscle pins that resolve against it after a restore (182 workouts, backup 3.4 MB).
- Earlier sections below name the removed Dev routes as they stood on their dates.
- UNRUN: the owner phone check of a complete APK before publication.

## Store follow-ups — 2026-12-05

Implements the [store follow-ups plan](../plans/2026-12-05-store-follow-ups.md) against its
[specification](../specs/2026-12-05-store-follow-ups.md) on branch
`fix/store-followups-20261205`; not yet integrated into `main`. The F, E and L criteria are
the specification's acceptance list. Review verdicts and host checks are in the plan's task
state.

- Covered by real-SQLite launch and unit tests:
  - Kept-generation adoption ends the `stale_local_state` launch loop after an abandoned
    post-fence restore (F1–F9). See [recovery](recovery.md#kept-generation-adoption-2026-12-05).
  - The inert exercise fields, `watchPrTopSets` and the empty Personal record row are
    deleted; migrated column values stay byte-exact (E1–E6).
  - Catalog slots with out-of-range set counts are refused at start, with nothing written
    (L1).
- Not covered: the writer refusals and the 13 skipped send tests stay with the catalog
  workout send plan.
- UNRUN: the device check with a synthetic profile, an abandoned restore and a draft (plan
  owner gate 3).

## Storage footprint (schema 9) — 2026-12-05

Implements the [storage footprint plan](../plans/2026-12-05-storage-footprint.md)
against its [specification](../specs/2026-12-05-storage-footprint.md) on
branch `feat/storage-footprint-20261205` (base `09e4c727`); not integrated
into `main`. Contracts: [storage](storage.md#compact-catalog-set-evidence-schema-9)
and [backup](backup.md). Status of S1–S11 at `1414c3cf`; test counts and
commands are in the plan's task state.

| Criterion | Status | Evidence |
| --- | --- | --- |
| S1 footprint | Met without the D5 share (target revised by the owner); re-measured after A-T1b | Below |
| S2 read equivalence | Met | `test/data/storage_equivalence_test.dart` S2 group, against the frozen schema-8 fixture in `test/fixtures/storage_schema8/` (T2, review PASS) |
| S3 mixed profiles | Met | Same file, S3 group: restored v1 rows keep their bytes, an edit writes every set as v2, a dropped set's tombstone keeps its own form (`67975987`), PR count in a mixed session (`f73611d4`) |
| S4 integrity | Met | `test/data/catalog_set_v2_write_test.dart` S4 group |
| S5 atomic replay | Met | Same file, S5 group |
| S6 shared muscle parts | **Waits on A-T1b** | Plan task T3, after [public catalog bundle](../plans/2026-11-23-public-catalog-bundle.md) A-T1b |
| S7 no set-evidence byte arrays | Met | Same file, S7 tests, including the finish recovery snapshot (`9f7396ab`); the regenerated year below holds no number array in its 182 finish inputs or 4,032 `workoutSet` payloads, and all 4,032 recovery sets are v2 |
| S8 backup v3 | Met at `701cdeef` | `test/alkion/recovery/backup_container_v3_test.dart`; the accepted residual (crafted padding before the member) is in [backup](backup.md#receiving-verification), the open ratio cap (T4 review F3) in the plan |
| S9a older verifier | Met | The host verifier in a worktree at `09e4c727`, given the regenerated version 3 backup, failed with `backup_version_unsupported` |
| S9b, S9c older registry | Met | `test/alkion/recovery/older_build_refusal_test.dart` (registry cut at schema 8): `backup_newer_schema` in containers 2 and 3, `newer_schema_preserved` on open, nothing staged or changed |
| S10 isolation | Met | `catalog_set_v2_write_test.dart` S10 group |
| S11 send unchanged | Met | `app/lib/animus/`, `workout_send_test.dart` and `app/test/fixtures/animus_workout_upload/` unchanged since `09e4c727`; they pass in the full suite and `tests/test_animus_workout_upload_fixtures.py` (that native fixture folder and checker were removed on 2026-12-16 by the [catalog workout send](#catalog-workout-send-host-checks-2026-12-17)) |

**S1 measurement.** The synthetic year (182 workouts, 4,032 sets, 57 catalog
exercises), regenerated at `1414c3cf` against the staged private catalog by
`tool/mock_training_dataset_test.dart`. Each finish now carries the recovery
snapshot a live finish builds (`891eb276`). MB are 10^6 bytes.

| | Snapshot | Backup (v3) |
| --- | ---: | ---: |
| Baseline `09e4c727` | about 93 MB | about 93 MB |
| T2 `e4595625` (constant recovery marker) | 53.9 MB | 9.9 MB |
| This build | 58,863,616 B (58.9 MB) | 10,524,707 B (10.5 MB) |
| D5 share: muscle pins 17,118,148 B and `catalogDefinitionCreate` inputs 17,271,026 B | 34,389,174 B | |
| This build without the D5 share | 24.5 MB by subtraction; 23.9 MB in a vacuumed scratch copy with those bytes emptied | about 2.8 MB (that copy gzipped) |
| Year with realistic resistance, 2026-12-06 (`9785a1f3`) | 60,022,784 B (60.0 MB); without the D5 share 25,100,288 B (25.10 MB) in a vacuumed copy | 10,589,057 B (10.6 MB); about 2.9 MB without the D5 share |
| Target (owner decision, 2026-12-05) | ≤ 25 MB | ≤ 5 MB |

Without the D5 share both targets are met. The snapshot target was 15 MB; the
owner moved it to 25 MB on 2026-12-05 after this measurement, because what is
left is each set's three records by design plus the finish recovery, and the
backup, which is what scales, is about 2.8 MB. A-T1b shrinks the D5 share rather than removing it,
so S1 is measured again after A-T1b.

The 2026-12-06 year saves its weighted setups with the resistance the app
derives ([catalog volume plan](../plans/2026-12-06-catalog-history-volume.md)),
so its weighted finishes now carry the reference values a live workout
records, adding about 1.2 MB of finish inputs. Without the D5 share the
snapshot is 25.10 MB, just over the 25 MB target; the backup stays about 2.9 MB.
The owner counts S1 as met (2026-12-06).

Of the 23.9 MB left in the 2026-12-05 year, by page size:

- `operations` 9.8 MB. The 182 finish inputs are 8.97 MB, about 49 KB each:
  the recovery snapshot 4.88 MB (26.8 KB each, about 1 KB of it per block
  for the last session's sets), the set objects 2.55 MB, and `selections`
  1.30 MB.
- `record_revisions` 5.2 MB, of which `workoutSet` payloads 3.03 MB.
- `sets` 2.8 MB (`catalog_set_bytes` 1.03 MB) and `derived_results` 2.4 MB.
- Indexes about 2.4 MB.

No further cut is planned. Trimming the recovery snapshot (the last
session's sets, the per-set digest) remains an option for a later plan.

Not yet run: the final review of the integrated range and the owner device
check (plan task T5 notes).

## Legacy UI removal T2: transfer, mapping and exports — 2026-11-24

Implements T2 of the approved [legacy UI removal plan](../plans/2026-11-23-legacy-ui-removal.md).
This supersedes the transfer, mapping, correspondence, quarantine and export
statements in the dated sections below, which stay as recorded.

- `app/lib/history_mapping/` and `app/lib/transfer/` are gone, with the Reps
  full-v1 and history-v1 readers, reimport reconciliation, the correspondence
  and historical-measurement seams and incoming-evidence quarantine. The host
  tools `alkion_history_recovery.dart`, `alkion_transfer_recovery.dart` and
  `alkion_backup_recovery.dart` and their Make targets
  (`alkion-history-recovery`, `alkion-import-history`,
  `alkion-transfer-recovery`, `alkion-backup-recovery`) are gone.
  `alkion_store_recovery.dart` and `alkion_verify_backup.dart` stay. A later
  migration plan starts from git history.
- Only the history export remains ([exports](exports.md)). The full-domain and
  compatibility-transfer builders (`buildDomainExport`,
  `buildCompatTransferExport`, `ExportService.domainBytes`/`transferBytes`) are
  gone; neither had an app action. Profile shows no compatibility refusal.
- History's set editor shows no history-mapping label and no "legacy display
  fallback" caption. Stored numbers display as before, including the
  unavailable-load caption.
- The unused `Object legacy` repository constructors and the dead
  `DayTemplateRepository.nextInRotation` are gone. No schema, SQL or backup
  format change.
- The catalog's legacy owned choice (`CatalogChoice.owned`) is gone. A
  persisted owned recent or favorite from an older build is dropped at startup.
- A live Add whose catalog choice would generate more than 99 working or
  warm-up sets shows the fresh-session limit dialog with the exercise name,
  instead of failing in the dialog. The draft and stored data stay unchanged.
- Tests that used the Reps importer only to set up stored rows now write them
  directly (`test/support/stored_rows.dart`); backup and restore tests use
  `test/support/backup_proof.dart`. Tests whose subject was removed are gone.
- ARB keys removed in all four locales: `historyMappingExact`,
  `historyMappingApproximate`, `historyMappingUnresolved`,
  `trainingCompatExportRefused`.

Host checks are listed in the plan's task state.

## Legacy store removal (schema 8) — 2026-11-30

Implements the [legacy store removal plan](../plans/2026-11-23-legacy-store-removal.md)
against its [specification](../specs/2026-11-23-legacy-store-removal.md) on
branch `feat/legacy-store-removal-20261129`; not integrated into `main`. This
records scope, not results: the S1 to S16 criteria are the specification's
acceptance list, and their review verdicts, test counts and host checks belong
to the plan's task state, not here.

- Covered by the implementation: schema 8 with the in-transaction digest guard
  (S1, S2, S5, S6), the version-aware legacy gate and its refusal screen (S3,
  S4, S11), Start new, Restore backup and Save a copy (S9, S10, S13, S16), and
  the backup floor, host verifier and pending older restores (S8, S12).
  See [storage](storage.md#legacy-profile-gate),
  [backup](backup.md#version-floor) and
  [recovery](recovery.md#legacy-profile-refusal).
- Not covered, by owner decision on 2026-11-30: S7 rests on route analysis (no
  normal-use path on a fresh profile writes non-catalog rows), the catalog
  write tests and the D1 gate; data-layer refusals wait for the catalog send
  plan (wave 3). 13 Animus native-send reopen tests are skipped until then.
- UNRUN: the owner device gates in
  [owner gates](owner-gates.md#legacy-store-removal-gates-schema-8).

## Catalog integration refresh — 2026-11-12

Integrated published UI updates from `4623c238` at `967aede9`. Focused overlap
checks pass 314 tests, analysis reports zero issues, and nine actual-bundle tests
pass: 242 naming/control and 512 discovery probes, with preserved definitions,
saved bindings and completed history. Generated translations were refreshed
through the normal build target after the merge; no product fix was needed.
Earlier full-suite results remain dated below; fresh exact-head CI is required
before merging this integrated branch. Private APK/device boundaries are unchanged.

The first refreshed CI run passed 3,820 tests and failed one notification-test
readiness assumption. That test now waits for actual first-render entry, keeps
the serialization assertions and always releases its gate. The 134 focused
notification tests pass, with zero analysis issues. No application code changed;
the next exact-head CI run supplies full-suite qualification.

## New exercises and selectable artwork editions — 2026-11-11

The [approved plan](../plans/2026-11-11-new-exercise-artwork-and-female-selection.md)
is implemented locally through `95afbecc`. Both editions now cover all 771
catalog executions. Eleven additions receive 22 independently reviewed,
strictly extracted recognition images; all 1,520 previous image bytes remain
unchanged. Permanent numbers append 793–803, preserving all 760 previous
mappings and the saved regeneration queue. Next permanent number: 804.

The existing Appearance artwork setting now selects male or female exercise
images throughout picker rows, navigation previews and open details. Changes
are reactive and retain exercise selection, favorites and recents. Both editions
are bundled; exact revision/equipment/facet matching remains required, and a
missing selected-edition image fails closed. This supersedes the earlier
male-only runtime and unbundled-female scope below. All eleven new canonical
muscle profiles remain unknown; their artwork uses neutral silver without
invented target overlays.

Independent code and final artifact reviews PASS. Forty-three focused Flutter
tests PASS, including hash/decode of all 1,542 bundled images; analysis reports
zero issues. Two additional exact-identity checks prove non-null resolution for
all 771 executions and all nine new family previews in both editions.
Preparation tests (18), library generator tests (10), and final
771-item deterministic artwork/library checks PASS. Parent `make check` and
`make smoke` PASS. A read-only desktop browser check shows exactly eleven new
images per edition with the same numbers, matching served hashes/versioned URLs
and all 170 saved marks unchanged. Host evidence does not establish Android
device qualification; no installation, release or public push was performed.

Selected manifest SHA-256: male
`631933fa16b3c526969f844bf716fb2b1b32f6a34021fee53bc5ab82f2d82e3e`, female
`7bb2f97cf590bfd2e035fa3aeac44630ee43c736a22175e34e563250e30cc77a`.

## Saved artwork regeneration marks — 2026-11-11

The numbered library now marks/unmarks each edition independently and saves
stable exercise numbers, variant keys and image snapshots to an explicit local
JSON queue. Reload, atomic concurrent updates, retries and corrupt-file
preservation passed disposable server/API (9) and browser checks at `d36e6b5c`.
Offline file viewing labels browser-only marks and offers JSON download;
HTTP marking requires the local saving helper. Independent review PASS and
desktop/narrow visual review ship. No image generation is triggered.

## Updated artwork and stable numbered review library — 2026-11-11

Qualified implementation tree: `1100a62`.

The [approved plan](../plans/2026-11-11-numbered-artwork-library.md) updates
all 760 current catalog variants in both editions. The append-only registry
reserves 760 stable numbers in the range 1–792, preserving gaps; male and female
artwork and later revisions share a variant's number. The next number is 793.
The import preserves 707 male WebPs byte-for-byte, replaces 53 male images and
adds 760 female images. Preparation preserves source hashes and extraction
evidence. The 110 hash-bound source annotations include the wrapped-caption fix;
four qualified standalone-v2 sources retain their extraction evidence and
explicit parent roles. Crop-safety checks remain unchanged.

Only four preserved standalone-v2 sources passed supplemental native visual
review; their source hashes, extraction evidence and parent roles are recorded.
A separate review of 509 sheets recorded 40 agreed defects, 38 disputed or
uncertain cases, and eight initially uncertain cases later cleared. These are
separate categories, and all review flags remain. No pose corrections were
generated in this import. Technical checks and these reviews do not imply
blanket visual approval.

The standalone offline review page at
`tools/artwork-library/index.html` decodes all 1,520 640×640 images,
with 760 unique IDs. Desktop edition views, narrow female layout and enlarged
inspection were reviewed; synthetic browser checks passed search, deep links,
missing-image handling, edition switching and keyboard controls. Independent
review passed A1–A6 with no findings. The page is a local review tool, not part
of the ordinary Flutter bundle or an app preference. Ordinary app screens
continue using male artwork; no edition preference was added. The
137,457,612-byte male library remains in the ordinary Flutter
bundle; the 138,809,298-byte female library is outside it.

Manifest SHA-256: male
`e931581f901bb07a453bcea123acb282ac99a8d82c45df16795a93f7e0017a35`, female
`bbe1b8320a52ad0fe86f87cfe1ced259c6429baeaa7fa519a35f50dbb3215d98`, registry
`077543d032ff37166ee500b888878d0a9a44f0c73c80ed5cbe0480dda1412008`. The
137,457,612-byte male library (+249,496 bytes over baseline) remains bundled;
the female review library is 138,809,298 bytes and is not in the Flutter bundle.

Preparation tests PASS (19); focused catalog/media tests PASS (20, no skips),
including real asset decoding; analysis reports zero issues; named generated
Dart formatting reports zero changes. Parent checks PASS (`make check`, 28
packages; `make smoke`). No Android device check, installation, release or
public publication was performed. Existing license grants were not expanded;
public asset rights remain a separate decision.

## Catalog publication qualification — 2026-11-11

The integrated catalog branch includes current public main and the latest private
naming bundle: 771 executions and 1,109 scoped terms. Vertical Traction, Delts
Machine and leg curling are available in both English and Italian interfaces.
The earlier metric-control failures were stale expectations for optional fields;
tests now exercise More measurements and preserve unset evidence. The integrated
workflow test waits for the rendered live set and explicit Finish/Summary states.
No product behavior changed for those fixes.

At `1f84ba4a`, the full app suite passes **3,441 tests, zero failures and three
existing skips**. Focused checks pass 49 tests; analysis reports zero issues.
Ignored private proof harnesses were temporarily isolated for analysis and then
restored. This supersedes the earlier full-suite failure for the integrated tree;
the earlier device evidence and its limits remain unchanged. Publication proceeds
through the reviewed PR with green exact-head checks; no catalog redistribution
or owner-device qualification is implied.

Nine actual-bundle tests also pass on `1f84ba4a`: 242 machine-name/control
queries, 512 prior discovery probes, loader admission and four saved bindings
with byte-identical completed history. All 771 execution definitions and canonical
labels remain compatible. Exact private receipts bind the tested source hashes.

## Bilingual catalog discovery — 2026-11-11

Implements the approved [catalog discovery plan](../plans/2026-11-11-catalog-discovery.md).
The private Dev catalog admits 771 executions in 156 families, preserving all
760 existing identities. Supported English and Italian vocabulary works in every
interface locale; localized canonical titles stay stable across synonyms and
explicit personal names retain precedence. The 11 additions keep unknown muscle
coverage. No catalog corpus or private qualification inputs are published.

Focused catalog, selection, history/provenance and v2-loader checks passed,
along with 512 actual-corpus query probes across all four interface locales.
The full helper recorded 3,299 passing tests, three skips and the three documented
inherited failures in `catalog_metric_controls_test.dart`
(`duration_distance_optional`, `reps_distance_optional`,
`reps_duration_optional_load`); its raw result remains FAIL. Analysis reported
zero issues. Formatting initially flagged only an ignored qualification proof;
after formatting that proof, the check passed with zero changed files. The normal
Linux build, driver/store/transfer/backup recovery proofs, and private ARM64/x64
Dev APK builds with exact packaged catalog/native-library guards passed. The x64
ABI-switch guard first rejected stale ARM64 packaging; removing only generated
packaging outputs produced a passing guarded rebuild.

Interactive evidence uses the real Linux application at 412×844 on an isolated
display with a fresh synthetic profile, exact staged Dev assets and a private
harness injecting a synthetic Dev platform identity through existing test seams.
The picker showed 771 executions; `ercolina` and `cable` each showed 92 results
with unchanged per-locale titles in English and Italian. An apostrophe action
query found cable curls in Italian. A newly added exercise's detail identified
its equipment/setup/measurements and explicitly reported unavailable muscle
information and unassessed omissions. Italian History rendered its empty state;
no completed-history preservation claim follows from that screen.

Android 16 software-emulator startup, catalog loading and Today were observed,
but two attempts exited with native SIGTRAP during WebView initialization. The
second attempted to disable WebView, yet its logs showed WebView still loading.
Android picker/detail/History interaction and owner-device behavior remain
**UNRUN**. No source workaround, owner-device installation, release signing or
publication is qualified by this evidence. Public publication remains pending
separate exact-range review and owner approval.

## F2 background notification actions — 2026-11-11

Implements the approved [background notification actions plan](../plans/2026-11-08-background-notification-actions.md)
([spec](../specs/2026-11-08-background-notification-actions.md)). Before it,
+30s brought the app forward and there was no Skip.
Contract: [recovery](recovery.md#notification-actions).

- The rest countdown notification offers **+30s** and **Skip rest** (that
  order, in en, it, de and es). Neither opens the app; a body tap still opens
  the workout, and legacy `/1` body payloads keep working (A21).
- A tap is journaled durably by a background handler that never opens the
  store, then applied by the app's main isolate through step receipts and one
  token rule: applied, duplicate (adopted state, no second change) or refused
  with a reason, writing nothing (A5–A12, A20).
- Each visible tap counts once, with no debounce; double and mixed taps fold
  in order. With the app running, the handler wakes it and the app
  re-renders from SQL; otherwise the handler renders a provisional mirror from
  the journal (A7, A10, A19, A22).
- Runtime open follows spec D6: the port is registered before the first drain,
  drains run after F1's quarantine, a failed open unregisters it, and with no
  active workout a leftover notification is cancelled. Close stops wake-ups
  before teardown (A1–A4, A13–A19).
- A backup drains first and holds no journal; after a restore, old-generation
  entries are refused and removed; a populated journal changes neither the
  fresh-start nor the restore inventory. Undecodable entries are kept as
  `notification_intent_unreadable` reviews (A20, A23).
- The notification is updated in place under id 4101. Only the pending
  rest-end alarm is cancelled before an update, so the visible notification no
  longer vanishes and reappears (owner device report, fixed in `b6f1fc04`).
- The private Dev release APK route accepts `ALKION_NOTIFICATION_TRACE=1`,
  which turns on the `alkion-notif` logcat markers; without it no marker is
  printed.
- No schema migration; the store stays at schema 6.

**Device (OG3/OG4), owner's A024, Android 17, patch 2026-09-01, private Dev
release APK with the trace flag, built from `b6f1fc04` (APK SHA-256 prefix
`c268ca50`), 2026-11-11.** Latency was taken
from the touch-down (`getevent`) to the system's `notification_enqueue` for id
4101, both on the phone's monotonic clock, instead of screen-recording frames.

| State | Taps | Journaled → decided | Refused | Touch → post p90 |
| --- | --- | --- | --- | --- |
| Foreground, shade down (in-place build) | 14 (13 +30s, 1 Skip) | 14/14 applied | 0 | 402 ms |
| Backgrounded | 9 (8 +30s, 1 Skip) | 9/9 applied | 0 | 172 ms |
| Swiped from recents (process killed) | 2 +30s | 2/2 applied at next open | 0 | provisional render 27–40 ms after `received` |

An earlier foreground run on the previous trace build (the same tree before
`b6f1fc04`), which cancelled and then posted (10 taps, 10/10, p90 205 ms), showed the vanish-and-reappear flicker
that `b6f1fc04` fixes; the in-place run is slower but well inside the bar. The
killed run is also the OG4 killed-state row: the first tap cold-started the
process through the plugin's receiver, both taps were journaled and rendered
without the app, and the next open applied them in order. No tap was lost or
refused, and both measured p90s are under the 3 s bar, so design (a) stands
without the fallback. The backgrounded (9) and killed (2) rows are below the
plan's 10 taps per state, and the killed row has no touch-to-post p90; the
owner accepted them as they are.

**Not device-run (owner waiver, 2026-11-11):** lock screen, Doze, a frozen
cached process, battery saver with the restricted bucket, taps during a cold
launch or a restore, and the OG4 rows for the alert at the new end after +30s
and never after Skip, ghost cancel, `profile_in_use` during a background tap,
a tap after an app update before opening, and nothing pending after a
force-stop. Those paths are host-proven only. Host checks are listed in the
plan's task state.

## F1 unreadable workout state at launch — 2026-11-09

Implements the approved [unreadable workout state plan](../plans/2026-11-08-unreadable-workout-state.md)
(audit item 1.1; [spec](../specs/2026-11-08-unreadable-workout-state.md)).
Contract: [recovery](recovery.md#unreadable-workout-state-at-launch) and
[storage](storage.md#quarantined-workflow-state).

- A saved in-progress workout or "undo finish" snapshot that this build can't
  read no longer locks the user out at every launch. Before resume, one write
  transaction copies the exact rows (every column, payload value and SQLite
  type) into a `workflow_state_unreadable` review with the reason and a
  decoder record, and retires them in place as `quarantined`. The app then
  opens without that workout or undo option (A1–A5).
- Accepted draft and snapshot shapes, rows that aren't active and storage
  failures are never quarantined; storage failures keep the launch failure
  screen with the bytes untouched (A6–A8).
- Replays, process death and an uncertain COMMIT end in exactly one review and
  one retired row; the review ID covers only `{format, kind, rows}`, and a
  conflicting ID uses a deterministic fallback, never changing the existing
  review (A9–A12).
- A later workout saves and finishes over the retired rows; History delete
  never decodes a quarantined snapshot (A13).
- A one-time notice says what happened and that the data is kept; OK records a
  `notice` acknowledgement once. The Backup screen lists the kept data
  read-only under "Kept workout data" (A16, T2).
- A backup after a quarantine carries the reviews, notice decisions and
  retired rows, and restoring it reproduces them (the local-state generation
  stamp aside). An older backup leaves them as exact `restore_newer_work`
  evidence; a restored damaged active row is quarantined at the next open
  under a new ID. `keepAll` never decides a kept review (A14).
- Quarantine and backup leave a second profile and the other generation
  directories byte-identical. The review blocks neither `transportGate`, the
  manual-send recovery gate nor `replayCompleteness`, and no export carries it
  (A15).
- No schema migration; the store stays at schema 6.

All of this is host and real SQLite evidence on synthetic disposable stores.
**The damaged-launch path is host-proven only**: damaged state can't be seeded
on a release-mode APK. The device check (OG3), a regression check on a clean
profile, passed on the A024 on 2026-11-09. Host checks are listed in the plan's task state.

## P3 backup and restore flow — 2026-11-09

Implements the approved [backup and restore flow plan](../plans/2026-11-08-backup-and-restore-flow.md)
(audit items 5.1 to 5.7 and 1.7, plus the backup-dialog issues found with
them).

- Restore while a workout is running or starting is refused with "Finish or
  discard your workout first, then restore." before any file picker opens and
  before anything is flushed or closed. The host checks again under the session
  launch fence, which it holds while verifying and releases on every path.
  After the workout ends, restore works as before (A1).
- The backup file is picked once: Check and Restore reuse the chosen private
  copy, whose name and size are shown. A cancelled picker does nothing. The
  restore confirmation names the file and its creation date (A2).
- Restore reviews read as counts per kind, for example "Newer than this backup:
  12 sets", with no IDs or keys on the surface; table names and restore IDs sit
  under "Show technical details". "Keep all as evidence" asks first, then
  writes the existing `alkion-restore-decision/1` / `kept_as_evidence` row for
  every undecided `restore_newer_work` review in one transaction (all of them,
  not only the first 200). Other review categories and already decided reviews
  are skipped, a repeat writes nothing, and review evidence stays
  byte-identical (A3).
- A backup of another profile gets its own title and the three steps to use
  it; "Backup verified" is never shown for it, and there is no in-app replace
  (A4).
- Create, Check, Restore and Keep all show a progress row with a live-region
  label, also on the restoring screen and the first-start restore. It goes away
  when the step ends; under reduced motion it is a still line (A5).
- A read-only "Stored copies" section lists the sizes of private backups,
  exports and picker staging; nothing is deleted and unreadable sizes are
  omitted. "Last backup created" (or "No backup yet"), on the Backup screen and
  the Profile row, comes from the newest backup file name of this profile; no
  database write (A6).
- If the runtime fails to close for a restore, Reopen shows the same working
  runtime only when the flush barrier itself refused (its Animus connection,
  workout sender and recovery review stay closed until the next launch). Once
  teardown began it retries the close and relaunches; a failed retry stays a
  retryable error, never `profile_in_use` (A7).
- Backup, restore and first-start errors use the shared mapper: a sentence and
  at most a small category line, never exception text. An open editor gets
  "close the editor" guidance; an interrupted restore, a profile that already
  has data and a changed staging copy get their own sentences; an interrupted
  fresh restore at first start reads as the retryable interrupted restore, not
  a foreign backup. New strings exist in en, it, de and es; parity and
  unused-key tests pass, and the Backup screen holds at 320 dp and 2x text in
  all four (A8). Explicit exception to A8's "no raw code": by the P1 decision
  the stable category stays visible as a small mono details line under the
  sentence; it is never the message and never exception text.
- Restore re-verifies the chosen file at every step, so a copy that changed
  after Check is checked again; damaged bytes are refused with a mapped
  sentence before the confirmation.
- No backup, evidence, schema or restore-semantics change; restore still
  re-verifies the backup.

Host checks are listed in the plan's task state. The device check (refused
restore mid-workout, restore of a fresh backup, Keep all) is open.

## P8 rest alerts and notifications — 2026-11-09

Implements the approved [rest-end alert and notification plan](../plans/2026-11-08-rest-alerts-and-notifications.md)
(audit items 6.3, 6.5 and 6.6, the next-set body and the dead English bodies).
The only stored change is one optional settings key; no schema, store,
backup or draft format change.

- When a rest ends while the workout screen is not in front of the user (app
  in the background, phone locked, or another tab), the scheduled rest-end
  notification posts on its own channel `<prefix>rest_end`: high importance
  (heads-up), vibration, no sound, titled "Rest finished" with the next
  exercise as body. It replaces the workout notification under the same id
  (4101) and stays ongoing with the elapsed chronometer. The user tunes or
  silences it per channel in Android settings; there is no in-app switch (A1).
- With the workout screen open in the foreground the alert is not scheduled
  (the quiet mirror is used) and the screen's own haptics mark the end: one
  buzz. Opening or closing the screen and leaving or returning to the app
  reschedule the matching variant. In the background the open screen neither
  buzzes nor stops the rest; the resume reconciliation stops it. A rest that
  ended more than 2 s before the screen's first foreground tick (timers frozen
  while locked, or the screen opened late) gets no buzz or "Rest over"
  announcement, since the notification already marked it. A screen visible
  but not resumed (shade, split screen) keeps rebuilding its timers (A1).
- Ghost cleanup (owner decision 2026-11-09): at runtime open, after the draft
  is loaded, when no workout is active and no start or resume is running,
  Alkion cancels its workout notification id 4101, which also cancels any
  scheduled rest-end alert. An active or resuming workout is never cancelled.
- The rest countdown and the rest-end post name the next exercise, "Next ·
  name" (catalog display label or exercise name, no weights), in en, it, de
  and es. With nothing pending the countdown says "Rest" and the rest-end post
  shows the workout name (A2).
- Notifications use a monochrome 24 dp vector glyph,
  `drawable/ic_stat_alkion.xml`, traced from the approved character icon, with
  a resource keep rule so release shrinking cannot drop it (A3).
- The workout notification never asks for permission. At the first workout
  start, after admission and before the workout opens, a one-line explainer
  appears when notifications are off; Continue shows the Android prompt, Not
  now starts the workout normally (the existing "notifications are off" toast
  follows). The answer is remembered in the optional settings key
  `notifications_explained` (absent means not yet explained). A user who
  already allowed notifications sees nothing (A4).
- The payload mapping no longer carries English body strings (A5).
- The +30s action, its id `<prefix>add_30s` and its wiring are unchanged; the
  quiet mirror channel `<prefix>workout_session` is unchanged. Arb parity and
  unused-key tests pass (A6).
- The inexact-alarm notice stays removed: exact scheduling when allowed,
  `inexactAllowWhileIdle` otherwise (the alert may then be late).

Host checks are listed in the plan's task state. Native rendering (heads-up,
vibration, channel settings, glyph, release resources) is not provable on the
host; the device check is open.

## P7 live workout flow — 2026-11-09

Implements the approved [live workout flow plan](../plans/2026-11-08-live-workout-flow.md)
(audit items 2.4, 6.1, 6.2 and 6.7 to 6.13). Draft-only: no stored-data,
draft-file, outbox or derivation change.

- Discard confirms only when a set is done, a value was touched (weight, reps,
  RIR or a catalog measurement) or sets or blocks were added, removed or moved;
  a pristine fresh workout discards silently. A restored draft always asks,
  because those structural edits are not in the draft file. The confirm says
  logged sets will be lost only when some are, otherwise "This workout and
  your changes will be lost." A refused discard
  (pending notification action or Finish) shows the "busy, try again" message,
  never "Couldn't save" (A1). System back still minimizes, as before.
- A newly logged working set shows "Set N logged · Undo" for 5 s. Undo, and
  "Mark as not done", make the set live and not done again, clear the
  confirmation line, and stop the rest only when that set's log started it
  (an older or newer rest keeps running); the earlier "rested" mark returns,
  also while a notification rest action is saving. Warm-ups get no Undo, and
  back or minimize takes an open Undo toast down with the screen (A2).
- Finish from the workout menu asks "N sets not logged" when working sets are
  still open (warm-ups never count); Keep going keeps the workout. A retry of a
  failed Finish does not ask. The menu's Finish is always tappable and explains
  "Log at least one set to finish" (or the missing measurements) (A3).
- Screen readers: a set line reads "Set 2, 140 kg × 6, RIR 1, done"; RIR
  chips read "RIR 2"; the Undo toast is a live region, a warm-up log announces
  "Warm-up logged" and the end of rest announces "Rest over" once. The
  2 px success line stays decorative (A4).
- While a Finish is saving, the bar is disabled and reads "Saving workout…"
  (live region) with a small spinner, none under reduced motion; back and
  minimize cannot leave until the summary opens. A failed Finish awaiting a
  retry can still be left (A5).
- Typed weight over 500 kg (1100 lb) and reps outside 1 to 100 are refused in
  the open sheet with an inline message; unparseable text says "Enter a
  number". The reps ruler runs 1 to 100, the lb weight ruler ends at 1100 lb.
  Duration rulers step 5 s and distance 10 m with no fine zoom. Catalog typed
  entry keeps its exact-evidence rules and gains no new limits (A6).
- In lb, suggested weights and warm-up ramps round to whole 5 lb (a 135 lb top
  set suggests 140 lb on a compound lift); the exercise editor's start weight
  steps 5 lb. Stored `plate_step_kg` and kg behaviour are unchanged (A7).
- Opening the live workout uses `Motion.of` durations and no fade or slide
  under reduced motion (A8).

Host checks are listed in the plan's task state. The device check (log, undo,
early finish, TalkBack, reduced motion) is open.

## P6 bodyweight editing — 2026-11-09

Implements the approved [bodyweight editing plan](../plans/2026-11-08-bodyweight-editing.md)
(audit items 4.1 to 4.5 and 3.6).

- Every history row with an available date opens the sheet as "Edit entry"
  with that date, pre-filled. Save stores one new revision with the same date
  and source revision; "Delete entry" asks first and soft-deletes (the row
  stays in the store, hidden from the history, chart and stats). Both reuse
  `prepareMeasurement` with one outbox entry per action; no schema change.
  Undated rows stay read-only; an unreadable weight can be corrected, and an
  untouched save keeps the original evidence (A1 to A3). An edit shows its
  weight from the first frame. While a failed Save waits for its retry, Delete
  is off, and the other way round; a retry reuses the same prepared action.
- The sheet accepts 20–500 kg or 44–1100 lb; Save is disabled with a hint when
  the value is empty or out of range, and a minus sign cannot be typed. A first
  entry starts empty: no 70 kg default and no write before a value exists.
  Stored out-of-range rows are never rewritten (A4, A5).
- History shows 24 rows, then "Show all N"; header and selector count the same
  entries, unreadable ones included as ordinary rows (A6).
- A changed sheet asks "Discard changes?" on back, scrim or drag (A7). The
  sheet's drag is hidden from screen readers, which dismiss it with back or the
  barrier. The
  chooser for several entries on one day is labelled by position, and the
  title and date follow the mode (A8).
- The 30-day change starts from the earliest entry in the last 30 days other
  than the current one, and reads "—" without one (A9).

Host checks are listed in the plan's task state. The device check is open.

## P5 failed saves and History editing — 2026-11-09

Implements the approved [failed saves and History editing plan](../plans/2026-11-08-failed-saves-and-history-editing.md)
(audit items 2.2, 2.5 to 2.8, 3.4 and 4.6 to 4.10).

- Plan editors: after a failed Save the fields stay locked, a "Not saved"
  note explains why, the button reads "Retry save" and commits the same
  prepared write once, and "Discard changes" leaves after the destructive
  discard prompt without a write (A1). Targets lock per muscle: a tap during
  a write is queued, and a new value after a failure replaces the failed
  write, prepared against the stored row (A3).
- History editors can be closed after a failed save and say "Not saved ·
  will retry"; the owed write keeps its identity and lands once on the next
  flush. Later edits are queued behind it, never dropped (A2). The catalog
  editor names sets in its failure, discard and validation messages, uses
  the error mapper and a neutral Save label, shows validation inline above
  Save and numbers rows without gaps (A6, A10).
- RIR can be cleared in History by tapping the selected chip (stored as
  NULL, other fields keep their raw text); the live workout keeps "a tap
  never un-logs". Added sets start without RIR (A7). Delete set is a button,
  the chevron follows the open card and unknown reps are not seeded (A10).
- History: an exercise no longer in the catalog reads "Deleted exercise"
  with no chevron or tap, and rows stay a skeleton until the catalog loads
  (A8). Add exercise on a classic exercise opens an empty set editor that
  writes nothing until Add set; a catalog exercise with no setup says so
  (A9). The resume failure toast uses the mapper.
- Preferences: the next change after a failed save retries the owed one
  first, with no revision gap or duplicate row; a failed unit write shows
  the write-failed dialog (A4). Rest steppers queue every tap, read
  "{count}s" from the ARBs, stop at 900 s and are disabled after an error
  (A5).
- Review fixes: History lands an earlier editor's owed write before opening
  another editor, re-reads the block and session revision when it landed,
  and opens nothing while a write stays owed (the mapped failure is shown).
  In the set editor, Add set and a confirmed Delete behind a failing write
  are queued and land in order; the failure dialog shows once per failed
  state, then the inline note carries it. Targets rebuild only the row being
  written and mark a value whose write failed "Not saved".
- Coordinator decision, permanent History failures: a write that can never
  land (a conflict, a missing set or workout, a base never observed) stops
  retrying. The set editor, or History when the editor was closed, shows
  the mapped message and an explicit, confirmed "Discard set changes" that
  drops only those owed History writes; transient failures keep "will
  retry". A set with no observed base fails alone; the others are written.
  Only owed History editor writes block opening another editor (an owed
  delete blocks only its own session); a permanently failing owed delete
  gets the same confirmed discard. The catalog editor shows the mapped
  message for a permanent failure. Add exercise reads the session revision
  fresh, and a double tap opens one editor.
- No schema change, migration or new write path. Nothing owed is abandoned
  except by an explicit, confirmed Discard (Plan editors; permanently
  failed History set changes).

Host checks are listed in the plan's task state. The device check is open.

## P4 honest numbers and PRs — 2026-11-09

Implements the approved [honest numbers and PRs plan](../plans/2026-11-08-honest-numbers-and-prs.md)
(audit items 3.1–3.3, 3.5, 3.7, 3.8, 3.11).

- Targets offers all 13 groups (8 legacy, then forearms, glutes, core,
  adductors, abductors, then stored custom keys) in the UI language. A
  catalog exercise's editor shows a note that its groups come from the
  catalog instead of chips, and Save leaves `muscle_group` as stored; no chip
  has an empty label (A1, A2).
- Today's sets and PRs tiles and Recent PRs show "—" while loading and an
  "unavailable" state on error, never "0" or "No PRs yet" (A3).
- Progress leaves unavailable top sets out of the chart, Current, Best and the
  12wk change for top, e1RM and reps; the log shows them as "—" and volume
  keeps them. The 12wk change compares with the earliest point within 84 days
  before the latest dated point, or shows "—" (A4, A5).
- A PR needs a previous best everywhere: the live badge, haptic and header
  count now agree with finish, the summary and History (A6).
- Stored catalog PRs (existing derived results, read only) count in History
  (tile, week header, card badge, row glyph), Today's PRs tile and Recent PRs;
  legacy PRs still count once. History counts a catalog PR once per setup,
  so two setups of one exercise that both PR count twice, as Today and the
  live count do. A catalog set whose bytes cannot be read shows its Recent
  PR values as unavailable without hiding the others (A7).
- Catalog Progress distinguishes never logged, unsupported and a load error
  with Retry (A8). An unused stats stream was removed (A9).
- No stored data, schema, derivation or `derived_results` row changes.

Host checks are listed in the plan's task state. The device check is open.

## P2 storage banner and launch screens — 2026-11-09

Implements the approved [storage banner and launch screens plan](../plans/2026-11-08-storage-banner-and-launch-screens.md)
(audit items 1.2 to 1.6, 5.8 and the `main()` retry gap).

- Backgrounding or resuming with an editor merely open (a History set card
  under the pulled-down shade) no longer shows "Local storage needs recovery".
  The lifecycle flush and Retry ignore open forms but still fail, and show the
  banner, when a write is genuinely owed. Backup, restore and close still
  refuse while a form holds unsaved input; that refusal no longer raises the
  banner (A1).
- A failed workout autosave, notification action or post-resume refresh now
  raises the same banner; Retry recovers and flushes, and clears it once the
  fault is gone (A4).
- The banner is one self-contained overlay child with Alkion tokens and type.
  It fits 320 dp at 2x text in all four languages, and Retry is disabled while
  its run is in flight, so a double tap recovers once (A5).
- A launch failure, from `main()` or the launcher, shows a themed, localized
  screen in the system theme with "Try again", which re-runs the launch. The
  message comes from the shared error mapper; a non-storage error is not called
  a storage failure, and the stable category (or only the error type) sits
  behind a collapsed "Technical details" line. "Your existing files are
  preserved" is kept (A2).
- Release builds install the error card first in `main()`. It shows a generic,
  localized title; the raw error and stack are copied on tap, with a "Copied"
  confirmation and a button role (A3).
- The restoring and restore result screens use the user's language, theme and
  accent; the interrupted-restore screen found at launch follows the system
  (A6). New strings exist in en, it, de and es; parity and unused-key tests
  pass (A7).
- After review: a failing owed editor write no longer holds back the other
  owners' flushes; a later successful autosave withdraws only its own banner;
  the restore screens read the settings before the runtime closes; fonts are
  never fetched at launch; Retry after close begins does nothing.
- No stored data, backup format or recovery semantics change; owed writes are
  never dropped.

Host checks are listed in the plan's task state. The device check is open.

## P1 error messages and toasts — 2026-11-09

Implements the approved [error-messages and toasts plan](../plans/2026-11-08-error-messages-and-toasts.md)
(audit items 2.1 and 2.3).

- One pure mapper, `util/error_message.dart`, turns store, document and
  generation-selection categories into a localized sentence in eight buckets
  (conflict, recovery, busy, file, wrong or foreign backup, damaged, too large,
  unexpected). The stable category shows only as a small mono details line.
  Unknown and non-store errors read as unexpected with no details, so exception
  text and file paths never reach the user (A1, A2).
- `showWriteFailed` (every caller), the day and exercise editor save dialogs,
  the session summary load failure and the export failure dialog use it in all
  four languages. Recovery-refusal wording is unchanged (A1, A3).
- Every SnackBar now floats as a flat inverse Alkion toast from the app theme.
  `showWToast` adds the danger style, an optional action that runs once, and a
  duration after which an action toast still ends. Toasts that AppShell's
  Scaffold shows, from tab pages or the notification-limitation message, sit
  above the tab bar at 320 dp and 1× or 2× text; pushed routes keep the normal
  inset (A4, A5).
- The toast sites in History, the live workout and the catalog History editor
  are left to their own plans; they already pick up the theme.
- No stored data, backup format or recovery semantics change.

Host checks are listed in the plan's task state. The device check is open.

## Impeller renderer — 2026-11-08

Android uses Flutter's default Impeller renderer again: the manifest no longer
opts out to Skia. The opt-out was added for a stale gray box over the Profile
list; the Profile card already avoids the offscreen clip layer behind it
(`profile_screen.dart`). Owner device check 2026-11-08 on a private Dev APK
with this change and the legacy removal: no gray box when scrolling Profile past
the accent selector, and Explore and the ordinary flows behave normally. The
release build logs no renderer line, so the evidence is the APK manifest
carrying no `EnableImpeller` entry.

## Legacy removal T3 — 2026-11-08

Implements T3 of the approved [legacy removal plan](../plans/2026-11-08-legacy-removal.md).
Earlier sections that mention the removed caption, notice, files or strings stay
as recorded.

- History and Progress no longer show the "Legacy compatibility ·
  reps-compat/1" caption. Their numbers, the `reps-compat/1` derivation and the
  export formats are unchanged.
- The unused "rest notifications may be delayed" notice and the
  `NotificationLimitation.inexact` status are gone. When exact alarms are not
  allowed, or an exact schedule fails, rest notifications still fall back to
  `inexactAllowWhileIdle` (`workout_notification_test.dart`).
- Unreachable code is gone: `ui/body_contours.dart`,
  `widgets/dashed_border.dart`, `export/export_builder.dart` and its test,
  `data/template_absorb.dart` and its test, `data/is_template_backfill.dart`,
  `CatalogEvidenceCard`, `test/support/zip_writer.dart`, and the undelivered
  `exportFull`/`exportTransfer`/`exportOriginal` paths. Export tests now deliver
  the same bytes through `DirectoryExportDelivery`, so the AC-16 evidence is
  unchanged.
- The synthetic transfer seams stay, each with a recorded use:
  `transfer/correspondence.dart` is the documented
  [`alkion-correspondence/1`](correspondence.md) contract and AC-14 evidence,
  and the input for the [Animus follow-on](animus-follow-on.md);
  `transfer/incoming_quarantine.dart` is the gate that any future legacy draft or
  queue loader must call ([owner gates](owner-gates.md#incoming-quarantine-wiring-t5t6-carry), AC-15);
  `transfer/historical_measurements.dart` is the selected-ID seam for
  measurements without a qualified date ([transfer](transfer.md), AC-10).
  The external migration tool's plan decides whether they stay.
- The day editor no longer keeps editor-local catalog targets for slots without
  selection evidence. Those targets were never saved; such a slot now shows its
  measurement fields read-only. Slots with selection evidence save and reopen as
  before.
- 184 unused ARB keys are gone from all four locales, including the six
  capture-hold keys left by T1 (capture 95, profile 25, updates 15, sync 12,
  alkion 9, login 7, catalog 5, today 3, session 3, export 2, exercise 2, and
  one each of body, notif, onboarding, progress, targets and training).
  `test/l10n/unused_keys_test.dart` fails on any key that app code does not
  use and on a locale key-set mismatch.
- New durable-runtime widget tests (`catalog_durable_workout_menu_test.dart`)
  cover the block menu "again" and "setup", the setup sheet at 320 dp and 2×
  text, cancelling the execution choice with the draft and rest timer intact,
  and day-editor save and reopen with catalog slots.
- No schema change, migration or stored-data change.

Host checks are listed in the plan's task state.

## Legacy removal T2 — 2026-11-08

Implements T2 of the approved [legacy removal plan](../plans/2026-11-08-legacy-removal.md).
This supersedes the isolated catalog trial described in the 2026-10-29 and later
sections below, which stay as recorded.

- The disposable catalog trial is gone: its `catalog_trial.dart` entry point and
  sandbox storage, `make build-catalog-trial`, the `ALKION_ISOLATED_CATALOG_TRIAL`
  Gradle path and `dev.animusstudio.alkion.catalogtrial` package, its strings,
  its startup screen and button skeleton, and the in-memory branches in the live
  workout (trial set form, in-memory log, blocked Finish), routine editor save and
  picker.
- The normal app's catalog behaves as before. `CatalogTrialState` folds into
  `CatalogRuntimeState`, and `CatalogTrialScope` is now `CatalogScope`
  (`catalog_scope.dart`). Picker and browser tests use a test-only in-memory
  state (`test/support/memory_catalog_state.dart`).
- The staging tools and their Make targets drop "trial": `stage-catalog`,
  `verify-catalog`, `test-catalog-staging` and `test-catalog-apk`, with
  `tool/stage_catalog.py` and `tool/verify_catalog_apk.py`. The private Dev
  route keeps its targets, inputs and checks. The staged input keeps its
  historical names (`assets/catalog_trial/`, `build/private-catalog-trial/`, the
  `alkion-catalog-trial-manifest` format and `private_trial_only`), so existing
  staging verifies unchanged and needs no restaging.
- No schema change, migration or stored-data change.

Host checks are listed in the plan's task state. The private Dev APK build (A6),
the full suite and device checks are recorded with T3.

## Legacy removal T1 — 2026-11-08

Implements T1 of the approved [legacy removal plan](../plans/2026-11-08-legacy-removal.md).
This supersedes the in-app import described in the 2026-11-01 sections below,
which stay as recorded.

- Profile → Data has no Import Reps data entry. The import screen, the
  `reps_import` facade, its strings and the in-app mapping review/apply path
  are gone, as is the one-time retirement of the former separate history
  profile. The [import guide](reps-import.md) is retired with a pointer to the
  planned external migration tool.
- The host-side `alkion-import-history` and `alkion-history-recovery` routes
  stay, with the mapping model moved to `app/lib/history_mapping/`. Profiles
  that already hold mapped history open and show it unchanged: the app still
  reads stored mappings for History attribution and the catalog picker.
- The unused data-capture hold (`freezeCallbacks`/`resumeCallbacks`,
  `markFlushed`, `saveEpoch`) is gone. A pending Finish or a notification rest
  action still blocks double actions. A failed Finish now shows a "not saved
  yet, tap Finish workout to try again" notice, and the disabled +30s/Skip
  chips say rest changes wait until the workout is saved, instead of storage
  recovery or data capture copy.
- No schema change, migration or stored-data deletion.

Host checks are listed in the plan's task state. The full suite and device
checks are recorded with T3.

## Polish: text motion, live weekly volume, details, search — 2026-11-08

Implements the approved [polish plan](../plans/2026-11-08-alkion-polish.md):
- a specimen-style text reveal and a press glitch on chips, toggles, segmented
  controls and primary actions;
- three-segment weekly volume (done, this workout, planned) on Today during a
  workout and in a new live-workout sheet, with catalog exercises counted under
  their reviewed target groups;
- an exercise details page with the favourite star (filled in primary when
  saved) and the muscle "i" in place, neither closing the page, and without
  movement frames or the bottom prose;
- a catalog search bar that floats back on scroll-up;
- the Workout Guide frames no longer bundled (about 32 MiB of source images
  leave the APK; the files and their notices stay in the repo).

Device checks on A024 (`df33bfae`, then `f18073be`): the owner accepted the
polish. The clipped `x+y/z → n` count
was fixed (`2dc9acb`, `18b609d`). A trial 1.25× motion pace (`c161300`) was
reverted at the owner's choice, keeping the original tokens. Host checks at
`2aba977`: analyze clean, tests +2915 ~3 -3 (only the 3 inherited
`catalog_metric_controls` failures).

## UX polish — 2026-11-07

Implements the approved [UX polish plan](../plans/2026-11-07-ux-polish.md) with
its owner device amendments: a larger Today body with a 48 dp Workload entry; a
workload sheet trimmed to the body, legend and region counts; feathered glyph
loaders with a 500 ms reveal; a logo startup mark; Explore as a full-width body
over a snapping muscle chip strip, with no tilt (drag turns and pans, pinch
zooms); and a flat, equal-height History band. Host checks at `1403800`:
analyze clean, tests +2820 ~3 -3 (only the 3 inherited `catalog_metric_controls`
failures). The owner approved the workload sheet, loaders and reveal on A024.
Open: the owner check of the `5d59379` build, Explore frame time on A024 and
whether the Android splash stays up during the first-frame hold.

## Explore smooth motion and inertia — 2026-11-07 (T4)

Implements the T4 amendment of the [Explore gestures plan](../plans/2026-11-07-explore-gestures.md),
after the owner's A024 timing build measured a 25 ms median frame interval
(p90 36 ms, worst 181 ms), a 9.2 ms readback stall, 6.5 ms of CPU glyph compose
and an awaited acknowledgement per display.

- Dart sends the latest display at most once per frame without awaiting
  acknowledgements (at most two outstanding); a pause or hide goes out at once.
- With WebGL2 the glyph layer is composed on the GPU: a cell pass mirrors the
  material sampler, then one instanced draw places every glyph. WebGL1 keeps the
  CPU reference path.
- Pick pixels are read back asynchronously behind a fence; a frame's pick
  identity is published only after its pixels land and while it is the latest.
- The per-frame path no longer builds JSON keys, histograms or DOM attributes;
  tilt bounds are prepared at load.
- A one-finger orbit release coasts with exponential decay (τ = 325 ms, 50 px/s
  threshold, 1,500 px/s cap); pitch eases into ±45°. Input applies once per
  frame. A touch stops the coast without selecting; Front, Back, Side, Reset
  and a list choice of a held view cancel it; reduced motion disables it;
  picks are refused while it runs.
- `ALKION_BODY_TIMING=1` on the private Dev build logs aggregate frame,
  message and stage timings only.
- T6 (`acec5f1`, host only): a two-finger release coasts pan (focal velocity,
  1,500 px/s cap) and zoom (log-scale rate, 2.5/s cap) with the same τ, easing
  into 1×/3× and the pan bound; the lift leaving two-finger mode decides it and
  the last finger never flings. Real multi-pointer tests cover coast, bounds,
  touch-stop without selection, reduced motion, takeover, buttons and hiding.
- Review fixes (host only, `e1ac797`–`e1d1a5c`): a GPU composer that fails to
  compile, link or complete its framebuffers at setup or resize falls back once
  to CPU compose on a fresh surface; a frame with no readback left to land
  redraws once instead of polling forever; leaving the foreground stops a
  coast in place; a tampered muscle bundle loads as unavailable via the isolate.

Parity of the GPU and CPU compose, in a host Chromium proof with the staged
private meshes over 20 cases: both styles and themes, selection, ±45° tilt,
zoom and pan, heatmap, explorer and compact sizes. The sampler output (glyph,
region, shade, coverage) is identical in every cell and the geometry bytes are
identical, on SwiftShader and on a hardware Vulkan GPU. The displayed images
differ by at most 2/255 (SwiftShader) and 5/255 (hardware filtering) per
channel; side-by-side captures are indistinguishable. Through the runtime page,
170 of 170 tilted-view picks still return their region. A node check confirms
the GPU's table-driven glyph choice equals `materialGlyph` in 400,896
shade-by-cell cases; the frozen material digests are unchanged.

Host timing (Chromium on the hardware GPU, 380×300 at 2×, 600 frames of
continuous orbit with tilt, versus the tree before T4): the runtime's
main-thread draw median fell from 3.6–3.8 ms to 0.2–0.5 ms (p90 4.3–4.6 to
0.5–0.7 ms; worst 6.8–8.6 to 1.1 ms), and JavaScript allocation from 60.7 KB to
3.3 KB per frame. The host GPU holds vsync (16.7 ms) on both trees, so it cannot
show the phone's readback stall or frame intervals: those, and the A024 target
(median ≤ 18 ms, p90 ≤ 20 ms, no frame over 50 ms), remain the device
re-measure.

Host checks: analysis reports zero issues; check-only formatting passes (518
files). The full suite runs 2,692 tests: 2,686 pass, three expected optional
skips and the three known `catalog_metric_controls_test.dart` failures. Body
protocol/loader/picking/async-readback, material (12,248 cases plus the GPU
table check) and native bridge checks pass, as do 65 tool Python tests. No APK
was built and no device was used.

Device re-measure on Nothing A024, 2026-11-07. The timing build of `b7ee0c8`
(T4 plus T5) was installed in place, keeping the first install. The same six
adb one-finger drags gave a frame interval median of 16.6 ms in every window,
p90 17.4–18.5 ms and a worst frame of 34 ms. That meets the target, against
25 / 36 / 181 ms before T4. Renderer work had a median of 0.4–0.5 ms
(readback 0.12 ms, compose 0.27 ms), and messages equalled frames.

The owner reports orbit is "definitely smoother". T5 startup, three cold
starts: before T5 the first frame took 9.9 s, with 562 skipped main-thread
frames. With T5 it took 0.56–0.64 s, with no skipped-frame or long-frame
report. Home replaced the catalog loading screen about 3–4 s after launch.

The normal `478d0bb` build was installed in place on A024 on 2026-11-07: the
hash `15e211ff…` matched, the cold launch took 0.58 s, and the first-install
identity was kept. The owner's T6 feel check passed the same day ("feels
good").

## Explore muscles 3D gestures — 2026-11-07

Implements T1 of the approved [Explore gestures plan](../plans/2026-11-07-explore-gestures.md).
The owner's phone showed only one-finger sideways turning: pinch and two-finger
pan did nothing, and vertical drags scrolled the page. The suspected cause is
arena competition for the first pointer among a horizontal drag, a separate
two-pointer recognizer and the page scroll; the owner's phone check (A3) is
what confirms it. Explore now has one recognizer on
the canvas that wins each pointer landing there at pointer down and arbitrates
internally. A tap within slop picks. One finger orbits: sideways turns, vertical
tilts (later replaced: vertical pans and Explore no longer tilts, owner
2026-11-07, UX polish T9). Two fingers pinch-zoom (1–3×) around their focal point and pan. Adding
or lifting a finger re-bases without a jump; the finger left after a pinch
orbits only once it moves past slop again. Drags and pinches never select.
Outside the canvas the page still scrolls.

- Camera pitch is new controller and renderer state, clamped to ±45°. Front,
  Back, Side and Reset level it, and abductors still open on the side view.
  Display, status and pick messages use bridge protocol 5 in Dart, JavaScript,
  Kotlin and the shared Java guard; each rejects version 4, a view without
  pitch and any pitch beyond ±45°.
- Zoom −/+ moved into a bottom-right overlay inside the canvas (48 dp targets,
  existing keys, tooltips and semantics). It appears with ready artwork and
  disables at 1× and 3×. Its taps never reach the canvas. Front, Back, Reset and
  Retry stay in the row above.
- The hint in four locales now reads roughly "Tap a muscle or use the list.
  Drag to rotate, pinch to zoom."

Widget tests drive real multi-pointer sequences inside the explorer's scrolling
sheet and in a plain `ListView`. The first finger moves past slop before the
second lands. The tests cover: both orbit axes; the pitch clamp; no page scroll
from canvas drags while drags outside it scroll; focal-point zoom and two-finger
pan; no jump when a finger lands or lifts, including a third; no selection on
drag or pinch release; a tap still selecting; and the overlay's position,
bounds, semantics and absorbed taps. A layout sweep covers 320/412 dp × 1×/2× ×
both themes × four locales. A temporary mutation that removed eager
acceptance (then reverted) made exactly the one-finger scroll test and the
second-finger pinch test fail.

A host Chromium WebGL proof with the staged private meshes rendered both styles
at eight views: level front, ±45° front, 20° front and oblique, a −17° oblique,
+45° back and −45° side. It used region diagnostics, glyph material and the
real runtime page over protocol 5. The camera orbits the body's vertical centre:
+45° looks down on head, shoulders and feet, −45° up at chin and underside. The
body stays framed and unclipped at every tilt. The first proof found the male
feet touching the bottom edge at a 20° oblique; the framing now bounds each
height band's radial extent and shrinks only where needed. Through the runtime,
a pick at a pixel owned by each visible region returned that region in all
tilted views (150 of 150; level views also all agree); v4 picks went unanswered. At pitch 0, front, side,
back and oblique renders of both styles are byte-identical to the previous
renderer (16 of 16 retained buffers and canvases). The captures stay private.

Host checks: analysis reports zero issues; check-only formatting passes (517
files). The full suite runs 2,675 tests: 2,669 pass, three expected optional
skips and the three known `catalog_metric_controls_test.dart` failures. Body
protocol/loader/picking/orbit, material (12,248 cases) and native bridge checks
pass, as do 65 tool Python tests. No APK was built and no device was used.
Native pinch, pan and tilt on Nothing A024 remained the owner's check (A3, A6); the owner later confirmed gestures work (plan T3), and the T6 feel check passed on 2026-11-07 on the installed normal `478d0bb` build: "feels good" (see T4 above).

## Thirteen Explore and heatmap regions — 2026-11-06

Implemented on `213ee82` for the approved hip-regions plan. It adds two display
regions: `adductors` and `abductors`. They are code-defined fields in the
installed projection `alkion-surface-3`, so the atlas has 14 rows. Display,
status and pick messages use bridge protocol 4 in Dart, JavaScript, Kotlin and
the Java pick guard. Each side rejects version 3 and unknown regions.

- Explore muscles no longer limits artwork to eight regions. A tap or a list
  choice selects and highlights each of the thirteen. Adductors open on the
  front view and glutes on the back. Abductors open on a held side view (a
  quarter turn), and choosing them from the list turns there.
- The hint in all four locales now just says to tap a muscle or use the list.
- Workload counts take region ids from the semantic map through
  `WorkloadMuscle.fromKey`, so a node mapped to `adductors` or `abductors`
  counts there. Legacy `muscleGroup` evidence stays limited to the original
  eight groups. Revision-3 pins map no node to the new regions, so the recorded
  views of workouts saved under revision 3 do not change.

Precedence: glutes, core and forearms first; then any painted mask region keeps
its pixel; only then the lateral-hip and inner-thigh fields claim unpainted
surface. A host Chromium WebGL proof with the staged private meshes rendered
region diagnostics for both styles at front, back, both sides and two oblique
angles, full body and hip close-up (20 renders), plus accent selection of each
new field. Abductors sit on the side of the pelvis between the iliac crest and
the greater trochanter, behind the abdominal wall and beside the gluteal field.
Adductors cover the inner thigh from the groin toward mid-thigh, front and back.
Compared with `alkion-surface-2` at identical angles, the pixel counts of all
eleven earlier regions are unchanged in every render; each new pixel was
neutral before. The captures stay private.

Host checks: analysis reports zero issues; check-only formatting passes (516
files). After the side-view fix the full suite runs 2,666 tests: 2,660 pass,
three expected optional skips and the three known
`catalog_metric_controls_test.dart` failures. Character body
protocol/loader/picking, material (12,248 cases plus all 14 atlas rows) and
native bridge checks pass, as do 65 tool Python tests. Independent reviews of
the change and of the side-view fix pass.

The actual-catalog consumer check against semantic map revision 4 (bundle
`2026-11-06-muscle.2`) passes integration and both freeze modes. The optimized
ARM64 Dev APK with those inputs and the private body assets (SHA-256
`2409cd066fd8fd6c4950f901b908ede2c8a13484a4e816c1ec0b9ac20069606b`) passes the
APK verifier. Owner-directed in-place installation on Nothing A024 succeeded:
the device hash matches, launch is Status ok, the process runs and first-install
identity is retained. No data was cleared and no profile or UI was inspected, so
the on-device region review remains the owner's.

## Catalog muscle profiles and workout heatmap — 2026-11-06

The [approved muscle coverage plan](../plans/2026-11-03-catalog-muscle-coverage.md)
is delivered on public `375e22f` as new commits. Its reviewed change set was
first qualified locally on 2026-11-04 (43 focused and 2,551 full serial tests,
three existing skips); that local history is not part of this tree. The catalog
muscle v2 contract is parsed, validated and pinned in `catalog_pins`; planned,
active and saved body views count primary, secondary and stabilizer sets per
region from exact catalog profiles, and the coarse `muscleGroup` path still
serves non-catalog exercises. Display regions grow to eleven (glutes, core and
forearms through the code-defined `alkion-surface-2` projection) over the
2026-11-05 body loading, renderer, native bridge and exploration refinements.
The display, status and pick bridge protocol is version 3 throughout. Explore
muscles keeps its eight selectable regions; the three workload-only regions stay
list-only there (superseded by the 2026-11-06 thirteen-region section). All four locales keep both refinement and heatmap strings.

The reviewed catalog input assesses **760 variants: 741 partial, 19 unknown and
none complete**. These are agent assessments; qualified human review is pending
and is not inferred. The research dossier stays in Animus; this tree carries only
the contract, consumer code and synthetic fixtures.

Host checks at the delivery head: analysis reports zero issues; check-only
formatting passes (516 files, zero changes). The full suite runs 2,651 tests:
2,645 pass, three expected optional skips, and three
`catalog_metric_controls_test.dart` optional-control failures that reproduce
identically on unmodified `375e22f` and are outside this delivery. Character body
protocol/loader/picking, material (12,248 cases) and native bridge checks pass,
as do 65 tool Python tests. The actual-760 consumer replay against the reviewed
catalog (SHA-256 `d157bd1e…`, muscles `53c88e7a…`) passes integration and both
freeze modes: 760 unique pins, 2,280 observations, and an independent set-union
oracle matching 741 partial and 19 unknown profiles. Host loading took about
4.4s with about 490MB peak RSS; this is not Android performance evidence.
No device, Android rendering or phone qualification is claimed. Publication is
approved, gated on exact outgoing-range review and an owner-run push.

Dev packaging follow-up: the Android Gradle guard admitted only schema 3 Dev
manifests, so a private Dev APK with the muscle bundle could not be built. It
now admits schema 4 only with exactly the staged muscle bundle and scope
registry, each matching its manifest source SHA-256. A one-byte change to the
staged bundle fails closed; independent review passes. With the reviewed
760-variant inputs and private body assets, the optimized ARM64 Dev APK (SHA-256
`0075a6093821a665ba64900a6b3faa9f15f8564122d1598565f8690ce3f396da`) passes the
APK verifier. Owner-directed in-place installation on Nothing A024 reports
Success: the device APK hash matches, launch is Status ok, the process runs and
first-install identity is retained. No data was cleared and no profile or UI was
inspected, so the heatmap and the eleven-region views remain the owner's hands-on check
(regions superseded by the 2026-11-06 thirteen-region section).

## Artwork, discovery and live-workout refinement — 2026-11-05

The [approved plan](../plans/2026-11-05-ui-performance-refinement.md) is implemented
locally through `e6d553f`, based on `cb8ec7b`. The neutral atlas/null-selection
predicate is corrected; body startup loads independent resources concurrently,
retains at most two validated styles per WebView and one idle native view, and
uses a short ASCII reveal. Explore has bounded zoom/pan, accessible controls,
info and list disclosures. Primary route-animation observation fixes the native
sheet entrance/visibility deadlock discovered during this qualification.

Catalog has 151 explicit representative mappings (147 families and four
collections), with exact-variant registrations kept separate. Muscle, equipment and activity roles use distinct
reviewed glyphs with upstream and custom provenance kept separate. Redundant
copy is reduced in all four locales. Muscle targets is a persisted, default-off
profile preference that changes tab availability without changing saved goals.
Live sets use explicit overflow deletion, clear expansion controls, tonal
surfaces and tighter damped rulers. Duplicate active-set names are suppressed;
empty optional secondary measurements disclose on demand while required,
repetition/load and any retained evidence stay visible. Today/Plan alone have
cached, very faint ASCII ambient opacity motion, paused when obscured or inactive
and static under reduced motion.

Task reviews pass independently across implementers, including the final density
range `fe351a4..e6d553f`; coordinator review covers preferences and final small
corrections. Full branch Flutter validation passes
2,606 tests with three expected optional connection/disposable-fixture skips
(receipt `20261105-013526-run-check-ui-flutter-final.log`). The last density
correction has its own 86-test pass and zero analyzer issues
(`20261105-014555-run-check-alkion-catalog-live-density.log`,
`20261105-014629-run-check-alkion-catalog-live-density-final-analyze.log`).
Character runtime/material/bridge, glyph provenance/mapping and focused
persistence, gesture, lifecycle and numeric-preservation checks pass. Parent
`make check` and `make smoke` pass. Host captures cover dark/light, 320/412dp,
1x/2x text and representative supported locales; the narrow 2x header correction
was separately recaptured in EN/DE/IT. These are host visual evidence, not native
gesture or frame-performance qualification.

On the same disposable API 36 x86_64 emulator, debug preview measurements compare
baseline `cb8ec7b` with loader candidate `b007402`: median cold load is 487.7ms
versus 398.0ms over three runs (about 18% lower). The old recreate median is
461.2ms plus 34.9ms draw; after the candidate's first cold recreate, four cached
reopens use 0ms preparation and 72–79ms first-frame latency (median 76.3ms).
Candidate rotation recorded 88 frames in 1,081.5ms aggregate renderer time;
hidden/background windows emitted no rendering samples. A bounded reuse run
retained two WebViews; total PSS varied from about 490MB to 619MB and reclaimed,
with native heap around 98–99MB. The last 20 ready-frame reopens all passed.
This demonstrates reuse and reclamation, not lower peak memory or phone speed.
The emulator required a test-only WebView GPU-blocklist override; baseline and
candidate shared it. No real profile, physical phone or production build was used.

Integrated Android confirmation verified neutral male/dark and female/light
artwork, ready sheet entrance, accessible zoom and selected-region picking on
male front/back, list selection, catalog previews and plural counts, persisted
target-tab opt-in, horizontal ruler swipes without deletion, explicit logged-set
delete cancellation, and minimize/resume/finish preserving four repetitions and
3kg. Final source `e6d553f` was rebuilt and installed on that same disposable target;
its light-theme active card shows one exercise title, reps/load and More
measurements, with empty Duration appearing after one deliberate tap. No values
were authored by opening the disclosure. APK SHA-256:
`395897a759e1b03f45a519cf05ed3cd43ad342ba37776abbb9809c68e9aa7c53`.
Final formatting passes (508 files, zero changes); build receipt is
`20261105-014713-run-check-ui-final-density-apk.log`. Synthetic captures and raw
timing receipts are retained locally, outside the public source tree.

Qualification limits remain explicit: injected two-finger input did not establish
native pinch/pan, and the complete both-style/front/back/oblique/zoom-bound matrix
was not observed natively (A3). Cold-load/render metrics and bounded memory
measurements do not fully qualify device performance (A2). Ambient caching,
route/lifecycle stopping and reduced motion pass host tests, but no comparative
Android ambient/set-entry frame benchmark was obtained (A8). Occasional missing
Flutter text during emulator graphics redraw recovered on interaction; captures
are not a claim of flawless physical-device rendering. These limits prevent a
blanket native-performance acceptance claim. No release or public publication
has been performed.

## Published baseline integration — 2026-11-04

The Iconoir change is integrated with published snapshot
`116cd01342a6e79936bcb150bb0cbbe8159a5db2`, retaining its catalog, artwork, muscle
exploration, recovery and licensing behavior. Source `ade9f7d` has 51 semantic
roles backed by 50 attributed originals and 100 stroke derivatives. Independent
integration review passes. Fresh checks pass: analysis, formatting, 5 asset checks,
8 adapter tests, 18 motion/fit tests, 203 interaction tests plus the corrected
Back-label regression, and 20 visual checks. Linux and debug APK builds pass.
Whole-suite CI gates delivery.
The `a60b610` qualification below remains dated baseline evidence; its device
observations do not qualify the combined tree.

## Iconoir glyph system — 2026-11-04

The approved [Iconoir plan](../plans/2026-11-04-iconoir-glyph-system.md) is
implemented at source `a60b610`; independent T1–T4 reviews pass. The app bundles
40 attributed regular-outline glyphs with two normalized SVG stroke variants,
resolved through one semantic theme-aware adapter. App-authored Material glyphs
and the custom destination painter are removed; generated catalog ExpansionTile
and dropdown icons remain framework-owned exceptions. Navigation and product data
behavior are unchanged. Mapping and provenance are documented in the
[public Iconoir source guide](../../app/tool/iconoir/README.md).

Host qualification passes: 2,273 Flutter tests, two expected optional live-
connection skips; five asset checks; 20 visual checks across two themes, five
sizes, actual screen controls and RTL. Ten entrance-fix tests passed before the
clean full-suite run. Dependency resolution, analysis and check-only formatting
(451 files, zero changes) pass. Linux/debug APK builds pass. Scoped native
icon/workout smoke passes on Android emulator (API 36) at source `a60b610`
(1080×2400, density 420; APK SHA-256
`4e583f38f66e31bd930c49445e145ff1a4b0021db43ec54917777df172a6702a`): offline
start through workout finish, History retained after light-theme switch/relaunch,
and both-theme captures confirmed glyph size/state. No Flutter/AndroidRuntime
errors. Keyboard activation bypassed the existing Create Exercise footer overlap
with navigation center taps (layout unchanged since `09cc85c`); this is separate
from Iconoir. Backup/restore, notification denial/actions, physical device,
release and Animus flows remain unrun. Publication awaits exact-range owner review.

## Licensing scope — 2026-11-04

The [approved licensing policy](../plans/2026-11-04-copyleft-licensing-and-publication.md)
uses AGPL-3.0-only for new owner-controlled software after public base
`9366452b51e8d9f43a96ed361241ba90337dbc33` and CC BY-SA 4.0 for the 760 shipped
owner exercise illustrations. The exact legacy MIT grant and third-party/font
notices remain available. Both licenses allow compliant commercial reuse;
separate owner-controlled exceptions remain optional. See the
[current licensing contract](licensing.md) for scope and contributor limits.

Official AGPL/CC text byte-identity and exact public-base MIT checks PASS.
All 760 image hashes (137,208,116 bytes), 15 third-party/font/attribution notices
and 2,692 tracked runtime/build/asset paths retain their bytes, modes and symlink
targets against reviewed runtime `88b0d2e`. Both media preparation validators,
their 14 Python tests, local notice links and notice/document whitespace checks
PASS. The official CC text retains its publisher's extra blank line at EOF;
byte identity takes precedence over that single upstream whitespace warning. The
unchanged runtime's existing full-suite, analysis and format evidence retains
its scope; no runtime or asset regeneration was needed.

Private-history preservation and pre-replacement snapshot proof PASS: the full
bundle reopens in an empty repository, the candidate has one public-base parent,
all 74 old unpublished commits are excluded from its ancestry, and its tree
matches the qualified source. Fifteen policy/doc paths change; 2,932 other paths
retain their bytes and modes. Independent preliminary T2 review PASSes. The
publication guard's 16 fixture cases PASS, including real publisher fetch/dry-run
operation under Git's actual ref lock. Final identities are rechecked before
the guarded local-main transition and publication handoff.

These approved terms supersede the artwork licensing hold recorded below.
Publication remains on hold pending the reviewed snapshot and final owner
direction. Dated runtime receipts retain their original SHAs and scope; this
policy change does not add device, release or anatomical qualification.

## 3D muscle exploration — 2026-11-04

The [approved plan](../plans/2026-11-04-explore-muscles-3d.md) is implemented at
`7f508a2`. Explore muscles reuses the chosen character body: tap a visible mapped
region to select/highlight its browse group, drag horizontally to turn, or use
Front/Back. Show exercises applies the selection through the existing filter.
All thirteen groups retain labeled native list controls; the five unmapped
groups remain list-only (superseded by the 2026-11-06 thirteen-region section). Selection uses separate categorical color, not workload.
Unavailable artwork retains the list, confirmation and retry; model asset staging
and redistribution boundaries remain unchanged.

Independent T1/T2 review PASSes with no findings. The affected Flutter suite
PASSes 247 tests, zero skips; analysis reports zero issues and formatting is clean.
Runtime/material/native bridge checks PASS. Actual approved-model host Chromium
WebGL proof PASSes 12 cases and 122,460 coordinate/rejection assertions across
both body styles, themes and front/oblique/back views. Batched host captures
verify fallback, loading/error and German 320dp/2x list layout.
The opted-in local debug Android build PASSes with a disposable signer.
These qualify source, host rendering and compilation; Android touch/lifecycle
acceptance remains unrun. No device installation or public publication occurred.

## Owner exercise artwork — 2026-11-04

The [approved artwork plan](../plans/2026-11-04-exercise-artwork.md) is implemented
at `7c7348c`. All **760 current catalog variants** resolve to one technically
reviewed, locally bundled owner illustration, guarded by exact revision,
equipment and facets. Original silver/coral colors and black backgrounds remain
intact. Optional Workout Guide positions retain their separate credits/license.
(Superseded 2026-11-08: Workout Guide positions are no longer shown or bundled.)
Custom or incompatible identities keep the existing fallback.

All 760 lossless WebPs decode at 640×640, totaling **137,208,116 bytes**.
Manifest SHA-256 is
`243e34ccf80b5fd1b9ea03135851d3cea3b717b7e15207d223b2b3949024cd4f`.
Seven inspected source crops and four corrected illustrations resolve the
flagged cases. Duplicate comparison selects the straight-arm illustration for
high plank. These are technical identity/extraction reviews, not muscle evidence
or an assertion of owner artwork approval.

At `7c7348c`, catalog/artwork/picker/shared-sheet tests PASS **271, zero skips**;
the two preparation suites PASS **14**; full analysis PASSes with zero issues and
check-only formatting PASSes across 498 files with zero changes.
Manifest, generated registrations, exact catalog coverage, image hashes and
actual Flutter image decoding agree. Final host captures cover both themes,
normal and narrow/large text, and EN/IT/DE/ES. Independent T1, fix-diff and T2
reviews PASS with no remaining findings.

The normal Dev Android debug build PASSes. Its APK SHA-256 is
`7b209af72973313589bb2870605431553844014a4dc0dadb7153165c98405872`
(330,801,769 bytes); the packaged manifest and all 760 image hashes match source.
This build used a fresh disposable debug signer. Android visual/device checks,
installation and public publication were not performed. Artwork redistribution
terms remain pending owner direction; [the media contract](exercise-media.md)
and asset notice keep them separate from the existing software and guide terms.

## Consolidated development baseline — 2026-11-03

The [approved consolidation](../plans/2026-11-03-consolidated-development.md)
preserves both reviewed feature heads, `eaaef350` (UI/history/catalog/media) and
`d087c80` (foreground recovery), plus current public base `9366452`, through
merge commits. Runtime shutdown keeps retryable/idempotent closure and drains
sender, recovery review and API evidence before SQLite closes. All four locales
retain both media attribution and recovery review copy. Schema 6 preserves the
forward-only migration and uncertain-intent barriers; historical schema-5
migration fixtures remain unchanged.

At `11fd1bf`, the pinned full host suite PASSes **2,515 tests, 0 failures, 3
skips**. The skips require an explicit disposable paired recovery fixture, a
private live connection fixture, and its entry-only variant. They are not live
qualification. Analyzer PASSes with zero issues; check-only formatting PASSes
with zero changes across 495 files. Affected tests PASS 107 cases, including a
pending real HTTP probe followed by failed store closure and idempotent retry;
the final reserved-host fixture correction PASSes 30 cases. These focused counts
overlap the full suite.

Media integrity and all eight Python preparation tests PASS on unchanged asset
bytes: 196 exact mappings, 579 frames, source/runtime hashes and notices agree.
The catalog staging refresh preserves the original 734 variant identities while
adding 26; the media coverage below remains its dated initial subset.

This qualifies the combined source in Linux/synthetic host scope. The historical
paired recovery proof below applies to its exact API/client pair and does not
establish compatibility with another API. No new live provider/API campaign,
APK/device check, production recovery, release or publication was performed for
this consolidated head. Independent final integration and exact outgoing-range
review PASS at `05060c9`, no findings; the range from `9366452` has zero leak
findings and no new tags. Public publication requires exact-range owner approval.

## Offline exercise media — 2026-11-01

The [media integration](exercise-media.md) admits 196 exact variants and 579
checked poses from pinned Workout Guide source. Thumbnails preserve immediate
selection; optional details retain manual positions, existing actions and offline
creator/license/source credit. Original SVG masters remain available for later
adaptation; unknown variants and custom/legacy exercises inherit no media.

At `cacb0c5`, integrated catalog/media/shared-sheet tests PASS **221**, no skips.
Final `5c7f8b2` adds behavior-preserving analyzer cleanups and strict verifier
format normalization: eight Python tests, asset integrity, analyzer (zero issues)
and full formatting (468 files, no changes) PASS. Independent M1/M2 and fix
reviews PASS, no findings. Actual Flutter host renders cover dark/light at
412dp/1× and EN/IT/DE/ES at 320dp/2×; Android visual/device checks remain UNRUN.

Owner-authorized phone installation subsequently PASSed on Nothing A024. The
optimized ARM64 Dev APK from `4ebf071` has SHA-256
`f6be7ff597f5f1363362f2159bb3f8e0ae04f47a84a98d3cbd5828e88bcc7fcf`.
The installed certificate matches; all 579 frames and 27 existing catalog/body/font
assets were verified. In-place update retained app ID/first-install identity;
device APK hash, launch and running process PASS. No data clear or personal UI/store
inspection occurred. This establishes installation/launch, not Android visual review.

## Unpublished recovery checkpoint — 2026-11-01

[Recovery plan](../plans/2026-10-30-animus-recovery.md) C-T1/C-T2 independently PASS;
C-T3 passes review through the two minor corrections at `36a8d89`. Expanded host
checks: 313 PASS / 2 opt-in skips; affected checks: 39 PASS; crash assertions: 3 PASS;
analyzer: 0 issues. These counts overlap. Bounded synthetic large-text visual check PASS.

C-T4 paired host qualification PASS at API
`7d83a1b39ee7bcd5a37de0e63ab99cfdc2cd13a1` and client
`3c6086d375598b696c973248a81329802c7892b6`. The
paired recovery tests (`app/test/animus/paired_recovery_integration_test.dart`, removed 2026-12-22)
pass **2 tests, 0 skips**, including **27 acceptance checks**. The campaign uses
actual loopback HTTP, PostgreSQL dump/restore and disposable SQLite with
`native-workout-v1` and `workout_finish_definition_bases_v1` (the native send's
capability; the catalog send needs `workout_catalog_sets_v1`). Its two owned
container/network resources were removed; independent exact-ID and namespace
checks confirmed no resources remained.

Actual checks cover surviving and missing old receipts, revoked/reissued grants
and current-generation readers, finite comparison and explicit adoption, an injected
SQLite adoption COMMIT failure and real reopen, and one scoped reviewed retry preserving
the original operation ID, request bytes/hash and O. A genuine old HTTP response
delivered to the sender after recovery staging becomes new evidence for its original exchange
without changing outcomes or the active view. Verified backup/restore preserves
request and response evidence. A backup taken before attachment keeps unknown
old send history blocked even at unchanged server G; new unrelated work can
prepare after adoption.

C-T4 newly seeds native exercise/workout records and a draft BLOB. Full-archive
catalog, prescription and original-evidence preservation inherits the unchanged
C-T1/C-T3 real-SQLite evidence above; those rows were not newly seeded in this
paired campaign. An attachment already bound to another local store generation
remains unsupported and blocked after restore; no rebind is qualified.

The proof policy is a synthetic test fixture. Production authentication-policy activation,
provider account/credential lifecycle, APK/phone recovery, production recovery
and publication remain unqualified. Final integrated C1–C7 review PASS on November 1,
including the four-guide documentation fix re-check; delivery remains pending.

## Current-main and selected-send integration — 2026-10-30

The current-main integration retains schema 5 catalog execution, flexible
prescriptions, discovery and typed History alongside the separately confirmed
native weighted-workout sender. The catalog boundary of that date was recorded in
the selected-send contract, which the [catalog send contract](animus-workout-upload.md)
replaced on 2026-12-16.
The ordinary editor/repository defaults through a real controller and schema-5
SQLite finish match new actual synthetic API definition/finish/read captures.
All eight typed profiles retain complete evidence and remain local before any
dependency write; generic native actions carrying typed execution definitions
are also refused without changing their evidence.

The bounded integration regression batch passes 143 tests, followed by 34
sender/canonical checks after the positive current-default handler fixtures were
added; these counts overlap. Whole-app analysis reports zero issues. Existing
catalog staging and APK guard suites pass 38 checks. These are source/host checks.
The combined normal Dev debug catalog/connection build retains the current
catalog assets and normal network manifest; isolated trial/preview restrictions
remain closed. Independent integration review and a fresh combined APK/device
check remain pending. Earlier login/send/lost-ack and device observations below
retain their exact source scope and do not qualify the merged catalog build.

## Selected-workout live proof — 2026-10-30

The [selected-workout plan](../plans/2026-10-29-selected-workout-send.md) has
independent T1–T3 and bounded client-fix review PASS. Its integrated runtime
proof and independent integrated A1–A8 final acceptance review PASS with no
findings on 2026-10-30. The configured
Dev/debug x86_64 APK uses source `a57a90f26464a25b3a06c7051c5b21e569cfd203`,
SHA-256 `0a36bb59faafe236812286e206c24c7cf5b75f75df87ec079e6e76b3238125a6`.

On a fresh Android 36 emulator, a workout was finished locally before connection,
then Firefox 159 performed the actual provider login and custom-scheme return.
The app confirmed the synthetic account/data space and made a real authorized
read. After a diagnosed absent-notes bug and reviewed client-only correction,
a new explicit native finish sent one selected workout with the acknowledged
exercise definition. Its 42 elapsed seconds and recorded CET/+01:00 instant,
saved day, `20.0` kg × 8, RIR 1, set order and pinned definition revision were
preserved; the API returns one rounded minute. Exact local seconds remain intact.

The relay withheld one actual successful finish response after remote commit.
The UI showed **Saved locally / Send result uncertain**. An explicit UI retry
sent the same 4,654 bytes with the same operation/target and SHA-256
`96cec16207eed477ec789a563775bd7b1d12e28d3269bd583ca267e474f4c4ed`.
The API returned `replayed: true`, its original record/position and an exact
200 read-back; the UI showed **Sent to Animus · copy verified**. The synthetic
remote workout count was 2 → 3 → 3 across send/lost-return/retry.

Removing only the required capability from the actual discovery response caused
zero dependency/workout POSTs. This controlled modified-discovery check does
not claim an older server binary. The original rejected workout/operation
returned 404; its immutable actions, attempts, outcomes and frozen selection
remain unchanged with retry disabled. Creating the new selection advanced only
attachment revision/time metadata, preserving the scoped attachment payload.

Focused source/UI/recovery checks and configured APK build pass. Wrong-account,
revocation, restore/generation and local COMMIT fences use the reviewed production
SQLite/captured-protocol seams; they were not another live Android campaign.
This Android login used the synthetic password flow. Prior hosted-method evidence
was reused; no Android passkey/signup qualification is claimed. All six private body
assets and their manifest were verified in the APK; **Artwork unavailable** was
observed with Swiftshader, so renderer/physical-device behavior is unqualified.
Phone work is **UNRUN**. No owner history, server planning/rollout, authority
activation, release or public push is implied.

## Selected-workout public contract T1 — 2026-10-30

T1 of the [selected-workout plan](../plans/2026-10-29-selected-workout-send.md)
is independently accepted PASS with no findings. The
[public mapping and fixtures](animus-workout-upload.md) retain 42 actual
synthetic HTTP cases through the configured provider/API and 17 measured typed
canonical commands. Three focused fixture integrity/mapping/replay tests pass.
Date/offset, exact decimal/null values, session order, definition pins, stale
conflict without writes, same-request replay after a later edit and current
scope/grant/reserved-source denials are covered.

The actual duration is 601 input seconds → 10 remote rounded minutes; exact
local elapsed remains preserved. This dated T1 evidence proves the public API contract. The later selected-workout
live proof above records sender, durability and Android coverage at its named
source; it does not qualify the later catalog integration or physical device.
Owner-history, server rollout and publication remain separate gates.

## Exercise discovery usability — 2026-10-30

The [approved usability plan](../plans/2026-10-29-muscle-guided-exercise-discovery.md)
is in progress. T1 `7f3d9d0` and T2 input plumbing `7ba38cb` passed independent
source review. T1's catalog/UI run passed 41 tests before its final nickname fix;
the final real-store naming regression passed separately and analyzer reported no issues.
T2 passed six focused Dart tests, 11 staging tests and 16 APK guard tests, including
missing/invalid classifications, exact input bindings and redirected staging rejection.
T3 `e3b38a3` passed independent review, 31 catalog tests and an ignored full-candidate
probe across all four locales. Group membership/role partitions, admitted children,
equipment and explicit group actions matched the pinned classification input.
Private mapping review passed: all entries accounted for; unresolved entries remain explicit.
T4 `39ae615` passed independent review, 40 picker tests and two repaired existing
journey regressions. T5 `4a8386b` passed independent review, seven setup-caller tests,
nine shared-sheet tests and 380 affected session/live-layout tests. The 320dp/2×
long-context setup overflow is fixed with opt-in title scrolling; ordinary sheets
retain their pinned headings. The four locales across both widths, text scales and
themes are covered by 32 picker cases. Counts overlap, not one combined total.
Final combined catalog suite: 96 PASS, zero skipped. Analyzer: zero issues;
formatting: zero changes across 424 files. ARM64 Gradle build and exact staged-asset,
ELF/current-JNI guards PASS at source `4a8386b`; package/signature checks confirm
the isolated trial identity, disposable signer and absent INTERNET permission.
APK SHA-256: `de20e8246cbed8582b35617c34d9fb30eabbbdc0ee534841b50e211d98c43d6c`.
Native
layout/TalkBack, owner comparison and public delivery are UNRUN for this change.
Ordinary profiles and the trial's disabled Finish/RAM-only boundary remain unchanged.

## Exercise catalog native trial — 2026-10-29

The [approved plan](../plans/2026-10-29-exercise-catalog-integration.md) has
completed T0–T2 with implementation and independent task reviews passing. The
coherent T0 base is `41bfbe3`, including entry polish `3164f4e`, prescriptions
`7015bbb` and the prepared store v4 handoff. The private candidate has 143
families, 734 variants and eight profiles, projection SHA-256
`8cc806c7adc3790895d8086dcf63ecd174475bb4f74e2e717cce6d1b6ca67f96`. Twelve
synthetic tests, 531 queries and 293 admission checks passed locale-policy
reference parity. Matching supports the documented Latin repertoire, with no
general NFKC claim. T2 passed 23 focused UI tests and independent reviews
`789c0d5`/`1f2cc11`. T0 storage passed eight tests at `1808e5d`; the 173-check
consolidated suite passed at `4e152f4` before two additional provider tests.
Existing session (86) and entry/prescription baseline (46) suites passed at their
recorded SHAs in private receipts.

T3's x86_64 native UI checkpoint is **reviewed** at source
`d427235c45f166ff8886816500b030a6c39f7445`. Fix-only review from `1808e5d` to
this source passed. Final affected consolidated checks passed: 177 tests, zero
skipped, 51 seconds; whole-app analyze reported zero issues; Python
candidate-staging checks passed 7/7. x86_64 and ARM64 builds passed. Both APKs'
package identity, signer, removed INTERNET permission and candidate projection digest
were verified. The x86_64 APK SHA-256 is
`78e63f92c596543007aa4d471d27e5fd014b1af2ade4c59aa509bd8d3c477a54`; ARM64 APK
SHA-256 is `0f969be54674f3fc3ae2028fc19f72333df26e03321c408d5ab03a502814e726`
(156,780,457 bytes); this ARM64 artifact was subsequently **rejected**, as below.

Native checks confirmed localized selection, two saved routine slots, upcoming-only
equipment changes preserving the old pending set, timer continuity and typed
30-second plank summary. Rest-next uses Plank + Duration seconds 30; the false
20kg×8 and placeholder PR are gone, and all-done next content is empty. At 320dp,
2× text and visible IME, custom fallback confirmed query prefill and return. Native
confirmation verified the full “Carico kg + Ripetizioni” label wraps, Back hides
the IME and Add remains accessible. The last custom picker action ended at y=2175,
above the navigation bar at y=2208. Finish stays disabled in the isolated trial.

Fresh native finish visual review disposition is **SHIP**, with no material fixes.
Six required screens were reviewed, including EN-dark RDL, IT-light Lento,
320dp/2× custom form with IME and after Back with Add visible, typed plank with 30-second next,
and native bottom placement for the custom action. All five contract sections were
valid. The reviewer used a fresh generic fallback because the dedicated agent type
was unavailable. Owner hands-on feedback remains pending.

The design documenter completed with no changes and confirmed the established
system was preserved. An emulator graphics capture initially failed on color
buffers. After restart with Vulkan disabled, the emulator booted and came online
after about three minutes; valid captures were then obtained. No source fix was
needed for this environment issue. Trial metadata is RAM-only, Finish is disabled,
and no owner profile was accessed or migrated. Cold resume/recovery, hardware
performance and durable T4–T6 qualification
remain untested. Evidence and artifacts remain in ignored private receipts; no
public push or publication occurred.

The public-doc checker retains two unchanged MakeHuman links to missing
`LICENSE.CODE.md` and `LICENSE.ASSETS.md` from baseline; they are outside this change.

### Pre-installation correction

Later inspection of that exact ARM64 hash found SQLite and pool libraries only
under x86_64, despite the ARM64 Flutter engine and native-asset manifest. It and
the affected aligned rebuilds were quarantined and never installed. The x86_64
emulator observations and source reviews remain valid. Correct ARM64 ELF files
existed in Flutter's JNI output; stale Gradle merge/strip outputs entered the APK.
The trial build now requires matching selected-ABI ELF headers, native mappings
and current generated SQLite/pool hashes before naming an APK. Eleven synthetic
APK checks and seven staging checks pass; CI runs both sets.

The SQLite close correction also exposed fake-time cleanup in the existing
weight-sheet tests. Main's real-zone database fixture correction is retained
unchanged; all six cases and assertions remain. The interrupted
full run is failed, not a qualification. The serial ARM64 rebuild at `466993a`
passes the mandatory ABI/current-JNI-hash guard, package, signature, no-network
and catalog-digest checks. Flutter, SQLite and pool are all AArch64 ELF183.
APK SHA-256: `7ed96a8a1bd47d952650a676a14b27216da7ac0b45f9f7c327fe5bf3dc80a452`
(102,074,213 bytes). Final CI and the main merge remain pending; the owner
explicitly retained installation after merge.

## First-use visual polish — 2026-10-29

The [approved plan](../plans/2026-10-29-entry-visual-polish.md) is complete at `da3a7392f8a6c88908fb4eb256e3828602deae95`: a large bounded character-logo opening hands off to concise entry choices, signup is one full actionable sentence, and local setup uses deliberate spacing. Tap skip, reduced motion, lifecycle and hidden keyboard-focus handling are covered. Existing-profile bypass, auth, store/recovery and native resume behavior remain unchanged.
53 focused regressions, five final opening/visual checks, six post-fix opening tests, analyzer (zero issues), named formatting and final debug/optimized ARM64 APK builds PASS. These counts overlap. Independent source/visual review and keyboard fix-only recheck PASS with no remaining findings. Twenty-two actual synthetic Flutter captures cover both themes, opening/entry/local/unavailable and 320dp/200% German layouts.
Optimized Dev APK SHA256 `a461c882fe9efae518d55e5964337ac2d25de9b03d6293a90bc6dfa9e522f9ae` was installed in place and opened on Nothing A024, with the matching development signer, four entry frames and six private body assets verified. No uninstall, data clear, owner-store/UI inspection, provider change or public push. Physical animation/performance was not measured; future artwork remains deferred.

## Animus sign-in and optional offline onboarding — 2026-10-28

The [approved onboarding plan](../plans/2026-10-28-animus-login-onboarding.md)
adds a first-use choice: Sign in to Animus, Create one when hosted enrollment is
configured, or Go fully offline. Offline opens Start new/Restore backup with
Back; cancelling the picker stays on those choices. Existing and restored
profiles open directly. No authentication, browser, secret-store or network work
runs before an explicit action. T1 authentication, T2 entry lifecycle and T3 UI
have independent review PASS, including the required focused corrections. Final
independent A1–A6 review is **PASS with no findings** for the owner-amended scope;
the reviewer verified the hosted-method receipts and entry/native identities.

Sign-in reserves an identity outside the fresh restore target. Account/space
confirmation creates and verifies that exact local identity/store generation
before retaining a session or reading the API. Cancellation and offline selection
fence staged callbacks before exposing fresh local/restore choices. If the local
profile was created but secret retention fails, Continue offline opens that same
profile; it never offers a fresh restore over it. Interrupted restore and entry
recovery preserve their original bytes. Profile retains connection controls after
offline setup.

| Executed coverage | Measured result |
| --- | --- |
| Broad app regression at `8ee61a8` | **1,828 passed, one opt-in skip, 89 seconds**; analyzer **0 issues**. This run precedes the later focused theme/scroll corrections and live-entry test addition. |
| Production entry UI at `ca0f2e5` | **11 focused tests passed**, scoped analyzer **0 issues**. The actual first-start app follows system light/dark settings; entry/Back transitions start at scroll offset zero, and picker cancellation preserves the offline step. Four-locale 320dp/2× and interrupted-restore coverage remains in the focused UI/restore suite. |
| Android native first-use confirmation at `ca0f2e5` | **PASS** in a disposable x86_64 emulator: 412×892 dark/1× and 320×640 light/2× captures, entry/offline/Back navigation, no profile/database before a choice, Start new creating the local profile/database, and restart returning to the app. |
| Native artifact identity | Dev/debug APK SHA-256 `fe39b202a51f5ddeadc25ef6a282dd786ab2e76b4f28d3f53e5bd8303b6f06bf`. The configuration was synthetic; these captures make no live-API claim. |
| Hosted methods on Authentik `2026.8.3` | **14 check groups passed**: synthetic signup and OIDC return, S256/single-use code checks, email/password login, resident passkey enrollment/passwordless assertion, and required passkey second factor. The required-MFA synthetic policy stopped password-only login and denied the passwordless bypass. |
| Production Dart password and signup intents | **Both authentication-only runs passed** through the actual SDK and Linux callback listener against the loopback provider. Each made one code exchange, zero refreshes/API reads, opened no workout store and retained no session; the validated account remained awaiting confirmation. |
| Integrated entry and API at `b835459` | **16/16 checks passed in 14 seconds** using the production entry lifecycle, OIDC SDK, Linux callback listener, HTTP/probe and production Go authorization/API handler. Two code exchanges and two definition reads returned `200`. The reserved store remained owned through runtime handoff; local datasets/outbox stayed empty, and Profile disconnect/reconnect required fresh confirmation while preserving local identity. |

The integrated transport run retained secrets in memory; OS-secret behavior has
separate native adapter evidence in the connection section below. Its synthetic
local storage was removed, the API process stopped, the fixture/schema reclaimed
and private fixture inputs removed. The newer live-entry case ran separately
from the broad suite; its older long connection case was deliberately skipped.

Email/password and passkeys are the requested hosted methods. Six-digit
passwordless email is **DEFERRED by owner direction** and is not advertised or
enabled. Hosted signup, password and passkey checks passed within the fixture
scope above; final independent A1–A6 review passed with these same limits.
Provider setup owns credentials, enrollment and MFA policy; Alkion collects no
passwords, passkeys or email codes. Final infrastructure cleanup **PASS**:
owned disposable provider/database containers, networks, volumes and private
inputs were removed; Go/schema/handshake resources were cleared, the emulator
was stopped, and existing resources were left untouched.

Passkey proof used localhost and isolated Chromium headless-shell revision 1248
with a virtual CTAP2 resident credential and required user verification. The
production Dart password/signup checks used their exact `127.0.0.1` issuer.
Required MFA was tested through a supplemental fixture flow and a synthetic
account policy, not an audit of owner or production policy. The synthetic signup
example creates a disposable provider account but does not verify email
ownership, uses no SMTP and provisions no workout grants. These results do not
qualify a physical authenticator or phone, production email/account provisioning,
or every provider login route.

The native confirmation qualifies these synthetic first-use screens and offline
startup only. No physical phone, owner profile, body artwork, production mail,
server synchronization, deployment, release or publication was qualified. Body
assets were not staged for these artifacts. Work and artifacts remain local;
no public push or deployment occurred.

## Optional Animus connection — 2026-10-28

The [approved connection plan](../plans/2026-10-28-animus-connection-foundation.md)
implements optional Profile browser sign-in, explicit account/space confirmation,
scoped session handling and one authorized definitions read. T1–T4 and their
required fixes have independent review PASS. The connection remains disabled
without explicit setup; local startup performs no auth, browser, key-store or
network work. Sender, replica download and summary activation remain disabled.
Runtime/client source is `93215b3`. Final independent A1–A6 review PASS verified
the source, native helper/binary/APK identities and actual Linux/Android receipts
with no findings. Existing API contract check/smoke PASS evidence is reused
because production server source is unchanged.

The opt-in `test/animus/live_connection_integration_test.dart` passed **23/23
real checks in 76 seconds** through pinned Make/FVM. It used fresh synthetic
provider accounts, two public clients with direct reader registrations, the
production OIDC adapter/SDK and HTTP/probe, and the production API handler.
Production authentication generated S256 code flow and validated the real
provider's signed identity through discovery, token exchange and JWK retrieval.
The real Linux browser adapter received the provider-issued callback through
its actual loopback listener; a private test launcher drove provider login and
consent. No app password UI, forged JWT or fake auth port supplied this proof.

| Executed coverage | Measured result |
| --- | --- |
| Login, confirmation and direct read | Login remained staged with no retained secret or API read; confirmation produced a validated `200`; disconnect fenced reads and reconnect required confirmation. |
| Genuine short-lived expiry | Idle expiry produced no auth/API request; explicit verification performed one refresh and a successful read. |
| Real access revocation | The API returned `401`; one explicit refresh and one retry restored the read. |
| Grant and reader revocation | Actual fixture revocation returned `403`; restored grant read succeeded. A revoked reader stayed denied after replacement; fresh admission configuration required reconnect and then read successfully. |
| Wrong space and another real account | Both were denied with `403`; the new identity was staged without inheriting the prior connection or making a pre-confirmation API request. |
| Offline restart and lifecycle fences | Offline stayed distinctly unavailable on explicit restore. Cancel, close and generation replacement prevented delayed browser callbacks from exchanging a code or reading the API. |
| Focused checks | Auth/browser/controller: 55 passed; probe validation: 25 passed; Profile/runtime: 12 passed. Scoped T5 analysis: 0 issues; owned formatting and diff whitespace checks passed. |
| Linux native adapter checkpoint | PASS on X11 with actual OS Secret Service storage and an external browser callback. Synthetic marker write/read, generation isolation and verified deletion all passed. |
| Android native adapter checkpoint | PASS in an explicitly selected fresh x86_64 emulator with the stock WebView browser and OS callback return. Keystore storage, generation isolation and verified deletion all passed. |

This real transport run used in-memory secret storage and opened no local
workout store. Separate native runs used the cleanup-verified standalone helper
at SHA-256 `4e8eb45bd617b7c2c073efe95eb2baa6e5d7b291664f98197d5885170abb8ff8`.
They qualified actual OS storage and browser/callback transport with a
noncredential callback; neither opened a local store nor performed real OIDC
login. The provider/API integration above supplies the real authentication
evidence. These bounded runs do not qualify every browser, OS version, keyring
configuration or physical device. Existing local workout evidence below and
focused runtime/UI checks retain their stated scope.

Final full-suite confirmation **PASS: 1,796 passed, one skipped, 85 seconds**.
The skip is the opt-in live integration, executed separately above with 23/23
checks passing. The first broad run's obsolete ban on the now-approved
secure-storage dependency was corrected; eight focused identity/isolation tests
and the final broad run passed. Final analysis reports zero issues. The
approved connection slice and final independent review are complete within
the stated synthetic scope.

No phone, owner profile, production grant, replica, outbox send, snapshot or
whole-history coverage was exercised. The test-owned API server stopped, its
fixture/schema was reclaimed, and the disposable provider, database and private
inputs were removed. Cleanup confirmed that existing resources were untouched.

See the [connection guide](animus-connection.md) for public setup and the generic
live fixture contract. The R3 two-device and sender/replica conformance gates
below remain UNRUN; this read-only connection slice does not satisfy them.

## Flexible prescriptions and reusable workout days (2026-10-29)

The owner-approved [plan](../plans/2026-10-28-flexible-training-prescriptions.md)
and [contract](../specs/2026-10-28-flexible-training-prescriptions.md) are
implemented and independently accepted at source `c0b086263c9ce958cf970f07957fa6f27453b19c`.
Final integrated A1–A12 review PASS, no remaining findings within the recorded
Linux/synthetic qualification scope.

Exercise starting weight and reusable training defaults are optional under a
collapsed Advanced section. Fixed reps render as `3×8`; ranges render as
`3×8–12`. Profile training preferences initialize new items without rewriting
saved prescriptions, open editors or workouts. RIR targets and observations stay
separate: new actual working sets start without RIR, logging does not require it,
and manual entry/clear preserves known zero and untouched older observations.
Weekday assignment is optional through Add/Change/Remove.

Saved workout days can be enabled or disabled independently. Inactive days remain
editable and reusable in Plan; only active days enter fresh-workout choices and
planned previews. Rotation retains the full saved ordering, including an inactive
last-trained anchor. Committed launch eligibility rejects stale inactive choices;
already admitted, minimized and historical workouts still resume and finish.

Forward schema v4 preserves frozen v1–v3 migration evidence, adds explicit slot
RIR policy and day activation, and retains atomic revision/action/outbox writes.
Native backup/restore preserves these choices. Frozen legacy compatibility export
refuses settings it cannot represent and directs the user to native backup.
Unknown/partial source values remain evidence until explicit repair. Retried
status actions preserve exact intent on uncertain outcomes; a definite revision
rejection requires a new explicit action against the current day. Pending numeric
input commits before mode changes, clear actions and disclosure collapse.

| Check | Result and source |
| --- | --- |
| `make -C app test TEST=--concurrency=2` | PASS: 1,786 tests, 0 skipped, 483 s at `c0b0862`. |
| `make -C app analyze` | PASS: 0 issues at `c0b0862`. |
| `make -C app format` | PASS: 369 files, 0 changes at `c0b0862`. |
| `make -C app build` | PASS: Linux bundle, 24 s at `c0b0862`; no application launch or installation. |
| Driver, transfer and backup recovery tools | PASS at `7015bbb`; their exercised runtime inputs are unchanged by the later UI/test fixes. |
| Selected current domain/workflow store recovery cases | PASS: 59 cases at `52981cc`, after correcting the probe's current-schema admission; historical migration probes stay frozen. |
| Widget visual/layout/semantics checks | Batched dark/light 320/412dp and enlarged-text renders inspected, with one correction/confirmation pass; EN/DE/ES/IT layout and interaction assertions pass. |

Delivery recovery correction: the old SQLite stack demonstrably left a failed
prepared COMMIT statement holding WAL/SHM files after reported close. The scoped
update uses sqlite_async 0.14.7, sqlite3_connection_pool 0.2.15, sqlite3 3.5.0
(native SQLite 3.53.3), and required sqlite3_web 0.9.5; other locked packages stay
unchanged. The close regression fails on the old stack and passes on the update.
Both close regressions plus preference, domain and status cases pass (45 tests).
Fresh native qualification passes: driver 13, store 59, transfer four crash
boundaries plus split control, and backup 26 cases. Current producer receipts
name the corrected stack; dated evidence remains unchanged. All admission,
integrity and exact-intent checks remain in force. This proves the corrected
close boundary; the original masked CI exception remains an inference, and
combined-head CI must pass before merge.

All fixtures and storage were disposable and synthetic. This acceptance does not
establish physical Android/IME/back/lifecycle behavior: device interaction is
**UNRUN** for this change. Owner-data transfer, synchronization, deployment,
publication, signing and release are outside this qualification.

## UI refactor native adoption (2026-10-22)

T2–T5 of the [approved UI plan](../plans/2026-10-21-ui-design-system-refactor.md)
are complete at source `afdf9cae3982a0579505efe676e0bf2cf16d1fb3`, app tree
`87bd907f6b4ba99f54a24abb6bb10b4f590649a8`. Foundations `97e558c`, browsing
and navigation `71754db`, and workout/system surfaces `6e5f7e0` received
independent review PASS, no findings. Integration `4ce21f1`, enlarged-text
`f5cc184` and final ruler/RIR `afdf9ca` fixes received independent fix review
PASS, no findings. T5 independent acceptance PASS, no findings within scope:
artifact fonts/hash/code identity, final light captures and earlier dark/2×
captures were verified. Final dark Today/Profile were also confirmed at
`afdf9ca`; the scratch emulator is stopped.

The native app now uses neutral black/white themes, locally bundled real Space
Grotesk 400/500 and Space Mono 400, 8/12/16 corners, sparse square dots in gaps,
and Progress · History · Today · Plan · Profile navigation with Start on Today.
The body contour stays unfilled because there is no supported focus mapping;
actual saved focus text remains, with no mock assignments. The rest line is 2px,
calibrated from `0:00` to the actual maximum, with a coral increment plus.
Rulers retain exact values, labels/guides and integer rep ticks; RIR has a quiet
checked selection. Browsing, workout, startup and recovery screens share the
system. Controllers, domain/store/schema and numeric formats are unchanged;
motion remains deferred.

| Check | Recorded result and scope |
| --- | --- |
| Second broad affected test run at `4ce21f1` | 1,016 passed, 21 failed. Subsequent focused rechecks closed all known failures: navigation 8, Today 7, session 11, shell 15, locale/volume 5 and Add exercise 1 passed. No all-green final broad run is claimed. |
| Final changed ruler/RIR/live-card tests at `afdf9ca` | PASS: 70 tests. |
| Analysis and check-only owned format at `afdf9ca` | PASS: 0 analyzer issues; 81 files checked, 0 changes. |
| Disposable synthetic Android emulator | Native 411dp dark/light and 2× text inspection at the preceding source; final ruler/RIR fix confirmed in native light theme. A separate same-source debug x86_64 APK ran on the emulator. |
| Manual synthetic workout | Typed 72.5kg, logged sets, extended 90s rest by 30s to 120s, minimized, changed theme, resumed and finished. Saved summary: 3 sets, 900kg, top set 72.5 × 8. |

Separate known observation: the synthetic run showed 1 PR live and 0 in the
summary in unchanged logic. PR persistence is not qualified; no follow-up scope
is approved.

The private ARM64 release-test APK is 23,679,872 bytes, SHA-256
`05a3fb7b466c981cade5ed0817bc6139d4f30cf9e205c7ed0c5390e1a09d29fd`.
Static inspection confirmed no Internet permission, non-debuggable release AOT
with no kernel blob, the same disposable debug signer, byte-exact bundled fonts,
compiled/merged library equality and stripped/packaged library equality. An
initial incremental build reused a stale library and was rejected; the fresh
build passed those identity checks. The ARM64 release APK was inspected, while
the emulator ran the separate debug x86_64 build. No phone installation, public
push, publication or main merge is claimed.

## UI refactor T1 visual proposal (2026-10-21)

This section records T1 at its dated source commits. Its pending-adoption and
unchanged-Flutter statements describe those historical web-only slices; current
native status is recorded above.

At `a431a63ce0ad41eba481cffff36cce902a9dcdaf`, the [Today/workout proposal](../design/ui-refactor-proposal/index.html) presents static synthetic compositions in both themes. Production Flutter code and the installed APK are unchanged. Owner visual review precedes T2–T5 adoption under the [approved plan](../plans/2026-10-21-ui-design-system-refactor.md).
JavaScript syntax, HTML/IDs/local links/SVG, CSS/font references, whitespace and font metadata/hash/license checks passed. Independent source/visual review passed with no findings; documentation consistency passed. Six static detector warnings were assessed as pinned typography or adequate slots/decorative marks; no blanket suppression was added.
Independent live review inspected dark/light renders at 1532×715 CSS pixels with 390×900 frames, including inner scrolling, fixed actions, exact 72.5, RIR 0–5, rest and lower content. Tool images were inspected; no durable screenshot files were exported. Native rendering/semantics, narrower/large-text layouts, other locales, empty/failure states, runtime behavior and final APK checks remain later work.

Owner-requested material refinement at `5fde84416aeb91d7671cf7aedbbf1d3922d74ad7` adds static square dots inside both app canvases and a compact source-derived Animus Möbius ASCII region on Today. Sparse 400ms glyph drift preserves geometry and source shading; controls and workout values stay steady. The original first-party SVG hash is verified unchanged.
JavaScript syntax, local references/IDs, whitespace and focused timer/lifecycle checks passed. Independent source and desktop dark/light visual review passed with no findings; coordinator verified Pause/Resume and live reduced-motion switching. HTML/CSS detector returned no findings under the previously scoped font/padding exceptions. No new suppression was added. Owner review still precedes Flutter adoption; native and broader layout checks remain later work.

The next owner-requested T1 experiment at `c787defd2b03a2e0dc339983fd407c9eecc0b4c9` replaces the incidental Möbius with a static sculptural full-body character map. Mock Upper A/B and Lower A/B presets distinguish primary/support regions; Custom has unfilled source contours, with front/back comparison and a complete text summary. The source PNG is unchanged at SHA-256 `3adbff9fee26530bef0d911259aa56f93d1e5d9df3649979d44edf6c1ded4211`; broad masks are illustrative, and covered glutes remain text-only.
Syntax, preset/mask/custom checks, local references/IDs, source hash and whitespace passed. HTML/CSS detector returned no findings with the existing scoped exceptions; no new suppression. One visual fix batch improved faint contours and narrow-title wrapping. Coordinator confirmation covered desktop and 390×844 browser dark/light, unfilled Custom and view switching; independent source/desktop visual review passed with no findings. Tool images only; no native or real heatmap qualification. The web mock awaits owner review; Flutter and installed APK remain unchanged.

At `891f7fff01eec4f6a2377cf4b89e01c0d13b8ff8`, the approved T1 component refinement adds a fixed 70% clipped rest-material band, exact neutral ruler readouts with matched tick geometry, a consistent button/SVG icon family and level labeled navigation. Narrow weight neighbors use a wider uniform tape with hidden outer labels. Body renderer, source asset, presets and JavaScript are unchanged; the stylesheet revision prevents stale CSS on ordinary refresh.
Syntax, references/IDs, whitespace, rest fraction and ruler geometry checks passed; HTML/CSS detector returned no findings under existing scoped exceptions, with no new suppression. One visual fix batch resolved narrow weight crowding and stylesheet caching. Independent source/live review passed with no findings: desktop 1532×715 and narrow 390×844, dark/light, rest, rulers, RIR, actions and navigation. Narrow readout/index centers align at about 182.5px; RIR slots are about 79×48px, navigation slots at least 64px high, and document width 375px stays inside 390px. No captured browser warnings/errors.
The owner accepted the body direction; the integrated component pair now awaits owner visual review before T2–T5. No native rendering, phone/APK, locale, enlarged-text or broader accessibility qualification is claimed. Production app and installed APK remain unchanged.

Owner correction at `ce1a5deb943ba7ee9b87ec3d29ac428a937a9187` replaces the rejected tick strip with the accepted progress study’s actual dense glyph ramp, stable pool and continuous shading, clipped at exactly 70% for the static 84/120 rest moment. The approved bar order is Progress, History, Today, Plan, Profile; Today is centered and Start is removed from the bar but retained in its workout card. Authored dot-grid destination pictograms adapt the official Nothing Weather reference; utility controls remain simple lines. No Nothing assets are bundled.
Syntax, font-ready/theme/pool geometry, local references/IDs, exact fraction, navigation order, unchanged body source and whitespace checks passed; detector returned no findings under existing scoped exceptions, with no new suppression. Coordinator desktop/narrow 390×844 dark/light review confirmed visible glyphs, exact 30% right clip, five roughly 66.75×68px slots, document width 375px and no captured console warnings/errors. Independent source and desktop dark/light review passed with no findings. No native routing, real timer, heatmap or APK qualification is claimed; integrated owner review remains pending.

Owner's next correction at `ea39cc5485233f8bc8c8d9d13c975fcef8020b89` halves the rest band to 14px with two coral glyph rows and replaces dot-grid destinations with authored 1.4-unit fine-line symbols. The Weather wind/UV diagrams inform the line discipline; no reference assets, fabricated scales or extra metrics are introduced. Exact 84/120, 70% clipping, readout, body map and workout controls remain intact.
Syntax and whitespace passed; HTML/CSS detector returned no findings under existing scoped exceptions, with no new suppression. Coordinator desktop and 390×844 dark/light review confirmed the material, readable icons/labels, roughly 66.75×68px narrow navigation slots, 375px document width and no captured warnings/errors. Independent source and fresh desktop visual review PASS, no findings. Web proposal only; owner visual review still precedes Flutter adoption.

The owner rejected the rest glyph rows as unnecessary. At `1a4b6878eee175f761bf61ea5a8b75bee6749401`, a plain 2px coral line replaces them and the unused renderer is deleted. Exact 70% progress, 84/120 semantics, timer and rest actions are preserved. Local-reference/whitespace checks passed; detector returned no findings with no new suppression. Desktop dark and 390×844 light visual checks passed with no captured warnings/errors; independent fix review PASS, no findings. This remains a static web proposal awaiting owner visual confirmation.

At `4c813c7265b6b9775c79e097f8121aba59c0217c`, the owner's control study adds a coral increment plus, dotted Weight/Reps field markers and label leaders, tiered ruler type/ticks, and a remaining-time scale with 15-second ticks and 0:00/2:00 endpoints. Add exercise alone receives a bracket-plus drawing; directional chevrons remain. Exact values, scale geometry, body illustration, navigation and workout controls are preserved.
Local references/IDs/SVG targets, fraction/tick math, actual font spacing and whitespace passed; detector returned no findings without new suppression. Independent source review PASS, no findings. Coordinator desktop 1532×715 and narrow 390×844 dark/light inspection passed: shared rest origin/width, only the increment plus accented, visible field guides, roughly 9.23px desktop numeral gap and no narrow label overflow (299px content/scroll width). Console warnings/errors empty; viewport restored. No native or behavior qualification is claimed; owner visual review remains pending.

On 2026-10-21 the owner accepted the current integrated T1 visual proposal except
for the bracketed treatment. Add exercise now uses the existing plain plus and
the unused bracket symbol is removed. Animation and other dynamic details are
deferred. This accepted the web visual baseline only; native work had not yet
started at that T1 checkpoint.

## Minimal onboarding (2026-10-21)

At source `ef45e95ba33946838046074d55c4aa9f2445182d`, first start offers local/restore and successful startup opens the shell directly. The active starter dataset and second welcome screen are removed; existing/restored exercise data and legacy stored flags are preserved. See the [approved plan](../plans/2026-10-21-minimal-onboarding.md).
Focused affected tests passed: 62 tests, 0 skipped (73 s), including real startup, manual exercise creation, restored definitions/workout references, both old flag values, and existing cancellation/interruption/localization cases. Analysis passed with 0 issues; owned formatting checked 13 files unchanged; localization generation and whitespace checks passed. Independent review passed with no findings.
The private ARM64 release-test APK passed its fresh build (18 s), signature, non-debuggable and no-Internet-permission checks; all 13 bundled fonts match the prior APK. APK SHA-256: `f447fa7a0cbde1e10cdd6eac57488b85c9d0fd0db840cbd9cf3dac878243a022` (23,566,122 bytes).
The initial incremental build reused stale packaged native code and was rejected. Fresh generated app outputs produced current compiled/merged libraries and matching stripped/packaged code, without the removed onboarding strings. No source/toolchain change was needed for this correction.
This APK retains the development app identity and disposable test certificate. It is not installed by this task; no owner-data access, device qualification, public release or broader acceptance is claimed.

## Profile import removal (2026-10-21)

At the owner's request, Profile now offers only Backup & restore and Share
workout history. The Reps import entry and orphaned screen are removed; core
transfer/provenance/recovery formats and manual tools remain unchanged.
At source `cd2b6694f4393bc83ffda27f1ddd0f8f4c3cd638`, focused Profile navigation/layout tests PASS: 9 tests,
0 skipped, including all four locales at 320dp/2x; analysis PASS: 0 issues.
Independent review and the normal development APK build PASS (8 s).
The earlier three-action checks below remain dated evidence. No new device
qualification is claimed by these host checks.

## Local Profile and workout completion repair (2026-10-20)

Scoped implementation at source `eea0d5aad039cc068c810853ec267c3c8b5de25d`,
app tree `e4438c4294785a743d48db8e94ce15a12e890e9b`. T1 and T2 received
independent review PASS (`d1ed6a4`, analyzer follow-up `eea0d5a`; UI `4b9fa93`).
The analyzer follow-up made the finish flush await its typed completion and
added direct queued-flush coverage.

| Check | Result |
| --- | --- |
| `make -C app analyze` | PASS: 0 issues, 4 s. |
| `make -C app test TEST='--concurrency=2 test/session/finish_workout_test.dart test/session/session_manager_test.dart test/session/workout_notification_test.dart test/alkion/workflows/draft_lifecycle_test.dart test/ui/profile_layout_test.dart test/ui/profile_data_actions_test.dart test/alkion/transfer/transfer_screen_test.dart'` | PASS: 42 tests, 0 skipped, 51 s. This is a focused run, not the full suite. |
| Production runtime FAB → Log → Finish with overlapping lifecycle barriers and two reopens | PASS. |
| Profile action layout in all four supported locales at 320dp/2x text | PASS. |
| `make -C app build-apk` | PASS: 40 s. Package `dev.animusstudio.alkion.dev`, version `0.18.1+37`, ARM64/ARMv7/x86_64; SHA-256 `155ce2a9e651f69b50c938d71e69e236aeebb73bd1378ab5cba2376ecd7d94f1`. Not installed or launched. |

The owner-selected actions are Backup & restore, Import from Reps, and Share
workout history. Only the automatic inexact-background-delay notice was
removed; denied/unavailable feedback and OS scheduling remain. No schema, store
transaction, or recovery semantics changed. The owner's reported finish error
could not be reproduced and remains unattributed. No phone install, device
qualification, full emulator campaign, publication, or main alignment is
claimed.

## A1 warning follow-up (2026-10-21)

The inline capture-hold warning during normal Finish came from the shared
edit-lock signal. It now appears only for an actual hold while Finish is
inactive. Real SQLite tests cover normal Finish/retry, genuine hold, actual
COMMIT failure, and one durable operation/session/set. The separate earlier
failed-save exception remains unconfirmed.

At source `3cd8c3ffca8728e6c11f76567cde00ed97ba2feb`, analysis passed with 0
issues; the focused screen test passed 12 tests with 0 skipped; independent
review passed with no findings. The development APK build passed for all three
standard ABIs (SHA-256
`b1b2a0ace5fd167f357207265172b30a967ea7483044d2ec38faf104f81e4d9a`). Its
installation/update hash was verified. The app was not launched; no workout or
broader device qualification is claimed.

## Current verification scope (2026-10-20)

Source cleanup is implemented, independently reviewed and verified locally.
At `934fb87e8c3afce0c6b6e33f6975e34a37621ad3`, analysis passed with 0 issues;
1,630 ordinary tests passed with 0 skipped (`--concurrency=2`); format checked
346 files without changes; Linux and normal development debug APK builds passed.
The APK's package/version, three standard ABIs and debug signature were checked.
Capture-installation's 40 tests and unchanged provenance checks are retained.
These are local checks; publication, main alignment, release and owner-device
acceptance are separate. See the [cleanup plan](../plans/2026-10-20-alkion-source-cleanup.md).

The bespoke Android campaign framework is retired by the approved source-cleanup
amendment. Current checks are ordinary unit/widget and real SQLite tests, focused
native-boundary tests, normal builds and the [manual APK checklist](android-smoke.md).
The Android checkpoints and campaign commands below are dated historical records,
not executable current instructions. Retirement does not turn any failed or unrun
case into acceptance or establish owner-device/release qualification.

## Historical Android checkpoint (2026-10-18)

Fresh driver and A2 runs at `3c04bed` passed both variants; independent evidence
review passed. At `ef85e42`, the sixth lifecycle recorded fourteen successful
captures, then failed during cold resume. Five explicit null-focus samples were
followed by the expected app window at 0.6913 seconds; native window attestation
then failed at 116 ms. Its compound guard does not identify the failed condition.
The partial run and disks are retained without reset or re-preparation. Cold
resume, closed-SQL rest, logging, finish and supported lifecycle remain unqualified.

V4 source at `b1e4cfd` passed independent review, 43 compiled controller/window
scenarios, 20 resolved protocol methods, both affected consumer facades and SDK
packaging. Staged diagnostics distinguish narrowly bound readiness from fatal
identity failures; only receipt metadata grows to 64 KiB. Native V4 remains unrun.

## Previous Android checkpoint

At `0e4ec4d`, a fresh API 36 AOSP x86_64 campaign passed all eleven driver
cases and A2 update/rejected-signer checks in both variants; evidence review is
pending. Earlier V2 previews independently passed app and SystemUI observation.
In the fourth campaign, ordinary kill, notification-body routing, visible +30s
routing and seven captures completed before an `incomplete_child` observer failure.
That run remains FAIL; the post-action SQL oracle, cold actions, logging, finish
and the supported variant were not reached.

V3 source at `1ec85db` independently passed review, 17 compiled controller cases,
30 protocol tests, affected consumer facades and SDK packaging. It retries only
typed null-child samples within unchanged bounds; native V3 proof is unrun.
File/provider, permission, restore and owner-device qualification remain unrun.

## Earlier Android checkpoints

Fresh campaign at `2566979` (API 36 AOSP x86_64): eleven driver cases and A2
updates/rejected-signer checks passed in both variants. Lifecycle stopped before
preparation installation when the killed process disappeared between `/proc`
reads. Both apps remain at the accepted A2 version 39; its recognized preflight
passes without clearing or rollback. Failed receipts/APKs/data are retained.
The reviewed sampler/death-loop fix discards partial reads, polls terminating
identities and requires fresh dual absence. Eligibility allows 14 seconds within
the unchanged 30-second total; installed lifecycle retry remains unrun.
The earlier retained native diagnostic passed on the cached branch only.

Lifecycle retry at `a4499b8` passed development preparation and the actual
ordinary-kill previous-process branch: exact PID/UID/start identity, stopped
activity, platform kill and fresh process/package absence were observed. The
subsequent notification-body step stopped with `ui_hierarchy_unavailable` after
main version 41 installation. Preserve that partial state and all receipts;
notification interaction, remaining lifecycle steps and the supported variant
remain unrun. This run does not qualify lifecycle as a whole.

A fresh campaign at `33ad6be` passed eleven driver cases and A2 in both variants;
independent evidence review passed. Its lifecycle remains unrun. A separate
observer preview at `1e5c449` captured the real dynamic notification shade with
bound XML and screenshot. After an explicit Back, the app capture returned only
five empty native containers despite visible workout UI. App semantics remain
unqualified; bounded readiness is required before the fresh lifecycle run.

## Android preparation (2026-10-17, local work)

The [Android plan](../superpowers/plans/2026-10-17-android-owner-readiness.md)
is in progress; these changes are local, with publication pending. T1 and its
bounded startup fix at `0781189` passed independent code review, 23 focused tests
(0 skips), analysis, formatting and both debug APK builds. Direct-Dart recovery
checks passed on the earlier T1 inputs. Both variants coexist on the named
disposable API 36 x86_64 emulator and reach account-free Welcome after in-place
updates, without clearing storage. Native attestation handles the OS-owned
`/data/user/0` alias while retaining owned-path link refusals. Full workout,
lifecycle, document-provider and the remaining Android gates below remain unrun.

The reviewed portable directory-flush fix at `69596ba` removes the ARM flag
mismatch. Initial T5 driver phase **PASS** at `708b4f7` on a fresh named API 36
AOSP x86_64 emulator, native SQLite 3.53.1: both development and supported
installations completed all ten cases; the synthetic legacy-package neighbor's
bytes remained unchanged. Cases cover directory fsync, atomic domain/outbox and
replay, real deferred-COMMIT 787 recovery, watches/relisten, serialized production
admission plus actual SQLite concurrent snapshots, coherent WAL backup with a
hot-main negative control, native-handle/isolate ownership, two reopens and stale
generation fencing. Handle/isolate ownership is within one OS process.

The executed route used pinned FVM 3.44.0, selected JDK 21, a disposable debug key,
an explicit emulator serial, and a coordinator-owned fresh receipt/output:
`make -C app android-synthetic ALKION_SYNTHETIC_ACTION=driver` with those required
`ALKION_AVD`, `ALKION_SERIAL`, `ALKION_RECEIPT` and `ALKION_OUTPUT` inputs.
The historical receipt recorded the exact command, target details and APK bytes:

| Installation at `708b4f7` | APK SHA-256 |
| --- | --- |
| `dev.animusstudio.alkion.dev` | `98d43d71cd343dad5a193f58ace7383d8a7ac334fd989338fa7ad03ca73e1ca8` |
| `dev.animusstudio.alkion` | `2dfeab01db63757313aa2f84b0820c7835cf41e153717bcbd9676e8c73f69e69` |

Two earlier development-only runs stopped on test setup: a new-record revision
conflicted with the shared draft before COMMIT, then a writer inherited the
reader's locked zone. Reviewed fixes preceded the fresh successful run; failed
reports and installation data were retained at that time. Neither failed run
qualifies its unreached cases or the supported variant. An added OS-process
ownership case now passes in the same-source native Linux batch (11 cases,
1 test, 0 skips); it checks a distinct child blocked while the native owner holds
its lock, then succeeding after release with exact lock bytes and inventory preserved.
Fresh Android attempt at `e532a82` failed on the development OS-process case:
the child reported `flock: Bad file descriptor`; nine earlier cases passed,
generation fencing and the supported variant were unreached. Raw receipts and
installation data are retained. The reviewed direct-redirection test fix rejects
unexpected child output; format, analysis and the existing host driver test pass.
A fresh Android retry is required; this does not change the historical receipt.

T5 overall remains **IN_PROGRESS**. OS-process ownership on Android, process-kill
recovery, lifecycle/notifications
and permission changes, actual document-provider failures, off-device delivery
verification and separate fresh receiving restore remain unrun. ARM-device,
physical-power-loss and the final signed installed-candidate gates
remain open. Results apply to the recorded inputs; relevant source, signing or
platform changes require affected checks again.

The SAF proof adapter and isolated namespaced provider fixture passed independent
source review, API 36 Java compilation, analysis and 12 host document tests. This
prepares real picker/fault cases; installed provider behavior remains UNRUN.
The guarded host route passed independent review after matching the receiving
CLI's structured schema/inventory. Six affected controls and a real synthetic
receiving verification passed (schema 3, 30 tables, 99 rows). This is host-file
compatibility evidence; provider and physically off-device proof remain unrun.

A2 preparation checkpoint, before the executed run below: source/host only.
Shared helpers seed the normal
variant app root with real repository/outbox, draft/timer, settings and original
source evidence, close fully, then verify two host reopens. Seven native Linux
scenarios pass, including changed domain, draft, source bytes, identity and
generation refusals with exact database/identity/source bytes preserved. The
explicit continuation harness accepts recognized complete driver receipts and
audited same-run APKs; its fresh-driver guard still refuses existing packages.
Same-signer higher-version installs, wrong-signer rejection and peer isolation
on Android remain **UNRUN**, pending integrated source and execution. Independent
source review passed after correcting ADB remote-argument quoting; faithful
join-and-shell host controls cover guards, fingerprints and adversarial literals.
Read-only inspection left a zero-byte WAL and 32 KiB SHM on the host; the rejected
strict-absence control is retained. Peer evidence covers exact sidecar presence
and bytes during a quiescent interval instead of omitting the WAL or deleting
files. At this preparation checkpoint, no update APK or negative-signing key has
been built or created. The initial Android preflight refused API 36 metadata
that uses `appId`; the independently reviewed fix binds full UIDs through exact
package results. Retained metadata fixtures and 66 host guard cases pass; the
actual update retry remains unrun.

Executed A2 phase at `920d8e1`: **PASS**, including independent evidence review.
`make -C app android-synthetic ALKION_SYNTHETIC_ACTION=updates-check` and the
recognized-base `updates` route both passed on the same named API 36 emulator.
Both variants preserved covered state, profile/installation identity, generation
and UID through versions 38 → 39. Higher-version wrong-signer APKs (40) returned
`INSTALL_FAILED_UPDATE_INCOMPATIBLE`; installed APK/metadata/data remained exact.
Peer, prior-driver and synthetic neighbor checks passed. The historical receipt
recorded all six APKs, audits and raw reports as retained. Only disposable signing
material was used. This is the
initial update phase; the final functional candidate still needs affected proof.

Artifact availability (2026-10-18): the temporary APKs, emulator data and raw
execution receipts from these Android campaigns are unavailable. The accepted
driver and A2 PASS results remain recorded as historical results above; they are
not fresh proof and cannot be re-executed from those artifacts. Any new
qualification must use a fresh campaign and its own receipts.

Lifecycle source preparation, 2026-10-18 (base `6a3b756`): a recognized-A2 route
alternates versions 40–44 between closed normal-root helper checkpoints and the
literal `lib/main.dart` APK. Real shade/body/cold `+30s` taps are distinguished
from injected native-route replay/fence controls. The native scheduled-payload
mirror and exact package/UID notification record provide routing evidence only;
the closed-store checkpoint verifies the committed +60 total. Real UI logging,
minimize, ordinary kill/reopen, one finish and another reopen have a separate
closed checkpoint, with old operations, identity and original source preserved.
At this preparation checkpoint, source/host checks were preparation only and no
lifecycle APK build or Android execution had run. The later candidate attempt
and its guard refusal are recorded below. Permission denial/revocation,
exact/inexact capability, force-stop, provider/receiving restore and the final
candidate remain **UNRUN**.
The visual screenshot target is deferred; visual QA is not a prerequisite for
functional offline or final device qualification. Accessibility and functional
layout checks remain required as part of workflow acceptance.
The shared native SQLite checkpoint suite passes 9 tests, 0 skips; it includes
bad timer/logged value, extra-workout and changed-identity/source refusals without
repair. Shell controls pass 108 host cases using fake transport/FVM, including
current native-mirror binding and exclusive marker publication. Analysis and
formatting pass (349 files, 0 changes). These checks qualify the helper/guard
source only; they provide no installed UI, PendingIntent or process-death PASS.

First-start restore source passed independent review, including same-variant
checks and changed/linked staging refusal before identity publication. Recovery
tests passed 71 cases; Linux process proof passed 26, including six fresh-restore
SIGKILL boundaries. Installed Android restore remains unrun.
Runtime-owned notification actions passed independent review after two ordering
fixes: uncertain COMMITs reconcile before later saves/token issuance, and logging
retains queued rest commands with their original timestamps. The focused suite
passed 77 tests, 0 skips; analysis and formatting passed. Actions are issued to
the visible selected owner, with atomic receipt/draft/timer fencing and no headless
writer. Denied/inexact scheduling is explicit. These are host/source results; the
fixed installed plugin/action, permission and lifecycle checks remain T5 UNRUN.
Owner signing custody, the final functional candidate, owner device/storage,
real transfer and sync remain unqualified. The selected owner route is a dedicated
Alkion key with manual signed APK updates. Preserve the committed UI baseline and
completed UI work; no rollback is implied. Functional behavior, accessibility and
functional layout checks remain required. New visual studies, wireframes,
components, styling and visual QA are deferred until functional offline flows and
the functional R3 Animus auth/sync integration are complete.

Lifecycle execution update (2026-10-18): a candidate attempt built APK versions
40–44 and completed the development preparation step at version 40. The
ordinary-kill guard then refused before notification actions or reopen/logging
checks ran. This is a failed attempt, not a lifecycle PASS. T5 remains
**IN_PROGRESS**; prior temporary execution receipts are unavailable, so the next
campaign must be fresh and cannot continue from that attempt. No process-death,
notification-action or reopen/logging result is established by it.

Android publication correction (2026-10-18): the ninth backup attempt failed
before SAF in the old hard-link publisher. A separate bounded cache probe
observed hard-link permission denial; the original backup's errno and cause
remain unknown. The correction uses a min24 NDK atomic no-replace rename on
Android and retains Linux hard links, with consumed-temporary cleanup and
published-final preservation. Focused host filesystem/checkpoint tests and
min24 ABI compilation qualify source behavior only. Actual app-context
publication, API24–29 execution and the new Documents/receiving/CAP campaign
remain **UNRUN**. Host proof publication is a separate dependency.

## History numeric overflow (2026-10-17)

Published 2026-10-17: the owner approved the exact range `1892ca4..95b52cd` and
pushed it; public `main` is `95b52cd`. The **NOT APPROVED** wording that follows
is the pre-push checkpoint.

Status, 2026-10-17: source task **ACCEPTED** after independent task review;
integrated qualification **PASS** as run below; independent final integration
review **PASS**, 2026-10-17, with low-severity final-review findings F1–F5, of
which F4 was closed by one added real-store test and a full-suite rerun;
publication **NOT APPROVED**, pending explicit owner approval of the exact
outgoing range. Dated checkpoint, 2026-10-17: the change was then a local,
uncommitted working tree on `1892ca4`. The
[specification](../superpowers/specs/2026-10-17-history-numeric-overflow.md)
holds the scope and design decisions, and the
[task plan](../superpowers/plans/2026-10-17-history-numeric-overflow.md#t2-integrated-qualification-receipt-2026-10-17)
holds the frozen inputs, commands and receipts.

This increment repairs, locally and pending publication, the known unresolved
History limit recorded in the [hygiene section](#hygiene-remediation-2026-10-17)
below; that section stays as written. History's four-week volume, its coverage
lines, its expanded top-load rows and the set editor opened from them now read
exact decimal evidence. A value that is unknown, or outside the 2^53 − 1
display bound in the selected unit, shows `—` with a localized explanation. The
accepted 400-digit decimal no longer throws. Claims are limited to those paths,
on Linux with synthetic data and disposable storage.

| Evidence | Executed result and scope |
| --- | --- |
| V1 — negative controls | On unchanged baseline source, the mounted shell test (History offstage) recorded two `Unsupported operation: Infinity or NaN toInt` errors, with the stack `fmtVolume` (`unit_format.dart:43`) ← `UnitService.fmtVol` ← `_HistoryScreenState._buildBody` (`history_screen.dart:174`). No other screen reported an error. The expanded-card control ran 10 passed and 4 failed: the 400-digit, `Infinity` and `-Infinity` cases threw through `fmtLoad` (`unit_format.dart:21`) via `_BlockRow`, and `NaN` showed `NaNkg`. The independent reviewer re-ran both controls on a baseline copy. Local evidence. |
| V2 — repaired mounted run | Production import into a disposable store, then `AppShell` with History offstage. The test visits History, expands the affected session, and opens the set editor and its editing card on the overflow row, then closes them without an edit. No error is recorded. It asserts the unavailable tile and explanation, 5/11 coverage, the unavailable rows and `12.5kg ×—`. |
| V3 — exact oracles | Expected values come from fixture text with exact integer/rational arithmetic, never from the helper's own predicates. Covered: the 7441.5 kg half total, the visible 915.5 kg fold (`916kg`), signed and zero values, invalid and missing evidence, the 400-digit and scale-5001 decimals, double-range overflow, cross-session cancellation, the 2^53 − 1 boundaries in kg and lb, and the N4 top-load cases. The reviewer separately checked the arithmetic against an independent rational oracle: 1,552 volume cases and 2,999 double conversions, 0 mismatches. |
| V4 — behavior | kg/lb switching (a total safe in kg and unsafe in lb), the ordinary edit to `20.0000` and its refresh (`874kg`, `1.9k lb`), days 27 and 29 back, warm-up and deleted exclusions, unchanged PR counts and bolt, an infinite `tonnageKg` beside valid evidence, one stream re-listened, and a remount. History reports 5/11 known for the fixture while `CompatibilityCoverage` (Summary's basis) reports 4/11; this deliberate divergence is pinned by a test. |
| V5 — localization and layout | New copy in en/de/es/it. Mounted History and the set editor hold at 320dp and 2.0x in each locale and at 412dp and 1.0x in en, including the longest safe volume strings, with no overflow, split word or exception. |
| V6 — preservation | Rows, raw decimals, IDs, revisions, source artifact, original export bytes and inventory compare equal after the read-only interval, including opening and closing the set editor, and after each of two independent reopens. The unit switches and the deliberate edit are asserted separately. Profile still renders its counts. |
| V8 — set editor | The 400-digit, `Infinity`, `NaN`, `9999oops`, 1e29 and 5e15 kg loads, each in kg and lb: `—` rows, guarded editing-card seeds, the unavailable-load caption, and Add set copying null or `5000000000000000.00`. Typed `1e30` and `99999999999999999999999`, and `1e16` in lb, make no write. An ordinary-block edit still saves. |
| Review and fixes | Independent task review raised F1 (blocking: screen-level tile tests), F2 (discriminating PR-bolt cases) and F3 (`FitLabel` ellipsis at 320dp/2.0x). All three were fixed, followed by an optional full-width coverage-line layout improvement. The final task review PASS covers the accepted source hashes. Every listed mutation was killed. One further defect on the path was fixed: `_ExerciseBlocksState._reload` handed `setState` an arrow closure that returned a Future; it now uses a block body, guarded by a test. |
| T1 focused checks | Focused group: 120 passed, 0 skipped (121 passed after the F4 test). Localization: 3 passed. Read-only regression group: 186 passed. Analyzer: no issues. Check-only format: 328 files, 0 changed. |
| V7 — integrated checks | Full suite (`TEST='--concurrency=2'`): **1453 passed, 0 failed, 0 skipped**, rerun after the F4 test; the first T2 run passed 1452 with 0 skipped. Full analyzer: no issues. Check-only format: 328 files, 0 changed; both were rerun after the F4 test. Linux bundle: 31 files. The hygiene receipt recorded 30 bundle files and an earlier receipt recorded 31; the cause of the one-file difference was not investigated, and the claim is this run's 31-file inventory, which equals its CMake install manifest. The build and proofs consume no test file and were reused after an input comparison. Store / transfer / backup process proofs, rerun fresh because they consume the changed models: 59 cases / 4 crash boundaries plus split negative control / 20 cases, all PASS. Driver proof: reused after an input comparison, plus a fresh 13-case PASS. Native SQLite 3.53.1. |

Remaining limits: the shared `number_input.dart` parser
(`parseNumberInput`/`clampRound2`) still saturates very large typed values for
its other callers; only the History set editor's typed path refuses them. The
Summary and Progress extreme paths, catalog/editor extreme qualification
(repository-only), exports and other screens are outside this increment, which
makes no general extreme-numeric claim. DST computation, Android/devices, real
data, physical power loss/ENOSPC and transport remain **UNRUN**. The
independent final integration review has passed (2026-10-17, low-severity
findings F1–F5). Before the push, publication was still **NOT APPROVED**: local integration,
independent review of the exact outgoing range, the staged outgoing public-tree
check, fresh destination verification and explicit owner approval of that range
are still required before any push.

## Hygiene remediation (2026-10-17)

Current hygiene increment: **integrated execution PASS; independent R1-public
final review PASS**, 2026-10-17, reviewer `public_final_compliance`, no findings.
H1–H7 scoped public implementation readiness is accepted; T1–T6 retain their
independent task PASS results. This
execution receipt covers the six bounded repairs in the
[specification](../superpowers/specs/2026-10-16-alkion-hygiene-remediation.md);
the [task plan and exact receipts](../superpowers/plans/2026-10-16-alkion-hygiene-remediation.md#t7-integrated-execution-receipt-2026-10-17)
record the frozen inputs, reviewed qualification fixes, commands and proof paths.
Earlier AC receipts below retain their original dates and inputs.

| Evidence | Current executed result and scope |
| --- | --- |
| H1 — preference Retry | Current full suite reruns actual SQLite rollback/uncertain-COMMIT, queued snapshots, refusal and mounted Retry cases. Exact archived preference/kg/reopen proofs are retained; only an independently reviewed six-brace test cleanup changed the original T1 input. |
| H2 — Keep current | Fresh backup proof includes actual owned-child SIGKILL after abandon COMMIT/before marker, before and after fencing, explicit retry and two independent process inventories; exact journal/work/profile/generation/staging preservation and refusal controls pass. |
| H3 — compatible best loads | Native finish/edit/set and parent delete/restore, actual import, same mounted Library/editor refresh and two exact reopens pass. Extreme numeric catalog qualification remains repository-only; the History failure below is unresolved. |
| H4 — weekly evidence | Actual import with unknown/missing/null and known groups, first/later weekly stream errors and recovery pass. The 16 mounted cases cover en/de/es/it × 320/412dp × 1x/2x with originals retained. Separate target-error branching has static evidence only. |
| H5 — fresh generation limits | Working 1–99, warm-up 0–99, 100 template slots and 1,000 generated sets are preflighted; direct builders, refusal/no-partial-draft, correction and raw resume/manual preservation pass. The 16 refusal dialog cases cover four locales × four limits at 412dp/1x only. |
| H6 — app orientation | Independent README review PASS, current relative links/Make/FVM orientation correct and historical body preserved. |
| H7 — integrated checks | Full suite: 1381 passed, 0 failed, 0 skipped. Full analyzer: no issues. Check-only format: 325 files, zero changed. Linux bundle: 30 files. Driver/store/transfer/backup process proof: 13 / 59 / 4 crash boundaries plus split negative control / 20 cases. Independent R1-public final review PASS, 2026-10-17, no findings. |

The first integrated analyzer found six missing-brace infos in one T1 test; a
separate bounded fix and independent review accepted the semantic-preserving
cleanup. The first full suite then exposed old editor fixtures lacking the
production compatibility view; its 1,368 passed / 13 failed / zero skipped result
is retained, followed by the independently reviewed fixture repair and current
passing run. No qualifier feature/source fix was made.

**Known unresolved limit:** an accepted exact 400-digit decimal can reach
History's raw SUM/CAST, become non-finite and throw in formatting. The earlier
whole-shell reproducer failed and is retained in the plan; moving that extreme
catalog case to repository-only qualification did not repair or waive History.
This suite PASS makes no full-app extreme-numeric qualification claim. The
fresh generation caps remain conservative policy, not measured device capacity.

Standalone reports retain their scoped UNRUN fields (driver/app boot,
store/normal startup, store-only backup envelope and physical driver-close
failure); the separate runtime and backup evidence must be read in their own
scopes. Physical power loss/physical ENOSPC, Android/devices, owner profiles/media,
complete legacy capture, live transfer/transport, READY, signing/release and
publication remain UNRUN/unauthorized. The staged outgoing public-tree check
remains required; its pre-staging two-untracked-target limitation is retained
in the plan. G-PUB and G-LEGACY remain closed. No
public push, published commit or submodule pin advance is established here.

**Delivery observation (2026-10-17, after the receipt above):** a read-only
query of the public repository's `main`, made on 2026-10-17, returned
`1892ca4f0c26ba04a12a91825ad06627164c487a`, the merge
`fix: integrate Alkion hygiene remediation` of `a82fac7` onto `ef3f6df`.
Public `main` therefore carries this hygiene integration. The pending-delivery
and no-published-commit wording above is a dated checkpoint written before that
push; it is kept as written. This observation records only the remote state; it
is not an approval record for that push. The known History limit above is
repaired locally, pending publication, by the
[History numeric overflow](#history-numeric-overflow-2026-10-17) increment.

## Historical integrated acceptance (2026-10-15/16)

Canonical Alkion status, observed 2026-10-16: pre-1.0 development on `main` of
this public repository. T1–T7 app work is accepted; T5, T6 and T7 were each
accepted on 2026-10-15 after independent review and a fix-1 re-review, and
independent final compliance of the integrated change **passed** with the AC
statuses below. The evidence is T7 author evidence for spec AC-1–AC-20 and the
maintained R2 conformance IDs, on Linux with synthetic data and disposable
storage. This page claims no Android, owner-device, live-transfer, transport,
READY or release result; final application ID, signing and release remain
open. The remaining gates are in [owner gates](owner-gates.md), and the future
Animus seam is in [animus-follow-on](animus-follow-on.md). Other Alkion pages
link here for status instead of restating it.

Route: the planned `gpt-6.1-sol xhigh` route was unavailable. The user
authorized Opus 5.5 to implement T7 and Sonnet 5.5 to review it.

## Integrated acceptance tests

`app/test/alkion/acceptance/` runs with the network **trapped** and **no
account**. Every HTTP client creation, socket connect, start-connect and server
bind in the test isolate fails and is counted, and plugin channels are
trapped. Each test first runs a negative control proving the trap observes real
attempts. SQLite worker isolates run FFI only. `RawSocket` and DNS lookups are
not intercepted; the static boundary test covers production imports instead.

| Test | What it proves |
| --- | --- |
| `integrated_flows_test.dart`: *AC-19 network-trapped account-free production composition: start, log, minimize, background, reopen, resume, edit, finish, import/reimport, export, backup/restore* | It runs the real `AlkionRuntime`, `AlkionApp`, `RuntimeRecoveryHost` and `launchAlkion` over disposable storage, in this order. Onboarding goes through its button. A plan is created and cloned (`definitionCreate`, `planCreate`, `planClone`). The FAB starts a workout and two sets are logged from the log bar. The workout is minimized and the app backgrounded (`inactive`/`hidden`/`paused`); the draft is flushed. The process is reopened and the draft resumes with the same ID and sets. The Today card resumes it. The day it started from is deleted while the draft is open. A live value is edited, blocks are reordered, the rest is logged and the workout finished: one workout, an edited exact value, a reordered `set_number`, `workoutFinish`, and the draft completed. History Resume edits and re-finishes it: same session and set IDs, plus `workoutReplace`. Explicit import selects; reimport reports `alreadySelected`; a changed artifact selects with one `absence` review; no import creates an operation. Exports cover domain, history share (no IDs or recovery evidence; refused as import input), compatibility transfer and exact original bytes. A manual backup is made and verified, newer work is added, and the in-app restore is followed by its reopen action: generation advanced, newer work held as a review, transport gate `blocked`, journal `none_imported`/`none_started`, and a local write after selection commits with the gate still blocked. The same backup is restored onto separate storage and reopened twice. Finally the selected generation is reopened twice with equal inventories. Legacy-shaped decoy files beside the root stay byte-identical, and no credential-like file exists. Network attempts and plugin calls are both 0. |
| `layout_locale_test.dart`: *AC-19 production root keeps layout at 320/412dp, 1x/2x text in en/de/es/it during an active network-trapped workout* | On the production root, with long synthetic names and a running workout, it checks Today, the live workout and Today after minimize under all 16 conditions. Overflow and build exceptions always fail. Word splits and minimize exceptions always fail. Live controls stay ≥48dp. |
| `inherited_defects_test.dart` (2 tests, T7 fix 1) | Focused regressions for the two inherited defects fixed in T7 fix round 1. The first proves that `SessionManager.screenOpen` set from a dispose inside `finalizeTree` reports no exception and that listeners rebuild on the next frame. The second proves that the Today resume hero keeps a long single-word name whole and laid out at 320dp and 2x in en/de/es/it. Both tests failed against the pre-fix files (negative control in the T7 evidence). |
| `runtime_boundary_test.dart` (3 tests, AC-20) | Production sources import no network, account or sync client, and use no socket or HTTP API, except the approved adapters: those of the Animus connection for the sync connection, `lib/sync/core/transport.dart`, `lib/sync/oidc_sign_in.dart` and `lib/sync/adapters/os_secret_store.dart`; and `lib/util/browser_launcher.dart`, which opens a page in the system browser. Runtime font fetching is off. Dependencies and native plugins carry no PowerSync, secure storage, capture or OTA. Sync connection and logout stay unavailable in default builds. |

Two inherited defects (unchanged from the immutable source `6207987`) were
found by these tests. T7 fix round 1 fixed both, under an authorized ownership
extension to T4-owned `lib/session/session_manager.dart` and
`lib/ui/today_screen.dart`, and no test tolerates either any more:

1. **Minimize assertion.** `ActiveSessionScreen.dispose` set
   `SessionManager.screenOpen`, which notified inside `finalizeTree`, so every
   debug minimize reported "markNeedsBuild() called when widget tree was
   locked". The value still changes at once. During the persistent-frame
   phase, the notification is now deferred to that frame's post-frame callback,
   and it is dropped if the manager has been disposed. Outside a frame it is
   still synchronous, so the existing notify-on-change test still passes.
2. **Resume-hero layout.** The workout name was a plain 28sp `Text` that broke
   inside a long word at 2x text. It is now a `FitLabel` with `maxLines: 3`: it
   shrinks to 0.8 and ellipsizes as a last resort, while the `Text` keeps the
   full name for semantics and finders. The focused test also exposed an
   overflow in the same hero's clock/exercise-count row (es, 320dp, 2x). The
   count is now a `Flexible` `FitLabel`. No other layout changed; the retained
   `test/layout`, `test/ui`, `test/session` and `test/shell` suites pass.

## AC-1–AC-20

Status key: **PASS**, the AC's observable behavior is shown by executed
evidence in its stated scope. **PARTIAL**, part of it is executed and the named
remainder is UNRUN or a finding. **UNRUN/BLOCKED**, nothing ran.

| AC | Status | Evidence | Remaining or limit |
| --- | --- | --- | --- |
| AC-1 | PASS (private workspace scope, as recorded 2026-10-15) | Private clone `A` detached at `6207987`, with no remote, alternates or branch, `push.default=nothing`; inherited `.github/workflows` cannot run without a remote. R stays `6207987` (tracked clean), public `external/reps` stays `b00a957` (clean), and P HEAD stays `19a73f6`; T7 wrote nothing in P outside its evidence directory. [source manifest](source-manifest.md) (180 prefix-only paths); T4 resume verification (606 present, 689 logical paths, 83 absences); T7 `final-source-manifest.txt` and task delta. | At T7 no publication, staging or commit was authorized; publication on `main` of this public repository was decided later (2026-10-16). |
| AC-2 | PARTIAL | `identity/isolation_test.dart`: legacy, foreign and symlinked roots are refused; new preference keys ignore legacy data; inherited account/queue/OTA packages are absent; the production composition calls no plugin or network; runner, provider and notification identities are isolated. `acceptance/runtime_boundary_test.dart`. The integrated flow traps the network and leaves decoys untouched. | Conditional synthetic Android co-install, package, provider and notification isolation is **UNRUN**. |
| AC-3 | PASS | Driver qualification: 13 cases on the real pinned driver. `store/store_test.dart`, `wal_checkpoint_reuse_test.dart`, `domains/domain_recovery_test.dart` (schema-2 upgrade, deferred COMMIT failure). Store proof: newer, corrupt and orphan-WAL refusal. The runtime graph has no PowerSync (isolation and boundary tests). The Linux bundle builds (receipt below). | — |
| AC-4 | PASS | `alkion-store-recovery`: every registered generic, domain and workflow case runs in owned children, SIGKILLed before and after COMMIT, with two independent reopens comparing rows, bytes, IDs and revisions (finish, re-finish, edit, plan clone, definition delete with slots, measurement, goal). It includes the split-transaction negative control, deferred-FK COMMIT, `SQLITE_FULL` induced through `max_page_count`, and changed-input reuse. | Disk failures are injected; physical disk-full and power loss are **UNRUN**. |
| AC-5 | PASS | `domains/catalog_repository_test.dart`, `plans_repository_test.dart`, `editor_pending_retry_test.dart`, `exact_editor_ui_test.dart`; `transfer/import_test.dart` (template-derived twins stay distinct; no absorption). Integrated flow: plan create and clone through production actions. | Catalog provider/media out of scope. |
| AC-6 | PASS (Linux) | `workflows/resume_history_test.dart`, `workout_repository_test.dart`, `account_free_screens_test.dart`; retained `test/session/*` (log bar mid-fling, modal entry, launch guard, RIR, resume, finish), `test/layout/live_layout_test.dart`, `test/units/*`. The integrated flow covers start, log, minimize, reopen, resume, deleted day, finish and re-finish with the same ID and day. | Android touch/device behavior **UNRUN**. |
| AC-7 | PASS | Store proof workflow cases: autosave, discard, timer, stale callback, finish, re-finish, history edit, COMMIT failure. `workflows/draft_lifecycle_test.dart`, `prepared_workflow_retry_test.dart`. Backup proof SIGKILL at restore staging, intent, fence and selection; stale-process refusal. | — |
| AC-8 | PARTIAL | `domains/preferences_test.dart`; `workflows/timer_callback_test.dart` (+30s owner/generation fences, two reopens); `test/settings/*`, `test/session/controller_rest_row_test.dart`. Backup covers semantic settings. Missing legacy transient state stays unavailable (T4 resume tests). | DST computation is **UNRUN**. Android kill, minimize, notification, +30s and permission are **UNRUN**. |
| AC-9 | PASS | `domains/measurements_targets_test.dart`: fresh/imported state is `unknown`; keep-empty, custom addition and delete-all never reseed; duplicate dates need a chosen ID; stale saves are refused. `measurement_null_evidence_test.dart`, `prepared_ui_retry_test.dart`. There is no preset or initialization API. | Exact preset values remain unselected (as specified). |
| AC-10 | PARTIAL | `store/evidence_test.dart`; `transfer/full_v1_policy_test.dart` (N/T/E/I/R cases); `reader_test.dart`; `import_test.dart` (R5 non-integral integers); `seams_test.dart`; `domains/catalog_repository_test.dart`, `exact_editor_ui_test.dart`; `workflows/account_free_screens_test.dart` (unavailable versus known zero); export exactness (`export_test.dart`). | DST computation is **UNRUN**. |
| AC-11 | PASS | `workflows/compatibility_history_test.dart` (`reps-compat/1`, known subtotal, revision-bound order resolution, scoped uncertainty, unrelated logging usable); `transfer/seams_test.dart` (typed Last availability); retained `test/data/stats_repository_integration_test.dart`, `history_stats_test.dart`. Successor PR is not selected. | — |
| AC-12 | PASS | `transfer/import_test.dart` (AC-12 standalone, template, incomplete and empty fixtures; rejected, malformed and incompatible input; J02 interrupted staging and promotion; I04 namespaces). `alkion-transfer-recovery`: 4 crash boundaries, each reopened twice and reimported twice, compared with a reference run, plus a split negative control. Integrated import and reimport. | No initial import into an empty profile is killed. The raw-staging ±1 boundary is **UNRUN**. |
| AC-13 | PASS | `transfer/import_test.dart`: AC-13 changed source with overlay, absence kept or successor-deleted, absent slot, exercise and sets, repeated imports, and D2 supersession. Integrated changed reimport yields one absence review. | — |
| AC-14 | PASS (synthetic) | `transfer/correspondence_test.dart`. | Real lookup and verification are **UNRUN** (R3). |
| AC-15 | PASS (synthetic seam) | `transfer/quarantine_test.dart` (exact malformed, expired, temp and unknown bytes; ordered uncertain queue; failed read is not empty); `recovery/backup_restore_test.dart` (AC-15 evidence survives backup and separate restore). The integrated flow leaves decoys untouched. There is no app loader by decision ([owner gates](owner-gates.md#incoming-quarantine-wiring-t5t6-carry)). | A complete legacy backup is not claimed. Owner legacy capture is **UNRUN**. |
| AC-16 | PASS | `transfer/export_test.dart` (domain exactness and coverage, history exclusions and non-importability, compatibility round trip, exact originals with atomic publication, coherence under concurrent writes). All four integrated exports. | Android no-replace publication runtime qualification remains **UNRUN**; unsupported native operations fail closed. |
| AC-17 | PASS (process-crash and injected scope) | `alkion-backup-recovery`: WAL-tail backup and receiving copy; flipped, truncated, missing-line, tampered-inventory, unsupported-version and missing-file refusal; newer schema; foreign profile; SIGKILL during publication; separate-storage restore and its interruption; two reopens; stale process; `profile_in_use`; hot-copy negative control. `recovery/backup_restore_test.dart` (WAL-only commit, injected `ENOSPC` while writing and staging). Integrated backup, restore and separate restore. | Physical `ENOSPC` and power loss **UNRUN**; Android/off-device media **UNRUN**. |
| AC-18 | PASS (owned synthetic installation) | Backup proof: post-backup edit, delete, draft change, pending attempt, rejected and acknowledged outcomes, and a reimport are reconciled as reviews; unreadable previous generation gives an explicit unknown loss boundary; interruption and abandon cases; the naive replacement negative control. `recovery_ui_test.dart` (in-app restore and interrupted launch). The integrated flow keeps newer work as a review with transport blocked. | Global multi-device writer handoff is **UNRUN** (milestone O). |
| AC-19 | PASS (Linux) | Integrated flows, layout and focused regression tests (above), with no tolerated exception or split; FVM format, analyze, full suite and Linux build (receipts below). | Android is **UNRUN** (outside this Linux claim; see AC-2/AC-8 and [owner gates](owner-gates.md)). |
| AC-20 | PASS (author evidence) | `acceptance/runtime_boundary_test.dart`; the outbox has no sender, attempt writer or acknowledgement in `lib/`; restore and quarantine gates block; [owner gates](owner-gates.md) and [animus-follow-on](animus-follow-on.md) keep R3, owner, release, retirement and READY separate. Nothing outside this application was changed by this phase. | Independent final capability/diff review passed on 2026-10-15. Android gates are listed as **UNRUN**. |

## R2/R3 conformance IDs

| ID | Status | Evidence |
| --- | --- | --- |
| `r2-account-free-plans` | PASS | Integrated flow: plan create and clone without an account, reopen, export. `domains/plans_repository_test.dart`. |
| `r2-workout-lifecycle` | PASS (local); transport fixtures UNRUN | Integrated flow: start, log, edit, reorder, minimize, reopen, resume, finish, re-finish, export. Store proof workflow cases cover the `outbox-commit-crash` shape locally. `lost-acknowledgement` and `page-checkpoint-crash` need R3 transport. |
| `r2-preferences-retained` | PASS | `domains/preferences_test.dart` (units, cut/bulk/maintain, language, rest through two reopens). Backup covers semantic settings; transfer settings apply only on request. |
| `r2-deleted-day-draft-finish` | PASS | Integrated flow deletes the source day while the draft is open, then finishes and re-finishes; `workflows/resume_history_test.dart`. |
| `r2-deliberately-empty-goals` | PASS | `domains/measurements_targets_test.dart` (delete-all persists intentional empty; reopen never reseeds). |
| `r3-two-devices` | UNRUN | Needs the separately approved Dart transport. |
| `r3-wrong-account-revoke-relogin` | UNRUN | Needs the separately approved Dart transport. |

## Receipts (2026-10-15, T7 fix round 1, frozen bytes)

Every check ran once through `make -C app` and FVM, on bytes frozen by a
source manifest, with no drift afterwards. These receipts supersede the
pre-fix T7 run, because production `lib/` changed. The toolchain was Flutter
3.44.0 (framework `559ffa3f75`), Dart 3.12.0, sqlite_async 0.14.2, the sqlite3
package 3.3.2 and native SQLite 3.53.1. Hashes: `pubspec.lock` `951cc101…3bc3ec`,
rich fixture `393d055c…7a32f6`. Documentation in `docs/alkion/` is not an input
to these checks.

| Check | Result |
| --- | --- |
| `make -C app format` | PASS: 318 files, 0 changed. |
| `make -C app analyze` | PASS: no issues. |
| `make -C app test TEST="--concurrency=2 …"` | PASS: 1257 tests, 1257 passed, 0 failed, **0 skipped**; 175 test files (suite events); 242 s. |
| `make -C app build` (Linux) | PASS: 31 bundle files; `alkion` `323fe7e3…64595e6`, `lib/libapp.so` `36c7492c…dd71b60`; no PowerSync library; 24 s. |
| `alkion-store-recovery` (all registered cases) | PASS: 59 production-store cases; 35 s. |
| `alkion-transfer-recovery` | PASS: 4 crash boundaries plus split negative control; 13 s. |
| `alkion-backup-recovery` | PASS: 18 backup/restore cases; 30 s. |
| `alkion-driver-qualification` | PASS: 13 driver cases; physical power loss and Android UNRUN. |

The earlier pre-fix T7 run had 1255 tests in 174 test files, all passing with
none skipped. It is superseded.


## Segmented ASCII workout body map — 2026-10-23

The [approved plan](../plans/2026-10-23-rotatable-ascii-body-study.md) records the owner-directed revision to flat front/back ASCII muscle diagrams after the owner declined both 3D physiques and explicitly requested “no 3d, just ASCII treatment, like the brain.” Building the local visual candidate is authorized; its owner visual acceptance still gates T4 native integration.

The prior 3D study and its T1/T3 reviews remain rejected exploration and do not qualify the new candidate. The accepted T2 count-based calculator at `e8a7361` is reused unchanged; its focused checks remain historical evidence scoped to that implementation. No native integration or performance claim is made for this revision.
The privately preserved flat study at `71e81c2` has 61 front/47 back authored path constituents, glyph-only density independent of workload, eight aggregate muscle IDs and neutral unsupported anatomy. Focused shared-case/mapping/asset/font/syntax checks PASS; one correction batch and final 390px dark/light/front/back/compact browser confirmation, live completion/undo, unknown coverage and loading/unavailable checks PASS. Independent source and visual review PASS with no findings; owner aesthetic acceptance remains open before T4/T5.
Dedicated owner back-reference revision `ac268fc` replaces rear contours with 53 constituents while preserving the 61 front constituents exactly. The focused checker and independent rear-only review PASS; actual 390px dark/light and compact rear captures were inspected. Material, UI and workload remain unchanged; owner visual acceptance and native integration remain pending.
Cleaner owner-reference revision `fe0ba46` replaces the approximation with source-derived smooth contours: 56 front/43 rear paths, eight canonical groups collectively, unsupported combined contours neutral. Source hashes/fitting settings and unspecified reuse rights are recorded; source bitmaps/private paths are not bundled. Focused conversion/path/mapping/contract/asset checks and independent local source/visual review PASS; 390px dark/light and compact front/back were inspected. This is a local study checkpoint; owner artwork acceptance/native integration and public asset rights remain unresolved.
Dense material revision `f4f4b24` adds static geometry-only rounded relief, directional highlights/recesses and finer character sampling; exact contours and workload/UI remain unchanged. Focused material/contract checks and independent source/visual review PASS. Browser 390px dark/light/front/back/compact confirms visible neck/clavicle detail; empty and populated inputs retain identical material signature/glyph count. No animation, underlay or 3D runtime is introduced; owner acceptance and T4 remain pending.
Owner rejected the per-muscle raised effect. Unified fix `fbf60f2` removes all per-part relief and uses one restrained continuous body-coordinate tonal field; dense sampling, contours and neck/clavicle detail remain. Focused field-continuity/partition/workload-independence checks and independent local source/visual review PASS. Actual 390 CSS px dark/light/front/back/compact captures confirm the raised effect is gone. Owner artwork acceptance/native T4 and public asset rights remain pending.
Owner approves the shape and requests a lighter, more varied ASCII material. Revision `5fe8733` adds 49 calibrated glyphs, deterministic ordered ink mixing and geometry-directed contour marks; actual 390×844 front sampling drops from 5,760 to 3,003 painted cells. One contrast/stroke correction and final dark/light/front/back/compact inspection, focused glyph/coverage/partition/workload checks and independent local source/visual review PASS. Shapes, data, UI and fonts remain preserved; owner material acceptance/native T4 and public asset rights are still pending.
Owner accepts the back and requests a small front chest/abdomen adjustment. Revision `b41a821` applies a reproducible monotonic front-torso warp: pectoral height +11%, neutral abdominal span −4.64%, fixed horizontal coordinates and endpoint anchors. All 43 back paths and other front anatomy remain identical. Focused/reproduction/export checks, independent source/visual review and 390×844 dark/light/compact front inspection PASS. Owner final front acceptance/native T4 and public asset rights remain pending.
Owner approved the full 2D artwork on 2026-10-23: preserve source checkpoint `6b9a596` with front geometry `b41a821` and material `5fe8733`. T1/T3 visual acceptance is complete; native T4/T5 and public asset rights remain pending. A newly requested contour-derived rotating 3D experiment is a separate candidate and must preserve the approved study exactly.

The [contour-derived volume experiment](../plans/2026-10-23-contour-derived-3d-body-experiment.md) is implemented separately at `c735d54` plus reviewed failure-label fix `a56f681`. Its one connected watertight surface uses the approved contours and authored approximate side depth; surface divisions retain all eight canonical groups. Geometry, unchanged workload/lifecycle contracts and deterministic reproduction PASS. Desktop/390px dark/light front/profile/back/intermediate/compact inspection, manual rotation, reduced motion, live synthetic completion/undo and asset-failure Retry passed. Independent source/visual review and focused fix recheck PASS; the sole minor concerned failure labels after motion-preference changes and is resolved. All 17 approved 2D files remain byte-identical in both worktrees. Owner visual acceptance, native integration, production performance and public asset rights remain pending.

Owner accepts that rotating version as a starting point and requests a separate [anatomical-depth refinement](../plans/2026-10-23-anatomical-body-volume-refinement.md) with a fresh Astra High session: continuous natural front/back/side connections and integrated muscle volume, addressing the puppet-like shape. Implementation `7de81cf` replaces silhouette-run depth with smooth anatomical torso/limb sweeps and broad integrated relief; one correction broadens/flattens the upper chest and improves light ink. Output-based geometry/200-section continuity, unchanged workload/lifecycle and deterministic reproduction checks PASS. Batched desktop/390px front/profile/back/intermediate/compact dark/light inspection, final confirmation and independent source/visual review PASS with no findings. Fixed-yaw planned/empty inputs retain identical compact glyph count/signature while colour/counts change. All 17 approved 2D files remain exact across three worktrees; the first rotating version remains clean at `906b295`. Owner visual acceptance, native qualification/performance and public asset rights remain pending.

Owner subsequently rejects anatomical candidate `7de81cf` aesthetically. Source/geometry checks do not imply visual acceptance. Preserve this rejected exploration, keep the approved 2D artwork, and hold native integration.

## Source-GLB character body — 2026-10-24

Owner supplies the local GLB and requests Astra High for a separate [source-faithful character study](../plans/2026-10-24-source-glb-ascii-body.md), implemented at `c768f35`. Independent source comparison preserves all 430,299 exported vertices, 664,284 triangles, normals, UVs and scene transforms under uniform normalization; seven render chunks are not anatomical groups. Authored UV patches supply eight canonical groups; ambiguous posterior shoulder and Se patches remain neutral. Source fidelity/reproduction, twelve workload goldens, lifecycle and final material checks PASS. Desktop/390px neutral/region-overlay and dark/light character front/profile/back/three-quarter/compact inspection PASS after one tonal-density correction; independent source/visual review PASS with no findings. Fixed-yaw compact planned/empty inputs retain 2,008 glyphs and signature `647891354` while colors/counts change; drag and Resume work. Source/derived assets remain private, generic code is separate, and prior studies are preserved. Owner aesthetic acceptance, native performance/integration and public asset rights remain pending.

Owner welcomes the source-GLB result and approves the [character-body readability plan](../plans/2026-10-24-character-body-readability.md), explicitly directing Astra High to apply it. Implementation `557d559` refines glyph roles, geometry-led tone, coral ink and the actual 128×212 Today slot with 64×48 view controls and existing semantic tokens. Focused checks, one visual correction and final dark/light card/large inspection PASS; independent review PASS with no findings. Browser spot checks preserve identical geometry/glyph signatures for planned 11 versus active zero, distinct unavailable values, manual rotation under reduced motion and readable counts through missing-mesh failure/Retry. Source geometry, masks, calculator fixtures and earlier 2D studies remain unchanged. Owner aesthetic acceptance and native adoption/performance remain pending; assets and captures stay private.

Owner subsequently approved the character-body 3D result at `557d559` and chose 3D as the preferred direction, requesting a separate Astra High lighting/shading refinement. The approved flat front/back diagrams remain preserved reference material in the private 2D body-map study; this does not authorize native adoption or publication of source assets.

The separate [lighting refinement](../plans/2026-10-24-character-body-lighting.md) is implemented by fresh Astra High at `23616e2`: gentler key/fill balance, smooth highlight rolloff and less fine recess emphasis. Focused checks, batched dark/light desktop/390px large/card front/back/oblique inspection and independent review PASS, no findings or correction batch. Held-view planned 11 versus active zero and both themes retain identical 2799 glyphs/signature `3280730655`; approved 2D/3D references, geometry, masks, workload, material layout and controls remain unchanged. Owner visual acceptance of this candidate and native adoption/performance remain pending; source assets stay private.

Owner calls the lighting result near-perfect and requests a slight density reduction through fresh Astra High. The separate [density refinement](../plans/2026-10-24-character-body-density.md) at `f5b6fba` changes only optical glyph fitting from .94 to .89 (5.3% smaller linear ink, approximately 10.4% less nominal ink area). Lighting, opacity, glyph selection, occupied cells, geometry, masks, workload and controls remain unchanged. Focused production atlas-fitting checks, final changed-source detector, recovered dark/light large/card visual inspection and independent review PASS, no findings or correction. Earlier lighting and approved 2D/3D references remain preserved. Owner aesthetic acceptance and native adoption/performance remain pending; source assets stay private.

Owner then requests fresh Astra High for a bulkier physique preserving all shapes/structures. The separate [fuller-body refinement](../plans/2026-10-24-character-body-bulk.md) at `d0900af` applies continuous source-space X1.10/Y1.00/Z1.15 scaling with inverse-transpose normals and measured transformed bounds, preserving source arrays, topology, UVs, masks and the accepted material. Focused checks, actual-mesh verification, detector and independent source/supplied-visual review PASS, no findings or correction. Large front/back/profile/oblique and 128×212 front-card captures retain anatomical structures and full silhouettes; prior unchanged 390px UI-layout evidence is reused after viewport-control stalls, with no fresh outer-viewport/rear-card claim. Planned 11 versus active zero and both themes retain signature `4054702609`. Prior approved variants remain preserved. Owner aesthetic acceptance, native adoption/performance and public asset rights remain separate.

Owner calls the fuller physique near-perfect and requests a restrained [athletic-balance refinement](../plans/2026-10-24-character-body-balance.md) through fresh Astra High. Implementation `98a9ece` adds smooth symmetric shoulder/arm/chest volume and gentle waist taper: shoulder span +4%, local deltoid/upper-arm width about +7%, chest breadth/depth +2–3%, waist width −3%. Analytic normal transport and measured bounds retain the source correspondence; renderer, material, UI and assets remain untouched. Focused/full-mesh verification, changed-source detector and independent source/visual review PASS, no findings or correction. All source vertices/triangles and duplicate seams are checked; nine pre-existing sliver-triangle finite-chord outliers are transparently bounded without exclusions or repair. Large front/back/profile/oblique and native front-card dark/light captures remain coherent; planned 11/active zero and both themes retain signature `2121504994`. Earlier approved variants remain preserved. Owner aesthetic acceptance, native/device/fresh outer-layout qualification and public asset rights remain separate.

Owner explicitly approves athletic model `98a9ece` and requests a separate female variant using the same modelling/rendering logic. This approved model remains preserved as the comparison reference; the new variant does not authorize native integration or source-asset publication.

Owner rejects proportion-derived female experiment `7f7ec36` and supplies a separate female GLB as the starting reference. The [source-female study](../plans/2026-10-24-source-female-character-body.md), implemented by Astra High at `5ea9b289`, preserves that supplied anatomy directly under uniform scene normalization; no male or derived-female proportion field enters the renderer. Fresh independent comparison/reproduction verifies six chunks and all 344,508 vertices/539,988 triangles, normals, UVs and indices. A separate hash-bound recipe maps 34 verified female-atlas seeds, retaining uncertain patches as neutral. Focused source/study checks, eleven verified neutral/character/region/large/native-card captures and independent source/mapping/visual review PASS with no findings or visual correction. Fixed front card planned 11 versus active zero and both themes retain 2389 glyphs/signature `1652708751`. Approved model, earlier references and rejected attempt remain preserved. Owner aesthetics, native integration/performance and public asset rights remain separate.

Owner accepts source-female model `5ea9b289` as the refinement baseline and requests slightly fuller glutes and a less spread resting arm pose. Preserve the source-faithful version separately; this authorizes a bounded runtime geometry/pose refinement, not changes to source assets, workload mapping or native integration.

Female resting-pose refinement implemented by Astra High at `c2ec0fb`: glute posterior projection increases ~6.2% and arms rotate 6° inward with smooth shoulder support and rigid complete hands. All 539,988 triangles pass with zero reversals/degeneracies and no exclusions; source assets, mapping, workload and material remain unchanged. Ten large/neutral/native-card captures and independent Astra High source/visual review PASS with no findings. See [pose plan](../plans/2026-10-24-female-glutes-arm-pose.md). Original female source baseline and earlier approved models remain preserved. Owner aesthetics and native/public-asset qualification remain pending.

Owner explicitly approves female resting-pose model `c2ec0fb992a4ee4a8117ddf6a9ae1aa4e3ef0298` on 2026-10-25. Preserve it as the approved female character-body reference alongside approved male model `98a9ece`; the source-faithful female baseline and earlier studies remain intact. Native integration and public-asset authorization remain separate.

## Native character-body integration — 2026-10-25

The [native plan](../plans/2026-10-25-native-character-body.md) continues owner-approved body-map integration using the approved male/female models. Source through `ee9767d` connects unchanged planned/live/saved workload adapters to a display-only offline Android renderer, native controls/counts and artwork preference. 104 affected tests, analyzer, owned format, nine focused palette checks and independent source/fix reviews PASS; one detector scan is clean. Exact private assets require explicit build opt-in; default builds exclude them and retain usable native fallback. Approved studies remain preserved.

**Native artwork acceptance remains blocked.** The current emulator's WebView blocks WebGL before any frame, including in a separate hardware-accelerated Android window and supported graphics backends. Compilation, launch and truthful fallback are verified; actual model appearance, rotation interaction and performance on Android are UNRUN. An isolated renderer APK with a distinct identity is prepared; physical-phone testing awaits explicit owner permission. No phone install, public push or publication follows from source PASS.

Phone follow-up — 2026-10-26: owner authorized the separate renderer preview installation on Nothing A024 (Android17). Installation and cold launch succeeded; actual character frames/rotation and synthetic muscle colours were observed. Owner confirms everything loads and works. This clears the physical renderer capability check that the emulator could not run. The existing Alkion app/profile was not replaced or read; integrated full-app workflow and comprehensive performance acceptance remain separate.

Full-app update — 2026-10-26: following owner direction to proceed, the reviewed offline ARM64 app APK (`ee9767d`, SHA256 `b0793c42…`) was installed in place on the Nothing A024 dev package. Installation Success, launch Status ok and a running process are verified. No app data was cleared or inspected. Integrated workout acceptance remains the owner’s hands-on check.

## Body controls and approved branding — 2026-10-26

The [owner-directed follow-up](../plans/2026-10-26-body-controls-and-branding.md) at `89d9473` moves artwork choice to Appearance, shares drag rotation across compact/enlarged views, and integrates approved character-arm launcher assets with a native Alkion/by Animus lockup on first start/Profile. Existing settings/workload/material/model/storage semantics remain. Focused tests, analyzer, named format, detector and independent source/packaging review PASS. Exact approved source assets and packaged visible pixels are verified.

The reviewed offline ARM64 APK was installed in place directly into the owner-designated Alkion Dev test environment on Nothing A024: installation Success, launch Status ok and process verified. No app data was cleared. Physical gesture acceptance remains owner hands-on; the interrupted automated attempt is not counted. No public push or broader qualification claim.

## UI canvas motion follow-up — 2026-10-22

Owner-requested T6 of the [UI plan](../plans/2026-10-21-ui-design-system-refactor.md)
is complete at `020b77580a0eb11f6d3f887c71909e58bbaa8754`. Dots retain 24dp pitch/1.5dp squares and fade between 25–40% of prior opacity over 16 seconds. Reduced motion is quiet/static; lifecycle/TickerMode pauses preserve phase. Foreground/input/semantics stay isolated.
Five focused canvas tests, analysis (0 issues), owned formatting and independent source review PASS, no findings. Coordinator inspected synthetic 411dp Android dark/light views and a recorded full cycle; native frames confirm subtle brightness changes with fixed geometry. No hardware frame-rate or battery claim.
The fresh private ARM64 release-test APK is 23,745,408 bytes, SHA-256 `f7c1decc1d7bb83dcd3ba6ecd653920fa7b54cdc304cb399f72c107a7a15d9b8`.
It has no Internet permission or debug runtime; compiled/merged and stripped/packaged libraries match, the three accepted fonts are byte-exact and the disposable signer matches the prior APK. Native inspection used a separate same-source debug x86_64 build. No phone installation or public delivery for this follow-up.

## Body rotation responsiveness — 2026-10-28

The [owner-directed correction](../plans/2026-10-28-body-rotation-responsiveness.md) coalesces manual/autoplay invalidations into one frame, bounds native evaluations to one in-flight plus one replaceable latest state, and uses cumulative relative turns with command/revision fences to prevent stale autoplay drag-start jumps. Geometry, masks, transforms, material decisions and workload remain unchanged.
Production-runtime regression checks show120 drag updates→1draw and120 identical paused displays→0draws. All12,248 frozen-reference material cases, actual JDK queue cases, final controller5, existing gesture/controller15, scoped analyzer/format and final offline ARM64 APK compilation pass. Independent fix/exact-range review PASS at `af80b2f`, no findings. Initial full CI failed16 legacy navigation lookups after1,671 passing tests; the shared helper-only correction passes independent mechanical review and18 affected tests, with app behavior/assertions unchanged.
Host CPU-only ellipse sampling median improves compact1.315→0.533ms and enlarged1.818→0.675ms. A desktop-browser real-model comparison retains identical held-view glyph counts/signatures in all four cases; full draw timing is mixed. Owner requested the local Flutter desktop development app, launched with separate test storage; its Android-only artwork remains unavailable. Physical Android gesture latency and smoothness have not been remeasured; no universal frame-rate claim or phone update is made.


## Android runtime resume correction — 2026-10-28

The [approved plan](../plans/2026-10-28-android-runtime-resume.md) is complete at `0e1a739c708a89cf950c006e2da6d4556b3af7fc`: one process-owned Flutter runtime preserves the store owner across Activity recreation; body views reattach and interrupted document requests finish once. Store locks and schemas remain unchanged. Independent review PASS, no findings.
The baseline reproduced `profile_in_use` after actual Activity recreation in the same PID. Corrected source passed three recorded destroy/create cycles retaining an active synthetic draft, ordinary resume, root Back/reopen, cold restart with unchanged draft identity/state, and two DocumentsUI interruption/retry checks. All 35 focused tests, analyzer (zero issues), existing native bridge/runtime/material checks and both APK builds PASS.
Optimized ARM64 Dev APK SHA256 `690f9063a34bc52b7be22796ce33ac062f06371cfc836cf539540969bb1975ba` was installed in place on Nothing A024; launch and ordinary background/reopen retained its process. No uninstall, data clear, owner-store/UI inspection or phone-setting change. The scratch emulator is stopped. Software-emulator artwork was unavailable; physical rendering/performance was not requalified. Private receipts retain exact commands/results; no public push.


## Catalog in the normal Dev app — 2026-10-30

The [owner-directed integration](../plans/2026-10-30-catalog-in-alkion-dev.md)
activates durable catalog discovery in the normal private Dev build, preserving
its package/profile identity and owned/custom exercises. Product source through
`21b3dd6` adds schema-5 bindings and contexts, exact typed measurements, versioned
drafts, supported exact-context load progression and version-aware recovery.
Catalog absence keeps saved typed workouts readable and resumable. Independent
design, task and final integration reviews PASS after bounded preservation fixes.

Storage tests **87 PASS**, runtime/UI focused tests **186 PASS**, final retained-RIR
recheck **9 PASS**, packaging tests **38 PASS**, analyzer and owned formatting PASS.
The first full-suite run recorded **2059 passed, 18 failed, 2 optional skips**;
all failures came from outdated current-schema/export expectations and a
qualification helper using current tables against an older fixture. Bounded
fixture/tool fixes retain historical fixtures and evidence assertions: **68
related tests PASS**, **35 real store-recovery cases PASS**, and **4 transfer crash
boundaries plus split negative control PASS**. Final full CI remains the merge gate.

A fresh synthetic Android profile exercises actual private muscle/name discovery,
a 65.25-second duration entry surviving process death, a 20.5-kg/eight-repetition
set, mixed-profile Finish and typed History. Normal UI widget journeys also cover
History correction, uncertain-COMMIT retry, routine counts and 320dp/2× text;
a native 320dp/2× History spot check retains scrollable measurements. Legacy
aggregate volume reports its compatibility coverage instead of mixing quantities.

The x86_64 debug and optimized ARM64 private Dev APKs pass exact catalog-byte and
current-code/native-library checks, with approved artwork staged. The actual
default APK passes private-catalog exclusion. Guards detected stale local JNI
merge outputs; bounded generated-output cleanup and repackaging passed with guards
intact. TalkBack is unavailable on the scratch image; physical artwork/gesture
performance is not requalified. Owner-profile inspection remains excluded. Source
merged through [PR #41](https://github.com/animusstudio/Alkion/pull/41) at `6489526`
on green CI; the verified Dev APK updated the authorized phone in place. Receipts
record the installed executable hash and launch, without owner-profile inspection.

## Direct catalog browsing and responsiveness — 2026-10-30

The [approved plan](../plans/2026-10-30-catalog-direct-browse-performance.md)
makes Plan → Exercises the catalog browser. Families lead to concrete variations
and details; ordinary browsing does not materialize owned exercises. Explicit
custom creation retains typed measurement profiles, while day/workout selection
continues using the existing durable action. Personal entries remain searchable
and editable, and absence of the private bundle retains the owned/custom library.

Source `b4e71fa` caches normalized sort keys, bounded query/filter snapshots and
equipment results; recents/favorites no longer rebuild immutable vocabulary.
Source `a102b11` shares a lazy browser between embedded inspection and modal
selection, retains navigation/scroll, and derives search results after input paint.
Independent reviews PASS, including fixes for parent-list scroll restoration,
unsupported legacy favorites and single-owner Android Back handling.

Focused index/runtime checks **45 PASS**; private original/current comparisons
**8,656 PASS** across four locales. Final affected catalog, UI, day, Plan and
session suite **178 PASS**, analyzer clean, formatting **438 files/0 changes**.
Actual-app tests cover browsing without domain writes, nested keyboard/family/group
Back, typed-custom save/edit, retained sub-tab state, durable favorite reload,
lazy semantics and embedded 320/412dp at 2× text in all four locales/both themes.

Same-input host JIT diagnostics reduce median blank-catalog computation from
142.7 to 2.77 ms and cold index plus computation from 275.3 to 67.3 ms. These
exclude native input delivery, layout/raster and storage; they are not phone
responsiveness qualification. Native inspection of the full private input found
that expanded equipment choices hid every exercise at normal text size. Reviewed
fix `98559d8` uses compact explicit equipment selection and a clearable active chip.
The 25 browser cases and existing modal equipment check pass across focused runs.

One bounded native confirmation on the disposable Android emulator shows four
complete family rows immediately at approximately 411dp/1×. Selecting and clearing
equipment changes the same family from six matching variations to two and back
to six. At 320dp/2×, actual keyboard rendering, visible search/clear controls,
Android Back and scrolling to readable matching rows pass; light/dark and retained
family/detail/sub-tab navigation were checked. Software-emulator artwork and
actual TalkBack traversal remain unqualified. Full Dev x64 and optimized ARM64
artifacts pass exact private assets, signer and current native-code checks.

Optimized physical A6 timing, final CI and this change's authorized Dev update
remain pending. A separate synthetic benchmark identity isolates measurement
from owner-profile contents; emulator layout evidence is not phone performance.

## Catalog workout controls — 2026-10-30

The [controls integration](../plans/2026-10-30-catalog-workout-controls.md) restores
the incumbent focused workout card, compact set rows, ruler/modal interaction,
RIR correction/clear, mark-not-done and pinned Log action for durable catalog
sets. History uses the same exact-evidence metric editor. Setup identity, typed
quantities and prepared persistence keep their existing contracts; no storage
or evidence-codec change is involved. Untouched exact decimals/source units stay
unchanged, optional quantities can be cleared, and unknown/overflow/underflow
display states never become fabricated zeros. Last values and UI TOP/PR badges
are scoped to each performed set's compatible context.

Independent local task review PASS, including recheck of the empty-row placeholder
and exact underflow display fixes. Final affected tests **172 PASS** (48 shared
metric cases), analyzer **0 issues**, named/check-only formatting and diff checks
PASS. Synthetic normal-app journeys cover modal entry, Finish and History
correction with the same immutable-intent retry after a lost commit result;
session checks cover fling barriers, context/repeat identity and RIR behavior.
Both widths, text scales, themes and all four locales are covered by host tests.

Host Flutter visual inspection covers editor/modal states at 320/412dp and a
320dp/light/2× full workout. A separate 412dp full-workout capture stalled in the
disposable capture harness and was stopped; that capture remains UNRUN. No
Android screenshots, physical gesture/TalkBack qualification, APK, installation,
owner-profile access or public publication is claimed by this local task.

## Workout usability and separate history test — 2026-11-01

The [approved plan](../plans/2026-11-01-usability-and-history-test.md) aligns
catalog and ordinary workout cards: unset rulers, exact modal entry, scoped
menus, live RIR/range presentation and retained authored targets. Rest defaults
are under Training preferences and units under Appearance. Catalog views and
filters are separate; workout selection begins with results. Immutable grouped
labels replace repeated whole-catalog scans. Catalog coverage remains the
admitted finite bundle, without a universal completeness claim.

The [history test guide](reps-import.md) describes exact nested-history
capture, occurrence identity, reviewed mapping overlays and a separate marked
profile. Originals, numeric/calendar evidence and ordering remain source-backed;
approximate targets are labeled test-only. No import manufactures a native
finish or send candidate. Unresolved history remains readable. The frozen full
reader is unchanged; its namespace admission also preserves selected history.

Independent design, U2/U3/H1/H2 and integrated source reviews PASS after the
authored-target and incompatible-load-context findings were corrected.
Four real Linux SIGKILL boundaries, a split-transaction negative control, 80
transfer regression cases and 39 mapping/workspace cases PASS. This is not
physical power-loss or live legacy migration qualification.

The complete integration run recorded 2,316 PASS, two retired preference-fixture
failures and two opt-in skips. The affected consumer file was corrected and its
13 cases plus 39 related cases PASS; unchanged full-run evidence is retained.
The final affected session/menu/workspace run is 117 PASS. Analyzer and
check-only formatting PASS. The native exercise-menu accessibility defect was
corrected in `4db3d55`: the semantic action and pointer action share the callback.

One Android 16 x64 emulator batch and one post-fix confirmation cover synthetic
history preview/import, approximate attribution, direct catalog selection,
rulers/exact typing, logging/rest, preferences, minimize/resume and durable
finish. English at 320dp/1.3× in dark/light remained usable through scrolling.
The menu is a dedicated clickable 48dp native accessibility node. Actual
TalkBack traversal, other native locales, 2× native text and software-emulator
artwork remain unqualified; existing host layout matrices retain their scope.

Normal Dev x64/debug and private Dev ARM64 optimized APKs pass admitted-asset,
ABI, upstream/generated/merged/stripped code-chain and certificate checks. Only
explicit disposable development signing is used. Personal inputs, populated
profiles, mappings and receipts stay outside this public repository and APKs.

Numerical A5 cold/warm opening, key-to-result and Flutter UI/raster p95 phone
targets remain OPEN. Host diagnostic improvement and native functional checks
do not establish those budgets. No public push, deployment or release follows.

The optimized Dev build was installed on an explicitly selected Android 17
phone with its matching disposable development certificate. The explicitly
supplied history and reviewed overlay were selected in the separate marked
workspace, and History/approximate attribution were checked. Normal-profile
storage remained separate; temporary device settings were restored. Private
counts, input identities and device receipts are retained outside this tree.

## Current-profile import correction — 2026-11-01

The owner rejected the additional testing layer: Alkion Dev itself is the app
used for testing. The workspace/banner/profile-switching behavior above is
superseded. Current startup uses the existing normal profile. Ordinary
Profile → Data → Import Reps data accepts full/history files, confirms staged
bytes and optionally applies exported preferences. Approximation rationale stays
in import preview/set details rather than recurring History test chrome.

The correction is independently reviewed through `dbcc1f4`. Focused transfer
36, UI/runtime 48, consumer 61 and cleanup 41 cases PASS; analyzer clean. Cleanup
first preserves a verified backup and refuses unknown files, restore selection
or retained generations outside its exact backup coverage. It runs only after
a successful normal-profile full import; the app is never cleared or replaced
with another profile.

An existing Android 16 emulator normal profile imported the synthetic full
fixture, showed its History and Plan, and retained both after ordinary restart.
There was no test banner, workspace entry, profile switch or cleanup warning.
The reviewed optimized Dev update was installed on the selected Android 17
phone. The owner elected to perform the full phone import later, so that import
and consequent retired-profile cleanup remain unclaimed. Temporary phone screen
settings were restored. Earlier A5 numerical-performance limits remain open.

## Catalog and whole-app visual consistency — 2026-11-01

The [approved plan](../plans/2026-11-01-catalog-visual-consistency.md) and
[whole-app inventory](ui-consistency-2026-11-01.md) cover catalog clarity, shared
motion and presentation consistency. T1 is independently reviewed at `789eb04`;
T2 and its startup failure correction are independently reviewed through
`2220140`. T3 adds native keyboard/focus handling to ordinary actions, a true
48dp day-expand target, 16dp row insets and 8dp control corners. Existing exact
values, callbacks, editing guards and save/retry boundaries are retained.

T3 and its two corrections are independently reviewed through `c6ffcdf`.
Dark/English and light/Spanish keyboard cases pass (6); affected editor, History,
Profile and summary tests pass (81), with a History/focus recheck passing 25.
The full app run at `55232c5` finished with **2385 passed, 3 failed, 2 skipped**.
The Back-label failure is resolved by `cf8c55d` and 28 affected tests passing.
Both F5 failures were asynchronous SQLite/AnimatedSize readiness in the test:
`c6ffcdf` waits boundedly for the actual delete action to be loaded and hit-testable,
retaining refused/forwarded COMMIT assertions (2/2 pass). Final semantic/layout
checks pass 31/31; analysis reports zero issues and named formatting is clean.
These are focused resolutions, not a second full-suite run. The two skips require
an absent `ANIMUS_LIVE_FIXTURE` (including its entry-only variant).

The [native evidence inventory](ui-consistency-2026-11-01.md#bounded-android-evidence)
records the completed representative API 36 debug-emulator batch: dark 412dp/1×
main flows and light 320dp/2× catalog, controls and live-workout confirmation,
plus light 412dp Profile. Synthetic selection/repetition, guards, logging/rest,
Finish/summary, History/Progress and background restoration worked. Recordings
were inspected; the existing Today artwork fallback and all unrun native cases
are explicit. Sparse software-emulator window timings do not qualify hardware
smoothness. The task emulator and dedicated ADB server are stopped. Implementation
and bounded qualification are complete; no publication, physical-device or full
native-matrix qualification is implied.


## Phone UI and media integration — 2026-11-02

This installation integration combines reviewed UI source `a0e240c` with media
source `dacf3fa` (the latter only records installation after runtime source
`4ebf071`). Their common baseline is `0c30218`. It preserves the existing
196 exact media mappings, 579 bundled frames, original artwork and notices,
and the reviewed catalog discovery, responsive selection and motion behavior.
No catalog identity, data model, storage, synchronization or package dependency
changes are introduced.

The current details sheet includes the existing manual media positions and
credits alongside reviewed catalog facts and actions. Matched result rows keep
the media still, equipment cue, exact label and independent selection/repeat/menu
controls; narrow large-text rows retain the reviewed separate action row.
Shared sheets retain the bounded/reduced-motion transition contract.

Qualification: 263 focused catalog/media/selection/shared-sheet tests PASS,
including selected media rows at 320dp/2×; eight media-integrity tests PASS; the
actual-bundle verifier confirms all 196 mappings and 579 frames. Whole-app
analysis reports zero issues and named formatting is clean. A bounded two-test
host render batch passes and shows decoded artwork, complete selected-row words,
equipment and independent actions, plus scrollable positions/credits at 320dp/2×.
These captures are host evidence, not native qualification. Media assets, resolver,
media widgets, localizations and asset declarations remain byte-identical to the
reviewed media tip.

Exact installation artifact evidence is recorded separately; this source
integration alone does not claim a new device installation or public release.
Independent review and optimized-APK preservation checks precede the requested
in-place phone update.
