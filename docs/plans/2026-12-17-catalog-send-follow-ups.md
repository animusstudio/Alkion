# Catalog send follow-ups

2026-12-17 · Full lane (T2 and T4 touch draft and restore data; the other tasks are standard) · **Approved**. The owner asked for the follow-ups on 2026-12-17 ("Go with follow ups then") under the standing approval of plans. Branch `chore/catalog-send-follow-ups-20261217` from `1b299c55`. `lib/`, `test/` and `tool/` paths are relative to `app/`.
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
- **D3 No native block.** `addBlock` without a selection, `buildFromTemplate` for a slot without a selection and `prepareFinish` for a set without evidence fail with an error before anything is stored in the draft, the store or the outbox. No screen offers a way in, so there is no new message. A draft already stored with such a block is not this plan's subject: the open-time gate decides that profile.
- **D4 Restore refuses such a backup before a byte changes.** If the verified backup holds an exercise, plan slot or set row without catalog data, restore stops with its own error category, the current profile and its files stay exactly as found, and the restore screen says in plain words that the backup comes from an older version of the app and cannot be restored. Backups at a schema below 5 follow the existing rule for old backups (`backupTooOld` or migration), unchanged.
- **D5 Messages.** A definition the server does not have, or has deleted, shows "Couldn't send. See Details." with no Try again, and Details shows the server's reason. A 401 that survives the one token refresh shows "Sign in again". The mapping follows the status and reason pairs in the captured fixtures; where a capture does not tell the cases apart, the message stays as it is and the plan records it.
- **D6 Null start capture.** The private server gets a test for a v2 finish with a null start and non-zero elapsed seconds, and the capture gains that case. This repository receives only the synthetic fixture and its replay test.

## Non-goals

- No change to the send contract, the stored attempt format, the persisted native names or the schema.
- No way out for a profile that holds send records of the retired native send.
- No live check against a server, no deployment, no device check.
- No change to the legacy profile screen or to Start new.

## Acceptance

- **F1** No test outside migration and legacy-gate subjects opens a store below the latest schema. `make -C app test` passes with no test removed for convenience: a test dropped because its subject no longer exists is listed in the task state with the reason.
- **F2** With the write refusal removed from `putDomain`, at least one test in each of `test/data`, `test/session` and `test/ui` fails (the refusal is now exercised by the ordinary suites).
- **F3** Each of the three native controller paths fails before any write: the draft, the store rows and the outbox are unchanged after the failure.
- **F4** A workout started from a plan whose slots all carry selections builds, logs and finishes exactly as before (existing tests pass unchanged apart from their seeds).
- **F5** The five builders are gone from `lib/`; nothing in `lib/` or `tool/` referred to them.
- **F6** Restoring a backup at the current schema that holds one exercise, plan slot or set row without catalog data is refused: the profile directory is byte for byte as before, nothing is staged, and the refusal has a category of its own. One test per table.
- **F7** The same backup without that row restores as before.
- **F8** The restore screen shows the D4 message in English, Italian, German and Spanish; no layout test breaks.
- **F9** The D5 cases show the D5 messages, and Try again is offered only where a retry can be pressed and can succeed. The all-states Try again test still covers every pair.
- **F10** A replayed fixture case shows a finish with a null start and stored elapsed seconds accepted, and the read-back minutes equal `(elapsed + 30) ~/ 60`.

## Tasks

One implementer and one review each, in this order; one final review covers the range.

| Task | Work class | Owns | Acceptance | Focused check |
| --- | --- | --- | --- | --- |
| T1 Tests on the current schema | standard | `test/support/screen_harness.dart`, `test/alkion/domains/local_screen_harness.dart`, their seeds, the test files that fail after the switch | F1, F2 | `make -C app test` |
| T2 No native block | full (draft data) | `lib/session/active_session_controller.dart`, its tests | F3, F4 | `make -C app test TEST='test/session test/alkion'` |
| T3 Remove the unused builders | standard | `lib/data/session_repository.dart`, `lib/data/day_template_repository.dart`, the tests of the builders | F5 | `make -C app test TEST='test/data'` |
| T4 Restore row check | full (data preservation) | `lib/recovery/restore.dart`, the restore screen, the new ARB key, `test/recovery`, `test/alkion/recovery` | F6 to F8 | `make -C app test TEST='test/recovery test/alkion/recovery test/layout'`, `make -C app alkion-store-recovery` |
| T5 Send messages | standard | `lib/animus/workout_send.dart`, `lib/ui/animus_workout_send.dart`, their tests | F9 | `make -C app test TEST='test/animus test/ui/animus_workout_send_test.dart'` |
| T6 Null start capture | standard | the private server test and capture (its own pull request there), then `test/fixtures/animus_catalog_workout_upload/`, the fixture checker, the replay test | F10 | `python3 -m unittest discover -s tests -p 'test_*.py'`, `make -C app test TEST='test/animus'` |
| T7 Docs | docs | `docs/alkion/storage.md`, `animus-workout-upload.md`, `acceptance.md`, `development.md`, this plan | all | `make -C app analyze` |

T1 goes first because the schema-4 tests are the last callers of the native controller paths. T1 is mechanical and large; if a group of tests cannot move without a decision, the implementer stops and reports that group.

## Checks

After the last task: `make -C app analyze`, `make -C app format`, `make -C app test`, `python3 -m unittest discover -s tests -p 'test_*.py'`, `make -C app alkion-store-recovery`. Results go below as `command → result` at a commit.

## Task state

- Plan written 2026-12-17 on `1b299c55`.
- T1 done at `904f147f` (commits `d372c0f4`..`904f147f`): `FixtureDatabase.open` and both `ScreenHarness.open` helpers open the latest schema (the `catalog` switch is gone) and seed catalog or custom rows through `test/support/catalog_rows.dart`; the catalog, progress, workflow and identity test stores that opened schema 4 or 5 now open the latest. On the explicit `FixtureDatabase.openPreCatalogSchema4` / `preCatalogSchema4: true` store, each with its reason: the native controller paths T2 removes (`test/session/{build_model,controller_edit,finish_resume,workout_add_exclusion}_test.dart`, the held Finish tests in `active_session_screen_test.dart`, the native draft test in `session/training_prescriptions_test.dart`, the native `buildFromTemplate` refusals in `ui/training_prescription_consumers_test.dart`, the reorder test in `data/exercise_order_integration_test.dart`, `data/resume_integration_test.dart`, the native finish in `data/no_compat_rows_test.dart`), and native History set writes the data layer refuses from schema 5 and no task removes (`alkion/domains/history_sets_retry_test.dart` native set sheet, History `addSet` in `data/exercise_order_integration_test.dart` and `resume_integration_test.dart`, the slots without a selection in `ui/day_view_test.dart`). Migration, backup-version and legacy-gate tests keep their older registries. Checks: `make -C app analyze` no issues, `make -C app format` 0 changed, `make -C app test TEST=--concurrency=2` +5852 ~6; F2 (no-op `requireCatalogBytes`, `TEST='test/data test/session test/ui'`) +2260 ~2 -7, all seven in `test/data/catalog_bytes_refusal_test.dart`, none in `test/session` or `test/ui`; restored, tree clean.

Next: design review of D3 and D4; T1.
