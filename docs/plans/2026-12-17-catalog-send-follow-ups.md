# Catalog send follow-ups

2026-12-17 · Full lane (T2, T3 and T4 touch draft, History and restore data; the other tasks are standard) · **Approved**. The owner asked for the follow-ups on 2026-12-17 ("Go with follow ups then") under the standing approval of plans. Branch `chore/catalog-send-follow-ups-20261217` from `1b299c55`. `lib/`, `test/` and `tool/` paths are relative to `app/`.
Parent: [catalog workout send](2026-11-23-catalog-workout-send.md), amendment 14 and the limits of its delivery (PR #64).

## Outcome and why

The catalog send plan left six things open. This plan closes them:

1. About 80 test files still run on a test-only store at schema 4, which has no catalog columns. The write refusal of amendment 14 cannot apply there, so those tests can create rows that no real profile can hold.
2. The live workout controller can still build an exercise block with no catalog selection. No screen reaches that path on a clean profile, but a block built that way is stored in the draft, makes the next open refuse the profile, and its finish is refused and stays pending.
3. Five raw SQL builders write exercise, plan slot and set rows without catalog data. Nothing in the app calls them.
4. Restore does not look at rows before staging. A backup holding rows without catalog data restores, and the next open then refuses the profile.
5. Three send messages are imprecise: a definition missing on the server reads "Wrong Animus account"; a deleted one reads "Couldn't send. Try again." although a retry cannot succeed; an expired sign-in (401) can read as a wrong account.
6. The app sends a finish with no start time and the stored elapsed seconds. The server accepts it, but no capture or replayed fixture covers that form.

## Decisions

- **D1 Current schema in tests.** `FixtureDatabase.open` and both `ScreenHarness.open` helpers open the latest schema. Seeds write catalog or custom rows through the support helpers that T2b already uses (`test/support/catalog_rows.dart`, `synthetic_catalog.dart`). `prescriptionSchemaRegistry()` stays in `lib/store/schema.dart` as a migration step and may stay in tests whose subject is migration or the open-time legacy gate; those tests plant stored rows with raw SQL and say so.
- **D2 The refusal keeps its schema boundary.** `requireCatalogBytes` still applies from schema 5: below it the columns do not exist. T1 only removes the test-only reason to be below 5.
- **D3 No native exercise in the app.** On a profile the app can open, every exercise, plan slot and set carries catalog data: the open-time gate refuses any other profile, including one whose stored draft or finish recovery holds a block without a selection. So the paths that handle an exercise without it are dead, and they go:
  - the live workout controller: `addBlock` without a selection, `buildFromTemplate` for a slot without a selection, and `prepareFinish` for any block without a selection (not only a set without evidence: the block alone, stored in the finish recovery, makes the next open refuse the profile);
  - the workout screen's own native branches (repeat, routine, the picker add);
  - the History set editor's path for a set without catalog data, and History `addSet` for such a workout;
  - the day view's fallback for a slot without a selection.

  Where a call can still arrive without a selection it fails with `StoreException('catalog_bytes_required')` before anything is stored in the draft, the store or the outbox; the callers show their existing write-failed message. There is no new message.
- **D4 A backup the app would refuse at open is refused before a byte changes.** Today such a backup is verified, staged and selected; the next open refuses the profile as legacy, and the data that was there before stays on disk but cannot be reached in the app. The check uses the open-time gate's own rule, made shareable (one definition, no copy): rows without catalog data in the three tables, the other legacy markers the gate knows, and a stored draft or finish recovery with a block without a selection. A tombstoned row counts, as at open; a draft that cannot be decoded does not, as at open. It runs in backup verification on the inspection copy, beside the too-old checks, only for the app's restore (`restorableOnly`), so all three entry points (Profile restore, first-use restore, and the legacy profile screen, which moves the whole root aside before it restores) refuse before anything moves. The refusal has its own category, and the screens say in plain words that the backup comes from an older version of the app and cannot be restored. Backups below the restorable schema (8) keep `backupTooOld`; the check applies at 8 and 9. The host verifier is unchanged. A restore that an older build staged and this build only completes keeps today's behaviour: the gate refuses after selection.
- **D5 Messages.** The message derives from the stored HTTP status and server reason; no new issue name is persisted. A definition the server does not have, or has deleted, shows "Couldn't send. See Details." with no Try again, and Details shows the server's reason. A 401 that survives the one token refresh shows "Sign in again". A 403 for another account stays "Wrong Animus account". The mapping follows the status and reason pairs in the captured fixtures; where a capture does not tell two cases apart, the message stays as it is and the task state records it.
- **D6 Null start capture.** The private server has a test for a v2 finish with a null start and non-zero elapsed seconds, and its capture has that case and its replay (cases 57 and 58, 2026-12-17). This repository receives the two synthetic cases and replays them.

## Non-goals

- No change to the send contract, the stored attempt format, the persisted native names or the schema.
- No way out for a profile that holds send records of the retired native send.
- No live check against a server, no deployment, no device check.
- No change to the legacy profile screen or to Start new.

## Acceptance

- **F1** No test opens a store below the latest schema except tests of migration, of backup and restore versions that model older builds, and of the open-time gate. After T2 and T3 the explicit schema-4 fixture store of T1 has no caller and is removed. No test is removed for convenience: a test dropped because its subject no longer exists is listed in the task state with the reason.
- **F2** `make -C app test` passes on the current schema with the write refusal active, and with the refusal made a no-op its own tests fail (`test/data/catalog_bytes_refusal_test.dart`).
- **F3** Each removed path fails before any write when called without a selection: the draft, the store rows and the outbox are unchanged after the failure. `prepareFinish` has one case for a block without a selection and no done set.
- **F4** A workout started from a plan whose slots all carry selections builds, logs and finishes exactly as before (existing tests pass unchanged apart from their seeds).
- **F5** The five builders are gone from `lib/`; nothing in `lib/` or `tool/` referred to them.
- **F6** Restoring a backup at schema 8 or 9 that the open-time gate would refuse is refused with the new category through each of the three entry points; the support root is byte for byte as before and nothing is staged or moved aside. Cases: one per table (exercise, plan slot, set), one per other marker family of the gate, a tombstoned row, a stored draft and a stored finish recovery with a block without a selection. Negative cases: a draft that cannot be decoded is not refused for this reason; a backup below schema 8 still answers `backupTooOld`.
- **F7** The same backup without that row restores as before.
- **F8** The restore screen shows the D4 message in English, Italian, German and Spanish; no layout test breaks.
- **F9** The D5 cases show the D5 messages and a real 403 still shows "Wrong Animus account". Whether Try again is offered follows one table of issue, status and reason in the test, and the all-states test still covers every pair.
- **F10** A replayed fixture case shows a finish with a null start and stored elapsed seconds accepted, and the read-back minutes equal `(elapsed + 30) ~/ 60`.

## Tasks

One implementer and one review each, in this order; one final review covers the range.

| Task | Work class | Owns | Acceptance | Focused check |
| --- | --- | --- | --- | --- |
| T1 Tests on the current schema | standard | `test/support/screen_harness.dart`, `test/alkion/domains/local_screen_harness.dart`, their seeds, the test files that fail after the switch | F1, F2 | `make -C app test` |
| T2 No native exercise in the live workout | full (draft data) | `lib/session/active_session_controller.dart`, the workout screen (`active_session_screen.dart`), their tests, the test files that build a block without a selection (`buildBlock` with `seedForTest`, `addBlock` without a selection) | F3, F4 | `make -C app test TEST='test/session test/alkion test/shell'` |
| T3 No native History editing, no unused builders | full (History data) | the History set editor and History `addSet` paths for a set without catalog data, the day view fallback, `insertSetOp`, `updateSetOp`, `deleteSetOp` in `lib/data/session_repository.dart`, `slotUpsertOp`, `reconcileDay` in `lib/data/day_template_repository.dart`, their tests, the explicit schema-4 fixture store | F1, F3, F5 | `make -C app test TEST='test/data test/ui test/alkion'` |
| T4 Restore refuses what open would refuse | full (data preservation) | `lib/recovery/backup.dart`, `lib/recovery/restore.dart`, `lib/store/local_store.dart` (the shared rule only), the restore and legacy profile screens, the new ARB key, `test/alkion/recovery`, `test/alkion/store` | F6 to F8 | `make -C app test TEST='test/alkion test/layout'`, `make -C app alkion-store-recovery` |
| T5 Send messages | standard | `lib/animus/workout_send.dart`, `lib/ui/animus_workout_send.dart`, their tests | F9 | `make -C app test TEST='test/animus test/ui/animus_workout_send_test.dart'` |
| T6 Null start replay | standard | `test/fixtures/animus_catalog_workout_upload/`, the fixture checker, the replay test | F10 | `python3 -m unittest discover -s tests -p 'test_*.py'`, `make -C app test TEST='test/animus'` |
| T7 Docs | docs | `docs/alkion/storage.md`, `animus-workout-upload.md`, `acceptance.md`, `development.md`, this plan | all | `make -C app analyze` |

T1 went first because the schema-4 tests were the last callers of the native paths. T2 and T3 then remove those paths and move the tests T1 left on the explicit schema-4 store.

## Checks

After the last task: `make -C app analyze`, `make -C app format`, `make -C app test`, `python3 -m unittest discover -s tests -p 'test_*.py'`, `make -C app alkion-store-recovery`. Results go below as `command → result` at a commit.

## Task state

- Plan written 2026-12-17 on `1b299c55`.
- T1 done at `904f147f` (commits `d372c0f4`..`904f147f`): `FixtureDatabase.open` and both `ScreenHarness.open` helpers open the latest schema (the `catalog` switch is gone) and seed catalog or custom rows through `test/support/catalog_rows.dart`; the catalog, progress, workflow and identity test stores that opened schema 4 or 5 now open the latest. On the explicit `FixtureDatabase.openPreCatalogSchema4` / `preCatalogSchema4: true` store, each with its reason: the native controller paths T2 removes (`test/session/{build_model,controller_edit,finish_resume,workout_add_exclusion}_test.dart`, the held Finish tests in `active_session_screen_test.dart`, the native draft test in `session/training_prescriptions_test.dart`, the native `buildFromTemplate` refusals in `ui/training_prescription_consumers_test.dart`, the reorder test in `data/exercise_order_integration_test.dart`, `data/resume_integration_test.dart`, the native finish in `data/no_compat_rows_test.dart`), and native History set writes the data layer refuses from schema 5 and no task removes (`alkion/domains/history_sets_retry_test.dart` native set sheet, History `addSet` in `data/exercise_order_integration_test.dart` and `resume_integration_test.dart`, the slots without a selection in `ui/day_view_test.dart`). Migration, backup-version and legacy-gate tests keep their older registries. Checks: `make -C app analyze` no issues, `make -C app format` 0 changed, `make -C app test TEST=--concurrency=2` +5852 ~6; F2 (no-op `requireCatalogBytes`, `TEST='test/data test/session test/ui'`) +2260 ~2 -7, all seven in `test/data/catalog_bytes_refusal_test.dart`, none in `test/session` or `test/ui`; restored, tree clean.

- Design review of D3 and D4 (2026-12-17): PASS with changes, all taken into the text above: D4 uses the gate's own rule and runs in backup verification; the restorable floor is schema 8; `prepareFinish` refuses a block, not only a set; the workout screen's branches and the tests that build such blocks belong to T2; D5 derives from stored status and reason.
- Coordinator decision after T1 (2026-12-17): the History set editor and the day view fallback for rows without catalog data are dead for the same reason as the controller paths and go in T3, with the builders. F2 is reworded: after T1 no ordinary test tries a write without catalog data, so only the refusal's own tests fail when it is removed.
- T6, server half: done in the private repository on 2026-12-17 (test and capture cases 57 and 58).

Next: T1 review; T2.
