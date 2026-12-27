# The body figure on iOS

Date: 2026-12-27. Lane: **Standard**. Status: **Done** on 2026-12-27, approved by the owner the same day.
Parent: [development](../alkion/development.md#ios).
Related: [the bundled body figure](2026-12-23-body-figure-replacement.md),
[Alkion starts on the iOS simulator](2026-12-24-ios-first-start.md).
Written on `48cfca1f`. Branch `feat/ios-body-figure-20261227`.

## Outcome

On an iPhone, Today, Progress and Explore show the same body figure as on Android: coloured by the training, turning
with the finger, and in Explore a tap on a muscle selects it. Today iOS says "Artwork unavailable" in its place.
The simulator check shows the figure and taps a muscle on every pull request that touches the app.

## What is there today

Read in the code and in WebKit's public source; none of it has been tried on iOS yet.

- **The drawing is shared already.** A small local web page (`app/assets/character_body/`) draws the figure. Only the frame
  around it is Android's: `CharacterBodyView.kt` serves the page its files and passes messages.
- **The Dart side asks for Android by name.** `CharacterBody` makes an `AndroidView` and is "unavailable" elsewhere.
- **The figure's files are only in Android's package**, in `android/app/src/main/assets/body_models/figure/` (6 MB).
- **The page checks the figure's hash with a function that browsers give only to trusted pages.** WebKit trusts a page
  that the app serves itself under its own address scheme, and the page's content rules (`'self'`) work there too.
- **iOS 15.0 to 15.3 lack one function the page uses** (`Object.hasOwn`, since 15.4). Alkion supports iOS 15.
- **The check's own pictures cannot show it.** They are drawn by Flutter, which leaves native views out.

## Decisions

- **D1 Apple's web view, same page.** A Swift file beside `IosDocuments.swift` offers the same view name, channel, messages
  and states as Android. The page's files stay as they are; the bridge name that the page expects and the missing function
  of older iOS come from a short script that the iOS view adds. No new package.
- **D2 As closed as on Android.** The view answers only for the same fixed list of files, with the same headers and content
  rules, and refuses everything else: other addresses, navigation, new windows. It stores nothing. Messages are checked in
  both directions with the same limits. A test compares the two lists and the content rules, so they cannot drift apart.
- **D3 One copy of the figure.** The Xcode project takes the files from Android's folder. Nothing moves, so Android's package
  stays the same. `verify_body_models.py` also checks the built iOS app against the approved hashes.
- **D4 Flutter keeps the fingers.** The web view takes no touch, does not scroll or zoom and is hidden from VoiceOver;
  turning, tapping and the spoken labels are the shared Dart code. It is see-through, so the waves show behind it.
- **D5 It rests when nobody sees it**: in the background and while hidden, as on Android. When iOS ends the web view's
  process, the figure loads again by itself; only a second end before it is ready shows the error.
- **D6 No kept view at first.** Android keeps one finished view to open Explore faster. iOS makes a new one each time until a
  real iPhone shows that this is too slow.
- **D7 A real picture.** For the figure, the check takes the simulator's own screenshot, and tests that the figure's area is
  neither empty nor one colour. The picture is also looked at before the work is called done.

## Not in this plan

Any change to the figure's look or to Android. Speed and memory on a real iPhone. Notifications, the screen staying on,
frame rate, battery saver, signing, store identity.

## Acceptance

- **A1** On the simulator, Today shows the figure. While a workout with a logged set runs, and in Progress after it, the
  trained muscles are coloured. (Today after a finished workout without a plan is neutral, on Android too.)
- **A2** In Explore a tap on a muscle selects that muscle, and a drag turns the figure.
- **A3** After going to the background and back, and after changing tabs, the figure is still there and answers.
- **A4** Loading looks as on Android: the glyph skeleton lies above the native view and dissolves; the background shows
  through around the figure.
- **A5** The view serves no file outside the list and opens no other address.
- **A6** A missing file or an ended web process shows the existing message; the rest of the app works on, and retry works.
- **A7** The built iOS app holds exactly the approved figure files; a changed or missing one fails the check.
- **A8** Android behaves as before: `app-ci` is green, and nothing under `app/android` or `app/assets/character_body` changes.

## Tasks

- [x] **T1 The iOS view** (D1 to D6; A1, A3 to A8). `ios/Runner/IosCharacterBody.swift`, `AppDelegate.swift`,
  `Runner.xcodeproj/project.pbxproj`, `lib/ui/character_body.dart`, `tool/verify_body_models.py` and its test,
  `test/ui/character_body_test.dart`, the test that compares the lists. In `app_flow.dart`, Today waits for the figure to be ready
  instead of expecting the message. Standard code.
- [x] **T2 The check** (D7; A1 to A3). `integration_test/{app_flow.dart,ios_simulator.py}`, `ios.yml`, the `Makefile` for the check of
  the built app. The steps join the existing flow, so nothing is built again. Standard code. Checks: the workflow.
- [x] **T3 Record.** Results in [acceptance](../alkion/acceptance.md); the iOS part of development; `app/AGENTS.md`; `AGENTS.md`
  if a line there is no longer true. Docs.

T1 first, with an early push: its first run answers the open questions below. One review for T1 and T2 together. The tests
of a task run once, by its implementer, and CI runs everything.

## Owner decision

- **O1 Pushes while it is being built.** Given 2026-12-27. As in the last three plans: approving this plan also covers pushes to this one public
  branch (a draft pull request), never forced, each after the outgoing-range check and only within the files named above.
  Merging needs its own approval.

## Risks

- **Graphics on GitHub's Macs.** The page needs WebGL. The simulator on a virtual Mac may draw it slowly or not at all. If it does
  not, the check covers only the view, its files and the message; A1 to A4 then wait for a real iPhone and the docs say so.
- **Flutter above a native view.** Flutter composes the two differently on iOS than on Android. If the skeleton or the fading does not
  look right, iOS gets the simplest thing that does, for example the figure without the dissolve; the owner sees the picture.
- **Older iOS.** The check runs on iOS 26.5 only. iOS 15 gets the added function but is not tried.
- **A simulator proves no speed.** Whether the figure turns smoothly, and how much battery and memory it takes, needs a real iPhone.

## Result

All three tasks done. GitHub's Macs draw the figure. One difference from Android: iOS draws the page only while its view
is painted, so the view lies nearly transparent below the skeleton and fades in, instead of being opened cell by
cell. The code was reviewed twice without a blocking finding; the findings are fixed, except that a reloaded figure
can repeat its first turn on Today. Results: [acceptance](../alkion/acceptance.md).

Next: the owner's approval to merge.
