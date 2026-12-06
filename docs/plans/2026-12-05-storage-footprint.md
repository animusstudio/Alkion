# Storage footprint

Date: 2026-12-05, revised the same day after design review and its re-check.
Status: **Done** (owner, 2026-12-06; integrated in wave 3). **Approved** by the owner on 2026-12-05 ("Approved"), including the D5 note on the public catalog bundle plan.
Lane: **Full.** Spec: [storage footprint](../specs/2026-12-05-storage-footprint.md)
(acceptance S1–S11). Parent: [development](../alkion/development.md).
Branch: `feat/storage-footprint-20261205` on wave 2 integration `09e4c727`.

## Outcome and why

A synthetic year of training (182 workouts) stores and backs up at about 93 MB.
About 90% of that is duplicated catalog material and int-array byte nesting, not
training data. The target is at most 25 MB stored (15 MB until the owner's
decision on 2026-12-05, see S1) and 5 MB backed up for the same year, with identical reads and unchanged provenance. The spec has the
measured breakdown and the design (D1–D9).

## Sequencing

- Wave 3, after wave 2 is published.
- Lands before [catalog workout send](2026-11-23-catalog-workout-send.md) T2,
  whose translation reads stored set evidence through T1's resolver.
- Lands before the Reps one-shot migration, so imported history is written
  compact from the start.
- D5 is delivered by [public catalog bundle](2026-11-23-public-catalog-bundle.md)
  A-T1b, which defines `alkion-muscle-pin/3` and stores its shared parts itself
  (D1, inline on first use), so no pin can dangle. A note on that plan records
  this. This plan's T3 only checks S6 once both are integrated. If A-T1b lands
  later, T5 records S1 without the D5 share, and S1 is re-measured after A-T1b.

## Tasks

| Task | Behavior | Owned files | Work class |
| --- | --- | --- | --- |
| T0 | Measuring tool: the synthetic-year generator (`fb1e5daa`) also reports bytes per table and per column, so S1 is checkable | `app/tool/mock_training_dataset_test.dart` | Standard code |
| T1 | D6 resolver, behavior-preserving: every catalog set-evidence reader goes through one resolver (v1 today), and every `compatibilityKey` comparison goes through one helper | `lib/domain/catalog_execution.dart` (resolver, key helper), `lib/data/{models,session_repository,session_writer,stats_repository,progress_repository,progress_sets,progress_exercise_history,catalog_load_history,body_workload*,planned_workload}.dart`, the `compatibilityKey` comparisons in `lib/session/`, `lib/export/alkion_exports.dart`, reader paths in `lib/data/catalog_execution_repository.dart`, and their tests | Full lane |
| T2 | D1/D2/D3/D4/D7/D8: set evidence v2 with selection pins, set evidence carried as objects, `selections` in intents, hashed keys on new derivations, schema 9, the frozen schema-8 fixture, and S2/S3 equivalence | `lib/data/session_writer.dart`, `lib/data/session_repository.dart` (writes), `lib/data/catalog_load_history.dart` (derivation writes), `lib/domain/catalog_execution.dart` (v2 document), `lib/store/schema.dart`, `lib/session/active_session_controller.dart` only if the finish intent needs it, `test/fixtures/storage_schema8/` (new), `test/data/storage_equivalence_test.dart` (new) | Full lane |
| T3 | S6 check of D5 as delivered by A-T1b: shared parts stored once, every version 3 pin resolves, and muscle results match inline parts; tests only | `test/data/shared_muscle_parts_test.dart` (new) | Standard code |
| T4 | D9: backup container v3 with gzip, allowlisted readers for v1–v3, bounded chunked decompression, host verifier (S8, S9a) | `lib/recovery/backup.dart`, `lib/recovery/restore.dart`, `tool/alkion_verify_backup.dart`, `docs/alkion/backup.md`, and tests | Full lane |
| T5 | Integration: regenerate the year and record S1, run S9b/S9c, update the contract docs, owner device check | `docs/alkion/{storage,acceptance}.md`, this plan | Full lane (final review) |

Order: T0 → T1 → T2 → T5; T3 after A-T1b is integrated. T4 runs in parallel with T1–T3, since
its files are disjoint. Its S9 tests use schema 9 from T2 and rebase after T2.

### Notes

- **T1:**
  - A refactor with no behavior change. Existing reader tests pass unchanged, and
    new tests pin the resolver's v1 output.
  - Readers include `LoggedSet.fromRow`, which is synchronous and so takes
    pre-resolved selections; `readCatalogLoadReference`, which runs inside the
    write transaction; and all three decodes in `alkion_exports.dart`.
  - Unresolvable evidence uses the existing unreadable path, ready for S4.
- **T2:**
  - Produce the schema-8 fixture at `fb1e5daa`, whose writers match `09e4c727`,
    before changing any writer. It is a few workouts, two setups, one setup
    rename and one PR, small enough to check in. Build it **only** from the
    synthetic catalogs already in `test/fixtures/` (for example
    `catalog_muscle_v2`), never the staged private catalog. The T2 review
    includes a leak check that the fixture holds no private catalog names,
    claims, sources or digests. `lib/` holds no test-only v1 encoder.
  - Each finish and history action carries `selections` (digest → canonical
    selection) once, and sets carry only digests.
  - Execution writes missing pins with `INSERT OR IGNORE`, then checks the stored
    bytes against their digest.
  - Covers S2–S5, S7 and S10. Grep the diff for new number-array encodings of set
    evidence.
- **T3:** version 2 pins keep resolving. Body workload, muscle resolution and
  planned workload match the same version 3 pins with their shared parts
  inline (S6).
- **T4:** the manifest carries `snapshot_bytes` and `compressed_bytes`. Refuse
  before staging, removing all partial files, on every S8 case. Restoring a
  schema-8 version 2 backup stays unchanged. For S9a, run
  `ALKION_BACKUP=<v3 file> make -C app alkion-verify-backup` in a worktree at
  `09e4c727`.
- **T5:** for S9b/S9c, use a registry capped at schema 8. The device check: the
  owner restores the regenerated v3 synthetic-year backup on a disposable Dev
  profile, then opens History, Progress, body workload, a share export and one
  resumed workout. The owner also notes backup and restore time and any
  stutter: if gzip or inflate blocks the screen for about a second or more, move
  them off the UI isolate (T4 review F2; host: 15 MB encodes in 143 ms).

Follow-up, not in this plan: the generic `putDomain` number-array nesting for
non-set kinds (spec D3).

## Checks

Through `make -C app`, as [AGENTS.md](../../AGENTS.md) describes:

- per task: `analyze`, focused `test TEST=<owned tests>`;
- T5 and final: `test TEST=--concurrency=2` (full suite) and `format`;
- S1: `MOCK_DATASET_OUT=<fresh dir> MOCK_DATASET_CATALOG=<staged catalog> fvm flutter test --no-pub tool/mock_training_dataset_test.dart`.
  The snapshot and backup sizes and the per-table report are recorded below.

Record each result as `command → result @ SHA`.

## Gates

1. Design review (done: FAIL with 4 blocking findings, revised in `07954b2d`).
   Re-check (done: PASS with findings N1–N3, addressed in this revision).
2. Owner approval (done 2026-12-05), which covers the D5 note on the public catalog bundle plan.
3. One independent review per task, and a final review of the integrated range.
4. Owner device check (T5).
5. Delivery: outgoing-range review, owner approval, then the owner runs the
   public Alkion publish, followed by the Animus pin PR.

## Task state

- T0: done. Generator `fb1e5daa`, report `15606043`, review PASS with findings,
  fixes `03a92370` (page accounting, unaccounted bytes, fixed-width types).
  `MOCK_DATASET_OUT=… fvm flutter test --no-pub tool/mock_training_dataset_test.dart`
  → All tests passed @ `03a92370`; snapshot 92,540,928 B (22,593 pages × 4 KiB,
  freelist 0), container 92,547,814 B, unaccounted 7.0 MB. T2 keeps the report's
  grouped queries in step with any schema-9 column change, and T4 keeps
  `verified.databaseBytes` the uncompressed snapshot.
- T4: done. `2192c221`, `d6a92f7f`, `a35466af`; review PASS with findings. F1
  (crafted trailing bytes) fixed in `08cbb723` (re-check FAIL, F1′) and, after a
  bounded replan, `701cdeef` (re-check PASS: 9 tail shapes × 480 trials and 2,500
  random tails refused, no false rejections). Accepted residual: crafted empty
  members padded before the member; the guarantee against crafted input is length
  and SHA-256 (spec S8, `docs/alkion/backup.md`). F2 moves to the T5 device
  check; F3 (ratio cap) is later hardening.
  `make -C app test TEST="test/alkion/recovery/"` → 241 passed @ `701cdeef`.
- T1: `633a1a1b`, `eaf231b9`, `fcb93af3`, `7b648de9`; full suite 4448 passed,
  0 failed @ `12eb53ba`. Review FAIL: F1 missed reader
  (`progress_repository.dart` catalog series); F2 resolve doesn't retry misses on
  already-parsed values; F3 optional resolver parameters hide misses; F4 export
  holds every decoded set. Fixed in `e49703cd`, `97007f20`, `419dd590`,
  `509e0fe0`; re-check PASS. `make -C app test TEST=--concurrency=2` → 4454
  passed, 16 skipped, 0 failed @ `509e0fe0`. T1 done.
- T2 notes from the T1 review: add a stale-token S10 test for
  `catalogSetResolverFor` (F5); the draft decode in `active_session_controller`
  and `tool/alkion_store_recovery.dart` decode set evidence directly, so route
  them if `CatalogSetEvidence.toJson` or those fixtures change (F6); add a resolver
  test that reaches the loader with real v2 evidence; `_storedReferences` must
  not throw on a malformed document (it runs outside the parse `try`); optionally
  harden the source guard to list every `CatalogSetResolver? catalog` parameter.
- T2: `0d741b35` (schema-8 fixture), `cb1c0076`, `0d74cdbf`, `c0dcff62`,
  `fb6d10be`, `e4595625`; full suite 4492 passed, 0 failed @ `e4595625`. Gap
  found by the implementer and ruled in scope (S7, D4): the finish input's
  `recovery` snapshot carried v1 selections per set and, after a resume, stored
  rows as number arrays. Fixed in `2f65f3de`, `9403662d`, `ed41bc8c`, `9f7396ab`
  (recovery as v2 over the intent's `selections`); full suite 4493 passed,
  0 failed @ `9f7396ab`. Synthetic year @ `e4595625`: snapshot 53.9 MB (muscle
  pins and definition inputs about 34 MB until A-T1b), backup 9.9 MB. Review of
  `e4595625`: PASS with findings (leak check clean; fixture reproduced from
  `plan.json` with the pre-T2 writers). F1 type errors escape as `_TypeError`;
  F2 tombstones keep the deleted set's form (now in spec S3, needs a test);
  F3 test gaps; F4 owned files also include the pin writer in
  `catalog_execution_repository.dart`, `tool/alkion_store_recovery.dart`,
  `test/support/*`, and for the recovery fix `session/active_session_controller.dart`.
  Fixed in `823ed307`, `67975987`, `f73611d4`, `9b3697b7`, `135db0b4`; re-check
  of the recovery commits and the fixes: PASS. `make -C app test
  TEST=--concurrency=2` → 4502 passed, 16 skipped, 0 failed @ `135db0b4`. T2 done.
  Carried to T5: `finishRecoveryReferences` matches only `Map<String, dynamic>`
  set evidence; accept any `Map`.
- T5 note: the generator's finish `recovery` is a constant marker, so before the
  S1 measurement give it a representative recovery (about 18.6 KB per workout,
  about 3.4 MB a year). If S1 is then missed, the next cut is the per-set digest
  repeated in the recovery.
- T5: `cc5b6287` (carried T2 note: `finishRecoveryReferences` reads set
  evidence from any `Map` with string keys; test
  `test/data/finish_recovery_references_test.dart`), `891eb276` (the
  generator's finishes carry the recovery a live finish builds: blocks through
  `resolveSlot`, `authoredRepRangeFor` and `attachCatalogReference` over the
  exact-context reference read before each finish, the draft through
  `SessionDraft.fromJson`/`toRecoveryJson` and `FinishedSession`, and the
  finish's `recoverySelections`; seed, simulation and counts unchanged; the
  report adds the D5 share), `1414c3cf` (S9b/S9c,
  `test/alkion/recovery/older_build_refusal_test.dart`), then the contract
  docs `docs/alkion/{storage,backup,acceptance}.md` and this entry.
  - `MOCK_DATASET_OUT=<fresh scratch dir> MOCK_DATASET_CATALOG=<staged private
    catalog> fvm flutter test --no-pub tool/mock_training_dataset_test.dart` →
    All tests passed @ `1414c3cf`: 182 workouts, 4,032 sets; snapshot
    58,863,616 B (14,371 pages × 4 KiB, freelist 0), container 10,524,707 B,
    unaccounted 5,327,945 B. D5 share 34,389,174 B (muscle pins 17,118,148 B,
    `catalogDefinitionCreate` inputs 17,271,026 B); without it 24,474,442 B by
    subtraction, 23,900,160 B in a vacuumed scratch copy with those bytes
    emptied, about 2.8 MB gzipped. Against 15 MB the snapshot missed by about
    8.9 MB; the owner then moved the target to 25 MB (spec S1), so **S1 is met**
    without the D5 share.
    Top columns: `operations.input_bytes` 26.7 MB (finish inputs 8.97 MB:
    recovery 4.88 MB at 26.8 KB a finish, set objects 2.55 MB, `selections`
    1.30 MB), `catalog_pins.raw_bytes` 17.2 MB, `record_revisions.payload_bytes`
    3.8 MB (`workoutSet` 3.03 MB), `sets.catalog_set_bytes` 1.0 MB,
    `derived_results.coverage_bytes` 0.65 MB. The year holds no set-evidence
    number array (S7). Per-table report in
    [acceptance](../alkion/acceptance.md#storage-footprint-schema-9--2026-12-05).
    No further cut planned; trimming the recovery snapshot is a later option.
  - Re-measured 2026-12-06 on the year with realistic resistance
    ([catalog volume plan](2026-12-06-catalog-history-volume.md), `9785a1f3`):
    snapshot 60,022,784 B, container 10,589,057 B; without the D5 share
    25,100,288 B vacuumed, about 2.9 MB gzipped. Weighted finishes now carry
    the reference values a live workout records (+1.2 MB of finish inputs),
    so the snapshot without D5 is 0.1 MB over the 25 MB target. The owner
    counts S1 as met (2026-12-06): the growth is realistic data, and A-T1b
    shrinks the D5 share.
  - S9a: `ALKION_BACKUP=<that v3 backup> ALKION_OUTPUT=<fresh scratch dir>
    make -C app alkion-verify-backup` in a temporary worktree at `09e4c727` →
    `Verification failed: Alkion store: backup_version_unsupported` (exit 2,
    `failure.json` category `backup_version_unsupported`); worktree removed.
    The same command at `1414c3cf` → verified, schema 9, container 3, gzip,
    `restorable here`.
  - `make -C app test TEST="test/data/finish_recovery_references_test.dart
    test/data/catalog_set_v2_write_test.dart"` → 22 passed @ `cc5b6287`.
    `make -C app test TEST=test/alkion/recovery/older_build_refusal_test.dart`
    → 4 passed @ `1414c3cf`.
  - `python3 -m unittest discover -s tests -p
    test_animus_workout_upload_fixtures.py` → 3 passed; `app/lib/animus/`,
    `workout_send_test.dart` and the upload fixtures unchanged since
    `09e4c727` (S11).
  - `make -C app analyze` → No issues @ `1414c3cf`. `make -C app format` →
    0 changed @ `1414c3cf`.
  - `make -C app test TEST=--concurrency=2` → 4510 passed, 16 skipped, 0 failed
    @ `1414c3cf`.
  - `make -C app alkion-store-recovery ALKION_OUTPUT=<fresh scratch dir>
    ALKION_CASE_ARGS="--case workflow-finish --case workflow-refinish --case
    workflow-history-edit"` → PASS: 42 real production-store cases @ `1414c3cf`.
- T3: waits for A-T1b, then S6 and the D5 re-measure of S1.

Baseline measurement, synthetic year at `09e4c727`: snapshot about 93 MB, backup
93 MB, 182 workouts, 4,032 sets. Next: the final review of the integrated
range, then the owner device check (T5 notes); T3 with the S1 re-measure
waits for A-T1b.

Final review of `09e4c727..80ee8f75`: PASS with findings. Full suite 4510
passed, 16 skipped, 0 failed @ `80ee8f75`; v3 round trips of v2-only and mixed
profiles (fresh and replace) read identically; public-tree hygiene clean. F1
(recovery.md schema line) and F2 (storage.md key wording) fixed in the next
commit. F3: backup on the UI isolate is about 1.3–1.5 s on the host for the
58.9 MB year, so the owner's timing note in the device check is a real gate.
F4: the accepted T4 residuals. For delivery: the PR states S6/T3 and the D5
re-measure are open, that the shipped build's year is 58.9 MB / 10.5 MB until
A-T1b, and that cited SHAs are local integration SHAs (re-map them if the range
is rebased onto published wave 2). Device check build: `make -C app
build-catalog-dev-local-test-release` (private Dev, staged private catalog) →
verified, `33cf6258`; installed on the owner's phone.
Owner device check, 2026-12-05: restoring the synthetic-year v3 backup (fresh
install) froze the progress bar and raised Android's "not responding" dialog,
then completed. logcat: `ANR in dev.animusstudio.alkion.dev ... Input
dispatching timed out ... Waited 5000ms`. The T5 gate tripped, so T6 moves
backup and restore byte work off the UI isolate (Full lane, owned
`lib/recovery/{backup,restore}.dart`, `docs/alkion/backup.md`, tests).
T6: `283ad644`, `e5476280`, `17258341`, `ad2663e3`. Host, 62 MB synthetic store,
longest UI-isolate stall before → after: first-start restore 4,381 → 18 ms,
`createBackup` 2,366 → 7 ms, `verifyBackupFile` 1,899 → 14 ms. `make -C app test
TEST=--concurrency=2` → 4521 passed, 16 skipped, 0 failed @ `ad2663e3`. Review in
progress. T6b (`LocalStore.open` preflight, about 1.2 s on the UI isolate at
every launch, found by T6) is in progress, owned `lib/store/local_store.dart`.
The startup reveal stutter the owner saw is a separate, pre-existing issue:
muscle pins resolved on the UI isolate by Today and Plan (about 200 ms each on
the host), proposed to the owner as its own plan.
T6 review: PASS with findings; fixes `a594988a`, `a36842df`, `5ae3d622`,
`cc9b6b7a`, `f79250aa`, `2c4a3bc6`; re-check PASS (the F3 row release saves
70–120 MB on a 67 MB replace restore). T6b: `ce565697`, `3ad57871`, `c40409aa`,
`55b14303`, `9d49ab6e`; host stall of a 65 MB open 1.2 s → 15 ms, migration-8
digests 0.43 s → 19 ms; review PASS with findings, fixed in `dd87d8a7`,
`8f475a39`, `ea09ef1a`, `afdc72f7`, `913f7108`; re-check PASS. T6 and T6b done. `make -C app test TEST=--concurrency=2` → 4540 passed, 16 skipped,
0 failed @ `2c4a3bc6`; `make -C app alkion-store-recovery` (finish, refinish,
history edit) → PASS, 42 cases @ `2c4a3bc6`. Follow-up, pre-existing: nothing
sweeps a stale `alkion-schema-inspection-*` copy left by a kill mid-preflight.
Second device APK: `make -C app build-catalog-dev-local-test-release` →
verified @ `913f7108` (after clearing stale `devRelease` intermediates);
installed in place over the restored year. Owner device check: Today still
freezes on open (pre-existing; separate plan
[muscle resolution off the UI isolate](2026-12-05-startup-muscle-resolve.md),
proposed). Saving a backup to Downloads failed once with
`document_length_mismatch`. The saved file was byte-correct and
`make -C app alkion-verify-backup` → verified. A retry succeeded. Cause,
pre-existing: the save readback compared the provider's declared size, which
can still be the picker's empty document right after the write.
T7 `91548019`: that readback trusts length + SHA-256 only; user-opened input
keeps the check. `make -C app analyze` → clean; `make -C app test
TEST="--concurrency=2 test/alkion/files"` → 16 passed; review PASS (no Kotlin
unit coverage, device-verified). Third device APK built @ `91548019` and
installed in place: five backup saves to Downloads → "Copy saved and
checked" 5/5, about 13 s from tap to picker. At the owner's request the coordinator ran the remaining checks over adb on
this build:
- share export, whole year → "Copy saved and checked"; 4.2 MB, all 4,032 sets
  with load and reps;
- Today body workload and the Progress Overview and Muscles heatmap → shown;
- a new workout finished, resumed from History and finished again → shown
  correctly, and the count stayed at 183, so the second finish replaced the
  workout;
- no crash or ANR in the device log.
Two pre-existing findings, not caused by this plan, became follow-ups:
1. History and the workout summary count volume only from
   `sets.weight_kg`/`reps`, which catalog sets leave null. Every catalog
   workout therefore reads "No weights to count".
2. The mock generator leaves `resistanceSource`/`loadConvention` "unknown".
   The app derives external/reported_mass for weighted equipment, so the
   synthetic year has no top sets, no PRs and no load chart.
Next: delivery after wave 2 is published.

**2026-12-06, wave 3 integration (coordinator):** merged into `feat/cleanup-wave3a-20261206` with the store follow-ups and public catalog part A (merge `a098d39a`; the muscle resolution worker now loads and verifies pin v3 shared parts, fixes `9ee4a7de`..`e65bbdff`, full suite 4731 passed, 16 skipped, 0 failed). The owner closed this session's work as done and replaced the per-plan device checks with one check of the complete wave 3 APK, after public catalog part B.
T3's S6 coverage now comes from part A's shared-part tests and the merge's worker tests. The D5 re-measure of S1 needs a synthetic year written with pin v3; the mock generator port moves to public catalog part B.
