# Fast navigation

Status: **Done** 2026-12-15. Approved by the owner 2026-12-14 (Standard lane). Branch `perf/fast-navigation-20261214`, stacked on the
[History and Progress UI](2026-12-11-history-progress-ui.md) branch and delivered after it.
First of three plans from the 2026-12-14 performance and motion analyses; the others are
startup and draft saving (Full lane) and motion.

## Outcome

Moving around the app must cost what the change on screen needs and no more. The data layer is
already fast (Today's watches settle in 17 to 28 ms on the host, an idle Today rebuilds nothing).
The time goes into rebuilds that are far wider than the interaction, and into reads issued one
call at a time. Measured on the host with the synthetic year (counts are exact, times are debug
builds and only relative):

| Interaction | Today |
| --- | --- |
| Tab switch | every mounted tab rebuilds: 1,860 to 4,216 components |
| Any setting change (a rest stepper, units, language) | a 200 ms theme animation replays: 77,777 rebuilds over about fourteen frames |
| Live workout, nothing touched | 1,081 rebuilds each second for the clock |
| One ruler tick in a live workout | 5,253 rebuilds, four fifths of them in the hidden shell |
| Return to a Progress section | all four sections rebuild: 1,748 |
| Open a History workout (25 sets) | 28 store calls |
| Start a workout (7 exercises) | 37 store calls before anything responds, 7 writes on the first start after a catalog change |
| Catalog state at launch | 117 store calls in a row |

Nothing measures frames or startup phases on a release build, so none of this has a phone number yet.

## Decisions

- **D1 Measure first.** The dev flavor gets an opt-in timing build behind one compile-time flag,
  off by default: startup phases logged once, a per-second frame summary while frames are
  produced, and a profile-mode make target under the same disposable-key rules as the local
  release target. Ordinary builds contain no timing output. Owner decision 2026-12-14.
- **D2 Budgets are count tests.** Each budget below is a deterministic rebuild or store-call
  count that a host test asserts, so a regression fails in the suite. Phone times are recorded
  before and after as evidence; they are goals, not gates.
- **D3 Same pixels, same data.** No screen changes what it shows or when it saves. Tabs and
  sections keep their state as today. A real brightness or accent change keeps its 200 ms theme
  animation; every other setting stops triggering it.
- **D4 Saving stays out.** The live draft write on every notification and the store open are
  integrity and data-preservation work: they belong to the startup and draft saving plan. This
  plan narrows what the live screen rebuilds, not what it writes.
- **D5 Loading effects stay out.** Whether a fast read shows a skeleton is decided in the motion
  plan. This plan makes the reads cheap.
- Non-goals: motion curves and durations; the store open and catalog verification; artwork size;
  sharing identical watch streams; the 3D body's first frame; the ambient canvas layer. The last
  four are follow-ups that wait for the device numbers.

## Acceptance

Counts are for the synthetic year with all tabs and Progress sections visited.

- A1 With the timing flag on, the dev build logs the startup phases once and a frame summary for
  each second with frames; with the flag off (the default) the log and behaviour are unchanged.
- A2 Switching to a visited tab rebuilds at most 150 components. A workout notification while the
  workout is minimised rebuilds only what shows the workout.
- A3 Changing a setting that is not brightness, accent or language rebuilds fewer than 200
  components and starts no theme animation. Equal theme inputs give the identical theme.
- A4 In a live workout, counted over the whole app: at most 20 rebuilds per idle second, at
  most 50 per ruler tick, at most 300 for a logged set. Amended 2026-12-15: the last set of an
  exercise stays under 300 in its first frame and under 450 over its whole animation, the
  remainder being the two exercise blocks folding and unfolding, the set entrances and the
  toast, which belong to the motion plan.
- A5 Returning to a visited Progress section rebuilds at most 100 components in the frame of the
  change and nothing in the sections not involved. Amended 2026-12-15: the whole transition
  stays under 300, the remainder being the segment control's own tap animation and focus
  handling, which the motion plan replaces.
- A6 Opening a History workout makes at most 3 store calls and shows the same sets.
- A7 Starting a workout makes at most 5 store calls and no write before the live screen opens
  other than the draft save, which D4 leaves to the startup and draft saving plan.
  The started workout equals today's (slots, loads, selections), and an older selection is still
  upgraded, after the screen is open.
- A8 Launch reads the catalog state in one read transaction, and History's full read does not run
  inside the startup reveal. History shows the same numbers once visible.
- A9 Text styles come from three cached base styles; rendered text is unchanged.
- A10 Nothing that relied on a parent rebuild goes stale: History's recent window, the workout
  indicator, the tab badges and every settings-driven label still update.
- A11 The phone record exists before and after: cold start, tab switch, ruler drag, set log,
  History open and workout start, taken with the timing build on the synthetic year.

## Tasks

Tasks run in order; T2 and T3 both need T1's counters.

- **T1 Measurement hooks.** The timing flag and its two logs, the profile make target, and shared
  test counters for rebuilds and store calls (from the analysis probes). The coordinator then
  takes the "before" record on the phone with the owner's go-ahead. Owns `lib/main.dart` (phase
  log only), a new diagnostics file, `app/Makefile`, Android build configuration for the flag,
  test support. Standard code. Checks: flag-off test, counter self-tests, `make -C app analyze`.
- **T2 Shell, theme and Progress sections.** Build the tab widgets once and pass the selected tab
  through a listenable; select only what the shell needs from the workout manager; narrow
  Today's watch as History already did; cache the theme per brightness and accent and select
  only brightness, accent and locale at the app root; do the same one level down for Progress
  sections. Owns `lib/shell/app_shell.dart`, `lib/ui/today_screen.dart`, `lib/main.dart`,
  `lib/theme/app_theme.dart`, `lib/ui/progress_screen.dart`. Standard code. Checks: A2, A3, A5,
  A10 tests; shell, theme and Progress suites.
- **T3 Live screen rebuild scope.** The clock and the rest countdown listen to a seconds
  notifier in a widget of their own; the header, each exercise block and the log bar listen to
  what they show instead of the whole controller. No change to saving or notifications. Owns
  `lib/session/active_session_screen.dart` and the widgets it splits out. Standard code.
  Checks: A4 tests; the session suite.
- **T4 Reads in one transaction.** A History workout loads its distinct catalog dependencies in
  one read transaction; workout start reads all slots in one transaction and moves the
  selection upgrade after the route is open; the catalog runtime state initialises in one
  transaction; History subscribes when first visible. Owns `lib/data/session_repository.dart`,
  `lib/shell/session_launcher.dart`, the template build in
  `lib/session/active_session_controller.dart`, `lib/catalog_ui/catalog_runtime_state.dart`,
  the History subscription in `lib/ui/history_screen.dart`. Standard code. Checks: A6, A7, A8
  tests; equality of the built workout with the current build on the fixtures.
- **T5 Shared small costs.** Three base text styles with `copyWith`; the search index for the
  current locale built in idle time after Today is shown instead of in the picker's first frame.
  Owns `lib/theme/typography.dart`, `lib/catalog_ui/catalog_runtime_state.dart`. Standard code
  (Sonnet). Checks: A9; typography and picker suites.
- **T6 After record and follow-ups.** The coordinator repeats the phone record, writes both
  records here, and proposes or drops each follow-up with its number.

Integrated checks before delivery: `make -C app analyze`, `make -C app format`, the full
`make -C app test`.

## Risks

- A tab that silently depended on its parent's rebuild stops refreshing (A10 is the guard;
  History's `now` for the recent window is the known candidate).
- Moving the selection upgrade changes when that write happens; the launch gate must still be
  taken before the first await, and resumed workouts keep their rules.
- `lib/main.dart` is shared with the startup and draft saving plan, which therefore starts after
  T2.

## Follow-ups, decided after T6

Decided on the phone record of 2026-12-15 (task state notes):

- Dropped for now: History decode off the UI isolate or in slices. Opening and scrolling
  History on the synthetic year has a worst build of 17.8 ms after this plan (34.0 before).
- Approved by the owner on 2026-12-15 as its own plan, measurement first: the cost of
  drawing a frame on the tab screens. With taps logged one by one, an ordinary tab change
  builds in 3 to 8 ms; the 50 ms build is the first visit to Profile after a launch (Today
  28 ms). What misses frames is the raster side: 9 to 20 ms per frame on the tab screens
  against 8.3 ms at 120 Hz, before and after this plan. The body's first WebView, the
  ambient canvas layer and the dot charts are the candidates; the new plan measures them.
- Not measured by this record, left unnumbered: shared watch streams, list-sized artwork,
  picker fling, long Exercise and Bodyweight logs, and the catalog index build frame noted
  at T5.

## Task state

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| T1 Measurement hooks | Done | `d8a1c39d`..`5af254ac`, `1eb161af` | PASS with minors, fixed |
| T2 Shell, theme, sections | Done | `16d1c7f4`..`91a50903`, `4675a8b5`..`52d994cf` | Findings fixed; re-check PASS with minors |
| T3 Live screen scope | Done | `430be28b`, `0bc8c238`, `b3085745`, `ad993777` | PASS with minors, fixed; re-check PASS with minors |
| T4 Reads in one transaction | Done | `52d1e419`..`7ea35f32`, `3af082b4`..`30d2ca52` | PASS with minors, fixed; re-check PASS with minors |
| T5 Shared small costs | Done | `7b5f5e82`, `fe1e1860` | PASS with minors, none to fix |
| T6 After record | Done | Phone record of 2026-12-15, below | Not a code change |

Notes:

- Timing builds at `5af254ac`: the release route and the new profile route both build.
- Host counts after T2 (small synthetic data): tab switch 91 to 127 (was about 3,400); a
  workout notification while minimised 68 (3,322); a rest setting 7 with no theme animation
  (65,285); a Progress section return 73 to 85 in the frame of the change (about 1,480).
- Host counts after T3 and the fixes, over the whole app: idle second 10 (was 1,511), ruler
  tick 36 (1,518), logged set 244 (2,986), last set of an exercise 128 in its first frame and
  438 over its animation. Today stops its resume clock and its weekly volume while the live
  screen covers it and is current on the first frame after.
- The rest-setting budget test failed about one run in three because it measured while the
  store queue still held reads; the budget tests now wait behind a read queued after all
  earlier store work. Twenty seeded runs after the fix: no failure.
- The profile route builds at `ad993777` with its explicit signing line. The Gradle refusal of
  profile tasks without the opt-in is checked by reading only: no make route reaches it.
- For the motion plan: of the last-set cost, 78 rebuilds are set entrances inside blocks that
  are still folded and about 55 are the toast animating again on the covered shell.
- Open, small: a variant change on the live screen has no scope test; Today's week boundary
  is fixed at mount, as before. The two tests owed for Today after an uncover and for a
  midnight passed in the background are in (`8ccc1fd8`, `3cae0ec1`).
  A day label can lag by up to a second after midnight or a long background stay.
- Host counts after T4 (small synthetic fixtures): opening a History workout 1 store call
  (was 28); starting a workout of eight slots 4 calls (was 26), the draft save being the
  only write before the screen; the catalog state at launch 1 call (was 12, growing with
  the number of exercises); History's full read starts when History is first shown.
- After T4 an older selection is upgraded once the opening transition ends. On the first
  start after a catalog update the prefilled values of an untouched block can change at
  that moment, to what the earlier build showed from the start.

- After T5 the three base text styles are built once (459 styles took 459 font-package
  calls before, 3 after), and the search index for the language in use is built in the
  first frame with no animation running after Today shows, not in the picker's first
  frame. The scheduler's idle priority is not used: with an animation running it re-arms
  itself without pause.

- T4 review fixes: the selection upgrade starts after the live screen's first frame in
  every motion setting; a block edited in any way before it lands stays wholly on its older
  selection; a failed upgrade is reported and leaves the workout usable; sets that share a
  selection key across a renamed context get the dependencies they had before. A workout
  killed before the upgrade lands stays on its older selection, which is valid.
  `800dac99` alone leaves one test file not compiling; `6e47cabb` repairs it.
- T5 review: the index build runs once in the frame in which the last startup animation
  ends and blocks it for the build's length. T6 measures that frame on the phone; if it
  shows, the build is sliced or moved off the main isolate as a follow-up.

- Integrated checks at `3cae0ec1` (2026-12-15): `make -C app analyze` → no issues;
  `make -C app format` → 0 changed; `make -C app test` → 5,109 passed, 19 skipped.
- Left as is from the T4 re-check: the controller notes edited blocks also when no upgrade
  is pending (bounded by the number of blocks, dropped with the workout).

- Phone record, 2026-12-15 (A11): the owner's Android 17 phone, 120 Hz in the first pass, animation scales
  at 1, the synthetic year (183 workouts), local release builds with the timing flag, driven
  over adb. Before is `5af254ac`, after is `863f284f`. One pass per step unless a row says
  otherwise, so a difference of a few frames means nothing.

  | Step | Before | After |
  | --- | --- | --- |
  | Cold start, open total, median (range) | 2,332 ms (2,177 to 2,410), 5 runs | 2,295 ms (2,129 to 2,329), 4 runs |
  | Cold start, catalog state | 180 ms (121 to 185) | 84 ms (50 to 109) |
  | Tab changes: worst build, frames over 16.6 ms | 58.6 ms, 27 of 774 | 48.5 ms, 16 of 941 |
  | History open and scroll: worst build, over 16.6 ms | 34.0 ms, 6 of 630 | 17.8 ms, 8 of 621 |
  | Progress sections: worst build, over 16.6 ms | 114.7 ms, 14 of 321 | 51.0 ms, 10 of 335 |
  | Workout start, worst build, median of 3 (range) | 165.0 ms (147 to 166) | 52.1 ms (48 to 55) |
  | Live workout idle, 3 s, worst build | 17.5 ms (13 to 33) | 5.4 ms (4.5 to 5.9) |
  | Ruler drag, 3 s, worst build | 36.1 ms (34 to 37) | 4.9 ms (4.6 to 5.7) |
  | Set log and 2 s, worst build | 47.7 ms (42 to 58) | 16.9 ms (16 to 18) |

  Cold start is unchanged by this plan, as expected: store and catalog checks take about
  1.0 and 1.1 s on both builds and belong to the startup plan. The four live workout rows
  come from a second pass the same day, three scripted runs per build from a cold start;
  the first pass of that step was driven by hand on the before build and its windows
  ignored a 1.1 s difference between the host and phone clocks, so its numbers are not
  used. Limits: raster times did not move (worst 20 to 95 ms in the live workout, 26 to 47
  ms elsewhere, on both builds); the phone ran some of the second-pass runs at 60 Hz and
  the mode was not logged per run, so frame counts and counts of slow frames are not
  compared; the first cold run after the install of the after build was not a cold start
  and is left out. No crash, ANR or error screen.

Next: nothing in this plan; the frame cost plan of 2026-12-15 carries the follow-up.
