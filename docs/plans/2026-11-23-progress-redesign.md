# Progress redesign

2026-11-23 · Standard lane · **Done**. Integrated as wave 1 after the owner device check on 2026-11-24 (A024). Approved by the owner on 2026-11-23 ("I confirm every decision"), with every recommended default.

Part of the [app cleanup roadmap](2026-11-23-app-cleanup-roadmap.md) (wave 1). `lib/`, `test/` and `tool/` paths are relative to `app/`. The profile is fresh and
catalog-only, so Progress can be rebuilt around catalog families, variants and muscle profiles.

## Outcome

Today Progress shows one exercise at a time. There is no overview, no muscle or period view, and the
picker is a flat list of personal exercise rows. Catalog exercises show a blank muscle subtitle (their
stored `muscle_group` is empty), the legacy-fallback footnote can appear on catalog series, e1RM is
rounded to whole kilograms so small gains vanish, and Bodyweight is a fake exercise inside the picker.

Progress becomes four sections behind one switcher:

- **Overview**: sessions and working sets per week, recent PRs.
- **Muscles**: weekly sets for a chosen body region over time, and a body heatmap for a chosen period.
- **Exercise**: pick family, then variant, then setup with the catalog picker; one trend line per
  variant/setup.
- **Bodyweight**: its own section, not an exercise.

No `_LiftView` legacy path remains; rows without catalog evidence are not shown.

## Decisions (recommended; the owner confirms before implementation)

- **D1. Muscle source is the v2 muscle profiles** (13 regions, per-set pins, recorded vs current), not
  the browse groups behind Today's weekly volume. Progress and Today may therefore disagree until Today
  moves to the same source ([muscle source alignment](2026-11-23-app-cleanup-roadmap.md#later), not
  yet written). Progress labels its source so the gap is explained.
- **D2. Region counts default to primary role**, with a toggle for "any role". No weighting.
- **D3. Periods 4, 12 and 26 weeks**; weeks start Monday, as in the existing week queries.
- **D4. No cross-variant strength merging.** One line per variant/setup. Any family normalization is a
  later owner decision.
- **D5. Non-load profiles** (duration, distance, reps-only) keep the "not tracked here yet" state in the
  MVP; their bests come in a later task.
- **D6. No new schema, index or stored aggregate.** If a bounded read proves slow on a large synthetic
  store, stop and re-plan (that would be the full lane).

Honest numbers (all views):

- Unknown is never zero: no data shows "-" or an explicit empty state.
- Warm-ups, deleted sets and sessions without a qualified calendar day are excluded.
- A region count is the number of distinct sets touching that region; counts across regions overlap and
  are never summed or called volume.
- Sets without a usable profile are reported as "not attributed to a muscle" with their count.
- Muscle coverage is partial (no variant is rated complete); every muscle view says so.
- Deltas are differences of the displayed rounded values; a PR needs an earlier best.
- e1RM keeps one decimal and the kg formatter's rules, so sub-kilogram progress shows.

Non-goals: balance panel, family best or cross-variant ratios, bodyweight overlays, editing
`stats_repository.dart`, `progress_repository.dart`, `body_workload*.dart` or `volume_bars.dart`
(owned by other plans; reused read-only).

## Acceptance

- **A1.** Opening Progress shows the section switcher with Overview first. Bodyweight is a section and
  is absent from every exercise picker.
- **A2.** Overview lists sessions and working sets per week for the last 12 weeks. A week with no
  sessions reads as no sessions, a week with unqualified dates is excluded with a visible count, and
  recent PRs are listed with the setup they belong to.
- **A3.** Muscles shows a 13-region chooser and a weekly sets chart for the chosen region over 4, 12 or
  26 weeks. Primary role is the default; the toggle includes secondary and stabilizer sets. Warm-ups
  never count. A line states that coverage is partial and gives the unattributed set count.
- **A4.** The heatmap colors the body for the chosen period using the same counts as A3 for that
  period, with a legend that says the bins are set counts, not activation. A period with no attributed
  sets shows an empty state, not a cold body.
- **A5.** Two regions that share sets each show their own count; no total across regions appears.
- **A6.** Exercise opens on the last trained setup (or an empty state when nothing is logged). The
  picker searches by family name, then variant, then setup, and marks entries that have data.
- **A7.** Exercise shows no blank subtitle and no legacy wording. The subtitle names the variant's
  primary regions or its equipment. Charts, Current, Best and 12-week change follow the existing
  unavailable-evidence rules (unavailable tops omitted, "-" in the log).
- **A8.** Each variant/setup has its own line; two variants of one family never share a line or a
  best. A non-load profile shows the not-tracked-yet state.
- **A9.** On a fresh profile with no sessions every section shows a plain empty state. Rows without
  catalog evidence never appear.
- **A10.** At 320 and 412 dp, and with the largest text scale, no section overflows.

## Tasks

Wave A has disjoint owned files and runs in parallel; wave B integrates.

- **T1 (data, MVP).** Read-only derivation layer. Owns `lib/data/progress_sets.dart`,
  `lib/data/progress_weeks.dart` and `test/data/progress_*_test.dart`.
  - One bounded read of working sets in a date range (profile, not warm-up, not deleted, qualified
    day), parsed into typed rows: date, exercise, family, variant, setup key, measurement profile.
  - Resolves muscles for the distinct selections via `resolveMuscles`, then buckets per week and per
    period by calling `calculateWorkoutWorkload` without editing it.
  - Also returns sessions/sets per week and the counters: unattributed, unknown-profile, partial.
  - Work class: standard code (Opus `high`).
  - Checks: `make -C app analyze`; focused data tests on a synthetic catalog fixture (overlapping
    regions, warm-ups, unknown profile, unqualified date, primary vs any role, week edges).
- **T2 (Overview, MVP).** Owns `lib/ui/progress_overview.dart`, `lib/widgets/week_columns.dart`,
  tests. Consumes T1's interface; PR list reuses the existing recent-PR stream read-only. Standard code
  (Opus `high`). Checks: analyze; widget tests for A2, A9, A10.
- **T3 (Muscles, MVP).** Owns `lib/ui/progress_muscles.dart`, `lib/ui/progress_heatmap.dart`,
  `lib/data/progress_period_bins.dart`, tests. Reuses `BodyFigure`, legend and region labels
  read-only; period bins are new and rescaled from the per-workout bins. The heatmap surface follows
  Today's `visible` handling for the WebView body. Standard code (Opus `high`). Checks: analyze;
  widget tests for A3, A4, A5 with the body surface stubbed.
- **T4 (Exercise and Bodyweight, MVP).** Owns `lib/ui/progress_exercise.dart`,
  `lib/ui/progress_exercise_picker.dart`, `lib/ui/progress_change.dart`, the Bodyweight
  placement in `lib/ui/bodyweight_view.dart`, and the tests of the old screen
  (`progress_*_test.dart`, `bodyweight_history_card_test.dart`). Replaces every old exercise-sheet call site in Progress with the new picker. Moves the reusable lift view out of the
  legacy-shared code, drops the legacy branch and footnote, fixes the subtitle, adds one-decimal e1RM
  with a local formatter. Work class: standard code (Opus `high`). Checks: analyze; updated target, change, layout
  and unavailable tests; new picker tests for A6 to A8.
- **T5 (integration, MVP, after T1 to T4).** Owns `lib/ui/progress_screen.dart` (becomes the
  switcher), `lib/shell/app_shell.dart` (the Progress entry), the `progress*` ARB keys in the four
  locales (regenerate with `make -C app get`, never merge generated files) and
  `docs/alkion/development.md` notes (rebased onto other plans' edits). Final step: delete
  `lib/ui/exercise_sheet.dart` and its test unless Legacy UI removal already did. Work class: standard code (Opus `high`). Checks: analyze;
  `make -C app test TEST='--concurrency=2 test/ui test/data'`; the full suite once.
- **T6 (later).** Per-variant multi-line comparison on one chart: owns `lib/widgets/line_chart.dart`
  extension (defaults unchanged) and `progress_family.dart`. Standard code.
- **T7 (later).** Bests for duration, distance and reps-only profiles with their own "best value"
  rules. Owns `progress_profile_bests.dart`; edits `progress_exercise.dart` after T4. Standard code.

## Owner device check

Host tests are not device qualification. On a physical phone: open Muscles, scroll and switch periods with the
body visible, return from another tab, rotate. The WebView body must draw once per visit, not stay
blank, and not add a third live surface in the tab stack. The owner accepts or rejects the heatmap
colors and legend wording.

## Task state

MVP (T1 to T5) implemented and reviewed on the plan branch; the full suite passes. T6 and T7
are later work.

| Task | State | Commit | Review |
| --- | --- | --- | --- |
| T1 data | Done | e285469a | PASS (minors M3/M4 closed in T5; M2 watch coalescing open) |
| T2 Overview | Done | 8ae2e166 | PASS (label and wording minors closed in T5) |
| T4 Exercise, Bodyweight | Done | f4ff0cc3 | PASS (switcher, label and history-query test minors closed in T5) |
| T3 Muscles, heatmap | Done | 4f509fde | PASS (accent, `visible` and source minors closed in T5) |
| T5 integration | Done | 44b0b6fe | PASS with minors |
| T5 review fixes (F1, F2, F5, F6) | Done | 9fc7d456 | Fix re-check PASS |

Deviations:
- Each section task added its own `progress<Section>*` ARB keys, and T5 added the switcher keys.
  The plan had assigned every `progress*` key to T5.
- T4 changed five tests outside its owned list because of the legacy path and picker removal.
- T3 draws the heatmap with `CharacterBody`, because `BodyFigure` colors by all-role,
  per-workout bins and cannot show A3's counts. The heatmap draws no region accent.
- `ui/exercise_sheet.dart` is kept. Its remaining callers (day editor, History) belong to
  Legacy UI removal, which deletes it.

Checks (`command → result`):
- Baseline e9345dd3:
  - `make -C app analyze` → 0 issues.
  - Full suite → 3909 passed, 3 skipped, 1 failed. The failure was a load error in a T4 file that was being edited during the run, so it is not an inherited failure.
- e285469a, `make -C app test TEST='test/data/progress_sets_test.dart test/data/progress_weeks_test.dart'` → 17 passed.
- 4f509fde (wave A):
  - `make -C app analyze` → 0 issues.
  - Progress data, UI, layout and l10n focused tests → 259 passed.
- 44b0b6fe:
  - `make -C app analyze` → 0 issues.
  - `make -C app format` → 0 changed of 627.
  - `make -C app test TEST='--concurrency=2 test/ui test/data'` → 1078 passed.
  - Full suite: stopped at the pause, so not run.
- 08215d09, `make -C app test TEST='--concurrency=2 test/ui test/data'` → 1078 passed.
- 9fc7d456:
  - `make -C app analyze` → 0 issues.
  - `make -C app format` → 0 changed of 628.
  - Focused switcher, shared stream and shell layout tests → 41 passed.
  - `make -C app test TEST='--concurrency=2 test/ui test/data'` → 1088 passed.
  - Full suite `make -C app test TEST=--concurrency=2` → 4139 passed, 3 skipped, 0 failed.

T5 review minors:
- Fixed in 9fc7d456:
  - **F1:** showing Overview or Muscles after an unavailable or ended shared stream re-creates it.
  - **F2:** sections are built only once Progress is shown, and the window is rebuilt when the week has changed.
  - **F5:** the shared stream has direct tests.
  - **F6:** a screen test shows the attributed body is unmounted while hidden.
- Follow-ups:
  - F3: added-setup label flicker.
  - F4: deleting a setup renumbers later ones.
  - F7: de/es/it empty titles keep "workouts".
  - PR-to-setup matching needs set ids in the recent-PR read.
  - Picker lists only owned setups.
  - Week bars are narrow at 26 weeks.
  - The week check runs only when Progress becomes visible, not on app resume.
  - A failed section retries only on a segment tap or tab return.
  - Overview and Muscles choices reset when the stream reconnects.
  - T1 M2: watch re-reads are not coalesced.

Owner device check: 2026-11-24, on a private release-mode Dev APK of the combined branch: **accepted** ("Accepted"). It covered the Muscles body, the heatmap colours and legend, the switcher and the Italian labels.

## Next

Integrated 2026-11-24 with Progress redesign and Legacy UI removal on `integ/wave1-20261124`, delivered as one wave 1 PR. Integration fixes `03af4a1d`, `9878e079`, `012812e1` (old exercise sheet and eight unused keys removed), review PASS-WITH-FINDINGS with all four minors fixed. Full suite at `9878e079` → 4060 passed, 3 skipped, 0 failed.

Later work: T6, T7 and the follow-ups above.
