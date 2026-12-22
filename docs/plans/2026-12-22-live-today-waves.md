# Clear live exercises, a new ruler, a flat Today hero and the dither background

2026-12-22 · Standard lane · **Done** (approved by the owner, 2026-12-22, from a moving mockup: "I like the new ruler and also smooth tape, everything right now"). Branch `feat/live-today-waves-20261222` from main `a8ee89a4`. `lib/`, `test/` and `shaders/` paths are relative to `app/`.
Parent: [Today in the shared look](2026-12-17-today-ui.md) (this plan replaces the hero part of its D4) and [Live workout fixes](2026-12-18-live-workout-usability.md) (its flat open set stays).

## Outcome and why

- **Live workout.** Since the cards went, exercises run into each other: the closing line is `line` on black, about 1.16:1, and two exercises sit about as close as two sets. After this plan each exercise is clearly its own section, without a card.
- **Today.** The next workout is still a bordered card while every other screen is flat. After this plan it reads like Plan's volume block: a bigger figure on the right, the workout and its main muscles as dot bars on the left.
- **Ruler.** The weight and reps ruler says its unit twice, its small marks sit at fifths of a step while the fine step is a quarter, and its number jumps in size halfway between two values. After this plan the number moves smoothly and the change since last time is shown.
- **Background.** Today and Plan draw a glyph layer at 1.8 to 3.2 % opacity, which cannot be seen; the live workout, History and Progress draw a static dot grid; Profile draws none. After this plan the app has one background: slow, dithered waves, quiet enough to read over.

## Decisions

- **D1 One surface, a clear line.** In the live workout the exercises stay see-through on the page: no fill, no gap band, no card. They are told apart by a hairline that can be seen (about 1.8:1, `line` is 1.16:1), inset 16 dp, with a little more air under an open exercise's last set. The owner tried an opaque section with an open gap in the mockup and turned it down.
- **D2 See-through live header.** The workout's top bar has no fill, so the waves show behind the name, the clocks and the rest row; its buttons (minimise, menu, +30s, Skip) lose their fill too, or they would sit as patches on the waves. Its bottom hairline stays. The list scrolls under the hairline, not behind the header. The log bar stays opaque.
- **D3 Today's hero is flat.** Left: the day's name, its state ("Up next" and the others as today), the exercise count, then the top four muscles with their planned sets as dot bars, then Workload as a text button. Right: the body figure, larger than today and allowed to run to the screen edge. Start below, full width. "Est. time", "Last", the focus line (the bars say it) and the border go. The bars use the accent, as the figure does. Swiping between days, the custom workout page and the week strip work as before.
- **D4 The resume hero uses the same layout**, with "Active now", the running or rest clock and the count, and Resume. No `WCard` is left on Today.
- **D5 The waves.** One field for the whole app, replacing both materials of `WorkoutCanvas`: warped noise cut by an ordered 8 × 8 threshold into square dots on a 3 dp pitch, in the text colour, drifting about 7 dp a second.

  | Where | Peak opacity, dark | Shape |
  | --- | --- | --- |
  | Today, Plan | 11 % | full at the top, fading to a trace by two thirds of the screen |
  | Live workout | 6 % | strongest behind the fixed header, easing to 2 % behind the exercises, with no step at the header's edge |
  | History, Progress, Profile, start and sign-in screens | 6 % | as Today |

  In the light theme no place goes over 7 %. The owner lowered every value twice after seeing the builds on the phone (they began at 18, 10, 4 and 12 %).
- **D6 Steps, not frames.** The field advances ten times a second, in line with the app's stepped motion, as one low-resolution image drawn scaled up; a frame between two steps only draws that image. It holds still while a page scrolls or a tab or route moves, and stops when the screen is covered, the app is in the background or battery saver is on. Reduced motion shows one still field.
- **D7 Fallback.** T5 measured on the owner's phone; no fallback was needed. Had A9 failed, the step rate would have gone down (5, then 2 a second), then the field would have stood still on the screens with the body figure.
- **D8 The figure on the waves.** The body view already draws on a transparent surface, so T4 first tries it without a fill, with the waves behind it. If that shows seams or costs frames, the waves fade out around the figure, as in the mockup.
- **D9 The status bar** always shows the waves: a scrolled page is cut off below it. (Until the owner's word on the phone build, an opaque strip covered it while a page was scrolled.)
- **D10 The ruler** keeps today's layout, size and gestures, with these changes:
  - **The number changes smoothly.** Today a label jumps from about 85 % of full size to neighbour size in one frame, halfway between two values. Instead size and brightness follow the finger continuously: the leaving value shrinks into a neighbour while the arriving one grows, both at half way at the crossing. Values never touch; the lesser one fades first. With reduced motion the tape still follows the finger and lands without a glide.
  - **The unit shows once**, under the value; the caption's right side shows the change since last time ("+2.5 vs last time", accent when higher, dim when lower, "same as last time"). Nothing is shown there without a last time or when its unit does not compare. No band, trail or notch on the scale.
  - **Marks are real values:** quarters where the fine step is a quarter, not fifths; reps have whole marks only.
  - Steps, zoom, fling, haptics, typed entry, limits and what is stored do not change.

## Non-goals

No change to logging, sets, how the rulers behave, rest, what is stored, the tab bar, sheets, or Today's sections below the hero. No colour specks, no touch reaction, no setting. No glass. The body model itself is not changed.

## Acceptance

- **A1** Two exercises, open or collapsed, are separated by a hairline of at least 1.7:1 against the page in both themes; exercise sections have no fill and the background shows through them at the lower opacity of D5.
- **A2** The live header shows the background; its text and buttons keep their place, semantics and 48 dp targets, and scrolled exercises never show behind it.
- **A3** Reordering, collapsing, adding and removing exercises, the open set and its rail behave as before.
- **A4** Today shows no card, "Est. time" or "Last", with and without a running workout. The hero shows the name, state, count and up to four muscles whose sets match the Workload view for the same day.
- **A5** A day without mapped sets, a loading or failed workload, a very long name and the custom workout page still read well; the figure never overlaps text or bars.
- **A6** At 320 dp and text scale 2.0, in the four languages, nothing overflows or is cut on Today or the live workout.
- **A7** One background on every tab, the live workout and the start and sign-in screens, with the opacities of D5; the old glyph and grid materials are gone from the code.
- **A8** Over the brightest dot, normal text, dim text and accent text keep at least 4.5:1 in both themes with the default accent. With reduced motion nothing in the background moves.
- **A9** On the owner's phone, release build: a tab change draws no fewer frames than before this plan on every tab, scrolling the live list shows no new missed frames, and the added CPU and GPU time at rest on Today and the live workout is recorded over five minutes. The background draws no frame while hidden.
- **A10** While the tape moves, no label changes size or brightness by a jump at the crossing of two values, in the coarse and the fine grid. The unit shows once, every mark is a value of the fine grid, and the change since last time matches the set's "last" line in both units.
- **A11** Every existing ruler behaviour test passes; the value, its unit and the labels never overlap at 320 dp and text scale 2.0, also for the longest values; screen readers hear the value and unit as before, and the change since last time once.

## Tasks

| Task | Work class | Owns | Acceptance | Focused check |
| --- | --- | --- | --- | --- |
| T1 Live sections and header | standard (UI) | `lib/session/exercise_block.dart`, `session_header.dart`, the list in `active_session_screen.dart`, their tests | A1 to A3, A6 | `make -C app test TEST='test/session test/layout'` |
| T2 Ruler | hard (custom drawing) | `lib/widgets/ruler_picker.dart` (painter only), the caption and last-time input in `lib/session/catalog_set_values_editor.dart`, `set_values_editor.dart`, their ARB keys, their tests | A6, A10, A11 | `make -C app test TEST='test/widgets test/session'` |
| T3 Today hero | standard (UI) | `lib/widgets/split_card.dart`, the hero parts of `lib/ui/today_screen.dart`, `workload_top_muscles.dart` and `body_figure.dart` where shared, unused ARB keys, their tests | A4 to A6 | `make -C app test TEST='test/ui test/widgets test/layout'` |
| T4 Waves | hard (rendering) | `lib/theme/workout_canvas.dart`, a shader under `shaders/` if used, `lib/shell/app_shell.dart`, opaque page fills that hide the canvas, the body view's fill, their tests | A7, A8, D6, D8, D9 | `make -C app test TEST='test/theme test/shell test/ui'` |
| T5 Phone record | measurement | a private release build; the record in this plan | A9, D7 | owner's phone |
| T6 Docs | docs | `docs/alkion/acceptance.md`, the canvas, card and scaffold rules in `app/AGENTS.md`, this plan | all | `make -C app analyze` |

T1 and T3 run side by side (disjoint files), T2 follows T1; T4 comes after them, since it touches Today's fills and the live header's result. One review per task. After T6: analyze, format and the full suite once.

## Risks

- The native body view already costs frames on Today and Plan ([frame cost](2026-12-15-frame-cost.md)), and each step of the waves is one more frame composited with it. D6 and D7 are the answer; T5 decides.
- A see-through native view may show seams or flicker on some devices; D8 has the way back.

## Task state

Proposed on 2026-12-22; the ruler (D10) and the stronger live header added the same day at the owner's word. Later that day the owner turned down the open gap, the opaque sections and the ruler's band, and asked for quieter live waves: D1, D5 and D10 follow. Approved the same day.

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| T1 Live sections and header | Done | `f7c4eb97`, `646c70fd` to `6b5dc51c` | PASS with findings, fixed |
| T2 Ruler | Done | `bba7f1d1`, the same fixes, `0a296e76`, `e138e5f9` | PASS with findings, fixed |
| T3 Today hero | Done | `8c28a418`, `70d4716a`, `e152de21`, `20eec975` | PASS with findings, fixed |
| T4 Waves | Done | `3caa90ae`, `95031fb5`, `9b69dbea`, `28b3ebe9` | PASS with findings, fixed |
| T5 Phone record | Done, with the gaps below | `be44306f` built | |
| Owner's changes | Done | `31a6a6ec`, `b0ad1317`, `e622267c` | PASS |
| T6 Docs | Done | | docs only |

- `make -C app test` at `be44306f`: 5,904 passed, 3 skipped, 0 failed. `make -C app analyze`: no issues. `make -C app format`: no change. The re-check of the last fixes (`e35139a3..be44306f`): PASS.
- Beyond the plan: the ruler could show one value and log its neighbour when it was stopped in mid-move (`646c70fd`, `0a296e76`); and a warm-up is not compared with the last working set.
- Accepted: at 320 x 568 dp and text scale 2.0, +30s and Skip start partly below the live header; accent text in a light theme with a non-default accent reads at 3.8:1 to 4.2:1 over the brightest dot (A8 covers the default accent); battery saver switched on while the app is open counts from the next resume.

### Phone record, 2026-12-22

The owner's phone at 120 Hz, charging, thermal status normal; release-mode builds of `a8ee89a4` (before) and `be44306f` (after: ten steps a second, see-through figure), swapped in place and driven by one script that taps, waits and reads the frame times on the phone.

| Frames in the 120 ms settle, median of 6 | Progress | History | Today | Plan | Profile |
| --- | --- | --- | --- | --- | --- |
| Before | 14 | 14 | 10 | 10 | 12.5 |
| After | 15 | 15 | 12 | 11 | 13.5 |

- Frame gaps over 12.5 ms in six slow drags, before and after: Today 83 of 213 and 65 of 234; History 4 of 284 and 4 of 280; Plan 19 of 272 and 39 of 270 (one run each).
- The live list with two exercises: 25 of 480 gaps over 12.5 ms, with no "before" to compare with.
- At rest, untouched: ten frames a second. The app uses about 16 % of one core on Today and 19 % in the live workout, SurfaceFlinger about 10 % and 14 % more; before, about 1 % and 1 % on Today. Two thirds of the app's share is the raster thread. The cores idle at low clocks, so this is a share of time, not of full power.
- Seen: the figure on the waves without seams; the running hero's figure appears after the minimise ends; the ruler's numbers change without a jump; a discarded test workout leaves the history unchanged.
- D7: no fallback needed, since no tab change draws fewer frames.
- Not done: rest was measured for 25 to 45 seconds, not five minutes; battery drain (the phone was charging); battery saver; the light theme on the phone.

### After the phone record, 2026-12-22

- The owner saw the builds on the phone and asked for quieter waves (D5, twice) and for the waves behind the status bar at all times (D9). `b0ad1317` clips the tabs below the status bar in place of the strip; `e622267c` drops the switch that stopped the waves behind Plan's day view and editors. Review: PASS. The owner accepted the build of `e622267c` ("now it's perfect").
- Ten steps a second and the see-through figure stay: the two build switches are gone, and so is the unused `WCard`.
- Final code `73a3246c`, with main merged in: `make -C app test` 5,911 passed, 3 skipped, 0 failed; analyze and format clean.
- The record's figures at rest were taken before these changes; the waves now also step behind Plan's day view and editors.
