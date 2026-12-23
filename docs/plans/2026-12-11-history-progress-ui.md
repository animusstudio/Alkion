# History and Progress UI, and one press, stat and box language

Status: **Done**. Approved by the owner 2026-12-11 (Standard lane), as proposed. Implemented and reviewed
2026-12-12. The owner checked T1 to T7 on the phone on 2026-12-14, accepted them and asked for Profile
to follow the same rules (D13, A14, T8); the owner accepted Profile on the phone on 2026-12-15 and
approved publication. Branch `feat/history-progress-ui-20261211`. `lib/` and `test/`
paths are relative to `app/`.

## Outcome

History and Progress show what was trained without the reader wading through text and boxes, and the
app stops mixing two visual languages. Observed on the owner's phone (wave 3 build, synthetic year):

- **History.** Each workout is a bordered card with a date, a relative age, a name, counts and a
  set-coverage line; the summary says "last 4 weeks" three times. An open workout prints one line per
  set and leaves the right half of the screen empty.
- **Press.** Eight buttons tint the press with the accent; every other tap uses the stock ripple.
- **Progress.** Overview is fixed to 12 weeks, draws solid grey bars and repeats Today's PR list.
  Muscles opens with four explanatory paragraphs and two rows of boxed switches, then shows one region
  at a time. Exercise picks from a text-only list and shows one setup with no view of the whole exercise.
- **Across the app.** Stat rows come in five styles, and lists, charts and stats sit in bordered boxes
  on some tabs while Plan is flat. The [review](#ui-consistency-review) lists every case.

## Decisions

- **D1 One press state, set in the theme.** No ripple. Pressed and hovered show a neutral highlight;
  the accent marks keyboard focus only. The eight accent overrides go.
- **D2 Lines by default.** Lists are hairline rows, groups are a label and spacing, charts and figures
  sit on the page. A bordered box means a hero the user acts on, the live set, an input or a floating
  surface. `WCard` leaves History, Progress and Bodyweight.
- **D3 One stat band:** label on top, value below, optional detail line, hairline rules. History,
  Progress, Bodyweight and Profile use it now; Today and the workout summary follow later.
- **D4 History stays one screen with in-place expansion.** A workout row has date, name, one meta line
  (focus, exercises, duration), the PR count and a chevron. The relative age, per-row coverage text
  and week-header counts go; coverage sits under the Volume figure, the only volume shown.
- **D5 An open workout uses the width.** One row per exercise: artwork, name and machine, then the sets
  flowing across the line in logged order. Stored text is never converted. The unit is written once per
  exercise only when every set has the same shape and unit; otherwise each set keeps its full text.
- **D6 Period is 4, 12, 26 or 52 weeks,** shared by Overview and Muscles, default 12, kept while the
  app runs and not stored. This extends D3 of the [Progress redesign](2026-11-23-progress-redesign.md).
  The read stays at 26 weeks until 52 is chosen. Exercise and Bodyweight stay all-time.
- **D7 Dot-matrix charts.** Square dots on a fixed grid, the chosen column in the accent, exact numbers
  as text below. One widget draws Overview's weeks, the region trend and the region bars. The line
  chart keeps its line and gains a dithered fill. Charts carry no PR marks.
- **D8 Overview tiles replace the PR list** (it stays on Today): workouts, working sets, active weeks,
  PRs, exercises and busiest week for the chosen period. No volume or duration tiles: volume has its
  own coverage rules and stays out of this plan.
- **D9 Muscles shows data first.** Source, roles, overlap, partial coverage and bins move behind an
  info control; the count of unattributed sets stays on the page whenever it is above zero. By owner
  direction this replaces the redesign's rule that every muscle view states coverage. Primary/All
  becomes a small toggle on the figure beside Front/Back. All 13 regions are listed by set count;
  tapping one opens its weekly trend in place.
- **D10 Exercise has two levels.** A header for the exercise (artwork, primary muscles, workouts logged
  across its variations), then a variation and machine selector when more than one is logged. Chart,
  stats and log belong to the selected one; lines are never merged (redesign D4 stands). Both pickers
  show artwork.
- **D11 One vocabulary:** workouts, variation, machine, not sessions, variants, setups.
- **D12 Thumbnails follow the body style setting** wherever they appear. Plan's ignore it today.
- **D13 Profile follows D2** (owner, 2026-12-14). The title scrolls with the page. Settings are
  labelled groups of hairline rows with the current value at the right. The bordered panels, icon
  tiles, stadium chips, boxed swatches and the initials disc go. A second line stays only where it
  says more than the title. The Animus section and the training preferences sheet use the same rows
  and controls.

Non-goals: the follow-up rows of the [review](#ui-consistency-review); per-workout volume, filters or
search in History; a period for Exercise or Bodyweight; storing the period; merged lines or bests per
exercise; schema, stored data, export and Animus send behavior; any new colour, font or token.

## Acceptance

- **A1** Pressing any row, tab or button shows a neutral highlight with no spreading ripple and no
  accent tint. Keyboard focus still shows the accent.
- **A2** A History workout is a flat row between hairlines with date, name, one meta line and, when it
  has PRs, the PR mark and count. The summary names its period once. Coverage appears only with
  Volume, and an unknown volume is never shown as zero.
- **A3** A workout opens in place. Each exercise shows artwork (a neutral tile when none), name,
  machine and every set, wrapped across the width in logged order with PR sets marked. Shown values
  equal the stored text. Resume, Add exercise and Delete keep 48 dp targets and their confirmations;
  the send panel is unchanged.
- **A4** Progress has a title and a line naming the scope on screen: the period and its dates, or all time.
- **A5** Overview and Muscles share the period: changing it in one changes the other. Content stays on
  screen while a wider period loads.
- **A6** Overview draws working sets per week as dot columns; a week without workouts reads as none.
  Choosing a column shows that week's workouts, working sets and PRs as text. Assistive technology
  gets one adjustable control. Undated workouts are reported, not counted.
- **A7** Overview shows the six tiles for the chosen period. No workouts shows the empty state and a
  failed read shows unavailable; neither shows zeros. PRs follow the rule Today and History use.
- **A8** Muscles opens on the figure and legend with no explanatory paragraphs; the info control opens
  the explanation, and unattributed sets, when any, are counted on the page. Primary/All and
  Front/Back are small toggles on the figure with 48 dp targets; Primary is the default.
- **A9** All 13 regions are listed by set count for the period and role, each with a dot bar and its
  count. Tapping one opens its weekly trend with the chosen week's exact count. No total across regions.
- **A10** Exercise shows the exercise header and, with more than one logged variation or machine, a
  selector naming the current one; each has its own line, stats and log. The exercise picker lists
  exercises with artwork, logged ones first by most recent, and search still finds the rest.
- **A11** In Exercise and Bodyweight the chart, stats and log sit on the page without boxes, and
  Profile shows its three figures in the shared band. Values, deltas and the unavailable-evidence
  rules are unchanged.
- **A12** At 320 and 412 dp, 1.0 and 2.0 text scale, in en, de and it, History, the four Progress
  sections and Profile neither overflow nor split words. The four locales carry every new string and
  no unused key remains.
- **A13** On a synthetic year, choosing 52 weeks keeps the interface responsive (queued UI work runs
  at least every 100 ms), and opening Progress on the default period reads no more than today. If
  that needs a schema change or a stored aggregate, stop and re-plan.
- **A14** Profile reads as History and Plan do. Its title scrolls with the page. Each setting is a
  hairline row in a labelled group with its current value at the right and a 48 dp target. No
  bordered panel, icon tile, stadium chip or boxed swatch remains, in the Animus section and the
  training preferences sheet as well; two-option settings are text tabs. Every setting keeps its
  behaviour, its semantics and its failure message.

## Visual notes

The approved visual metrics that matter:

- Rows bleed to the screen edges for the press highlight; hairlines stay inset at 16 dp.
- History row: 76 dp minimum, date block 44 dp (mono 20 over mono 12), 1 dp rule, name 15.5, meta 12.5.
  Open workout: thumbnail 44 × 48, name 14.5, sets mono 12.5 with a 14 dp gap, unit in `dim`.
- Stat band: label 12 uppercase, value mono 22, unit mono 12 `dim`, detail 12 `dim`, `line` rules.
  Dot charts: 4 dp dots on a 6 dp pitch, empty cells one step above the background.
- Period and metric are light text tabs with a 1 dp underline; page sections keep the boxed segments.
  Pickers use the 52 × 56 thumbnail; the Exercise header uses 76 × 82.
- Profile row: 56 dp minimum, the title as a History row name, the value and any second line as its
  meta line in `dim`, a 16 dp chevron in `faint` on rows that open something. Group labels match
  History week labels. Accent swatches are 28 dp dots in 48 dp targets; the chosen one carries the
  check.

## Tasks

Run in order: the branch and the four ARB files are shared. Each task adds its strings in the four
locales, removes the keys it orphans (`make -C app get` regenerates; generated files are never
committed), runs `make -C app analyze` and its focused tests, and commits on the plan branch. Work
class: standard code (implement Opus `high`, review Sonnet `high`); T1 and T7 are simple (Sonnet `high`).
T8 was added on 2026-12-14 and runs after T7.

- **T1 Press feedback (A1).** Owns `lib/theme/app_theme.dart`, the eight accent `overlayColor`
  overrides in `ui/{history_screen,day_slot_card,split_tab,today_screen,profile_screen}.dart` and a new
  `test/theme/press_feedback_test.dart`. Checks: the new test, `presentation_focus_test`,
  `progress_layout_test`, `tap_targets_test`.
- **T2 Shared pieces (D3, D7, D12).** Owns new `lib/widgets/{stat_band,dot_chart,text_tabs}.dart` with
  tests, and `lib/ui/slot_summary.dart` with its test. The band stacks on a narrow screen with large
  text, as History's does today; dot columns select by tap or drag. Checks: the new widget tests at
  320 and 412 dp and both text scales.
- **T3 History (A2, A3).** Owns `lib/ui/history_screen.dart`, `lib/catalog_ui/catalog_set_format.dart`
  (shared-unit runs), `lib/widgets/pressable.dart` (deleted with its test if no caller remains),
  `test/ui/history_*_test.dart`, the History cases of `presentation_focus_test`,
  `test/data/catalog_prs_test.dart` and `test/theme/iconoir_visual_proof_test.dart`. Volume and
  coverage cases are rewritten for the new band, not dropped. Checks: `test/ui/history_*`,
  `animus_workout_send_test`, `catalog_volume_agreement_test`, `unit_display_test`.
- **T4 Progress shell, period and Overview (A4 to A7, A13).** Owns `lib/ui/progress_screen.dart`,
  `lib/ui/progress_overview.dart`, `lib/widgets/week_columns.dart` (removed with its test),
  `lib/data/{progress_sets,progress_weeks,stats_repository}.dart` (52-week bound, tile figures, PR
  counts per week), `test/ui/progress_{screen,screen_target,overview,shared_stream}_test.dart`,
  `test/data/{progress_sets,progress_weeks,stats_repository_integration}_test.dart`, the Progress
  cases of `test/layout/shell_layout_test.dart` and a new responsiveness test on the bulk synthetic
  store. Checks: those tests.
- **T5 Muscles (A8, A9).** Owns `lib/ui/progress_{muscles,heatmap}.dart` and their tests; takes the
  period from T4. Checks: `progress_muscles_test`, `progress_heatmap_test`.
- **T6 Exercise and Bodyweight (A10, A11).** Owns `lib/ui/progress_{exercise,exercise_picker}.dart`,
  `lib/data/progress_exercise_history.dart` (workouts logged per exercise), `lib/widgets/progress_widgets.dart`,
  `lib/widgets/line_chart.dart`, `lib/ui/bodyweight_view.dart` and their tests
  (`progress_{exercise,layout,unavailable,change}_test`, `bodyweight_*_test`, `big_stat_fit_test`,
  `line_chart_*_test`, `test/data/progress_exercise_history_test.dart`). Checks: those tests.
- **T7 Profile band and integration (A11, A12).** Owns `_QuickStats` in `lib/ui/profile_screen.dart`,
  the affected Profile tests, `test/layout/*` for the changed screens, the D1 to D3 rules in
  `app/AGENTS.md` and the Progress paragraph of `docs/alkion/development.md`. Checks: the full
  `make -C app test TEST=--concurrency=2`, `make -C app format`, `test/l10n`.
- **T8 Profile (D13, A14, A12).** Owns `lib/ui/{profile_screen,animus_connection_panel,
  animus_recovery_review,training_preferences_sheet}.dart`, `test/ui/profile_*_test.dart`,
  `test/ui/training_preferences_sheet_test.dart`, the Animus panel tests and
  `test/layout/{profile_layout,plan_profile_layout}_test.dart`. The two sub-lines that only restate
  their title go (weight unit, accent); the others stay. The screens Profile opens (backup and
  restore, sign-in, the pickers) are checked and changed only where they break D2. Checks: those
  tests, `test/l10n`, `test/theme`, `tap_targets_test`.

**Owner device check** (host tests render no pixels): a private dev APK over the synthetic year. Press
feel on every tab including the live workout; the History list and an open workout with many sets;
periods up to 52 weeks; dot charts at arm's length; the Muscles toggles with the body visible; both
Exercise pickers; the Profile band, rows, tabs and swatches.

## UI consistency review

| Area | What is off | Fix | When |
| --- | --- | --- | --- |
| Everywhere | Accent press tint on eight buttons, stock ripple elsewhere | One neutral press state | T1 |
| History | Bordered cards; summary labels repeated in a style of their own | Flat rows, shared band | T3 |
| Progress | No title; boxed chart, stats and log; three rows of boxed switches; pill chips | Title, flat sections, text tabs, ranked list | T4 to T6 |
| Bodyweight | The same boxes as Exercise | The same flat pieces | T6 |
| Profile | Three centred bordered stat cards | Shared band | T7 |
| Plan | Thumbnails ignore the body style setting that the catalog picker follows | One lookup | T2 |
| Wording | Sessions, variants and setups in Progress only | One vocabulary | T4 to T6 |
| Profile | Settings groups and the Animus section are bordered panels with hairlines inside | Label and hairline rows | T8 |
| Today | Weekly volume is a bordered card with pill tracks; stat tiles have no rules | Flat section with dot bars; shared band | Done in the [Today plan](2026-12-17-today-ui.md) (T1) |
| Plan | Plan volume is a bordered card while the day view shows the same figure flat; day-editor slots are stacked cards | Flat volume block; review the slots | Volume block done in the [Today plan](2026-12-17-today-ui.md) (T4); the day-editor slots done in the [day editor plan](2026-12-23-day-editor-lines.md) |
| Workout summary | Filled stat tiles with a bottom line | Shared band | Done in the [Today plan](2026-12-17-today-ui.md) (T5) |
| Controls | The boxed segment is written three times; section headings come in five near-identical styles | One segment widget, one section label | Follow-up |
| Shapes | Stadium toggles and chips beside 8-radius controls | One shape for small toggles | Follow-up |
| Press | Action-sheet rows and a few cards are plain gesture rows with no pressed state | Give them the shared press state | Follow-up |
| Progress | The title and section switcher stay fixed while other tabs scroll their title; tight on a small screen with the largest text | One scrolling shell | Follow-up |
| Today | "PRs this week" counts PR sets; History and Progress count one per exercise and machine per workout | One PR rule | Done in the [Today plan](2026-12-17-today-ui.md) (T2) |
| Comments | Widgets still cite the retired design spec | Remove with each widget's next change | Follow-up |
| Profile | The recovery-review actions in the Animus section are plain buttons; a text tab that wraps sits 10 dp in from its label | The shared row; a flush wrap in `TextTabs` | Follow-up |

## Task state

Baseline at `a17cbbff`: `make -C app analyze` → clean; `make -C app test TEST=--concurrency=2` → 4751
passed, 16 skipped, 0 failed.

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| T1 Press feedback | Done | `4b11872e`, fix `d2bc1bd9` | FINDINGS, none a regression; fixed; re-check PASS |
| T2 Shared pieces | Done | `eff0af47`..`0934bc4d`, fix `e2587cb3` | PASS with five minors; fixed |
| T3 History | Done | `96a543fa`, `e2e78248`, fix `599e7a2a` | PASS with five minors; fixed; re-check PASS |
| T4 Progress shell, period, Overview | Done | `964f9bbb`..`40dd7d92`, fixes `7558f330`..`61c92c1c`, `42b0b688`..`79bd5fe6` | PASS with minors; fixed; re-check PASS |
| T5 Muscles | Done | `adb35ad5`, `b50fadbc`, fixes `a2ec2fff`, `bcc248c2` | FINDINGS (a one-frame scroll jump); fixed; re-check PASS |
| T6 Exercise and Bodyweight | Done | `383b29c4`..`41eed9e5`, fixes `87a1db50`..`a7ff3903`, `653b5aba`..`0b2ab75a` | PASS with minors; fixed; re-check PASS with minors; fixed |
| T7 Profile band and integration | Done | `f1e76c7b`..`701c740b`, fixes `eba95096`, `b5656a2b` | PASS with minors; fixed |
| T8 Profile | Done | `9dac9b34`..`dc23aaa2`, fixes `50481034`..`457c58b5` | PASS with minors; fixed; re-check PASS |

- T1: the helper is `lib/theme/press_feedback.dart`. A1 holds for every control that shows a pressed
  state. Two limits are accepted: a selected catalog chip shows no highlight (its fill is the text
  colour, and its state change is the feedback), and rows built on plain gesture detectors never had a
  pressed state and still have none (review table, follow-up).
- T2 also owns `lib/catalog_ui/{catalog_artwork_edition,catalog_media_widgets}.dart` and the two
  edition call sites: one shared lookup and a size on the thumbnail.
- T3: `lib/widgets/pressable.dart` is gone. The Volume figure shows its unit small through
  `fmtVolumeParts` (`lib/units/unit_format.dart`), the two parts of `fmtVolume`'s own output. At
  `599e7a2a`: `make -C app analyze` → clean; History, units, l10n and layout tests → 470 passed.
- T4: `964f9bbb` does not build alone; `19fc8f51` restores it. A13 at `61c92c1c` on a synthetic year of
  2,496 sets: the 52-week read's longest UI stall is 10 to 16 ms (limit 100), because the read now
  yields every 128 rows; the default period reads 26 weeks. `make -C app analyze` → clean; the Progress
  set → 321 passed, 1 skipped. Overview counts PRs as History does, one per exercise and machine per
  workout. Accepted limit: the title and scope line stay above the switcher with their text scale
  capped; at 320 dp and 2.0 text the fixed top leaves 222 of 640 dp (review table, follow-up). A tap on
  the selected period retries a failed read (`TextTabs.onReselected`).
- T5: the Front and Back pair and the Primary and All pair sit in a row under the figure, where they
  cannot cover it on a narrow screen. Front and Back show a selected state that follows the body as it
  turns; only a device can confirm it. At `bcc248c2`: `make -C app analyze` → clean; the Muscles and
  screen tests → 223 passed.
- T6: `c3acc6c4` does not build alone; `16536cae` restores it. `FitLabel` now keeps words joined by a
  no-break space together. Counts are workouts, as History shows them: an exercise's across its
  variations and machines (one workout on two machines counts once), a variation's on its machine. The
  log header counts the rows under it, and a variation whose logged workouts hold no readable value
  says so. Both logs draw one shared row (`lib/widgets/log_row.dart`); a date from an earlier year
  carries its year (`fmtDateInYear`); with nothing chosen the section opens on the first row of each
  picker. The unit cross-fade is gone from these figures: the unit cannot change while they are on
  screen.
- T7: a Profile figure that is loading or failed shows a dash and says why; it used to read 0.
  `test/layout/progress_content_layout_test.dart` sweeps the Exercise and Bodyweight content at every
  grid condition.
- Outgoing range: review PASS with three minors, fixed in `d312bb6b` and `7df4d509`; re-check PASS.
- Final checks at `7df4d509`: `make -C app analyze` → clean; `make -C app format` → 0 changed;
  `make -C app test TEST=--concurrency=2` → 5012 passed, 18 skipped, 0 failed.

- Owner device check, 2026-12-14, private dev APK at `36505556` over the synthetic year: T1 to T7
  accepted ("Looks and feel is definitely better"); Profile was the one screen still off, hence T8.

- T8: the rows are `lib/ui/profile_rows.dart`. `ProfileScreen` lost its unused non-embedded variant
  and keeps three unused parameters. A tap on the chosen unit or theme tab retries a failed write, as
  the chips did; in the sheet a tap on the chosen option no longer writes the same value again. The
  sign-in end message lost its panel. The sheet heading follows the text scale to 1.3, as the Progress
  title does.
- Checks at `457c58b5`, with T8: `make -C app analyze` → clean; `make -C app format` → 0 changed;
  `make -C app test TEST=--concurrency=2` → 5027 passed, 19 skipped, 0 failed.

- Owner device check, 2026-12-15, private dev APK at `e049b4bb` over the synthetic year: Profile
  accepted ("profile looks good"). Publication approved the same day.

Next: publication; the follow-ups of the UI consistency review stay open.
