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
- **D5 Stall tests** keep the 100 ms budget for the stall the work causes. Scheduler noise on a loaded machine is told apart from the work (for example by an idle control window of the same length on the same isolate); a regression to stalls of several hundred ms still fails. No rerun, no larger budget alone.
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

Proposed and approved on 2026-12-22 (first cut, D8). T1 next.
