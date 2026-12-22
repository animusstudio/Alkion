# Clear live exercises, a new ruler, a flat Today hero and the dither background

2026-12-22 · Standard lane · **Proposed**. The owner chose the look on 2026-12-22 from a moving mockup. Branch `feat/live-today-waves-20261222` from main `a8ee89a4`. `lib/`, `test/` and `shaders/` paths are relative to `app/`.
Parent: [Today in the shared look](2026-12-17-today-ui.md) (this plan replaces the hero part of its D4) and [Live workout fixes](2026-12-18-live-workout-usability.md) (its flat open set stays).

## Outcome and why

- **Live workout.** Since the cards went, exercises run into each other: the closing line is `line` on black, about 1.16:1, and two exercises sit about as close as two sets. After this plan each exercise is clearly its own section, without a card.
- **Today.** The next workout is still a bordered card while every other screen is flat. After this plan it reads like Plan's volume block: a bigger figure on the right, the workout and its main muscles as dot bars on the left.
- **Ruler.** The weight and reps ruler says its unit twice, its value is little larger than its surroundings, and its small marks sit at fifths of a step while the fine step is a quarter, so they mark weights that cannot be picked. After this plan it reads as a precise instrument and shows the change since last time.
- **Background.** Today and Plan draw a glyph layer at 1.8 to 3.2 % opacity, which cannot be seen; the live workout, History and Progress draw a static dot grid; Profile draws none. After this plan the app has one background: slow, dithered waves, quiet enough to read over.

## Decisions

- **D1 Open gap.** In the live workout an exercise is an opaque, full-width section in the page colour, with a hairline on its top and bottom edge and 22 dp of open page before the next one. The background shows only in the gaps, the header and the free space below the list, never behind a set, a ruler or a value. No radius, side border or tint: it is not a card. The hairline is a visible step above `line` (about 1.5:1).
- **D2 See-through live header.** The workout's top bar has no fill, so the waves show behind the name, the clocks and the rest row; its buttons (minimise, menu, +30s, Skip) lose their fill too, or they would sit as patches on the waves. Its bottom hairline stays. The list scrolls under the hairline, not behind the header. The log bar stays opaque.
- **D3 Today's hero is flat.** Left: the day's name, its state ("Up next" and the others as today), the exercise count, then the top four muscles with their planned sets as dot bars, then Workload as a text button. Right: the body figure, larger than today and allowed to run to the screen edge. Start below, full width. "Est. time", "Last", the focus line (the bars say it) and the border go. The bars use the accent, as the figure does. Swiping between days, the custom workout page and the week strip work as before.
- **D4 The resume hero uses the same layout**, with "Active now", the running or rest clock and the count, and Resume. No `WCard` is left on Today.
- **D5 The waves.** One field for the whole app, replacing both materials of `WorkoutCanvas`: warped noise cut by an ordered 8 × 8 threshold into square dots on a 3 dp pitch, in the text colour, drifting about 7 dp a second.

  | Where | Peak opacity, dark | Shape |
  | --- | --- | --- |
  | Today, Plan | 18 % | full at the top, fading to a trace by two thirds of the screen |
  | Live workout | 20 % | strongest behind the fixed header, about 8 % in the gaps and below the list |
  | History, Progress, Profile, start and sign-in screens | 10 % | as Today |

  20 % is the ceiling in the dark theme: accent text over a dot is 4.6:1 there and 3.8:1 at 25 %. In the light theme no place goes over 12 %: at 18 % accent text falls to 4.3:1.
- **D6 Steps, not frames.** The field advances ten times a second, in line with the app's stepped motion, as one low-resolution image drawn scaled up; a frame between two steps only draws that image. It holds still while a page scrolls or a tab or route moves, and stops when the screen is covered, the app is in the background or battery saver is on. Reduced motion shows one still field.
- **D7 Fallback.** T5 measures on the owner's phone. If A9 fails, the step rate goes down (5, then 2 a second), then the field stays still on the screens with the body figure. The look does not change; the choice is reported.
- **D8 The figure on the waves.** The body view already draws on a transparent surface, so T4 first tries it without a fill, with the waves behind it. If that shows seams or costs frames, the waves fade out around the figure, as in the mockup.
- **D9 The status bar strip** stays opaque over scrolled content, but at the top of the page the waves reach the screen's edge.
- **D10 The ruler.** Same control and gestures, new drawing:
  - The value is larger, centred on the needle, with its unit once, beside it. The caption row keeps the name and, on the right, the change since last time ("+2.5 vs last time", "same as last time").
  - The scale runs the full width of the open set as a dial seen from the front: marks close up and fade towards the edges. Whole, half and quarter marks have three heights, every mark is a value that can be picked, and reps have whole marks only. Value labels sit under the scale; the one under the needle gives way to the large value.
  - The needle is the accent with a small stepped head. A notch marks last time's value, and a dithered band runs from it to the needle: accent when higher, grey when lower, none when equal, when there is no last time or when its unit does not compare. The band says "different", never "good" or "bad".
  - Steps, zoom, fling, haptics, typed entry, limits and what is stored do not change.

## Non-goals

No change to logging, sets, how the rulers behave, rest, what is stored, the tab bar, sheets, or Today's sections below the hero. No colour specks, no touch reaction, no setting. No glass. The body model itself is not changed.

## Acceptance

- **A1** Between two exercises, open or collapsed, there is a gap of open page with a visible hairline on each side; no set, value or control has the background behind it.
- **A2** The live header shows the background; its text and buttons keep their place, semantics and 48 dp targets, and scrolled exercises never show behind it.
- **A3** Reordering, collapsing, adding and removing exercises, the open set and its rail behave as before.
- **A4** Today shows no card, "Est. time" or "Last", with and without a running workout. The hero shows the name, state, count and up to four muscles whose sets match the Workload view for the same day.
- **A5** A day without mapped sets, a loading or failed workload, a very long name and the custom workout page still read well; the figure never overlaps text or bars.
- **A6** At 320 dp and text scale 2.0, in the four languages, nothing overflows or is cut on Today or the live workout.
- **A7** One background on every tab, the live workout and the start and sign-in screens, with the opacities of D5; the old glyph and grid materials are gone from the code.
- **A8** Over the brightest dot, normal text, dim text and accent text keep at least 4.5:1 in both themes with the default accent. With reduced motion nothing in the background moves.
- **A9** On the owner's phone, release build: a tab change draws no fewer frames than before this plan on every tab, scrolling the live list shows no new missed frames, and the added CPU and GPU time at rest on Today and the live workout is recorded over five minutes. The background draws no frame while hidden.
- **A10** The ruler shows its unit once, every mark on it is a value that can be picked in the grid on show, and the change since last time matches the "last" line of the set in both units.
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

Proposed on 2026-12-22; the ruler (D10) and the stronger live header added the same day at the owner's word. Nothing started. Next: owner approval.
