# Working on Alkion

Alkion, by Animus, is an account-free workout app, version 1.0. The active runtime is
Flutter over a standalone profile-scoped SQLite store. Android is the product
target; Linux supports development and synthetic qualification. iOS is a start:
`ios.yml` builds a development app and uses it on a simulator, with
[gaps](docs/alkion/development.md#ios) and a
[check list for a real iPhone](docs/alkion/iphone-check.md). Read
[development](docs/alkion/development.md), [acceptance](docs/alkion/acceptance.md)
and the relevant approved plan before changing behavior; app rules are in
[app/AGENTS.md](app/AGENTS.md). `CLAUDE.md` files delegate to these instructions.

## Boundaries

- Local use remains account-free and offline. First use offers Start on this
  phone, Sign in or Restore a backup; existing profiles open directly. A profile
  with no server makes no request. The [sync connection](docs/plans/2026-12-21-sync-connection.md)
  is in every build: a server address the user types and that server's own
  sign-in (in-app, browser fallback for steps the app cannot show). A profile
  signed in to a server exchanges its records with it through the
  [sync engine](docs/plans/2026-12-21-sync-engine.md) at app start and resume
  and while the app is open; there is no sync while the app is closed. Sync is
  not a backup. The manual send of one finished workout to the Animus
  connection is retired ([disposition](docs/alkion/legacy-retirement.md)); no
  OTA transport is enabled. The store version is `com.animusbase.alkion`; its
  signing keys and any release belong to the owner.
- Use explicit disposable storage and synthetic fixtures for qualification.
  Never discover/read owner profiles, keys, credentials, queues or real exports.
- Preserve originals, corrections, derived results and provenance separately.
  Essential local actions commit data and immutable outbox atomically. Replicas
  are not backups; recovery must retain uncertain intent and existing bytes.
- Legacy Reps v0.18.1 is frozen. The old Go/PowerSync/compose/API and legacy
  publishing routes are retired; [disposition](docs/alkion/legacy-retirement.md)
  and [non-runtime evidence](docs/history/reps-backend/README.md) record exact
  source references. Do not recreate those services in the app.
- No live migration, READY/cutover, service shutdown, deployment, signing, tag,
  release or publication without explicit owner direction. Keep private
  coordination paths, owner data and credentials out of this public tree.
- Follow [licensing scopes](docs/alkion/licensing.md): new owner software is
  AGPL-3.0-only. The exercise stills and films (`app/assets/exercise_media/`) are
  CC BY-NC-ND 4.0. The bundled catalog data (`app/assets/catalog/`) and the 3D
  body figure are CC BY-SA 4.0. Preserve root/asset notices,
  legacy MIT grants, third-party/font terms, source manifests and dated evidence.
  Historical plans describe their recorded trees, not current setup commands.

## Layout

- `app/`: local application, store, recovery and focused local proof tools.
- `docs/alkion/`: current contracts, architecture and scoped acceptance.
- `docs/history/`, `docs/superpowers/`: retired evidence and dated design records.
- `scripts/`, `tests/`: capture installation/rehearsal evidence checkers.

## Commands

Run from the repository root with explicit paths. Every local Flutter/Dart
command goes through `make -C app` and FVM 3.44.0:

```sh
make -C app get
make -C app analyze
make -C app test   # full suite as bundles (tool/test_bundles.dart)
make -C app format
make -C app build
make -C app build-apk
python3 -m unittest discover -s tests -p test_capture_installation.py
```

`get` resolves offline with the committed lock. A fresh machine may explicitly
use `get-online` once for connected dependency bootstrap with the same lock
enforced. `format` checks only;
`fmt FORMAT_FILES=...` writes explicitly owned paths. Debug APK builds require
an explicit disposable Android user directory; never read inherited signing
configuration. The release-mode exceptions, both documented in `app/README.md`:
the opt-in private dev APK test route with that disposable debug certificate, and
the store build (`build-store-bundle`, `build-store-apk`), which reads only the
signing file the owner names. Try it with throwaway keys; never look for real ones.
Other release tasks and implicit run/device/scaffold/clean routes fail closed.
No backend is required for local use or ordinary tests; the sync tests use the
in-repo reference server and loopback fixtures only. `app-ci.yml`
keeps app analysis and tests, `ios.yml` the iOS simulator check; no
legacy signing/image publication workflow remains.

## Workflow

Use an approved lane-sized plan and focused checks, then independent review.
Assigned implementers do not re-delegate. Stage files by name, preserve unrelated
work, and use subject-only Conventional Commits. No amend, force push or history
rewrite without authorization. One branch/PR per plan, merge commit on green
checks; never push directly to main. Public pushes require exact outgoing-range
review and owner approval. The coordinator owns delivery.

For a device check, use the short [manual APK checklist](docs/alkion/android-smoke.md)
with an explicitly selected disposable profile/device. The bespoke campaign
framework is retired; ordinary unit/widget, real SQLite and native-boundary tests
remain the automated checks. Never infer device qualification from host PASS.
