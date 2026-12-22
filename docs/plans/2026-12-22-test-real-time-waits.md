# Tests wait on what they check, not on the clock

2026-12-22 · Standard lane · **Approved by the owner on 2026-12-22, as the first cut of D8.** Branch `chore/test-real-time-waits-20261222` from main `1233df9f`. `test/` and `lib/` paths are relative to `app/`.
Parent: the CI layout and rerun added on 2026-12-22 (`d005fa58`, `38cc3f37`, `d91aefd0`).

## Outcome and the observed problem

Screen tests over the real disposable store wait a fixed number of real-time ticks (`settleReal(tester, ticks: N)`: 30 ms of real time and 50 ms of fake time per tick) and then expect a result or tap a control. On a slow or shared machine the store's work, or the reveal that gates input, is not done when the ticks run out, so a different test fails on each run.

- CI, 2026-12-15 to 2026-12-22: five red runs and two green runs that needed a rerun. Failing files: `test/alkion/domains/history_sets_retry_test.dart` (2), `test/catalog_ui/catalog_normal_app_journey_test.dart` (2), `test/alkion/recovery/off_ui_isolate_test.dart` (2), `test/ui/history_open_workout_test.dart` (1), `test/ui/history_new_exercise_test.dart` (1).
- Locally at `1233df9f`, one file alone under a CPU quota (`systemd-run --user --scope -p CPUQuota=50% make -C app test TEST=<file>`): `history_new_exercise_test.dart` failed 3 of 4 runs (a lost tap, then a fixed wait), while `history_sets_retry_test.dart` (4 of 4 at 50 %, 3 of 3 at 25 %) and `catalog_normal_app_journey_test.dart` (3 of 3 at 50 %) passed. A quota slows every thread alike; CI's three bundles side by side load the machine unevenly.
- Two causes. **Fixed wait, then a check:** the check runs before the store work lands. **Found, then tapped:** a revealed screen builds its content before it accepts input (`GlyphReveal` keeps it under `IgnorePointer` until its front starts), so a tap right after the content is found is lost silently, and no later wait recovers.

After this plan those tests wait for the condition they check, with a wall-clock deadline that fails with a reason. A slow machine makes them slower, not red. Then the CI rerun goes.

## Inventory at `1233df9f`

| Pattern | Size | Risk |
| --- | --- | --- |
| P1 `settleReal(N)`, then a positive `expect` | 210 sites, about 70 files (more inside 83 file-local wrappers such as `save`, `closeEditor`, `tap`) | seen failing |
| P2 a settle, then a tap | after `settleReal` 66 sites in 28 files; right after `settleUntilFound`/`settleUntil` 29 in 13 | seen failing (`history_open_workout`, `history_new_exercise`) |
| P3 `settleReal(N)`, then `findsNothing` for something that should have left (an editor closing after Save) | part of 129 sites | seen failing (`history_sets_retry`) |
| P4 wall-clock stall budget (`lessThan(100 ms)`) in `off_ui_isolate`, `open_off_ui_isolate`, `muscle_resolve_off_isolate`, `progress_period_responsive` | about 15 assertions, 4 files | seen failing (`off_ui_isolate`); the others the same pattern |
| P5 polls capped by a count, not a time: `settleUntilFound` (150 ticks), `settleUntil` (120), `scrollIntoView` (25 rounds), 39 file-local loops | 162 + 100 calls | low |
| P6 plain Dart: a fixed `Future.delayed`, then a positive `expect` | 8 sites, 5 files under `test/sync`, `test/session`, `test/util` | same pattern |
| P7 harmless: `Duration.zero` yields, fixed waits before a check that something did not happen, limits of 10 s or more, `pumpAndSettle` (fake time only) | | none |

Most P1 sites (103 of the 113 files that call `settleReal`) mount through `ScreenHarness`, whose store goes through `RealZoneDatabase`.

## Decisions

- **D1 Condition, not clock.** A positive check or an interaction waits for what it needs, through one helper file, `test/support/pump_until.dart`, which already holds `pumpUntilFound` with a deadline:
  - `pumpUntil(tester, condition, {reason, timeout})`, the core: short real-time steps and a frame each, until `condition()` holds or the wall-clock deadline (20 s) passes, then fails with `reason`;
  - `pumpUntilFound` (kept), `pumpUntilGone(tester, finder)`, and `tapWhenReady(tester, finder)`, which waits for `finder.hitTestable()` before tapping;
  - `waitUntil(condition, {reason, timeout})` for plain Dart tests.
- **D2 Store-aware ticks.** `RealZoneDatabase` counts its calls in flight; in each `settleReal` tick, the real-time step lasts until that count is zero (within the deadline), and the fake-time step stays 50 ms. Timer-driven behaviour sees the same fake time as today; only the real wait grows on a slow machine. This covers P1 and P3 in the harness files without editing them. T1 measures it; T2 converts what it does not cover.
- **D3** `settleUntilFound`, `settleUntil` and `scrollIntoView` keep their contracts with a wall-clock deadline in place of a count (P5). The `38cc3f37` site becomes a `tapWhenReady`.
- **D4** `settleReal` stays for proofs that something does not happen and for letting fake-time motion run after a condition holds. A changed file has no fixed wait directly before a positive check or a tap.
- **D5 Stall tests** (T3 measured the control window and replaced it: see Task state) keep the 100 ms budget for the stall the work causes. Scheduler noise on a loaded machine is told apart from the work (for example by an idle control window of the same length on the same isolate); a regression to stalls of several hundred ms still fails. No rerun, no larger budget alone.
- **D6 Keep the four-job layout of `d005fa58`.** Four jobs of three bundles side by side end in about 6.5 to 7 minutes, as the three jobs of four did, and leave each job a spare core. T4 rewords its comment.
- **D7 The rerun goes last.** T4 removes the rerun step of `d91aefd0` only after 10 consecutive green CI runs (main and pull requests) whose test logs show no failed attempt of any test. At the failure rate seen (7 of about 16 runs), 10 clean runs by chance are unlikely (under 1 %).

- **D8 First cut (owner, 2026-12-22).** This plan converts the shared helpers and only the files seen failing, then lets CI say whether more is needed. T2 takes the five files seen failing and the shared tap helpers; T3 takes `off_ui_isolate_test.dart`. The other P1 to P3 and P6 sites and the other three stall files stay as they are. During the runs of D7, a file that shows a failed attempt is converted then, in the same way, and the count of clean runs starts again.

## Non-goals

No app code change. No change to the bundle count, the isolation list or the timeouts of the test jobs. No conversion of P7 sites, no `fake_async` rewrite of store tests, no new retry.

## Acceptance

1. The **stress load** is fixed in T1 before any change: a file under a 50 % CPU quota, alone or with copies side by side in the same scope, as needed to make the four screen files seen failing (`history_sets_retry`, `catalog_normal_app_journey`, `history_open_workout` before `38cc3f37`, `history_new_exercise`) fail at least once in 10 runs at `1233df9f`. After the change each passes 10 of 10 under it.
2. Every other file a task changes passes 5 of 5 runs under the stress load. The unconstrained run time of `make -C app test TEST='test/ui test/alkion/domains'` is not more than 10 % above today (store-aware ticks touch every harness file).
3. In the five files seen failing no positive check and no tap follows a fixed real-time wait directly; every wait on a condition fails at its deadline with a reason that names what it waited for.
4. `off_ui_isolate_test.dart` passes 10 of 10 under the stress load, and still fails when the work blocks its isolate for 300 ms (shown once with a temporary change, not committed).
5. `make -C app analyze`, `make -C app format` and the full `make -C app test` pass once at the end.
6. CI has no rerun step and no `dart_test.yaml` sets `retry`; the median wall time of the 10 runs of D7 is not above 7.5 minutes (about 7 today).

## Tasks

| Task | Model | Owns | Acceptance | Focused check |
| --- | --- | --- | --- | --- |
| T1 Shared waits and store-aware ticks | Opus | `test/support/pump_until.dart`, the tester helpers and `RealZoneDatabase` in `test/alkion/domains/local_screen_harness.dart`, `test/support/screen_harness.dart` if needed, the `38cc3f37` site | 1 (for the store-bound files), 2, 3 | `make -C app test TEST='test/support test/alkion/domains'`; the stress load of A1 fixed and recorded here, then the four files of A1 before and after |
| T2 The files seen failing | Sonnet | the five files seen failing (their taps, and the checks the ticks of T1 do not cover), and the shared tap helpers of the harness if taps go through one | 1, 2, 3 | each changed file 5 of 5 under the stress load |
| T3 Stall budget | Opus | `test/alkion/recovery/off_ui_isolate_test.dart`, and a shared probe under `test/support/` if the other three stall files can take it without their own edits | 4 | the file 10 of 10 under the stress load, and the 300 ms check |
| T4 CI, rules and record | Sonnet | `.github/workflows/app-ci.yml`, the screen-test rule in `app/AGENTS.md` (`pumpUntil*` and `tapWhenReady`, not fixed ticks, before a check or a tap), this plan, its line in `docs/alkion/development.md` | 5, 6 | the full suite once; the CI runs of D7 |

T1 first; T2 and T3 then run side by side (disjoint files). T4 lands the rule and the record with T1 to T3, and removes the rerun in a later commit after the runs of D7. One review of the T1 helpers (Opus); T2 and T3 by the focused checks and one diff read.

## Size

T1: 2 to 3 files, about 150 lines. T2: 5 files and the tap helpers. T3: 1 file. T4: 3 files. About a third of the full conversion, then the calendar time of 10 CI runs.

## Task state

Proposed and approved on 2026-12-22 (first cut, D8). T1, T2 and T3 done on 2026-12-22, and T4's rule and record; the rerun step stays until the runs of D7.

**Stress load (A1), fixed before any change.** Two copies of the file side by side in one scope, under a 50 % CPU quota of one core:

```sh
cp app/test/<dir>/<name>_test.dart app/test/<dir>/zz_stress_1_<name>_test.dart
cp app/test/<dir>/<name>_test.dart app/test/<dir>/zz_stress_2_<name>_test.dart
systemd-run --user --scope -p CPUQuota=50% make -C app test \
  TEST='test/<dir>/zz_stress_1_<name>_test.dart test/<dir>/zz_stress_2_<name>_test.dart'
```

The copies are untracked and removed afterwards. One run counts as failed when either copy fails. Three copies failed every run of all four files (`history_sets_retry` 3 of 3, `catalog_normal_app_journey` 3 of 3, `history_new_exercise` 10 of 10, `history_open_workout` before `38cc3f37` 6 of 6), so two copies, the lighter load that still fails each file, is the fixed load.

**A1 before and after** (runs with a failure, under the load above):

| File | Before, at `d797fdeb` | After T1 |
| --- | --- | --- |
| `test/alkion/domains/history_sets_retry_test.dart` | 2 of 10 failed | 10 of 10 passed |
| `test/catalog_ui/catalog_normal_app_journey_test.dart` | 6 of 10 failed | 8 of 10 passed: 2 failed, both at line 129 (`controller.draft.blocks.single` finds no block after the picker tap) |
| `test/ui/history_new_exercise_test.dart` | 10 of 10 failed | 10 of 10 passed |
| `test/ui/history_open_workout_test.dart`, `38cc3f37` reverted locally | 5 of 5 failed (stopped at 5) | 5 of 5 passed |
| `test/ui/history_open_workout_test.dart`, its site now `tapWhenReady` | | 10 of 10 passed |

`test/support/pump_until_test.dart` (new) passed 5 of 5 under the load.

**What store-aware ticks (D2) covered.** `StoreCalls` in `test/support/pump_until.dart` counts every call through both `RealZoneDatabase` adapters (`apply`, `get`, `getAll`, `getOptional`, `readTransaction`, `writeTransaction`) until its future completes, with a value or an error, and a watch until its first rows, error or end. The count is kept from the real zone, so it drops while the tick waits in real time. Nested adapters (a test's wrapper around `FixtureDatabase`) count each layer; calls from setup or from an earlier test count the same way. `settleReal`, `settleUntilFound`, `settleUntil`, `scrollIntoView` and `pumpUntil` all tick through `settleTick`: at least 30 ms of real time and until no counted call is in flight, then 50 ms of fake time. On their own the ticks made `history_sets_retry`, `history_new_exercise` and `history_open_workout` with `38cc3f37` reverted pass every run, with no edit to those files. For the two lost taps this is most likely because the reveal is chosen in fake time: a load that ends within `Motion.grace` (100 ms, two ticks) shows no cover, so the row takes a tap at once. When a store hop took longer than a tick, the load ran past the grace and the row was still covered when the test tapped it. Now each hop lands within its tick, so the load's fake-time length is the same on any machine. This explanation fits `GlyphReveal`'s grace timer; it was not traced test by test.

D2 does not see: a watch's later emissions after a write (the store re-runs the query by itself; the adapter cannot see it start), work that does not go through `RealZoneDatabase` (a test's own runtime store, the catalog runtime it opens, files, isolates), and fake-time gates such as a reveal that does cover a row. `catalog_normal_app_journey` mounts `AlkionApp` over its own runtime, and its remaining failure is in that part; the cause is not diagnosed.

**One change from D2 as written.** D2 bounds the wait by the 20 s deadline. T1 bounds it per call instead: ticks stop waiting for a call 2 s after it started (`StoreCalls.patience`), and later ticks no longer wait for it. With a 20 s bound, every test that holds the store on purpose (a delayed save, a gated apply, a watch held back by a fault) would wait the whole deadline once per held call: an instrumented run of `test/support` and `test/alkion/domains` hit 7 such waits. In two stress runs of each of the four files, no call that landed took longer than 0.5 s. A held or stuck call never hangs a tick. A wait that then times out (`pumpUntil`, `settleUntilFound`, `settleUntil`, `scrollIntoView`) names the held calls in its failure. In a bundle, calls an earlier file left held can show up in that list too.

**A2 time** (unconstrained `make -C app test TEST='test/ui test/alkion/domains'`, 1300 tests, time from the test reporter, other work running on the machine): before 1:30 and 1:33, after 1:33, 1:32 and 1:31. That is within run-to-run noise and under the 10 % limit.

**Checks:** `make -C app analyze` clean; `make -C app format` clean; `make -C app test TEST='test/support test/alkion/domains'` 187 passed.

**T2 done on 2026-12-22.** Under the stress load of A1 (two copies, 50 % quota), 10 of 10 runs passed for each of `catalog_normal_app_journey_test.dart`, `history_sets_retry_test.dart`, `history_new_exercise_test.dart` and `history_open_workout_test.dart`, while other stress runs shared the machine. In these four files every tap is a `tapWhenReady` (the journey's local `tap` helper waits for the target to take a tap) and every check that follows a tap waits for the state the tap leads to: a found or gone finder, the draft, the stepper value, or the owed-editors list. `openTab` (both harness copies) taps through `tapWhenReady` and waits for the tab bar to select the tab; `dismissDialog` taps OK through `tapWhenReady` and waits for the barrier to leave with a deadline. Both keep their trailing settle ticks (10 and 3), because what a tab or dialog leaves behind is the caller's to wait for, and 44 callers observe it. Left as fixed waits, on purpose (D4): the 5 ticks after the quick double tap in `history_sets_retry_test.dart`, which proves that no second editor and no picker appears (its two quick taps stay raw, after a wait for both targets to take a tap). `make -C app test TEST='test/support test/alkion/domains test/ui test/catalog_ui'` passed once unconstrained (1742 passed, 2 skipped).

**T3 done on 2026-12-22.** The rule: a gap between the probe's 5 ms ticks counts by the run time the UI isolate's thread used in it (Linux `/proc/thread-self/schedstat`), not by its wall-clock length, and the 100 ms budget stays. Machine noise keeps the thread off the processor while work on the isolate keeps it running, so 300 ms of work counts 300 ms however busy the machine is. The probe is shared in `test/support/stall_probe.dart` (`StallProbe`, `measureStall`, `holdIsolate`). Where run time cannot be read, the wall-clock gap counts, and on Linux the negative control fails if that fallback is used.
- Numbers, per work window (create, verify, fresh restore, replace, complete, abandon). Under the stress load, 10 runs of two copies (120 windows): longest wall-clock gap 79 to 199 ms (33 windows at 100 ms or more), run time in one gap at most 28 ms. Unconstrained, 5 runs (30 windows): wall-clock 5 to 41 ms, run time at most 39 ms. Before T3 the file failed 9 of 10 runs under the stress load, with gaps of 100 to 292 ms clustered near 100, 200 and 290 ms (whole periods of the CPU quota).
- Rejected after measuring. An idle control window of the same length after the work: its longest gap was 5 to 89 ms under the stress load while the work's reached 199 (and 290 before T3); a control window with the same length of busy work on another isolate saw 52 to 90 ms. The long gaps are sporadic, and no window measured at another time predicts them. A witness isolate ticking alongside, subtracting the time it was paused too: it covered only part of each pause (up to 95 ms left of 100 ms gaps, against 190 to 260 ms for a 300 ms block), too close to the budget. The gap less the run-queue wait (schedstat's second field): time held by the CPU quota does not count as run-queue wait here, so nothing changed.
- Regression proof, in untracked copies, not committed. 300 ms of work (`holdIsolate`) after the awaited call in each window: all 5 stall tests failed in 3 of 3 runs unconstrained (held 297 to 302 ms) and in 3 of 3 runs under the stress load (held 300 to 302 ms; wall-clock gaps 1.2 to 1.7 s). A busy loop of 300 ms wall-clock time instead fails 3 of 3 runs unconstrained (held about 300 ms) but passes 3 of 3 under the stress load: in those 300 ms the quota let the thread run only 55 to 84 ms.
- Known limits: a stall in which the isolate sleeps (synchronous I/O, a lock) does not count, nor a garbage collection that other threads do while this isolate waits.
- After T3: 10 of 10 runs under the stress load, twice (the second on the committed file). `make -C app analyze` and `make -C app format` clean; `make -C app test TEST='test/alkion/recovery'` 288 passed.
- `open_off_ui_isolate`, `muscle_resolve_off_isolate` and `progress_period_responsive` could take the probe as it is (the same 5 ms timer; `measureStall` returns the work's result, `Stall.window` its length), each with its own edit: judge `held`, and block by `holdIsolate` in its negative control. Not changed (D8).

**For T2 (as handed over from T1).** The ticks left these sites to convert:
- `catalog_normal_app_journey_test.dart`: the local `tap` helper (a fixed `settleReal(ticks: 10)` after each tap) and the `controller.draft.blocks.single` check at line 129. Earlier failures at lines 142 and 194 (the typed `65.000000000000000001` and the editor still open after Save) did not come back in the 10 runs after T1, but they follow the same pattern.
- `history_new_exercise_test.dart`: the taps at lines 35, 39, 57, 99 and 192, each after a fixed wait or right after the target is found. Before T1 the first failure was at line 35 or 99.
- `history_sets_retry_test.dart`: the taps after `settleReal` (lines 186 to 636) and the checks after `tap(find.text('Save'))`. Before T1, failures came from the checks at lines 372, 455, 468, 541, 646, 766, 770, 840 and 905.
- `history_open_workout_test.dart`: `scrollIntoView` and the checks after it (line 442).
- The tester helpers `openTab` and `dismissDialog` still tap and then wait a fixed number of ticks.

**Review of T1 (independent, 2026-12-22): passed with findings, all closed.** A tracked call's future lost its error for a caller that does not await it, so a failed store call nobody listens to no longer failed its test: `track` now returns `whenComplete`, which keeps the error (`9c4a7c7c`; one helper test had relied on the lost error and now listens at once). The deadlines of D3 gave a slow machine fewer rounds and ticks than the old counts: `settleUntilFound` (150), `settleUntil` (120) and `scrollIntoView` (25 rounds) keep the old count as a floor under the deadline, and a `tapWhenReady` that times out says whether the finder matched (`e99ae468`). Not changed: the list of held calls in a failure message can name calls left by an earlier file of the same bundle (message only; a held call costs a later tick at most its remaining patience once), and a store call slower than the 2 s patience falls back to the old behaviour.

**One more file, by D8.** `test/alkion/domains/prepared_ui_retry_test.dart` failed once in an unconstrained run on a loaded machine. Under the stress load it failed 2 of 10 runs at `d797fdeb` and 4 of 10 at `e99ae468`, each time at the same check: the test reads the stored row until it holds the new value and then checks the screen at once, before the watch has re-emitted. Ten runs do not show whether store-aware ticks made it more frequent. The check now waits for the row to show the value (`43253fe1`): 10 of 10 under the stress load. Other files may hold the same pattern (the stored row first, then the screen at once); D8 leaves them until a run shows one.

**A4 as met.** The proof of A4 is the 300 ms of work, which fails in every run. A 300 ms wall-clock spin under the quota does about 70 ms of work and passes; a stall in which the isolate only waits is not counted. The owner decides whether that limit stands.

**A5 at `43253fe1`:** `make -C app analyze` clean, `make -C app format` clean, `make -C app test` 5951 passed, 3 skipped, 0 failed (7:24, unconstrained, one run). A6 waits for the runs of D7.

**After merging main (`2f97afdd`) in, at `7d5933e3`:** `make -C app analyze` clean, `make -C app format` clean, `make -C app test` 5984 passed, 4 skipped, 0 failed (7:45, one run). The range review passed with no blocking finding.
