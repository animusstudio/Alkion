# Storage footprint

Date: 2026-12-05. Revised the same day after design review (FAIL: 4 blocking and
7 minor findings, all addressed) and its re-check (PASS with findings N1–N3,
addressed). Status: **Approved** by the owner on 2026-12-05.
Lane: **Full: stored evidence encoding, schema version, backup container.**
Parent: [development](../alkion/development.md).
Implementation: [plan](../plans/2026-12-05-storage-footprint.md).
Baseline: `09e4c727` (wave 2 integration). Paths are relative to `app/`.

## Outcome

A year of ordinary training backs up in a few megabytes and stores in tens of
megabytes, not about 100 MB. The training facts, their exact evidence and provenance stay as they
are. Only duplicated catalog material and wasteful byte encodings go. This must
land before the Reps one-shot migration writes a full history in the current
format, and before catalog workout send fixes its translation input.

## Current behavior (measured)

`tool/mock_training_dataset_test.dart` writes a synthetic year of training
through the production repositories: 182 catalog workouts, 4,032 sets,
57 catalog exercises and 13 day templates. It then publishes a backup with the
production writer. The snapshot is about 93 MB, so the backup is too:

| Table · column | MB | Cause |
| --- | ---: | --- |
| `operations.input_bytes`, 182 `catalogWorkoutFinish` | 19.1 | each set's `catalog_set_bytes` is nested as a JSON array of byte integers (about 4.5× its 1.2 KB) |
| `record_revisions.payload_bytes`, 4,032 `workoutSet` | 19.3 | the same nesting, once per set revision. It comes from the generic `putDomain` (`exercise_repository.dart:76-89`), so other kinds carry it too, at much smaller volume |
| `operations.input_bytes`, 57 `catalogDefinitionCreate` | 17.3 | `muscle_pin` of about 295 KB per exercise |
| `catalog_pins.raw_bytes`, 57 muscle pins | 17.1 | the same pins. `scopeDefinition` (about 246 KB), `anatomy`, `semanticMap` and `measurementDefinition` are byte-identical across all 57 |
| `sets.catalog_set_bytes` | 5.0 | about 1 KB of each 1.2 KB is the full `alkion-catalog-selection`, repeated on every set of a block |
| `derived_results.coverage_bytes` | 2.5 | per-set `compatibilityKey` spelling out the selection identity |
| other | about 3 | |

The training facts (load, reps, RIR, dates) are under 1 MB. The backup container
(`recovery/backup.dart`, `alkion-backup/2`) stores the SQLite snapshot
uncompressed.

Catalog workouts are not sent to Animus today: `workout_upload_repository.dart`
blocks any workout carrying `catalog_set_bytes` or a tracking context. No Animus
code parses backup containers.

## Decisions

Owner decisions, 2026-12-05:

- **New writes only.** There is no real Alkion data yet; the owner still uses
  Reps. No migration rewrites existing rows. Rows already written stay
  byte-for-byte and remain readable. The immutability triggers are unchanged.
- **Compress backups in this plan**, as container version 3.

Design:

- **D1 · Shared content in `catalog_pins`.** Byte-identical material is stored
  once per profile in the existing immutable, profile-scoped, backup-covered
  `catalog_pins` table, with `INSERT OR IGNORE` (the triggers block only UPDATE
  and DELETE).
  - The key is the SHA-256 of the material's canonical `localBytes` encoding, the
    same rule muscle pins use today.
  - New namespaces: `alkion-exercises:selection` for selections and
    `alkion.exercise-catalog:muscle-shared` for shared muscle parts. They are
    distinct from the existing `<ns>:execution` and
    `alkion.exercise-catalog:muscle`, whose readers already filter by namespace.
  - A stored row is checked against its digest before it is trusted.
- **D2 · Set evidence v2.** A new `alkion-catalog-set/2` document keeps the
  metrics `{state, raw, unit}` exactly as v1 does. It replaces the embedded
  selection with that selection's digest. The set's identity, order, warm-up
  flag and RIR stay where they are today. ("v2" here is the set-evidence
  format; selection objects keep their own existing v1/v2 shapes.)
- **D3 · No int-array nesting of set evidence.** The finish, history add and
  history edit inputs, and `workoutSet` revision payloads, carry set evidence as
  its canonical JSON object, never as a JSON number array. The
  `sets.catalog_set_bytes` column keeps the canonical bytes. The generic
  `putDomain` nesting for other kinds stays: it is small, and its readers cast
  these fields as lists. It is a recorded follow-up, not this plan.
- **D4 · Self-contained intents.** A prepared finish, history add or edit
  carries each distinct selection it references once, under `selections`.
  - A prepared catalog definition carries shared muscle parts inline only when
    the profile does not already hold that digest, and a reference otherwise.
  - Execution writes any missing pins and the rows in the same transaction as
    the outbox entry.
  - Replay compares `input_bytes` exactly (`local_store.dart:726-737, 780-791`).
    Pins are never deleted, and a restore changes the generation and token, so a
    reference prepared against a held pin cannot dangle.
- **D5 · Shared muscle parts in the next pin version.** The next stored muscle
  pin, `alkion-muscle-pin/3`, is defined once, by [public catalog
  bundle](../plans/2026-11-23-public-catalog-bundle.md) A-T1b on the public
  projection.
  - It holds the variant-specific parts plus the digests of the shared parts
    (`scopeDefinition`, `anatomy`, `semanticMap`, `measurementDefinition`), which
    are stored once per D1.
  - `musclePinDigest` is computed over the version 3 pin, so integrity still
    covers the shared parts transitively.
  - A-T1b also stores those shared parts itself, per D1, carrying them inline
    in the definition intent only on first use (D4). No version 3 pin is ever
    written without its shared parts in the same transaction.
  - Version 2 pins stay valid and resolvable. This plan does not define a
    second competing pin version.
- **D6 · One expansion point.** Readers turn stored evidence into the existing
  `CatalogSetEvidence` and muscle profile objects through one resolver. It
  accepts v1 and v2, loads the referenced pins once per read, and works inside
  a read or a write transaction. Synchronous decoders (`LoggedSet.fromRow`)
  take pre-resolved selections. V1 decoding stays.
- **D7 · Hashed compatibility key.** Every newly written `exact-context`
  derivation, whatever its set's version, stores `sha256(compatibilityKey)` in
  the same `compatibilityKey` field. Its meaning stays the same: the comparable
  setup, without context revision, labels or pins.
  - A session revision's derivations are always written together, so one
    session never mixes forms.
  - SQL readers (`prUnitSql`) keep counting distinct values per session.
  - Dart comparisons go through one helper that accepts the stored raw form on
    old rows and the hashed form on new ones.
- **D8 · Schema 9.** A migration, with no DDL if none is needed, raises
  `currentSchemaVersion` to 9, marking profiles that may hold v2 evidence.
  Schema-8 builds refuse such a store, or a backup snapshot of it, as newer.
  `restorableUserVersion` stays 8.
- **D9 · Backup container v3.**
  - **Layout:** the `alkion-backup/3` header line, then the canonical manifest
    line, then exactly one gzip member holding the exact snapshot bytes, with
    nothing after it. Gzip comes from `dart:io`, so there is no new dependency.
  - **Manifest:** adds `compression: "gzip"`, `snapshot_bytes` (uncompressed)
    and `compressed_bytes`. Its digests stay over the uncompressed snapshot.
  - **Readers:** accept versions 1, 2 and 3 through an explicit allowlist. They
    check the declared sizes against `maxBackupBytes` and the actual file length
    before decompressing. They decompress in chunks under that cap, and confirm
    the uncompressed length and digest before staging.

## Boundaries and non-goals

- No rewriting, compaction or deletion of existing evidence, and no change to
  the immutability triggers.
- No change to the generic `putDomain` encoding of non-set kinds (D3).
- No Animus wire change. Native workout send and its fixtures are unchanged, and
  catalog workouts stay blocked. Catalog workout send must accept v1 and v2 set
  evidence through D6.
- No catalog content or loader-contract change beyond what public catalog bundle
  part A already owns.
- No SQLite `VACUUM`, page-size or WAL tuning, and no change to the manifest's
  digest semantics.
- The generator is a measuring tool. It runs only when configured, and its output
  stays private.

## Acceptance

- **S1 · Footprint.** The synthetic year, regenerated at the integrated head,
  stores in at most 25 MB of snapshot and backs up in at most 5 MB, measured
  without the D5 share until A-T1b lands. The per-table report is recorded so
  later plans can compare against it. (Owner decision, 2026-12-05: the snapshot
  target moved from 15 MB to 25 MB once the measurement showed that the rest is
  each set's three records by design, its finish input, revision and row, plus
  the finish recovery. The backup is what scales, and it is met.)
- **S2 · Read equivalence.**
  - The same workouts, as v1 evidence (a frozen schema-8 fixture written at
    `09e4c727`) and as v2, give identical results in:
    - History cards and the session summary;
    - the History share export;
    - Progress setups, series and weeks;
    - stats, load history, top sets, PRs and the PR count per session;
    - body workload, muscle resolution and planned workload;
    - resuming a workout.
  - The PR count per session also stays identical across a setup rename and
    inside a mixed session (see S3).
- **S3 · Mixed profiles.**
  - A profile restored from the schema-8 fixture, then extended with v2
    workouts, reads both correctly, and the v1 rows keep their exact bytes.
  - Editing a restored v1 workout writes every new set revision as v2, including
    sets the edit didn't change; the writer revises every set in the input, as
    today. A set the edit drops gets a tombstone revision that keeps that
    set's own stored evidence form: it records a deletion, not new evidence. Earlier revisions keep their exact v1 bytes. Reads before and after
    the edit match, and the session's derivations use the hashed key throughout.
- **S4 · Integrity.** Writing a v2 set whose referenced pin is absent, or whose
  stored bytes don't match their digest, aborts the whole transaction with
  nothing stored. A stored reference that can't be resolved on read surfaces
  through the existing unreadable-evidence path. It is never skipped silently or
  shown as zero.
- **S5 · Atomic replay.** A finish, history edit or definition creation that
  writes first-use pins commits the pins, rows and outbox entry together. A
  repeat of the same prepared intent after an uncertain COMMIT is idempotent:
  the bytes match, and no pin, row or operation is duplicated. A crash before
  COMMIT leaves no pin behind.
- **S6 · Shared muscle parts.** Definitions created from one catalog revision
  store each shared part once, and every stored version 3 pin resolves. Muscle
  resolution and body workload match the same version 3 pins with their shared
  parts inline. Comparing with version 2 is out of scope: A-T1b changes the
  muscle content by design.
- **S7 · No set-evidence byte arrays.** No finish, history add or edit input,
  and no `workoutSet` revision payload, written by this build nests set
  evidence as a JSON number array.
- **S8 · Backup v3.**
  - New backups are version 3 and compressed.
  - Restore accepts version 2 and 3 containers holding schema 8 or later; older
    ones are still refused as too old.
  - The host verifier verifies versions 1 to 3.
  - Each of these v3 files is refused before staging, with no partial snapshot
    left behind: truncated, trailing bytes after the gzip member, a corrupt
    stream, a declared or actual uncompressed size over the limit, or a digest
    mismatch.
  - The manifest is unauthenticated, so against deliberately crafted input the
    guarantee is the snapshot's exact length and SHA-256: crafted bytes before
    or after the member never change the restored bytes. Tail detection covers accidental damage and the
    crafted tails the tests list.
- **S9 · Older builds (negative).**
  - (a) The schema-8 verifier at `09e4c727` refuses a v3 container with
    `backup_version_unsupported` (`ALKION_BACKUP=<v3 file> make -C app
    alkion-verify-backup` in a worktree at that commit).
  - (b) A schema-9 snapshot, even inside a version 2 container, is refused
    with `backup_newer_schema` by a schema-8 registry.
  - (c) Opening a schema-9 store with a schema-8 registry is refused as newer.
  - In none of these cases is v2 evidence decoded.
- **S10 · Isolation.** A pin held only in another profile's store, or in a
  fenced or replaced generation, never satisfies a reference.
- **S11 · Send unchanged.** The native workout send tests and fixtures pass
  unchanged, and catalog workouts are still blocked with the same issue.
