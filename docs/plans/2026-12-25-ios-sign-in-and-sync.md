# Sign-in and sync on iOS

Date: 2026-12-25. Lane: **Standard, with a security review**. Status: **Done** on 2026-12-26, approved by the owner the same day.
Parent: [development](../alkion/development.md#ios).
Related: [files and backups on iOS](2026-12-24-ios-files-and-backups.md),
[sync protocol](../alkion/sync-protocol.md), [reference server](../alkion/sync-reference-server.md).
Written on `6a9ae598`. Branch `feat/ios-sign-in-20261225`.

Sign-in is a full-lane subject. This plan changes neither the protocol's rules nor the sign-in and sync logic:
it puts Apple's parts behind the interfaces that Android and Linux already use. So it has no separate spec,
but T1 is implemented and reviewed at the full lane's level.

## Outcome

On an iPhone, someone can sign in to a server, in the app or in the browser, and their workouts go up and come
back in a new installation. The simulator check does this with real taps on every pull request that touches the app.

## What is there today

Read in the code; none of it has been tried on iOS yet.

- **Secrets are refused.** `OsSyncSecretStore` knows only Android and Linux, so every sign-in on iOS would end with
  "secure storage unavailable". The package it uses (`flutter_secure_storage`) already has an Apple part, for the Keychain.
- **iOS is taken for Linux.** `OidcSyncSignIn` would open the browser and wait on a loopback port, which iOS stops once
  the app is behind. The package it uses (`oidc`) already has an Apple part, for the system's own sign-in window.
- **The Keychain outlives the app.** After removing Alkion its sign-in would stay on the phone. Android removes it.
- **The password screen can end up in the app switcher.** Android hides it there; the same call does nothing on iOS.
- **Nothing to change:** the in-app screens, tokens, engine and scheduler. Each request has its own connection
  and time limit, and the app syncs again when it comes to the front, so a suspended app recovers.

## Decisions

- **D1 Keychain, this phone only.** Entries are readable after the first unlock since a restart, never go to iCloud and
  never move to another phone, and have a name of their own, `alkion_sync_v1`. "Only while unlocked" would be
  stricter, but a renewal that ends just as the phone locks would lose the new token and sign the person out.
  On a phone set up from another one's backup, Alkion says "Sign in again".
- **D2 A new installation starts clean.** Before the first screen, when the app's folder holds no profile, iOS deletes the
  sign-ins an earlier installation left, and only those. If that fails the app starts all the same. With a
  profile there, nothing is deleted.
- **D3 The system's sign-in window** (`ASWebAuthenticationSession`), through the package's own call, as on Android. The time
  limit, cancelling and the checks of the answer stay in the shared code. The window is private: no cookies are kept or
  reused, and so iOS should not ask first whether Alkion may use the site. Someone already signed in to that site in
  Safari types the password again; with `oidc_code` the protocol asks for that anyway.
- **D4 The return address** of iOS development builds is the one of Android development builds,
  `dev.animusstudio.alkion.dev:/oauth2redirect`. A server that accepts those builds needs no change. The protocol's
  table gets the line. A release address comes with the release identity.
- **D5 The app switcher.** While the in-app sign-in screen shows, iOS covers the app when it goes to the background, on the
  same channel as on Android. iOS has no switch against screenshots; the docs say so.
- **D6 Servers at home.** iOS asks before an app may reach devices in the local network. The app gets the sentence for that
  question. The simulator does not ask.
- **D7 The check uses stand-ins on the Mac itself**: the reference server for the in-app sign-in, and the tests' stand-in
  for `oidc_code` with a small sign-in page for the browser. No real server, account or password.

## Not in this plan

The body figure, notifications, a real iPhone, signing, store identity, sync while the app is closed. Offering to save the
password in the phone's password manager: it needs the paid developer account and a file on each server's website.
Filling a password by hand from the manager is iOS's own function.

## Acceptance

- **A1** On the simulator: with a workout in the app, sign in with name and password from Profile; the workout arrives at the
  server. The app is closed and opened again and is still signed in, without typing anything.
- **A2** The app is removed and installed again; on the first screen, sign in through the browser window; the
  workout is in History.
- **A3** Closing the browser window without signing in changes nothing, shows no error and allows another try.
- **A4** After a new installation, the Keychain holds no sign-in of the earlier one. With a profile there, none is deleted.
- **A5** A Keychain that refuses shows the existing "secure storage" message; no token is written anywhere else.
- **A6** An answer after the time limit, or to another address, is refused on iOS as on Android.
- **A7** Android and Linux behave as before: `app-ci` is green, nothing under `app/android` changes, and
  their secret-store options are the same.

## Tasks

- [x] **T1 Keychain and browser window** (D1 to D4, D6; A3 to A7). `lib/sync/adapters/os_secret_store.dart`,
  `lib/sync/oidc_sign_in.dart`, `lib/sync/signin/{auth_browser,platform}.dart`, the first-start path in `lib/main.dart`,
  `ios/Runner/Info.plist`, and entitlements in the project only if the simulator refuses without them. Tests:
  `test/sync/adapters/os_secret_store_test.dart`, `test/sync/signin/`, `test/sync/oidc_*_test.dart`, the first-start tests.
  `app_flow.dart` puts an entry in the real Keychain before the first screen and finds it gone after it.
  Full-lane code, security review.
- [x] **T2 The app switcher** (D5). A small Swift file beside `IosDocuments.swift`, `lib/ui/sync/animus_sign_in.dart`, its test.
  Standard code.
- [x] **T3 The check with real taps** (D7; A1 to A3). The tap project, `ios_simulator.py`, two `make` targets, `ios.yml`, and a
  runnable form of the stand-ins with a sign-in page. It uses the app and the backup of the earlier steps, so
  nothing is built again. Standard code. Checks: the workflow.
- [x] **T4 Record.** Results in [acceptance](../alkion/acceptance.md); development, storage, the protocol's table of return
  addresses, the reference server, `app/AGENTS.md`. Docs.

T1 first. Its first push also answers the two open questions below. T2 and the host part of T3 can run beside it.
One review for each of T1, T2 and T3; the tests of a task run once, by its implementer, and CI runs everything.

## Owner decision

- **O1 Pushes while it is being built.** Given 2026-12-26. As in the last two plans: approving this plan also covers pushes to this one
  public branch (a draft pull request), never forced, each after the outgoing-range check and only within the files
  named above. Merging needs its own approval.

## Risks

- **The Keychain on an unsigned simulator app.** Other projects report the error -34018 where the build is not signed at
  all. If it appears, the simulator build gets a local signature or an entitlements file; neither needs an account.
- **The browser window under test.** The package's authors report that a page which returns by itself no longer finishes on the
  iOS 26 simulator; a real tap may behave differently, and another project reports this working on iOS 26.5. **If it cannot be made
  to work there**, A2 uses the in-app sign-in, A3 stays with the tests on this computer, and the browser window waits for a real
  iPhone. The docs then say that plainly.
- **A longer check**: the simulator job took 22 to 27 minutes; this adds an estimated 5 to 8.
- **What a simulator cannot show:** the question about the local network, a locked phone, a phone set up from another one's
  backup. The cover in the app switcher is only reviewed, not seen by the check.

## Result

All four tasks done. Neither risk came true: the Keychain works on the unsigned simulator build, and the sign-in
window returns to the app after a real tap. T1, T2 and T3 were reviewed without a blocking finding; their small
findings are fixed. Results: [acceptance](../alkion/acceptance.md). The green job took 26 minutes, the two new
steps under 5 of them.

Next: the owner's approval to merge.
