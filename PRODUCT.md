# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users

People who plan and record strength-training workouts. The immediate operating context is the owner's own Android phone; synthetic Linux workflows support development and do not establish Android qualification.

## Product Purpose

Alkion is an offline-first workout planner and logger. It lets a person manage exercises and training days, record sets, resume an interrupted workout, and review workout and bodyweight history without requiring an account or network connection. A profile can optionally sign in to a server it names and then exchanges its records with that server while the app is open; with no server, nothing is sent or fetched. Sync is not a backup.

## Positioning

The app keeps the local workout workflow available without an account. A later optional sync path is intended to complement local use, not replace it.

## Operating Context

People use Alkion on an Android phone before, during and after strength training. A workout can be minimized and resumed. The app also supports reviewing history and progress, editing plans and exercises, managing preferences, and using existing export and recovery flows. Synthetic Linux tests exercise local workflows and the optional connection. A disposable Android emulator qualifies the measured first-use screens and offline startup; physical-phone, owner-storage and sync qualification remain separate.

## Capabilities and Constraints

- First use offers Start on this phone, Sign in and Restore a backup; entering the start or backup choices alone creates no profile. Existing/restored profiles open directly. New local profiles have an empty exercise library; existing and restored exercises are preserved. Current workflows include Today, Progress, History and Plan navigation; workout entry/resume/finish; exercise and training-day editing; bodyweight measurements; unit, language, theme and appearance settings; and existing export, backup and recovery surfaces.
- Local use remains account-free. The optional sync connection (first use or Profile) takes a server address the user types and uses that server's own sign-in; passwords, passkeys and account enrollment stay with the server. A signed-in profile syncs its records while the app is open, never while it is closed. The manual send of one workout to an Animus connection is retired.
- Keep exact recorded values, ordering, dates, units and evidence distinctions. Missing or incomplete information must not be presented as a zero or as a medical conclusion.
- Physical-phone installation and owner-storage behavior remain unqualified. Synthetic host and emulator checks establish only their measured behavior; the onboarding emulator run does not qualify body artwork.
- Flutter is the existing client implementation. No new runtime, backend or dependency is selected by this product record.

## Brand Commitments

The product name is Alkion, with the existing “Alkion, by Animus” endorsement. The owner selected the established Reps specimen and Animus branding as the UI reference. No new product identity or visual direction is in scope.

## Evidence on Hand

The repository contains the Flutter app, synthetic fixtures, focused widget/workflow tests, and a public workout-tracker visual handoff. Linux synthetic local workflows and real disposable-provider/API connection boundaries are tested. The [acceptance record](docs/alkion/acceptance.md) gives their scope and current native adapter limits. No real personal data is included in design fixtures; these checks do not qualify owner storage or synchronization.

## Product Principles

- Keep essential workout use available offline and without an account.
- Preserve user-owned workout history and exact recorded values.
- Make incomplete evidence and failed or interrupted operations understandable.
- Add optional sync only through its separate reviewed workstream.

## Accessibility & Inclusion

Use Android-sized touch targets, respect system text scaling and reduced-motion settings, and retain the supported English, German, Spanish and Italian translations. Keep dark and light appearance readable.
