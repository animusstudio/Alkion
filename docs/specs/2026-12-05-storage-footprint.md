# Storage footprint

Date: 2026-12-05. Status: **Proposed**, awaiting design review and owner approval.
Lane: **Full: stored evidence encoding, schema version, backup container.**
Parent: [development](../alkion/development.md).
Implementation: [plan](../plans/2026-12-05-storage-footprint.md).
Baseline: `09e4c727` (wave 2 integration). Paths are relative to `app/`.

## Outcome

A year of ordinary training stores and backs up in a few megabytes, not about
100 MB. The training facts, their exact evidence and provenance stay as they are.
Only duplicated catalog material and wasteful byte encodings go. This must
land before the Reps one-shot migration writes a full history in the
current format, and before catalog workout send fixes its translation input.

## Current behavior (measured)

`tool/mock_training_dataset_test.dart` writes a synthetic year of training
through the production repositories: 182 catalog workouts, 4,032 sets,
57 catalog exercises and 13 day templates. It then publishes a backup with the
production writer. The snapshot is about 93 MB, so the backup is too:

| Table · column | MB | Cause |
| --- | ---: | --- |
| `operations.input_bytes`, 182 `catalogWorkoutFinish` | 19.1 | each set's `catalog_set_bytes` is nested as a JSON array of byte integers (about 4.5× its 1.2 KB) |
| `record_revisions.payload_bytes`, 4,032 `workoutSet` | 19.3 | the same int-array encoding, once per set revision |
| `operations.input_bytes`, 57 `catalogDefinitionCreate` | 17.3 | `muscle_pin` of about 390 KB per exercise |
| `catalog_pins.raw_bytes`, 57 muscle pins | 17.1 | the same pins; 259 KB of each is a `scopeDefinition` that is byte-identical across all 57 |
| `sets.catalog_set_bytes` | 5.0 | about 1 KB of each 1.2 KB is the full `alkion-catalog-selection`, repeated on every set of a block |
| `derived_results.coverage_bytes` | 2.5 | per-set compatibility keys spelling out the selection identity |
| other | about 3 | |

The training facts themselves (load, reps, RIR, dates) are under 1 MB. The
backup container (`recovery/backup.dart`, `alkion-backup/2`) stores the SQLite
snapshot uncompressed.

Catalog workouts are not sent to Animus today. `workout_upload_repository.dart`
blocks any workout that carries `catalog_set_bytes` or a tracking context. So no
current wire format depends on these encodings. [Catalog workout
send](../plans/2026-11-23-catalog-workout-send.md) plans "each distinct
selection once, sets reference it", which is the same shape as D2.

## Decisions

Owner decisions, 2026-12-05:

- **New writes only.** There is no real Alkion data yet; the owner still uses
  Reps. No migration rewrites existing rows. Rows already written stay
  byte-for-byte and remain readable. The immutability triggers are unchanged.
- **Compress backups in this plan**, as container version 3.

Design:

- **D1 · Shared content in `catalog_pins`.** Byte-identical catalog material is
  stored once per profile in the existing immutable, profile-scoped,
  backup-covered `catalog_pins` table. It is keyed by its SHA-256 under a new
  namespace per kind: the selection, and the catalog-wide muscle scope
  definition. Writes are `INSERT OR IGNORE`, and a stored row is checked against
  its digest. No new table is needed.
- **D2 · Set evidence v2.** A new `alkion-catalog-set/2` document keeps the
  metrics `{state, raw, unit}` exactly as v1 does. It replaces the embedded
  selection with that selection's digest. Each set's identity, order, warm-up
  flag and RIR stay where they are today.
- **D3 · No int-array byte nesting.** A newly written action input or revision
  payload never nests evidence bytes as a JSON number array. Evidence travels
  as its canonical JSON object. The `sets.catalog_set_bytes` column keeps the
  canonical bytes of that object.
- **D4 · Self-contained intents.** A prepared finish, history add or history
  edit carries each distinct selection it references once, under `selections`.
  A prepared catalog definition carries its shared scope definition inline only
  when the profile does not already hold that digest. Otherwise it carries a
  reference. Execution writes any missing pins and the rows in the same
  transaction as the outbox entry. Retrying the same prepared intent therefore
  writes identical bytes.
- **D5 · Muscle pin v2.** The per-variant pin holds the variant-specific parts
  plus the digest of the shared scope definition. `musclePinDigest` is computed
  over the v2 pin, so integrity still covers the shared part transitively. V1
  pins stay valid and resolvable.
- **D6 · One expansion point.** Readers turn stored evidence into the existing
  `CatalogSetEvidence` and muscle profile objects through one resolver. The
  resolver accepts v1 and v2 and loads the referenced pins once per read.
  Screens and derivations keep their current inputs, and v1 decoding stays.
- **D7 · Compact derived keys.** New `exact-context` coverage keys a v2 set by
  its selection digest instead of the spelled-out identity tuple.
- **D8 · Schema 9.** A new user version marks profiles that may hold v2
  evidence. Builds at schema 8 refuse such a profile or backup as newer
  (`backup_newer_schema`, as today), so nothing misreads it. `restorableUserVersion`
  stays 8.
- **D9 · Backup container v3.** The container is the `alkion-backup/3` header
  line and the canonical manifest line, followed by a gzip stream of the exact
  snapshot bytes. Gzip uses `dart:io`, so no new dependency. The manifest adds
  the compression method and the uncompressed size. Its digests stay over the
  uncompressed snapshot. Readers accept versions 1 to 3, and decompression is
  bounded by the existing size limit.

## Boundaries and non-goals

- No rewriting, compaction or deletion of existing evidence, and no change to
  the immutability triggers.
- No Animus wire change. Native workout send and its fixtures are unchanged, and
  catalog workouts stay blocked until catalog workout send. That plan's
  translation must accept v1 and v2 set evidence; this spec gives it D6.
- No catalog content, loader-contract or bundle-digest change. Those belong to
  [public catalog bundle](../plans/2026-11-23-public-catalog-bundle.md).
- No SQLite `VACUUM`, page-size or WAL tuning, and no change to the backup
  manifest's digest semantics.
- The generator is a measuring tool. It runs only when explicitly configured and
  its output stays private.

## Acceptance

- **S1 · Footprint.** The synthetic year, regenerated at the integrated head,
  stores in at most 15 MB of snapshot and backs up in at most 5 MB. The report
  records the per-table breakdown, so later plans can compare against it.
- **S2 · Read equivalence.** The same workouts, written once as v1 evidence and
  once as v2, give identical results everywhere they are read:
  - History cards and the session summary;
  - Progress setups, series and weeks;
  - stats and load history, including top sets and PRs;
  - body workload and muscle resolution;
  - planned workload, and resuming a workout.
- **S3 · Mixed profiles.** A profile restored from a schema-8 backup, with v1
  rows, then extended with new v2 workouts reads both correctly. The v1 rows
  keep their exact bytes.
- **S4 · Integrity.** Writing a v2 set whose referenced pin is absent, or whose
  bytes don't match their digest, aborts the whole transaction with nothing
  stored. A stored reference that can't be resolved on read surfaces through the
  existing unreadable-evidence path. It is never skipped silently or shown as
  zero.
- **S5 · Atomic replay.** A finish, history edit or definition creation that
  writes first-use pins commits the pins, rows and outbox entry together. A
  repeat of the same prepared intent after an uncertain COMMIT is idempotent:
  the bytes match, and no pin, row or operation is duplicated. A crash before
  COMMIT leaves no pin behind.
- **S6 · Shared muscle scope.** Definitions created from one catalog revision
  store its scope definition once. Muscle resolution and body workload match
  the v1 results for the same variants.
- **S7 · No byte arrays.** No operation input or revision payload written by
  this build nests evidence bytes as a JSON number array.
- **S8 · Backup v3.**
  - New backups are version 3 and compressed.
  - Restore accepts versions 2 and 3 at schema 8 or later; older ones are still
    refused as too old.
  - The host verifier verifies versions 1 to 3.
  - A truncated, corrupt, digest-mismatched or over-limit-decompressing v3 file
    is refused before staging, with no partial snapshot left behind.
- **S9 · Older builds (negative).** A schema-8 build refuses a schema-9
  profile and a schema-9 backup as newer, and never decodes v2 evidence.
- **S10 · Isolation.** A pin stored in another profile never satisfies a
  reference. Resolution is always scoped to the profile and generation.
- **S11 · Send unchanged.** The native workout send tests and fixtures pass
  unchanged, and catalog workouts are still blocked with the same issue.
