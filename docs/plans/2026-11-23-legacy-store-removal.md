# Legacy store removal and fresh profile

2026-11-23 · Full lane · **Done**. Integrated as wave 2 after the owner device check on 2026-12-05. Revised after design review 2026-11-23; re-check passed with findings closed.
Owner approved the plan set with all defaults (fresh profile, inert columns, refuse legacy
profiles, Start new moves aside and never deletes).
Spec: [legacy store removal](../specs/2026-11-23-legacy-store-removal.md).
Parent: [app cleanup roadmap](2026-11-23-app-cleanup-roadmap.md) (wave 2). Starts after the
[legacy UI removal](2026-11-23-legacy-ui-removal.md) merges, so no screen reads legacy fields.

## Tasks

Full-lane work class (data preservation, migration, backup compatibility): Opus `xhigh` to
implement, Sonnet `xhigh` to review (Opus `high` for design review). Tasks run serially: they
share `store/` and the repositories. Test paths are `test/alkion/store`, `test/alkion/recovery`
and `test/ui`.

| Task | Owns | Acceptance |
| --- | --- | --- |
| **T1 Stop writing and reading legacy.** Remove every compat write: `writeCompatibleSet`, the set copy in `session_repository.dart`, `top_set_backfill.dart`. Delete the legacy-only readers named in spec D5 (`_bestLoadsSql`, `bestTopSet` and last-top scope, `legacySetOnlySql`, `topSetIndex` and its caller, the `LoggedSet` fallback). Set `setPrSql` to `catalogPrSql`, make `workoutOrderSelect` catalog-only, count `FROM sets`. Do not swap in `sets.is_top_set`/`is_pr`. Remove `baseWeightKg`/`plateStepKg` (model fields only; the UI plan has already removed their readers in `set_editor_sheet.dart`, `exercise_editor.dart` and `day_editor.dart`, and T1 must find none). Remove `Exercise.muscleGroup`, the `muscle_group` select and the legacy Progress series, but keep `exerciseMuscleGroup` readable in `_draftFields`. Add the source-guard test. | `data/session_writer.dart`, `session_repository.dart`, `stats_repository.dart`, `progress_repository.dart`, `exercise_repository.dart`, `top_set_backfill.dart`, `catalog_load_history.dart`, `models.dart`, `session/active_session_controller.dart`, `ui/editor_guard.dart`, `session/resume.dart`, `character_body_preview.dart`, matching tests | S2 guard, S7, S15 |
| **T2 Migration 8 and the gate.** Migration 8 drops the three views; new digest and version wherever pinned. Version-aware D1 predicate in preflight, after the integrity, foreign-profile, history and digest checks. In-transaction recheck and before/after table digests (excluding `schema_migrations`, snapshot taken inside the transaction after migrations up to 7). New store exception code. New profiles at version 8. | `store/schema.dart`, `store/local_store.dart`, `store/generation_selection.dart` if it pins versions, `test/alkion/store/` | S1, S2, S3, S4, S5, S6, S11 |
| **T3 Backups.** In-app verification and restore require `user_version` 8 or higher, with a plain refusal code. `alkion-verify-backup` keeps accepting 1 to 8 and reports "not restorable here". Resolve pending restores and fresh preparations begun by an older build at launch (abandon with notice if the backup predates 8). | `recovery/backup.dart`, `recovery/restore.dart`, `recovery/stored_copies.dart` as needed, `tool/alkion_verify_backup.dart`, `test/alkion/recovery/` | S8, S12, S14 |
| **T4 Refusal screen, Start new, Save a copy.** Implement D3 and D4. New small module for the move-aside with durable intent, fsyncs and resume rules; the sibling journals stay put and a pending sign-in reservation blocks it, as the spec states. New refusal screen; routing in `_presentLaunchFailure` in `main.dart`. | new `ui/alkion_recovery/legacy_profile_screen.dart`, new move-aside module under `recovery/`, `main.dart` `_presentLaunchFailure` hook only, `test/alkion/recovery/`, `test/ui/` | S3, S9, S10, S13, S16 |
| **T5 Fixtures and tools.** `tool/alkion_store_recovery.dart` seeds legacy markers (around lines 363, 1475-1501, 1750), so its fixtures would be refused: rewrite them as catalog data. About 53 test files write non-catalog sets or exercises and 13 touch the compat view or derived rows: migrate them to the synthetic catalog fixtures from the UI plan, and delete tests whose subject was the compat view. This task runs with T1 and T2, since they cannot pass without it. | `tool/alkion_store_recovery.dart`, `test/alkion/**` and `test/**` files that seed legacy rows | S1, S7 |
| **T6 Docs.** `docs/alkion/{storage,backup,recovery,acceptance,legacy-retirement,development}.md`, `app/AGENTS.md` hard rules, owner gate text. | those docs | all |

**Ownership notes.**
- `main.dart` is also edited by the UI plan (mapping hooks) and the public catalog plan (catalog
  loading). T4 touches only `_presentLaunchFailure`; waves 1 and 3 are the other editors, so the
  edits are disjoint and merge in order.
- `ui/alkion_recovery/` belongs to the plain-language backup plan, which merges first. T4 adds
  one new file there and reuses its components; routing is in `main.dart`, not
  `launch_failure_app.dart`.
- `animus/workout_translation.dart` and its `muscle_group` field stay with the catalog send plan.
- T1 removes the Dart field and SQL, but `Exercise.muscleGroup` removal needs the UI plan merged.

## Real-SQLite tests

Real SQLite files built by the version-7 registry, not fakes:

- clean v7 profile (catalog, custom, tombstoned rows) migrates; per-table digests match;
- one fixture per D1 marker and per schema version range (below 5, 5 to 7), each refused with the
  rows unchanged; a legacy profile that is also foreign, newer or corrupt gets the existing code;
- interruption: fault injection at each migration statement, and a child process killed before
  commit (the pattern in `test/support/*_crash.dart`); assert version 7, history and per-table
  digests, not file hashes (WAL and SHM change);
- Start new: kills at each step of D3, resume rules, preserved root complete, new root accepted
  by `AlkionProfile` and by fresh restore;
- backups: v8 round trip; v7 refused in-app; host verifier accepts 1 to 8; pending older restore;
- notification tap after Start new refused and journal entry removed.

## Checks

- Focused: `make -C app test TEST='--concurrency=2 test/alkion/store test/alkion/recovery'`,
  `test/data`, `test/ui`; `make -C app analyze`.
- Tools: `make -C app alkion-store-recovery` into a fresh output directory passes, and `alkion-verify-backup` accepts v1-8 and reports older ones as not restorable here.
- Integrated: `make -C app format`, the full `make -C app test`, one Alkion range review (Sonnet
  `xhigh`), CI green on the PR.

## Owner gates

1. **Before installing:** settle Animus sends so none are pending; make a backup with the current
   build, copy it off the device and verify it with the host tool. It cannot be restored into
   this version; it is the input for the later one-shot migration.
2. **Install and device check** through [android-smoke](../alkion/android-smoke.md): the old
   profile shows the refusal screen; Save a copy works; Start new creates a fresh profile and the
   old files remain; a new backup restores; an old backup is refused. Attach Animus again, since
   the old attachment and any pending sends stay with the old profile.
3. Publication stays owner-run. Downgrading means uninstalling, which wipes the preserved copy.

## Task state

Code-complete 2026-11-30 on `feat/legacy-store-removal-20261129` (from `d99543a8`, local; the
wave 2 integrator merges it). Every task review, fix re-check and the final change review
(Sonnet `xhigh`) **PASS**.

**Owner decisions (2026-11-30):**
- The `Exercise`/`ExerciseDraft` fields `muscleGroup`, `baseWeightKg` and `plateStepKg` stay
  inert. Their deletion waits until wave 2 is integrated, because files owned by other plans
  still read them. `watchPrTopSets`, `bestTopSet`, `lastTopSetEvidence` and `topSetIndex` keep
  catalog-only bodies. `active_session_controller.dart` is unchanged.
- Data-layer refusals of non-catalog writes are deferred to the catalog workout send plan.
  S7 rests on three things: no normal-use path on a fresh profile writes such rows, the
  catalog write tests, and the D1 gate.
- 13 native-send reopen tests in `test/animus/workout_send_test.dart` are skipped until the
  catalog send plan restores restart, replay and backup coverage. 23 tests whose subject is
  retired were deleted: imports, legacy drafts, pre-v5 restore and stored pre-catalog plans.

**Tasks:**
- **T1** done (`240fb3a3`, `4b11a619`, `b0c2828f`), with the fix `b42f0c81` and `1b72f422`:
  the compat writes, readers, backfill and dead raw writers are gone; the S2 guard, S7, S15 and
  S1 read tests are added.
- **T2** done (`a0435472`..`6494030a`, tests to `77009c46`): migration 8 and the D1 gate on every
  open (`legacy_profile_preserved`); D6 in-transaction digests (`migration_rows_changed`); S1–S6
  and S11; the store recovery tool runs on catalog data (`PASS: 36`).
- **T3** done (`d95e02f7`..`a85ab708`, fix `f92634b0`, `0c47b925`):
  - in-app restore floor v8 (`restore_backup_too_old`);
  - the host tool reports `in_app_restore`;
  - replace over a legacy profile is refused;
  - older-build pending restores are abandoned at launch;
  - the wave 1 `source_artifacts` follow-up became a refusal-plus-host-verification test.
- **T4** done (`e90670ba`..`9e3a903d`, fixes `1f46227a`..`a08f254a` and `c8f4f510`..`18cc2d5b`):
  - D3 move-aside with resume;
  - the refusal screen with Start new, Restore backup and Save a copy (raw `.tar`);
  - routing in `_presentLaunchFailure` plus the resume hook in `launchAlkion`;
  - the set-aside notice;
  - 25 `alkionLegacyProfile*` keys, whose Italian awaits the owner.
- **T5** was split across T1 and T2.
- **T6** done (`4ab19c8a`, `3456d985`), including dated spec amendments to D1, S7, D7 and S12.

**Checks at `18cc2d5b`:**
- `make -C app analyze` → No issues found
- `make -C app format` → 621 files, 0 changed
- `make -C app test TEST=--concurrency=2` → +4246 ~16, all passed

The baseline at `d99543a8` was +4069 ~3. One earlier full run had a load flake in
`test/session/weekly_volume_live_test.dart`; that test passes alone and its code is unchanged.

**Follow-ups:**
- Wave 2 integration or the catalog send plan:
  - delete the inert fields and `watchPrTopSets` (moved to and done in the
    [store follow-ups](2026-12-05-store-follow-ups.md));
  - delete the stale comments at `shell/session_launcher.dart:273` and `session/exercise_block.dart:523`
    (moved to and done in the store follow-ups);
  - add the writer refusals, including the plan-slot writer in `day_template_repository.dart`;
  - restore the skipped send tests.
- Integrator: the fresh-start limit does not refuse catalog slots with out-of-range counts.
  Check whether the workout-flow fix for more than 99 sets covers it. Moved to the store
  follow-ups: `8e702f15` already covers it, and that plan adds the catalog-slot proof.
- **Open defect, found here and not fixed:** an older-build replace restore can be cut after
  the fence while the profile holds a draft or timer (`local_state`). After it is abandoned,
  every launch fails with `stale_local_state` (`quarantineUnreadableWorkflowState` →
  `retireLocalState`). Data is kept. Keep current data in older builds already hit this; the
  launch-time abandonment is a new route to it. It needs a separate fix in `restore.dart` and
  `data/workflow_state_quarantine.dart`. Moved to and fixed in the store follow-ups, by
  kept-generation adoption at launch (`data/local_state_adoption.dart`); `restore.dart` is
  unchanged.
- Smaller items:
  - a v8 backup of a profile that gained a marker restores and is then refused at open, until
    the writer refusals land;
  - a negative bridging test for a different restore id or tampered bytes;
  - a State-retention test to replace the empty `best_load_consumers_test.dart` main;
  - Spanish uses both "copia de seguridad" and "respaldo";
  - each Android Save a copy keeps a private copy in `document-exports`;
  - some DE, ES and IT front lines run 82–94 characters.

**Next:**
1. The owner reviews the Italian table.
2. The integrator merges last in wave 2.
3. Owner gates 1 and 2, then publication.
