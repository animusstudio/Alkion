# Store follow-ups

2026-12-05 · Full lane (recovery, local-state retention) · **Approved** by the owner on 2026-12-05, with all D4 behavior changes.
Spec: [store follow-ups](../specs/2026-12-05-store-follow-ups.md).
Parent: [app cleanup roadmap](2026-11-23-app-cleanup-roadmap.md) (wave 3). Branch
`fix/store-followups-20261205` from `98ab1889`.

## Tasks

Test paths are under `app/test`. T1 and T2 own disjoint files and may run in parallel. T3 runs last.

| Task | Owns | Work class | Acceptance |
| --- | --- | --- | --- |
| **T1 Kept-generation adoption.** Add the D1 adoption as one function next to the quarantine and call it from `AlkionRuntime.open` in `main.dart` right after the store opens, before the settings, units, identity and catalog loads. Real SQLite tests in disposable roots: older-build abandonment at `restore-fenced` with a readable draft and timer, with an unreadable draft (`_pendingOlderRestore(..., workflowState: true)`), and with settings and onboarding rows only; explicit *Keep current* after the fence; F1 and F3 shown failing at the baseline; the negative and interruption cases; a column-exact before/after inventory. Remove the "reported separately" note in the launch-chain test and add the workflow-state variant. | new `lib/data/local_state_adoption.dart`, `lib/main.dart` (one call), new `test/data/local_state_adoption_test.dart`, `test/alkion/recovery/legacy_profile_screen_test.dart`, new test files under `test/alkion/recovery/` as needed | Full lane: Opus `xhigh`, review Sonnet `xhigh` | F1–F8 |
| **T2 Delete the inert fields.** D4 in full: models, writer, snapshot, controller math with fixed constants, set editor seed, sub-label, draft JSON (write none, still accept), placeholder constructors, `exerciseUpsertOp` and its tests, `watchPrTopSets` and the editor PR row with its two keys in all four ARB files (then `cd app && fvm flutter gen-l10n`). Fix the stale comments: `shell/session_launcher.dart:273-274` points at `replaceSession`, which no longer exists, and `session/exercise_block.dart:522-523` says it mirrors the deleted `topSetIndex`. Reword each to the current behavior, or remove it, together with the stale `muscle_group` comments in `data/muscles.dart` and `data/stats_repository.dart`. Add the E6 migrated-row test. Extend the existing source guard with the deleted names. Migrate test fixtures that pass the fields. | `lib/data/models.dart`, `lib/data/exercise_repository.dart`, `lib/session/active_session_controller.dart`, `lib/session/exercise_block.dart`, `lib/session/resume.dart`, `lib/shell/session_launcher.dart`, `lib/ui/{exercise_editor,day_editor,editor_guard,set_editor_sheet}.dart`, `lib/data/muscles.dart`, `lib/data/stats_repository.dart` (comments only), `lib/l10n/app_*.arb` and generated files, matching tests, including `test/data/workflow_state_quarantine_test.dart`, the source guard `test/data/legacy_store_source_test.dart` and the `test/animus` fixtures that pass the fields | Standard code: Opus `high`, review Sonnet `high` | E1–E6 |
| **T3 Limit coverage and docs.** Add the L1 catalog-slot refusal rows to the real-repository boundary loop in `test/alkion/workflows/fresh_start_limits_test.dart`, including the selection-upgrade run and the generated-sets cap, then fix only if one fails. Docs: `docs/alkion/recovery.md` (Keep current and adoption), `docs/alkion/acceptance.md` (new dated section with results), and, in the store removal plan's Follow-ups, only the items this plan covers marked as moved here. The smaller items stay listed. | that test, those docs | Docs or mechanical: Sonnet `medium` or the coordinator, review Sonnet `low` | L1, all |

## Real-SQLite tests

- The relaunch after an older-build abandonment at `restore-fenced`, with workflow state, opens
  the runtime. The draft resumes, or is kept with the notice when it is unreadable.
- Explicit Keep current after the fence, then a relaunch, autosave and a settings write.
- Byte comparison of `local_state` (`typeof(payload_bytes)` included) and of the other covered
  tables, before and after. A second launch leaves the inventory unchanged.
- Negatives: no `abandoned` entry; an entry at an older generation; a fenced profile. Each
  still refuses with `stale_local_state`, bytes unchanged.
- A fault injected inside the adoption transaction, then a clean relaunch.
- A pending restore: the opener refuses before adoption, and the retry bridge tests stay green.

## Checks

- Focused: `make -C app test TEST='--concurrency=2 test/data test/alkion/recovery test/alkion/store test/alkion/workflows test/session test/ui'`.
- Integrated, from the worktree root: `make -C app analyze`, `make -C app format`,
  `make -C app test TEST=--concurrency=2`. Baseline at `98ab1889`: to record before T1.
- One design review of the spec (Opus `high`) before implementation, one review per task, and
  one final change review (Sonnet `xhigh`).

## Owner gates

1. Approve this plan and spec, including the D4 behavior changes:
   - the PR row and its keys go;
   - the live sub-label loses its stray separator;
   - old muscle and start-weight values stored on migrated catalog rows are kept but no
     longer shown or used.
2. Delivery follows the hub flow. Local commits only in this session: no push or PR.
3. Device check later through [android-smoke](../alkion/android-smoke.md), with a synthetic
   profile, an abandoned restore and a draft.

## Task state

- 2026-12-05: plan and spec written. Root cause reproduced at `98ab1889`: the launch-chain test
  with workflow state presents `AlkionPreflightApp` with `stale_local_state`. A scratch copy was
  run and then removed.
- Design review (Opus `high`) at `f3bc4263`: **FAIL**, with 2 blocking findings: the D4 claim
  that all v8 rows hold canonical values, and T1 and T2 sharing a test file. There were also
  6 minor findings: failure wording, call placement, side effects, L1 cases, D4 wording and
  the T3 doc scope. All were addressed in this revision, and D1, D2 and L1 were confirmed.
- Re-check of the revision (Sonnet `medium`) at `98d5349d`: **PASS**. Its one minor finding is fixed: T2 now lists E6.
- T1 pending. T2 pending. T3 pending.

**Next:** T1 and T2 in parallel (T2 in its own worktree, merged back), then T3.
