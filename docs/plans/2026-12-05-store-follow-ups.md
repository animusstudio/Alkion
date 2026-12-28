# Store follow-ups

2026-12-05 · Full lane (recovery, local-state retention) · **Done** 2026-12-11 (PR #57). **Approved** by the owner on 2026-12-05, with all D4 behavior changes. Code-complete on 2026-12-05, local only.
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
- **T1** done: `d84a794a`, with tests `e1be66cb` and `0750ab39`, and the fix `9a905baa`.
  - Kept-generation adoption (`lib/data/local_state_adoption.dart`), called right after the
    store opens. `_abandon` is unchanged.
  - Without the call, F1, F3 and F9 failed with `stale_local_state` and F2 presented
    `AlkionPreflightApp`.
  - Review (Sonnet `xhigh`): **PASS**. Its 2 minor test findings (predicate bounds, teardown
    cleanup) are fixed, and the adoption bound was mutation-checked.
- **T2** done: `60ae6098`, `c988c23a` and `c79c81d6`, with the fix `e61eda3b`, in the second
  worktree, merged by `07e7d25c`.
  - Deviation: the editor's Stats header held only the PR row, so it and its two keys went
    too. Recorded in D4.
  - The suite lost 11 tests that covered only deleted code and gained 4.
  - Review (Sonnet `high`): **PASS**. Its 3 minor findings are fixed: the editor assertion,
    the pinned lb and add-set values, and the Stats keys in the guard.
- **T3** done: `3b262625` (L1 tests) and `873fe07c` (docs).
  - Every catalog refusal passed on its first run, so `8e702f15` already covered it and no
    `lib` change was needed.
  - Docs updated: `recovery.md` (kept-generation adoption), `app/AGENTS.md`,
    `legacy-retirement.md`, `storage.md`, and the moved Follow-ups.
- **Final change review** (Sonnet `xhigh`) of `98ab1889..873fe07c`: **PASS**. Its minor wording
  findings are fixed in `842cb448`.
  - It also predicted that the source guard would trip on stale ignored `app_localizations*.dart`.
    The first full run at `873fe07c` showed exactly that one failure (+4472 ~16 −1).
    `make -C app gen-l10n` resolved it; no commit was needed.

**Checks at `842cb448`:**
- `make -C app analyze` → No issues found
- `make -C app format` → 645 files, 0 changed
- `make -C app test TEST=--concurrency=2` → +4473 ~16, all passed (baseline at `98ab1889`:
  +4447 ~16)

**Next:**
1. Outgoing-range review and owner approval.
2. PR delivery and owner-run publication.
3. The device check (owner gate 3): replaced by the wave 3 complete APK check, PASS on
   2026-12-11 ([record](../alkion/acceptance.md#wave-3-complete-apk-device-check--2026-12-11)).
