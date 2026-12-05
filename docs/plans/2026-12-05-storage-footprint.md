# Storage footprint

Date: 2026-12-05. Status: **Proposed**: design review, then owner approval.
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
- Lands before [catalog workout send](2026-11-23-catalog-workout-send.md) T2.
  That task's translation reads stored set evidence through T1's resolver.
- Lands before the Reps one-shot migration, so imported history is written
  compact from the start.
- With [public catalog bundle](2026-11-23-public-catalog-bundle.md), overlap is
  limited to the muscle pin writer (T3). Part A's loader contract doesn't change
  here. Whichever plan lands second rebases.

## Tasks

| Task | Behavior | Owned files | Work class |
| --- | --- | --- | --- |
| T0 | Measuring tool: the synthetic year generator (`fb1e5daa`) also reports bytes per table and per column, so S1 is checkable | `app/tool/mock_training_dataset_test.dart` | Standard code |
| T1 | D6 resolver, behavior-preserving: every catalog evidence reader goes through one resolver that decodes v1 today | `lib/domain/catalog_execution.dart` (resolver), `lib/data/{session_repository,models,stats_repository,progress_sets,progress_exercise_history,catalog_load_history,body_workload*,planned_workload}.dart`, the reader in `catalog_execution_repository.dart` (`resolveMuscles`), and their tests | Full lane |
| T2 | D2/D3/D4/D7/D8: set evidence v2 with selection pins, no int-array nesting, `selections` carried in intents, compact coverage keys, schema 9 | `lib/data/session_writer.dart`, `lib/data/session_repository.dart` (writes), `lib/data/catalog_load_history.dart` (derivations), `lib/domain/catalog_execution.dart` (v2 document), `lib/store/schema.dart`, `lib/session/active_session_controller.dart` only if the finish intent needs it, and tests | Full lane |
| T3 | D5/D4: muscle pin v2 with the shared scope definition pinned once; definition intents inline it only on first use | `lib/data/catalog_execution_repository.dart` (prepare/execute and pin validation), `lib/catalog/catalog_muscle.dart` (pin JSON), and tests | Full lane |
| T4 | D9: backup container v3 with gzip, readers for v1–v3, bounded decompression, host verifier | `lib/recovery/backup.dart`, `lib/recovery/restore.dart`, `tool/alkion_verify_backup.dart`, `docs/alkion/backup.md`, and tests | Full lane |
| T5 | Integration: regenerate the year and record S1, run the S2 v1/v2 equivalence suite, update the contract docs, owner device check | `test/data/storage_equivalence_test.dart` (new), `docs/alkion/{storage,acceptance}.md`, this plan | Full lane (final review) |

Order: T0 → T1 → T2 → T3 → T5. T4 runs in parallel with T1–T3, since its files
are disjoint; it reads schema 9 from T2 only in its tests, which rebase after T2.

### Notes

- **T1** is a refactor with no behavior change. Every existing reader test passes
  unchanged, and new tests pin the resolver's v1 output byte for byte. It also
  surfaces unresolvable evidence through the existing unreadable path, ready
  for S4.
- **T2:**
  - Each finish carries `selections` (digest → canonical selection) once, and
    sets carry only digests. History add and edit do the same.
  - Execution writes missing selection pins with `INSERT OR IGNORE`, then
    checks that the stored bytes hash to the reference.
  - Covers S2, S4, S5, S7 and S10.
  - Grep the outgoing diff for new JSON number-array encodings of evidence.
- **T3:** v1 pins keep resolving. Body workload, muscle resolution and planned
  workload must match v1 for the same variants (S6).
- **T4:**
  - The manifest digests stay over the uncompressed snapshot.
  - Refuse before staging, removing all partial files: on truncation, on a bad
    gzip stream, when the decompressed size exceeds `maxBackupBytes`, and on any
    digest mismatch (S8).
  - Restoring a schema-8 v2 backup stays unchanged.
- **T5:** for S9, use a registry capped at schema 8, the same way the existing
  dated-registry tests do. The device check: the owner restores the regenerated
  v3 synthetic-year backup on a disposable Dev profile, then opens History,
  Progress, body workload and one resumed workout.

## Checks

Through `make -C app`, as [AGENTS.md](../../AGENTS.md) describes:

- per task: `analyze`, focused `test TEST=<owned tests>`;
- T5 and final: `test TEST=--concurrency=2` (full suite) and `format`;
- S1: `MOCK_DATASET_OUT=<fresh dir> MOCK_DATASET_CATALOG=<staged catalog> fvm flutter test --no-pub tool/mock_training_dataset_test.dart`.
  The snapshot and backup sizes and the per-table report are recorded below.

Record each result as `command → result @ SHA`.

## Gates

1. Design review of the spec and this plan (Opus `high`).
2. Owner approval.
3. One independent review per task, and a final review of the integrated range.
4. Owner device check (T5).
5. Delivery: outgoing-range review, owner approval, then the owner runs the
   public Alkion publish, followed by the Animus pin PR.

## Task state

- T0: generator committed (`fb1e5daa`); the per-table report is not started.
- T1–T5: not started.

Baseline measurement, synthetic year at `09e4c727`: snapshot about 93 MB, backup
93 MB, 182 workouts, 4,032 sets. Next: design review.
