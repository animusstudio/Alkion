# Alkion on a real iPhone: installing and what to try

Parent: [development](development.md#ios). Plan: [ready for a real iPhone](../plans/2026-12-28-iphone-ready-for-testing.md).

What a simulator cannot show is tried here by hand. Use only made-up workouts: no real history, no real server account. Write down
the iPhone model, the iOS version, the file's name, and for each point what happened.

## What is needed

- An iPhone with iOS 15 or newer. The running workout on the lock screen needs iOS 16.2, its buttons iOS 17, the Dynamic Island an
  iPhone that has one.
- A Windows PC or a Mac, a cable, and [Sideloadly](https://sideloadly.io/) or [AltStore](https://altstore.io/). On Windows they need
  iTunes from Apple's website, not from the Microsoft Store.
- An Apple account to sign with. A free one is enough; one made only for this is best, because its password goes into that program.
- The file `alkion-<version>-ios-preview.ipa`: the result `iphone-preview` of an `ios.yml` run on `main` on
  GitHub. One built from release 1.0.0 has the same
  name, but no workout on the lock screen.

## Installing

1. iPhone: Settings, Privacy & Security, **Developer Mode** on, restart (iOS 16 or newer). If the entry is missing, connect the
   iPhone to the program once.
2. Connect the iPhone, tap **Trust**, open the `.ipa` in the program and start. Keep the app's extensions: one of them is the workout
   on the lock screen.
3. iPhone: Settings, General, **VPN & Device Management**, tap the Apple account, **Trust**.
4. Open "Alkion Dev".

With a free account the app opens for 7 days. Then install the same or a newer file **over it**, with the same account and program:
the data should stay. Removing the app removes the data, so save a backup first (Profile, Backup & restore). Apple allows a free account three such apps
on one iPhone.

## What to try

First what everything else depends on:

1. The app installs and opens. If the program reports an error about an extension, install once without extensions, note it, and go on:
   everything but the workout on the lock screen has to work.
2. Start a workout, read the explanation, allow notifications, log a set. Lock the iPhone: the rest counts down there, with the
   next exercise.

The end of a rest:

3. Locked, let a rest of one minute run out. "Rest finished" comes on time, and the iPhone **vibrates**. No sound.
4. The same with the silent switch on, and once with a Focus on (then nothing may come, as with every app).
5. The same with a rest of five minutes, without touching the iPhone.
6. With the workout on screen no alert comes. The screen stays on by itself.

The buttons (iOS 17 or newer):

7. Locked, tap **+30s**, then **Skip rest** in the next rest. Does it work at once, or does the iPhone want Face ID first? The
   alert comes at the new time only, and not after Skip rest.
8. Swipe Alkion away in the app switcher during a rest and tap **+30s** on the lock screen. Open Alkion: the rest has 30 seconds
   more, once. Then the same right after a change of the rest in Alkion: if the workout on the lock screen is dim with a spinner, note
   for how long. Until it is gone a tap there opens Alkion.
9. At the end of a rest, how long until the lock screen itself says "Rest finished"?
10. Hold the Dynamic Island: nothing is cut off, and both buttons work.
11. Tap the workout on the lock screen: Alkion opens in the workout. Finish: it disappears from the lock screen.

The rest of the app:

12. A whole workout of an hour on battery: the charge before and after, and whether the iPhone gets warm.
13. The body figure and the exercise films: smooth, or stuttering? On a Pro model scroll History too: it should run at 120 frames.
14. Save a backup to "On My iPhone" and to iCloud Drive, remove the app, install it again and restore each.
15. Sign in to a trial server, also one in the home network: iOS asks about the local network. Lock the iPhone, wait, open Alkion: still signed in.
16. Restart the iPhone during a workout. Open Alkion: the workout is there.
17. Low Power Mode, and Settings, Accessibility, Motion, **Reduce Motion**: the background and the films stand still.
18. The largest text size of Settings, Display & Brightness: nothing on the lock screen is cut off.
