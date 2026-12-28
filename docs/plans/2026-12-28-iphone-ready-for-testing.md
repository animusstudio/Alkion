# Alkion ready for a real iPhone

Date: 2026-12-28. Lane: **Standard**. Status: **Approved** by the owner on 2026-12-28, with O1 to O3 as proposed.
Parent: [development](../alkion/development.md#ios).
Related: [rest alert on Android](2026-11-08-rest-alerts-and-notifications.md),
[background actions on Android](2026-11-08-background-notification-actions.md),
[the body figure on iOS](2026-12-27-ios-body-figure.md).
Written on `1053675b`. Branch `feat/iphone-ready-20261228`.

## Outcome

Everything the Android app does in a workout also works on an iPhone, and the app can be installed on a real one to be tried
there with a check list. That includes the end of a rest announced on a locked phone, and the running workout on the lock screen and in the
Dynamic Island: its clock, the rest counting down, the next exercise, **+30s** and **Skip rest**.

## What is there today

Read in the code, in Flutter 3.44.0, in the notification package (21.0.0) and in Apple's documentation; not tried on iOS yet.

- **All of it stops at "is this Android"**: the notification, the screen staying on, the question before the first workout, battery saver.
- **"Reduce Motion" of the iPhone has no effect.** Flutter reports it apart from Android's setting, and the app reads only Android's.
- **iOS has no lasting notification with a running clock.** Its place is Apple's *Live Activity* (from iOS 16.2, its buttons from 17),
  a small program of its own inside the app, in SwiftUI. iOS draws the clock itself. It cannot plan its own change; it only learns
  that its content is out of date at a given moment, and iOS redraws it, by reports sometimes late.
- **iOS shows a planned notification on time without the app running.** The package we have does this. Without a sound it does not
  vibrate, by developers' reports; Alkion's alert vibrates without a sound.
- **iOS asks for permission once.** "Already explained" is in the backup, so after a restore on a new iPhone nobody would be asked.
- **The iPhone's own backup takes Alkion's data with it**, installation identity included. Android is told not to.
- **An unsigned file for iPhones** is part of the 1.0.0 release work, a separate branch. It has never run on an iPhone. Whoever installs
  it signs it with their own Apple account; with a free one it opens for seven days, then it is signed again.

## Decisions

- **D1 Two parts.** The *rest alert* is a planned notification through the existing package. The *running workout* is a Live
  Activity, in our own Swift behind one small channel. No new package. Session code, texts and Android's calls stay as they are.
- **D2 The alert is planned when the rest starts**, also while the workout is on screen, and is only not shown there. So nothing
  has to happen in the moment the app leaves the screen. A change replaces the planned alert, never "remove, then add". One
  already shown goes away with the next rest, on return to the workout, and at the end.
- **D3 Vibration without a sound**, as on Android: the alert carries a silent sound file. See O2.
- **D4 The Live Activity.** Rest: countdown, next exercise, two buttons. Otherwise: workout, next exercise, time since the start.
  At the end of a rest it changes to "Rest finished" by itself. Black, the app's type, the orange accent for the clock, four
  languages. The owner sees the pictures before the merge.
- **D5 One place decides about a tap.** A button runs the Dart code Android's buttons run: it writes the tap to the existing
  journal, and the app applies it. If iOS has ended the app, Swift starts Flutter without a screen for that same code, which
  shows the new time and moves the alert. It never opens the database.
- **D6 It follows the workout**: started, changed and ended with it. A start without a running workout ends one left over. A tap
  opens the workout. iOS itself ends a Live Activity after eight hours.
- **D7 Asking.** The same explanation before the first workout. On iOS it depends on whether iOS has asked yet, not on the stored
  note. The message about switched-off notifications names the iPhone's settings there.
- **D8 Screen on, battery saver, Reduce Motion.** The rules of Android, with the iPhone's own switches. Reduce Motion is read in one place
  at the root, so every screen follows. The frame rate needs nothing: the app allows 120 already; the check list looks at it.
- **D9 The iPhone's backup leaves Alkion's data out**, as on Android. See O3.
- **D10 No Android left on screen.** The licenses page names Android's libraries only on Android, and on iOS those really inside.
- **D11 Installing.** The unsigned file of the release work, now with the Live Activity inside. It needs no special right from Apple, so a
  free account can sign it. If only the small program fails to install, the app must work without it.
- **D12 Older iOS.** 15 to 16.1: the alert only. 16.2 to 16.x: also the Live Activity, without buttons.

## Not in this plan

Changes on Android. Sounds and alarms that break through silent mode or Focus. The Apple Watch. And what only the App Store or
TestFlight needs, because a paid account comes first and the trial can change it: signing, the final app ID, Apple's privacy file, the store
page, the Flutter upgrade for Xcode 27 (it also touches Android).

## Acceptance

- **A1** With another app in front, the end of a rest shows "Rest finished" with the next exercise, on time. With the workout on
  screen nothing is shown; on another tab of Alkion it is.
- **A2** After +30s the alert comes at the new time only; after Skip rest, Finish or Discard it does not come.
- **A3** During a workout the lock screen and the Dynamic Island show D4, and the clocks run while the app is in the background.
- **A4** +30s and Skip rest work there without opening Alkion, in the background and after the app was ended. Opened again, the
  workout has the same rest; no tap counts twice.
- **A5** Finish and Discard remove the Live Activity; so does a start without a running workout. Tapping it opens the workout.
- **A6** The permission question comes only after the explanation, also after a restored backup. Refusing starts the workout normally.
- **A7** The screen is kept on exactly while the workout is open and the setting is on.
- **A8** With Live Activities switched off, missing or on older iOS, everything else works and no error appears.
- **A9** With Reduce Motion nothing moves that stands still on Android; with battery saver the background and films rest.
- **A10** Alkion's data folder is marked as "not in the backup", also after a restore.
- **A11** No text on an iPhone names Android's settings or libraries.
- **A12** The file for iPhones is built by GitHub with the Live Activity inside, and there are install steps and a check list.
- **A13** Android behaves as before: `app-ci` is green and nothing under `app/android` changes.

## Tasks

- [x] **T1 Alert, permission, screen on** (D1 to D3, D7; A1, A2, A6, A7). `lib/session/workout_notification*.dart`, `lib/util/keep_screen_on.dart`,
  `lib/shell/notification_explainer.dart`, `lib/main.dart`, the ARB files, `ios/Runner/`, the Xcode project, their tests. Standard code.
- [x] **T2 Small things** (D8 to D10; A9 to A11). `lib/util/power_save.dart`, `lib/theme/app_theme.dart`, the root in `lib/main.dart`,
  `lib/ui/licenses_page.dart`, `assets/licenses/`, `ios/Runner/`, their tests. Simple code.
- [x] **T3 The Live Activity** (D4, D6, D12; A3, A5, A8). New `ios/WorkoutActivity/`, `ios/Runner/IosWorkoutActivity.swift`, `Info.plist`, the
  Xcode project, `lib/session/workout_activity.dart` and its test. Standard code.
- [x] **T4 The buttons** (D5; A4). Two actions in Swift, `lib/session/notification_background.dart`, their tests, the import guard
  included. Standard code, at the higher effort: it touches the rest the user sees.
- [x] **T5 The check** (A1 to A10). A step with real taps in `integration_test/`, `Makefile`, `ios.yml`: explanation and Apple's question, a
  rest, the alert on the home screen, the lock screen's list, both buttons, the app ended and a tap, Finish; Reduce Motion;
  the mark of the folder. Pictures of the lock screen and the Dynamic Island. Standard code.
- [ ] **T6 The file and the check list** (D11; A12). The preview build with the Live Activity, checked inside the file; install steps;
  `docs/alkion/iphone-check.md`: vibration, silent mode, locked phone and buttons, a rest of several minutes, a whole workout on battery,
  speed and warmth with the figure and films, 120 frames, iCloud Drive, sign-in, restart, a backup saved and restored. Simple.
- [ ] **T7 Record.** [Acceptance](../alkion/acceptance.md), [notification actions](../alkion/recovery.md#notification-actions), development, `AGENTS.md` files. Docs.

T1, then T3 with an early push of an almost empty Live Activity, which answers the first two risks. T2 can run beside them. T4, T5, T6
follow. The release work changes some of the same files, so its merge is taken in as soon as it is on `main`; T6 needs it. Review: T1 and T2
together, then T3 to T6. The tests of a task run once, by its implementer, and CI runs everything.

**The trial on the iPhone** follows the merge, with trial data only. What it finds becomes a short plan of its own.

## Owner decisions

- **O1 Pushes while it is being built.** As in the last plans: approving this plan also covers pushes to this one public branch (a draft pull
  request), never forced, each after the outgoing-range check and only for the work above. Merging needs its own approval.
- **O2 Vibration.** Proposed: the silent sound file. It rests on reports, and only a real iPhone shows it. If it fails there: Apple's
  standard sound, audible, or a vibration when the iPhone is on silent.
- **O3 The iPhone's backup.** Proposed: leave Alkion out, as on Android. Then a new iPhone starts empty until a backup is restored or a
  server connected. Otherwise two phones could share one installation identity, which sync must never see.

## Risks

- **Building it.** Flutter and a second program in one Xcode project are known to clash over the order of the build steps; the fix is
  known. Whether the simulator runs it unsigned is open. If not, the check covers the rest, and the Live Activity is first seen on the iPhone.
- **Installing it.** That free accounts can sign an app with a Live Activity rests on reports by other developers.
- **Tapping Apple's screens.** The lock screen belongs to Apple; a new iOS can break the check without a fault in the app.
- **Buttons on a locked iPhone.** Apple writes that they need an unlocked phone; developers report that an app can allow them.
  The app asks for that. If iOS refuses, Face ID comes first.
- **"Rest finished" on the lock screen can be late.** The alert does not depend on it. A Focus silences the alert, as on Android.

## State

T1 to T5 done: [results](../alkion/acceptance.md). Two reviews passed with small findings, all handled. Of T6 the install steps and the
[check list](../alkion/iphone-check.md) are written, of T7 everything but the last results.

Next: the merge of the release work into `main`, taken in here; then the file for iPhones with the Live Activity inside (T6).
