# Storage footprint

Date: 2026-12-05, revised the same day after design review. Status:
**Proposed**: re-check of the revision, then owner approval.
Lane: **Full.** Spec: [storage footprint](../specs/2026-12-05-storage-footprint.md)
(acceptance S1–S11). Parent: [development](../alkion/development.md).
Branch: `feat/storage-footprint-20261205` on wave 2 integration `09e4c727`.

## Outcome and why

A synthetic year of training (182 workouts) stores and backs up at about 93 MB.
About 90% of that is duplicated catalog material and int-array byte nesting, not
training data. The target is at most 15 MB stored and 5 MB backed up for the
same year, with identical reads and unchanged provenance. The spec has the
measured breakdown and the design (D1–D9).

## Sequencing

- Wave 3, after wave 2 is published.
- Lands before [catalog workout send](2026-11-23-catalog-workout-send.md) T2,
  whose translation reads stored set evidence through T1's resolver.
- Lands before the Reps one-shot migration, so imported history is written
  compact from the start.
- T3 depends on [public catalog bundle](2026-11-23-public-catalog-bundle.md)
  A-T1b. That task defines the next stored muscle pin (`alkion-muscle-pin/3`)
  and must include the shared-part split (D5); a note on that plan records it.
  T3 then only adds the D1/D4 storage of the shared parts, if A-T1b doesn't
  already write them. No second pin version is defined here.

## Tasks

| Task | Behavior | Owned files | Work class |
| --- | --- | --- | --- |
| T0 | Measuring tool: the synthetic-year generator (`fb1e5daa`) also reports bytes per table and per column, so S1 is checkable | `app/tool/mock_training_dataset_test.dart` | Standard code |
| T1 | D6 resolver, behavior-preserving: every catalog set-evidence reader goes through one resolver (v1 today), and every `compatibilityKey` comparison goes through one helper | `lib/domain/catalog_execution.dart` (resolver, key helper), `lib/data/{models,session_repository,stats_repository,progress_sets,progress_exercise_history,catalog_load_history,body_workload*,planned_workload}.dart`, `lib/export/alkion_exports.dart`, reader paths in `lib/data/catalog_execution_repository.dart`, and their tests | Full lane |
| T2 | D1/D2/D3/D4/D7/D8: set evidence v2 with selection pins, set evidence carried as objects, `selections` in intents, hashed keys on new derivations, schema 9, the frozen schema-8 fixture, and S2/S3 equivalence | `lib/data/session_writer.dart`, `lib/data/session_repository.dart` (writes), `lib/data/catalog_load_history.dart` (derivation writes), `lib/domain/catalog_execution.dart` (v2 document), `lib/store/schema.dart`, `lib/session/active_session_controller.dart` only if the finish intent needs it, `test/fixtures/storage_schema8/` (new), `test/data/storage_equivalence_test.dart` (new) | Full lane |
| T3 | D5 storage, after A-T1b: shared muscle parts stored once in `catalog_pins`, inline in definition intents only on first use (S6) | `lib/data/catalog_execution_repository.dart` (prepare, execute and pin validation) and tests; `catalog_muscle.dart` only if A-T1b leaves the split undone | Full lane |
| T4 | D9: backup container v3 with gzip, allowlisted readers for v1–v3, bounded chunked decompression, host verifier (S8, S9a) | `lib/recovery/backup.dart`, `lib/recovery/restore.dart`, `tool/alkion_verify_backup.dart`, `docs/alkion/backup.md`, and tests | Full lane |
| T5 | Integration: regenerate the year and record S1, run S9b/S9c, update the contract docs, owner device check | `docs/alkion/{storage,acceptance}.md`, this plan | Full lane (final review) |

Order: T0 → T1 → T2 → (A-T1b) → T3 → T5. T4 runs in parallel with T1–T3, since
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
  - Produce the schema-8 fixture from `09e4c727` before changing any writer. It is
    a few workouts, two setups, one setup rename and one PR, small enough to
    check in. `lib/` holds no test-only v1 encoder.
  - Each finish and history action carries `selections` (digest → canonical
    selection) once, and sets carry only digests.
  - Execution writes missing pins with `INSERT OR IGNORE`, then checks the stored
    bytes against their digest.
  - Covers S2–S5, S7 and S10. Grep the diff for new number-array encodings of set
    evidence.
- **T3:** version 2 pins keep resolving. Body workload, muscle resolution and
  planned workload match the version 2 pin results (S6).
- **T4:** the manifest carries `snapshot_bytes` and `compressed_bytes`. Refuse
  before staging, removing all partial files, on every S8 case. Restoring a
  schema-8 version 2 backup stays unchanged. For S9a, run the verifier at
  `09e4c727` on a v3 file.
- **T5:** for S9b/S9c, use a registry capped at schema 8. The device check: the
  owner restores the regenerated v3 synthetic-year backup on a disposable Dev
  profile, then opens History, Progress, body workload, a share export and one
  resumed workout.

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

1. Design review (done: FAIL with 4 blocking findings, revised), then a re-check
   of this revision.
2. Owner approval, which covers the D5 note on the public catalog bundle plan.
3. One independent review per task, and a final review of the integrated range.
4. Owner device check (T5).
5. Delivery: outgoing-range review, owner approval, then the owner runs the
   public Alkion publish, followed by the Animus pin PR.

## Task state

- T0: generator committed (`fb1e5daa`); the per-table report is not started.
- T1–T5: not started.

Baseline measurement, synthetic year at `09e4c727`: snapshot about 93 MB, backup
93 MB, 182 workouts, 4,032 sets. Next: re-check of the revision.
