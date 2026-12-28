# The workout notification on iOS, and the screen staying on

Date: 2026-12-28. Lane: **Standard**. Status: **Proposed**.
Parent: [development](../alkion/development.md#ios).
Related: [rest alert on Android](2026-11-08-rest-alerts-and-notifications.md),
[background actions on Android](2026-11-08-background-notification-actions.md),
[the body figure on iOS](2026-12-27-ios-body-figure.md).
Written on `1053675b`. Branch `feat/ios-workout-notification-20261228`.

## Outcome

On an iPhone the end of a rest is announced also when the phone is locked or another app is open. The running workout is on
the lock screen and in the Dynamic Island: its clock, the rest counting down, the next exercise, **+30s** and **Skip rest**.
While the workout is on screen, the screen stays on. Today iOS has none of it.

## What is there today

Read in the code, in the notification package (21.0.0) and in Apple's documentation; none of it has been tried on iOS yet.

- **All of it stops at "is this Android".** `WorkoutNotification`, `KeepScreenOn` and the question before the first workout do
  nothing on iOS. The setting "Keep the screen on during a workout" is shown there, without effect.
- **iOS has no lasting notification with a running clock.** Its place is Apple's *Live Activity* (iOS 16.2 for what we need,
  its buttons iOS 17). It is a small program of its own inside the app, written in SwiftUI. iOS draws the clock itself.
- **iOS shows a planned notification on time without the app running.** The package we have does this part.
- **A Live Activity cannot plan its own change.** It only learns that its content is out of date at a given moment; iOS then
  redraws it, by reports sometimes late. So the alert must be the notification, and the Live Activity the display.
- **A notification without a sound does not vibrate**, by developers' reports. Alkion's alert vibrates without a sound.
- **iOS asks for permission once.** Until an app has asked, it is not even listed under notifications in Settings. "Already
  explained" is in the backup, so on a new iPhone with a restored backup nobody would ever be asked.

## Decisions

- **D1 Two parts.** The *rest alert* is a planned notification through the existing package. The *running workout* is a Live
  Activity, in our own Swift behind one small channel. No new package. `WorkoutNotification` keeps its interface, so the session
  code, the texts and the "next exercise" line stay shared. Android's calls stay as they are.
- **D2 The alert is planned when the rest starts**, also while the workout is on screen, and is only not shown there. Then
  nothing has to happen in the moment the app leaves the screen. A change replaces the planned alert under the same number,
  never "remove, then add". An alert already shown goes away with the next rest, on return to the workout, and at the end.
- **D3 Vibration without a sound**, as the owner decided for Android: the alert carries a silent sound file. See O2.
- **D4 The Live Activity.** Rest: countdown, next exercise, the two buttons. Otherwise: workout name, next exercise, time since
  the start. At the end of a rest it changes to "Rest finished" and the workout's clock by itself. In the app's look: black,
  its own type, the orange accent for the clock. Four languages. The owner sees the pictures before the merge.
- **D5 One place decides about a tap.** A button runs the Dart code Android's buttons run: it writes the tap to the
  existing journal, and the app applies it. If iOS has ended the app, Swift starts Flutter without a screen for that same code,
  which shows the new time and moves the alert. It never opens the database. No second copy of the rules in Swift.
- **D6 It follows the workout.** Started and changed with it, ended with Finish and Discard. A start of the app without a
  running workout ends one that was left over. A tap opens the workout. iOS itself ends a Live Activity after eight hours.
- **D7 Asking.** The same one-time explanation before the first workout. On iOS it depends on whether iOS has asked yet, not on
  the stored note. No permission is needed for the Live Activity. The message about switched-off notifications names the iPhone's
  settings there instead of Android's.
- **D8 Screen on.** The same channel and rule as on Android: on while the workout is open and the setting is on, otherwise off.
- **D9 Older iOS.** 15 to 16.1: the alert only. 16.2 to 16.x: also the Live Activity, without buttons.

## Not in this plan

Any change on Android. A sound, alarms that break through silent mode or Focus, the Apple Watch. Frame rate, battery saver,
reduced motion. Signing and store identity (the small program will need its own app ID there). Speed on a real iPhone.

## Acceptance

- **A1** With another app in front, the end of a rest shows "Rest finished" with the next exercise, on time. With the workout on
  screen nothing is shown; on another tab of Alkion it is.
- **A2** After +30s the alert comes at the new time only; after Skip rest, Finish or Discard it does not come.
- **A3** During a workout the lock screen and the Dynamic Island show D4, and the clocks run while the app is in the background.
- **A4** +30s and Skip rest work there without opening Alkion, with the app in the background and after it was ended. After opening
  it, the workout has the same rest; no tap counts twice.
- **A5** Finish and Discard remove the Live Activity; so does a start without a running workout. Tapping it opens the workout.
- **A6** The permission question comes only after the explanation, before the first workout, also after a restored backup.
  "Not now" and "Don't Allow" start the workout normally, and logging and the rest timer work.
- **A7** The screen is kept on exactly while the workout is open and the setting is on.
- **A8** If the user has switched Live Activities off, or iOS is older, everything else works and no error appears.
- **A9** Android behaves as before: `app-ci` is green and nothing under `app/android` changes.

## Tasks

- [ ] **T1 Alert, permission, screen on** (D1 to D3, D7, D8; A1, A2, A6, A7, A9). `lib/session/{workout_notification,workout_notification_render}.dart`,
  `lib/util/keep_screen_on.dart`, `lib/shell/notification_explainer.dart`, `lib/main.dart` (the message), the four ARB files,
  `ios/Runner/{AppDelegate,IosKeepScreenOn}.swift`, the silent sound, the Xcode project; the existing tests of these files.
  Standard code.
- [ ] **T2 The Live Activity** (D4, D6, D9; A3, A5, A8). New `ios/WorkoutActivity/`, `ios/Runner/IosWorkoutActivity.swift`, `Info.plist`, the
  Xcode project, `lib/session/workout_activity.dart` and its test. Standard code.
- [ ] **T3 The buttons** (D5; A4). The two actions in Swift, `lib/session/notification_background.dart` (a render for iOS, an entry
  for Swift), their tests, the import guard included. Standard code, at the higher effort: it touches the rest the user sees.
- [ ] **T4 The check** (A1 to A7). A new step with real taps in `integration_test/ios_files/`, `ios_simulator.py`, the `Makefile`,
  `ios.yml`: explanation and Apple's question, a rest, the home screen, the alert, the lock screen's list, both buttons, the app
  ended and a tap, Finish. Pictures of the lock screen and the Dynamic Island. Whether the screen is kept on is read from
  iOS. Standard code.
- [ ] **T5 Record.** Results in [acceptance](../alkion/acceptance.md); [notification actions](../alkion/recovery.md#notification-actions); the iOS
  part of development; `app/AGENTS.md`. Docs.

In this order, because they share files. T2 begins with an early push of an almost empty Live Activity: that answers the first two
risks. One review for T1 to T4 together. The tests of a task run once, by its implementer, and CI runs everything.

## Owner decisions

- **O1 Pushes while it is being built.** As in the last four plans: approving this plan also covers pushes to this one public branch (a draft
  pull request), never forced, each after the outgoing-range check and only within the files named above. Merging needs its
  own approval.
- **O2 Vibration.** Proposed: a silent sound file, so the iPhone vibrates and makes no sound, as on Android. That rests on
  reports, not on Apple's documentation, and only a real iPhone shows it. If it does not vibrate there, the other choice is Apple's
  standard sound: audible, or a vibration when the iPhone is on silent.

## Risks

- **Building it.** Flutter and a second program in one Xcode project are known to clash over the order of the build steps; the fix is known.
  Whether an unsigned build runs it on the simulator is open. If not, T1 is delivered alone and the rest waits for signing.
- **Tapping Apple's screens.** The lock screen and its own question about Live Activities belong to Apple; a new iOS can break
  the check without a fault in the app. The pictures show which it is.
- **Buttons on a locked iPhone.** Apple writes that buttons need an unlocked phone; developers report that an app can
  allow them. The app asks for that. If iOS refuses, Face ID comes first. A simulator does not settle it.
- **"Rest finished" on the lock screen can be late**, because iOS chooses the moment to redraw. The alert does not depend on it.
- **Focus.** A Focus or Do Not Disturb silences the alert, as on Android. The exception Apple offers needs signing.

Next: the owner's approval.
