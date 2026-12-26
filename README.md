# Alkion

<p align="center">
  <img src="docs/assets/brand/alkion-banner.png" width="800" alt="Alkion by Animus, with a classical bust formed from characters">
</p>

Alkion, by Animus, is a pre-1.0 workout app for Android with a Linux development
target. It works locally without an account or backend. Workouts, history,
training plans and settings live in a profile-scoped SQLite store.

The app includes workout logging and resume, rest notifications, an editable
exercise catalog, history and progress views, manual backup/restore and a history
export. Originals and uncertain recovery state remain
separate from corrections and derived results. Replicas are not backups.

A profile can optionally sign in to a server whose address the user types, with
that server's own sign-in (the [sync protocol](docs/alkion/sync-protocol.md)).
Once signed in, the app exchanges its records with that server at start and
resume and while it is open, never while it is closed. A profile with no server
makes no request, and sync is not a backup. First use offers Start on this
phone, Sign in or Restore a backup; existing profiles open directly. The earlier
manual send of one workout to an Animus connection is retired
([disposition](docs/alkion/legacy-retirement.md)). OTA updates remain separate
work. Final release identity and signing remain open; this repository does not
publish signed APKs or backend images automatically.

## Development

Use the existing [FVM](https://fvm.app/) installation and the committed Flutter
3.44.0 pin. From the repository root:

```sh
make -C app get
make -C app analyze
make -C app test   # full suite as bundles (tool/test_bundles.dart)
make -C app format
make -C app build
make -C app build-apk
```

Dependency resolution is offline and locked. `format` checks without changing
files. `build` produces the Linux bundle; `build-apk` produces the development
flavor's debug APK. Android builds need the Android SDK, Java 21 and an explicitly
selected disposable `ANDROID_USER_HOME` for debug signing. They do not install or
launch an app. See [app development](app/README.md) and the
[development guide](docs/alkion/development.md) for boundaries and qualification.

For a fresh checkout, see
[continuing development](docs/alkion/continuing-development.md).

## Source layout

- `app/lib/`: local store, domain workflows, backup/recovery, export and Flutter UI.
- `app/test/`: unit, widget, real SQLite and synthetic fixture tests.
- `app/tool/`: focused local SQLite and backup qualification tools.
- `scripts/`, `tests/`: retained capture evidence validation.
- `docs/alkion/`: current architecture, contracts, acceptance and owner gates.
- `docs/history/`, `docs/superpowers/`: source provenance and dated design history.

The bespoke Android campaign framework was retired on 2026-10-20; its source
and dated results remain in Git history. See the [retirement note and manual APK
smoke checklist](docs/alkion/android-smoke.md). Host tests do not qualify device behavior.

## Legacy Reps

v0.18.1 is the final legacy Reps release. Its Go backend, PowerSync service,
deployment stack, old API and release workflows have been removed from current
source. [Exact retirement provenance](docs/alkion/legacy-retirement.md) preserves
required non-runtime schema/protocol fixtures and immutable source references.
Previously published Reps history and dated capture qualification evidence
remain available. The [licensing guide](docs/alkion/licensing.md) records the
planned publication snapshot and private preservation of unpublished history.
This source cleanup does not shut down a running service or authorize live data
migration, READY, deployment or a release.

## License

New owner-controlled software is licensed under [AGPL-3.0-only](LICENSE), with
prior public MIT permissions preserved in [the legacy notice](LICENSES/MIT-legacy.txt).
The 453 exercise stills and 453 exercise films, by psychonaut0, are separately
licensed [CC BY-NC-ND 4.0](app/assets/exercise_media/NOTICE.md): no commercial
use and no sharing of changed versions. Anyone who distributes Alkion
commercially must take them out first or get separate written permission. Their
muscles come from BodyParts3D, © The Database Center for Life Science, CC BY 4.0.
The exercise illustrations of earlier published versions stay under CC BY-SA 4.0
in those versions. The 3D body figure is
[CC BY-SA 4.0](app/android/app/src/main/assets/body_models/NOTICE.md). Workout Guide assets
(kept in source, not bundled in the app), bundled fonts and other third-party
material retain their own terms and notices.

The AGPL-3.0-only and CC BY-SA 4.0 licenses permit compliant commercial reuse
without payment or mandatory project affiliation. The license of the exercise
stills and films does not permit commercial use. Separate terms may be discussed
only for rights the owner controls. See [scope and notices](NOTICE.md), [licensing and commercial options](docs/alkion/licensing.md)
and [exercise media attribution](docs/alkion/exercise-media.md).
