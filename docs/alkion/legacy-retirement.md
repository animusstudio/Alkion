# Retired source disposition

2026-10-20. **Implemented after coordinator checked and approved the exact disposition.**
Implements inventory T1 of the approved [source cleanup plan](../plans/2026-10-20-alkion-source-cleanup.md).
Retired source reference:
[`661a05bd26b5aaad14850dcfd5bcbd29e7e97730`](https://github.com/animusstudio/Alkion/tree/661a05bd26b5aaad14850dcfd5bcbd29e7e97730).
Every removal path and retained file digest is recorded in the
[exact manifest](../history/reps-backend/disposition.json); the retiring paths
are unchanged between that reference and this cleanup's starting tree.

Since 2026-11-24 the app's Reps transfer code (`app/lib/transfer/`), the
history-mapping model, the compatibility and full-domain exports and the
Reps-era host recovery tools are removed as well
([legacy UI removal](../plans/2026-11-23-legacy-ui-removal.md),
[transfer](transfer.md)). The statements below about keeping transfer contracts,
fixtures and callers describe the 2026-10-20 cleanup as recorded.

## Store retirement (2026-11-30, schema 8)

The [legacy store removal](../plans/2026-11-23-legacy-store-removal.md)
([specification](../specs/2026-11-23-legacy-store-removal.md)) retires what the
earlier steps left in the local store:

- Migration 8 drops the `reps_compat1_*` views. Profiles holding Reps-era rows
  (uncataloged exercises, sets or slots, `reps-compat/1` results, imports,
  source evidence) are refused with `legacy_profile_preserved`, never
  converted ([storage](storage.md#legacy-profile-gate)).
- The refusal screen offers Start new (the whole root moves aside, nothing is
  deleted), Restore backup and Save a copy
  ([recovery](recovery.md#legacy-profile-refusal)).
- In-app restore needs schema 8 or newer; older backups are kept only as input
  for the later one-shot migration ([backup](backup.md#version-floor)).

Deferred, by owner decision on 2026-11-30:

- The inert legacy fields `Exercise.muscleGroup`, `ExerciseDraft.muscleGroup`,
  `baseWeightKg` and `plateStepKg` stay in code and columns until after wave 2
  integration, because other plans still read them. `watchPrTopSets` was to
  stay, always emitting `{}`, and `bestTopSet`, `lastTopSetEvidence` and
  `topSetIndex` with catalog-only bodies. Done on 2026-12-05 by the
  [store follow-ups](../plans/2026-12-05-store-follow-ups.md): the fields,
  their evidence companions and `watchPrTopSets` are deleted. The columns stay.
  The catalog-only top-set readers went on 2026-12-17 (below).
- Data-layer refusal of non-catalog writes moves to the wave-3 catalog send
  plan. Done there: writes without catalog bytes are refused from schema 5
  ([storage](storage.md#legacy-profile-gate)).
- 13 Animus native-send reopen tests are skipped until wave 3 restores
  catalog-send coverage. Done there: they run on catalog workouts and no send
  test is skipped.

The [catalog send follow-ups](../plans/2026-12-17-catalog-send-follow-ups.md)
(2026-12-17) remove the paths that handled an exercise, plan slot or set
without catalog data, which no profile the app opens can hold:

- The live workout's native paths: a block without a selection (`buildBlock`),
  its sets, suggestions and top-set readers (`topSetIndex`, `bestTopSet`,
  `lastTopSetEvidence`, `liveTopOf`), and the native repeat and routine
  branches. A call without a selection now fails with `catalog_bytes_required`
  before anything is stored ([storage](storage.md#legacy-profile-gate)).
- Resume's native merge; History's native set editor (`SetEditorSheet`,
  `SetValuesEditor`, `showNumberEntrySheet`) and its native add and edit; the
  fallbacks of the day view, Today (`resolveFreshPrescription`), the slot
  summary (`resolveRepPair`) and the day editor.
- The unused SQL builders `insertSetOp`, `updateSetOp`, `deleteSetOp`,
  `slotUpsertOp` and `reconcileDay`, and the test-only schema-4 fixture store.
- In-app restore refuses a backup the legacy check would refuse, as
  `restore_backup_legacy_profile` ([backup](backup.md#version-floor)).

History and the export still display such rows read-only.

## Animus connection and manual send retirement (2026-12-22)

The [sync engine plan](../plans/2026-12-21-sync-engine.md) (E12, E13; task C7)
retires the manual send of one finished catalog workout, its recovery review and
the Animus connection that served them. The sync connection replaces them in
every build; the `ALKION_SYNC` build flag is removed with them. The last tree
that held the retired code is the parent of the commit
`refactor: remove the manual send, its recovery review and the old Animus connection`
(git history keeps every path).

| Retired | Disposition |
| --- | --- |
| `app/lib/animus/` (29 files: config, connection, entry lifecycle, auth and HTTP adapters, send translation, repository and sender, remote recovery and its review) | Removed. |
| `app/lib/ui/animus_connection_panel.dart`, `animus_recovery_review.dart`, `animus_workout_send.dart`; the first-start Animus branch and offline step; History's send panel; Profile's connection panel fallback | Removed. |
| `app/test/animus/` and the send, entry and recovery tests; `app/tool/animus_native_*`; the Makefile targets `analyze-animus`, `test-animus-live`, `build-animus*`, `build-apk-animus*` and the Gradle `ALKION_ANIMUS_*` inputs, source sets and loopback network config | Removed. |
| `app/test/fixtures/animus_catalog_workout_upload/` and `tests/test_animus_catalog_workout_upload_fixtures.py` | Removed with the contract they captured; [animus-workout-upload](animus-workout-upload.md) stays as the record. |
| [animus-connection](animus-connection.md), [animus-workout-upload](animus-workout-upload.md) | Kept, marked retired, with a pointer to the sync pages. |

Moved, not retired (the sync connection's in-app sign-in uses them,
[sync connection plan](../plans/2026-12-21-sync-connection.md) D5): the sign-in
adapters now live in `app/lib/sync/signin/` and `app/lib/sync/adapters/`, the strict JSON reader in
`app/lib/sync/core/`, and the sign-in screens in `app/lib/ui/sync/`. Their
`Animus*` class names are kept for now.

What stays in a profile that had the old connection (plan E-A34): migrations 1
to 10 are untouched, so the `animus_*` tables (migrations 6 and 7) and the
`animus.native-workout.*` local-state keys stay byte for byte, and backups still
carry them. Nothing reads or writes them. The old connection's tokens sit in the
OS secret store under the `alkion_animus_v1` namespace (Android) and
`alkion.animus.v1.*` keys; nothing reads, rewrites or deletes them (the sync
connection uses `alkion_sync_v1`). Such a profile opens directly and is offered
Sign in from Profile like any other
(`app/test/alkion/acceptance/old_connection_profile_test.dart`). A first-start
sign-in journal left by a crash during the old first-use sign-in is no longer
resumed and nothing writes one now. Start new on a legacy profile no longer
refuses because of one: the pending reservation is renamed to `retained-<id>`
inside its own journal directory, its bytes unchanged, and the move goes on.

## Runtime and delivery removal

| Paths | Actual callers and disposition |
| --- | --- |
| `server/` (97 files) | Go entrypoints, embedded SQL migrations, auth/sync/upload/migration handlers, tests and Dockerfile form the old service. No current app, Python capture checker, Android harness or app CI imports/builds it. Remove the whole runtime/module/test tree; retain the schema/protocol evidence below. |
| `powersync/` (3 files) | Service config is mounted only by the retiring compose stack; sync rules describe the old replication layout. Remove service/configuration; retain sync rules as historical text. |
| `infra/` (6 files) | Compose, environment example and runbooks operate only the old PostgreSQL/Go/PowerSync stack. Remove all paths; current app builds require none of them. |
| `api/` (2 files) | Legacy OpenAPI auth/probe contract and future codegen notes. Only the old server Makefile lints it; no generated/current app client consumes it. Remove; exact old contract remains in Git history. |
| `.github/workflows/build.yml` | Builds `./server` and publishes the old GHCR image. Remove. |
| `.github/workflows/{android-preview,android-release}.yml` | Legacy Reps signed APK/version/tag/OTA publication, using release secrets and a nonflavored release recipe. Current Android Gradle configuration explicitly refuses release tasks; no app CI caller needs them. Remove both, without a replacement release route. |
| `.claude/skills/release/SKILL.md`, `app/android/RELEASE.md` | Instructions invoke the retired release workflows and legacy signing identity; no current app caller. Remove; provenance remains at the source reference. |
| `web/README.md` | Sole placeholder file for an unimplemented Next.js client; no sources, dependencies, build, workflow or current Alkion caller. Historical plans describe an earlier intent, not a current app role. Remove. |

## Evidence retained before deletion

[Historical evidence](../history/reps-backend/README.md) retains 30 byte-identical
files with original paths and SHA-256: all 26 legacy SQL migrations as `.sql.txt`,
PowerSync bucket rules as `.yaml.txt`, the writer-fence notes as `.md.txt`, and
migration-peer schema/wire JSON fixtures. No executable Go, service config,
launcher, Makefile or deployment recipe is retained there.

The peer integration test and protocol implementation are linked to the immutable
source reference. In particular migrations 00023–00026, the synthetic wire
fixture and `cross_repository_test.go` remain reviewable without a runnable old
service. The schema fixture's hash embedded in `wire-v1.json` is preserved.

Keep `docs/reps-capture-{qualification,installation}.md` as dated evidence, with a
current historical notice rather than rewriting recorded results. Keep existing
app transfer/recovery fixtures, import contracts, package/license/font notices,
source manifests and dated design/qualification plans.

## Current app and tooling retained

- Normal `app/lib/main.dart` imports standalone profile/local-store/recovery
  modules, not the removed `lib/sync`, auth or capture producer modules. Current
  app code/tests/tooling have no path dependency on the retiring Go/SQL/API tree.
- `scripts/check-capture-installation.py` and `tests/test_capture_installation.py`
  validate explicit synthetic receipt facts independently of the retired stack.
- `scripts/verify-capture-rehearsal.py` builds the rehearsal from an explicitly
  supplied external read-only Hub snapshot (`connectors/reps/cmd/reps-migration-rehearsal`),
  refuses a working tree, and validates retained captures. It never builds the
  old `server/`; keep its validation unchanged. Its older producer instructions
  are historical because current Make capture-production routes already refuse.
- Keep `.github/workflows/app-ci.yml`, pinned FVM, normal debug/Linux builds,
  SQLite store, import/recovery/backup/transfer contracts and current capture
  evidence/checkers. The later owner amendment retires the bespoke Android
  campaigns; see [current scope](android-smoke.md). No new integration is added.
- Keep dependencies by actual callers: `sqlite_async`/`sqlite3` back the local
  store; `crypto` hashes store/backup/transfer evidence; `uuid` supplies revision,
  profile, restore and deterministic IDs. No dependency or lockfile purge.

## Dead visual recipe and its exact callers

`app/Makefile`'s `android-synthetic-ui-apk` is stale: its target
`integration_test/android_ui_visual_test.dart` is absent. Its only executable
caller is the fake-FVM recipe-argument block in `app/tool/android_synthetic.sh`'s
lifecycle self-test; that block never opens the missing Dart file. Remove the
recipe, its PHONY/export references and that obsolete self-test block together.
The dated 2026-10-17 owner-readiness plan is history and remains unchanged.
At the T3 checkpoint `5f90857687b3996f863a15f4a8dc86b703c818fc`, native observer
routes remained. The subsequent owner-approved T5 amendment retires all bespoke
campaign routes together; their exact source remains at that immutable ref.

Current README/agent/development guidance and stale active-code comments were
updated in T3. Historical documentation remains under its original dates;
references to removed source resolve through this disposition and immutable Git
history. No owner data, keys, device state or live service is involved.
