# Store follow-ups after the legacy store removal

2026-12-05 · Full lane (recovery, local-state retention) · **Approved** by the owner on 2026-12-05. Design review passed after one revision.
Plan: [store follow-ups](../plans/2026-12-05-store-follow-ups.md).
Parent: [app cleanup roadmap](../plans/2026-11-23-app-cleanup-roadmap.md) (wave 3). Source: the
Follow-ups of the [legacy store removal](../plans/2026-11-23-legacy-store-removal.md) plan.
Baseline: `98ab1889` (wave 2 merged), schema version 8.

## Outcome

1. A profile whose restore was abandoned after the fence opens and saves again, with every
   saved draft, timer and setting kept. Today the launch fails with `stale_local_state` on
   every attempt when the draft is unreadable, and every local-state write fails otherwise.
2. The inert exercise fields and the always-empty PR stream leave the code. The database
   columns stay, and the schema and backups do not change.
3. A plan with a catalog slot whose set counts are out of range is refused at workout start,
   with the same named limit as other slots, and nothing is written.

## Current behavior (at `98ab1889`)

**Launch loop.** A replace restore fences the previous generation: in one transaction,
`profile_state.generation` goes from G to G+1 and `write_state` becomes `fenced`
(`_fence` in `recovery/restore.dart`). *Keep current* (`_abandon`), and since wave 2 also the
launch-time abandonment of an older build's restore (`abandonUnrestorable`), clears the fence
but keeps G+1 so that earlier tokens stay stale. `local_state` rows keep their G stamp. The
store opens with a token at G+1, and every local-state write requires a matching stamp:
`retireLocalState` (the launch quarantine, `data/workflow_state_quarantine.dart`),
`putLocalState` (draft, timer and settings autosave) and the settings writer. The launch
therefore fails at `quarantineUnreadableWorkflowState` with `stale_local_state` on every
attempt when the kept draft is unreadable. With a readable draft, or settings rows only, the
quarantine writes nothing and the launch can succeed. After that, every autosave, timer,
settings, onboarding and catalog-state write fails with `stale_local_state`. No bytes are
lost. This was reproduced at `98ab1889` by the launch-chain test in
`test/alkion/recovery/legacy_profile_screen_test.dart` with `workflowState: true`: the relaunch
presents `AlkionPreflightApp` with `stale_local_state`. A completed restore does not have
this defect, because its selection transaction restamps all `local_state` rows to the new
generation ("local-state generation stamps are not work", `_reconcile`).

**Inert fields.** Catalog rows write `''`, `NULL` and `NULL` (`catalog_execution_repository.dart`),
which read as `''`, `null` and `2.5`, and no current screen edits the fields. Older builds did
edit them on catalog rows: the muscle chips until `06307dcb` (2026-11-09), the Start weight
stepper until `ed44ae05` (2026-11-24). Migration 8 keeps rows byte-exact, so a migrated profile
can hold, for example, `muscle_group='chest'` and `base_weight_kg='60.00'`. Today those values
show in the live sub-label and seed the History set editor. Their remaining readers:

- the non-catalog suggestion math in `session/active_session_controller.dart`;
- the set editor's empty-history seed;
- the live block sub-label, which prints the empty muscle in front of the prescription;
- the draft JSON;
- the exercise writer and the editor's dirty snapshot (`ui/editor_guard.dart`);
- three placeholder constructors;
- `exerciseUpsertOp`, which only tests use.

`watchPrTopSets` is a constant empty stream: the exercise editor's "Personal record" row
always shows "–".

**Fresh-start limit.** The wave 2 fix `8e702f15` sends catalog slots through
`_validateSetCounts`: 1 to 99 working sets and 0 to 99 warm-ups, named limit, nothing written.
The real-repository boundary test proves the refusals only for non-catalog slots.

## Decisions

- **D1 Kept-generation adoption.** At launch, after the store opens and before the quarantine,
  one write transaction restamps every `local_state` row whose `generation` is below the
  token's generation to the token's generation. It runs right after the store opens, before
  settings, units, identity and catalog state load. It runs if and only if:
  - `profile_state.write_state` is `writable`;
  - `restore_journal` holds an `abandoned` entry whose `from_generation` and `to_generation`
    both equal the current generation, which proves that a removed fence explains the advance.

  Only `generation` changes: `revision`, `status`, `payload_bytes` (value and SQLite type) and
  `updated_at` stay exact. The rule matches what a completed restore already does. Without
  that proof, rows of another generation stay untouched and the existing refusal stands. A
  clean launch runs one read and writes nothing. Side effects, the same as after a completed
  restore:
  - a later quarantine review of an adopted row records the adopted stamp, because its
    evidence copies every column;
  - Animus attachment and selection payloads stay bound to the old generation, so sends stay
    blocked as a different scope;
  - notification taps journaled at the old generation are still dropped.
- **D2 One mechanism, at open.** `_abandon` is not changed. Restamping inside its transaction
  would break the committed-decision bridge, which re-checks the covered digest (including
  `local_state`) against the intent's `covered_sha256` after a crash between COMMIT and
  marker. Adoption at open also repairs profiles that are already in the loop, whichever
  build abandoned the restore. Adoption cannot run while a restore is pending, because every
  opener refuses `restore_interrupted` until the marker exists.
- **D3 No new evidence row.** The `abandoned` journal entry is the proof, and the restamp is
  deterministic and idempotent. Stamps are not work, as for a completed restore. No review,
  journal row, migration or format change is added.
- **D4 Field deletion.** Delete `muscleGroup`, `baseWeightKg`, `plateStepKg` and their
  `DecimalEvidence` companions from `Exercise`, `ExerciseDraft` and `ExerciseSnapshot`.
  Also delete `exerciseUpsertOp` and `watchPrTopSets`. Consequences:
  - **Stored values are ignored.** A migrated row that holds an old muscle or start weight
    keeps its bytes, but no screen shows or uses them any longer. This is the one visible
    change for such profiles.
  - The exercise writer stops naming the three columns. Rows it creates leave all three
    `NULL`, which reads like a catalog row's `''`. Existing values stay byte-exact on edit.
    The only remaining creation path, `createExercise`, has test callers only.
  - The non-catalog suggestion math uses a fixed 2.5 kg step and a 20 kg seed. These are the
    values catalog rows yield today.
  - The set editor's empty-history seed becomes 0, as for a missing base weight today.
  - The live block sub-label shows the prescription alone.
  - The draft JSON stops writing the three `exercise*` keys. `_draftFields` keeps accepting
    them, so drafts saved by the wave 2 build still load.
  - The exercise editor drops the always-empty Personal record row and its two
    `exerciseEditorPr*` keys. Its Stats header, which held only that row, goes with it, along
    with the `exerciseEditorStats*` keys (recorded at T2 and confirmed by review).
  Export (`export/alkion_exports.dart`) and the Animus translation read the columns directly
  and are unaffected. The stale `muscle_group` comments in `data/muscles.dart` and
  `data/stats_repository.dart` are fixed too.
- **D5 Limit coverage only.** The catalog limit needs no code change. The real-repository
  boundary test gains catalog-slot refusals for every out-of-range count.

## Boundaries

- No schema migration and no backup or restore format change. Columns stay.
- Not here: data-layer writer refusals and the 13 skipped send tests (catalog workout send
  plan), `lib/animus/` and `lib/catalog/`.
- Synthetic profiles in disposable roots only.

## Acceptance

- **F1** A profile whose older-build restore was abandoned at launch after the fence, holding a
  readable draft with a running timer, opens on the next launch. The draft resumes, and the
  next autosave and a settings change commit. At `98ab1889` the autosave or settings write
  fails, and the test shows that.
- **F2** The same with a draft the launch classifies as unreadable: it is kept in reviews,
  its rows are retired, the kept-state notice shows, and the launch succeeds.
- **F3** Explicit *Keep current* after the fence, then relaunch: the same results as F1, also
  failing at `98ab1889`.
- **F9** The same abandonment with settings and onboarding rows but no draft: after relaunch,
  a settings change and the onboarding state commit.
- **F4** Adoption changes only the `generation` of the adopted rows. Every other `local_state`
  column and every other table is byte-identical before and after. A second launch writes
  nothing.
- **F5** Negative: `local_state` rows of an older generation without a matching `abandoned`
  entry, or in a fenced profile, are not adopted, and the launch still refuses with
  `stale_local_state` and the bytes unchanged.
- **F6** Negative: an `abandoned` entry for an earlier generation (the profile advanced again
  since) does not authorise adoption.
- **F7** Interruption: a fault inside the adoption transaction leaves every row unchanged.
  The next launch adopts.
- **F8** While a restore is pending, launching never adopts. After *Keep current*, the
  committed-decision retry bridge still validates (existing retry tests stay green).
- **E1** The three fields, their evidence companions, `exerciseUpsertOp` and
  `watchPrTopSets` no longer exist in `lib/`. A source guard keeps them out.
- **E2** Creating and editing a custom exercise writes no `muscle_group`, `base_weight_kg` or
  `plate_step_kg` value. Existing column values stay byte-exact after an edit.
- **E3** Fresh non-catalog suggestions and warm-up ramps equal those at `98ab1889` for an
  exercise row with the v8 values (`''`, `NULL`, `NULL`).
- **E4** A draft saved at `98ab1889`, with the three keys present, loads and resumes. New
  drafts omit the keys.
- **E5** The live block sub-label has no leading separator. The exercise editor has no
  Personal record row.
- **E6** A migrated catalog row that holds `muscle_group='chest'` and `base_weight_kg='60.00'`
  keeps its bytes after the app reads it and after an edit. The sub-label shows no muscle,
  the History set editor seeds 0, and fresh suggestions match E3.
- **L1** A catalog slot with 0, −1 or 100 working sets, or −1 or 100 warm-ups, is refused at
  start with the named limit. Nothing is written, and two reopens show the same inventory.
  This includes a run with a current catalog bundle where an earlier valid slot would need a
  selection upgrade: no upgrade is written. The generated-sets cap also refuses with catalog
  slots.
