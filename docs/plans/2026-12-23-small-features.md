# Four small features before launch

Date: 2026-12-23. Lane: **Standard**. Status: **Done** 2026-12-23, approved by
the owner the same day.
Parent: [development](../alkion/development.md).
Related: [History and Progress UI](2026-12-11-history-progress-ui.md) (the line rules),
[live workout usability](2026-12-18-live-workout-usability.md).
Written on `51489ba8`. Branch `feat/small-features-20261223`. Issues #14, #50, #22, part of #18.

## Outcome

1. The screen stays on while a live workout is open in front.
2. Workout history can be saved as a CSV file with one line per set.
3. Each muscle in Progress says how long ago it was last trained.
4. Progress shows the last year as a grid with one square per day.

## Decisions

### T1 Screen stays on (#14)

- On only while the workout's screen is open (`SessionManager.routeState` is `open`) and a workout
  is active. Closing the workout's screen, finishing or discarding it ends it. Android itself
  ignores the window flag while the app is in the background.
- `FLAG_KEEP_SCREEN_ON` on the activity's window through a small channel, as `PowerSave` and
  `MotionFrameRate`. No permission, no wake lock, no plugin. The engine outlives the activity:
  a new activity gets the current state again, a detached one is not touched.
- A switch in Training preferences, **on** by default. It belongs to this phone: not synced, no
  schema change, no change of a synced settings contract. A stored value survives a restart.
- Other platforms: no effect, and no error when the host does not answer.

### T2 Spreadsheet export (#50)

- A second row under the history export in Profile, with the same date picker and delivery.
- The CSV is made from the document `buildHistoryExport` returns, so both exports show the same
  sets in the same order. The workout's notes are added to what is read for the CSV only; the JSON
  export's content and version stay as they are.
- One line per set, and one per drop of a drop set under its set. Columns, fixed English names:
  `date, workout, exercise, setup, superset, set, type, load, load_unit, resistance, reps,
  duration, duration_unit, distance, distance_unit, rir, workout_minutes, workout_notes`.
  `type` is `warmup`, `working` or `drop`; empty when unknown. `set` counts within the exercise
  of that workout. A workout without sets has no line; a range without any saves no file. No
  record column: a set's stored flag does not say what the app shows as a PR.
- `resistance` tells added weight (`external`) from help (`assistance`) and bands.
- Loads are written exactly as recorded, in their own unit. An unknown value is an empty cell,
  never zero.
- RFC 4180 (comma, CRLF, quoted when needed), UTF-8 with a byte order mark so Excel reads
  accents. A text cell starting with `=`, `+`, `-`, `@`, tab or carriage return gets a leading
  apostrophe, so an exercise name never runs as a formula.
- MIME type `text/csv`, file name as the JSON export with `.csv`.

### T3 Days since last trained (part of #18)

- Under each region's name in Progress → Muscles, small and dim: "Today", "Yesterday",
  "12 days ago"; without a set in what is loaded, "Not in the last 12 weeks" with the real number.
- Counted in calendar days from the newest working set that counts for the region under the chosen
  role (Primary or All). It looks at everything loaded, not only the chosen period.
- A date fact only: no colour, no recovery wording. The row's spoken label includes it.

### T4 Year of training (#22)

- At the end of Progress → Overview, also when the chosen period is empty but the year is not.
  It does not follow the period row, which only retries it after a failed read.
- 53 week columns, Monday first, newest at the end and in view at first; the grid scrolls
  sideways. Month names above. Days after today are not drawn.
- Five steps: none, then four by the day's working sets relative to the busiest day of the year. A
  workout without working sets has the lowest step. Read by one grouped query, live.
- A tap picks the nearest day; the line under the grid shows its date, and each workout's name and
  number of working sets. Nothing opens. At first the newest training day is shown.
- Screen readers get one element: the number of training days as its label, the picked day as its
  value, and next/previous to step through training days.

All: hairlines, no boxes around sections, no ripple, `FitLabel` at narrow widths and large text,
motion only from `theme/motion.dart`, reduced motion respected.

## Non-goals

Backup reminder (declined by the owner), a recovery score, streaks, import, a chosen CSV layout,
keeping the screen on in other screens, iOS work.

## Tasks

| Task | Owned files | State |
| --- | --- | --- |
| T0 plan, all new strings in four languages | this file, `lib/l10n/*.arb` | Done |
| T1 | `util/keep_screen_on.dart`, `KeepScreenOn.kt`, `AlkionRuntime.kt`, settings, preferences sheet, shell | Done |
| T2 | `export/`, `ui/profile_screen.dart` | Done |
| T3, T4 | `ui/progress_*.dart`, `data/` reads for Progress | Done |
| T5 integration, checks, pictures | – | Done |

## Checks

Focused tests per task; then on the joined branch `make analyze`, format, the boundary and l10n
tests, layout at 320 dp with 2× text in German, a debug build for the Kotlin change, and CI. One
review per task, one of the outgoing range.
