# Live set focus — design

Date: 2026-09-24
Status: approved (brief confirmed in session); amended 2026-12-21 (see the last addendum)
Origin: UI/UX critique of the shipped app (`.impeccable/critique/2026-09-24T16-58-17Z__app-lib.md`), priority issues P0 (set-row tap targets), P1 (every row control has equal weight), P1 (rest timer floats over content).

## Problem

The live workout screen is where the app is used most, and it is the weakest screen.

- **Tap targets are too small.** Every pending set row carries nine targets: −/+ weight, −/+ reps, four RIR chips and a check. Their sizes:
  - Stepper buttons: 25×34dp (`widgets/stepper.dart`).
  - RIR chips: about 17×30dp (`widgets/rir_picker.dart`).
  - Check: 32×34dp (`session/set_row.dart`).

  The handoff's own rule is at least 44dp (`docs/design_handoff_workout_tracker/README.md`), and Material asks for 48dp. The app is used sweaty and one-handed, and weight/reps −/+ sit 8dp apart.
- **"Done" is the weakest control.** The prefilled values are right most of the time, so the usual decision is just "done?". Yet the check is a faint outline, outweighed by four grey stepper buttons on the same row. With five pending rows visible, the screen shows about 45 targets.
- **The rest timer covers content.** `RestTimerCard` is `Positioned(bottom: 44)` and ignores the safe area. It sits over the last exercise card and clips the in-list "Finish workout" button, and it says nothing about what comes next.
- **Destructive actions sit next to navigation.** A discard trash sits between the title and the timer, at the same weight as minimise. Every block also carries "Remove exercise" and reorder arrows in its footer.

## Goal

Logging a set that went to plan takes **one tap on a large target in the thumb zone**, with no aiming and no reading. Editing stays available but becomes secondary.

## Visual authority

This is a refinement inside the existing world. Tokens, fonts, radius and the lime accent stay (`app/lib/theme/`).

It deliberately departs from the handoff prototype's `SetRow`/`ExerciseBlock`/`RestTimer` layout (`docs/design_handoff_workout_tracker/design/app/screen-log.jsx`). That layout was followed pixel for pixel, and so was the gap to the handoff's own 44dp tap-target rule. This spec supersedes the prototype for the live workout screen.

## Design

### One live set

Exactly one set is **live** at a time.

- By default it is the first not-done set in on-screen order: blocks top to bottom, warm-ups before working sets inside a block.
- Tapping any set row makes that set live. This includes a logged set (to correct it) and a later set (to do sets out of order).
- A set chosen by tap stays live until it is logged, updated or removed. Focus then falls back to the first not-done set.
- When every set is done there is no live set.

The live set is the **open set**, in the position of its row. It is flat: no box, no fill and no outline, an inset section of its exercise marked by a thin accent rail on its leading edge (2026-12-21 addendum). It holds:
- A title row: `SET 2`, `WARM-UP`, or `SET 1 · LOGGED` for a logged set being corrected, with a chevron. A tap on it closes the set.
- The value rulers (first addendum below).
- A reference line: `last 140kg × 9 · 1w ago` from `BlockState.lastTop`, or `First time` when there is no earlier session in that setup. It replaces the per-block `LAST` row, which is removed.
- At its foot, text actions at least 48dp tall: `Mark as not done` for a logged set being corrected, and `Delete set`.

Every other set is a **compact line**, at least 48dp tall and tappable as a whole:
- Logged: `1  140kg × 6  RIR 1   [TOP|PR]  ✓`
- Pending: `3  140kg × 6   ○`, the values it will log shown dimmed.
- Warm-ups show a warm-up tag; a pending warm-up's values are dimmed like any pending set's.

The block's column header row (`SET WEIGHT REPS RIR`) is removed; the compact lines don't need a grid.

### The log bar

A lime bar pinned to the bottom of the screen replaces the in-list Finish button and the floating rest card. It is 56dp tall, reserves layout space above the system inset (`MediaQuery.padding.bottom`), and never overlaps the list. Its label names exactly what it will do. The values follow the action only when they are not on screen: with the set closed or its exercise collapsed (2026-12-21 addendum). With the set open the label stops at the action.

| Live set | Label | Action |
|---|---|---|
| pending working set | `Log set 2`, or `Log set 2 · 40 kg × 8` | mark done, start rest, show RIR strip, advance |
| pending warm-up | `Log warm-up`, or `Log warm-up · 20 kg × 8` | mark done, advance (no rest, no RIR) |
| logged set (correcting) | `Update set 1`, or `Update set 1 · 40 kg × 8` | keep logged, clear focus, advance |
| none, `canFinish` | `Finish workout` | finish (existing path) |
| none, nothing done | hidden | — |

The bar has no set number for warm-ups. Its weight uses the current unit (`UnitService.fmtWt` plus `uLabel`).

**Act-while-editing:** before doing anything, the bar's tap must commit a value still being typed and stop a ruler still gliding in the open set: `commitPendingInput()` (`widgets/pending_input.dart`; see `app/AGENTS.md`). Today's set row avoids this problem because a stepper never renders for a done set. Letting a logged set become live removes that protection, so this commit step is load-bearing.

**Advancing:**
- After a log or update, focus returns to the first not-done set.
- If that set is in a different block, the finished block collapses (only when all its sets are done), the next block expands, and the list scrolls the live set, open or closed, into view. A block the user closed is not scrolled to.
- A set closed before the log leaves the next set closed too.
- Haptics are unchanged: heavy impact for a live PR, medium for a normal set, selection click for an update.

### RIR after logging

Logging a working set stores its current RIR (prefilled from the plan, as today).

- The logged row then shows a 0–3 strip under its compact line for 4 seconds, with 48dp chips and the stored value selected.
- Tapping a chip sets RIR and restarts the 4 seconds.
- When the time runs out, or the next set is logged, the strip collapses.
- Warm-ups have no strip. There is no RIR control anywhere else on the live screen.

### Rest in the header

The floating `RestTimerCard` is deleted.

While resting, the header's 3px progress bar becomes a 6px rest countdown bar in the accent colour, and a rest row appears under the title row containing:
- `REST 1:25`, which turns accent in the final 5 seconds.
- `Next · Lying leg curl · set 1 · 40kg × 8`, from the live set, ellipsised. It reads `Next · Finish workout` when no live set remains.
- `+30s` and `Skip` chips, each at least 48dp tall.

When not resting, the header is the one shipped today.

The rest haptics, the auto-stop at 0 and the notification path are unchanged; they live in the screen and the controller, not the card.

### Menus instead of footers

- **Header:** the trash button becomes a `⋯` button (48dp), which opens an action sheet. It now holds the workload view, the weekly volume, `Finish workout` (always tappable; when the workout cannot finish yet the tap says why) and `Discard workout`, destructive, through the existing confirm.
- **Block header:** gains a `⋯` button (48dp), which opens the exercise menu, five rows with an icon each, in this order (2026-12-21 addendum):
  - `Add set`
  - `Add warm-up`
  - `Change variation or equipment`, only where the exercise has a catalog variant
  - `Reorder exercises`, disabled with one exercise
  - `Remove exercise`, destructive, with the existing confirm when sets are logged

  The block footer (buttons, arrows, remove) is deleted. A set has no menu of its own.
- The action sheet is a new shared widget: a bottom sheet of rows at least 56dp tall.

### Removing a set

- `Delete set` at the foot of the open set removes it. Logged sets still confirm first, as today.
- Every removal now shows a snackbar with **Undo**, which restores the set at its original index in its original list.
- Removing the live set moves focus to the first not-done set.

### Block expansion

- A fresh workout expands only its first block.
- A header tap opens and closes any block, the one holding the live set and a workout's only block included. Moving on to a set in another block opens that block.
- Resumed drafts keep their persisted flags.

## Out of scope

- Today, History, the summary screen, charts and PR wording. Those are separate increments from the same critique.
- Stepper and target sizes outside the live workout, such as the editors, Profile and the History sheet. `WStepper` gains a large variant, and its default stays as it is.
- Per-weight deltas against last time.
- Changing the draft schema beyond the 2026-12-21 addendum. The tapped set and the RIR strip are saved with the draft; whether the live set is open is in memory only, so a resumed workout opens the bar's set.

## States and ranges

- **Size:** 1–12 blocks, 0–3 warm-ups and 1–8 working sets each.
- **Values:** weights 0–500 kg or lb with a step of 1.25–5; reps 0–50.
- **Empty workout:** the bar is hidden, and the list shows the placeholder and "Add exercise".
- **All done:** the bar reads "Finish workout".
- **Resting with no sets left:** "Next · Finish workout".
- **Reduced motion:** strip, set and expand transitions are instant, and nothing pulses.
- **Locales:** en/it/de/es. German is the longest; the bar label ellipsises and never wraps.
- **Width:** 320–430dp, including text scale 1.3 at 320dp without overflow.

## Acceptance

- One tap on the bar logs a prefilled set at the values shown.
- Every tappable on the live screen is at least 48dp on both axes, and every icon-only control has a Semantics label.
- Nothing overlaps the exercise list at any time.
- Typing a weight and then tapping the bar logs the typed value.
- Tests cover live-set resolution, log/update/advance, the RIR strip timer, undo restore, the bar label matrix, the typed-then-log case, and no overflow at 320dp/1.3× in Italian.

## Addendum — first device test (2026-09-24)

Three changes after the first build ran on a phone:

1. **RIR stays correctable.** The open set of a *logged working set* also shows the 0–3 RIR picker (48dp chips). The post-log strip stays as the zero-tap path; this is the "I forgot" path.
2. **Drag to reorder exercises.** Long-pressing a block header, or choosing "Reorder exercises" in its ⋯ sheet, opens a sheet of compact equal-height rows (name + progress). Each row drags by its 48dp handle or by a long press, and every drop applies to the workout immediately. Move up / Move down were removed on 2026-12-21; reordering is this sheet only. The cards are not dragged in place: an expanded card with its live set can be many times taller than its neighbours, and Flutter's reorderable list cannot reliably move a tall item past short ones (a probe showed the drop never registering).
3. **Ruler picker replaces − / + in the open set** (weight and reps):
   - Values sit on a horizontal tape. Swiping moves the tape, flinging moves many values, and on release it snaps so a value sits exactly under the centre marker.
   - The centre value is the selected one: large and accent-coloured. Neighbours shrink and fade with distance. Each value that crosses the centre gives a selection haptic.
   - Weight steps by the exercise's plate step, reps by 1. The tape is anchored on the current value, so a weight off the step grid (from history or typing) is shown exactly and never silently rounded.
   - Tapping the centre value opens a modal number sheet for typing an exact value. Because the sheet is modal, no other control can act while a typed value is uncommitted.
   - Accessibility: the ruler is a slider in the semantics tree, with increase/decrease actions and the formatted value.
   - `WStepper`'s large variant and its button labels become unused and are removed. The compact `WStepper` is unchanged everywhere else.

## Addendum — fixes from the first real workout (2026-12-21)

From the [live workout usability plan](../../plans/2026-12-18-live-workout-usability.md). The body above is corrected to match.

1. **A set never opens empty.** It opens with the plan's or history's value as before; else a value carried from the last logged set of its kind (warm-up or working) in that exercise and setup; else a seed: repetitions at the low end of the plan's rep range, or 8, and a load of 0 in the displayed unit. Only required measurements are seeded; an optional one stays unset. A logged seed or carried value is stored as if typed.
2. **Pending rows show their values, dimmed.** A screen reader reads them with "not done".
3. **First time.** Where there is no last-session line, the open set says `First time`.
4. **The exercise header** shows the artwork thumbnail, or the neutral tile, and the set count under the name; an accent check replaces the count when every set is done.
5. **One exercise menu of five rows** (Add set, Add warm-up, Change variation or equipment where shown, Reorder exercises, Remove exercise). Add again, Use in this day, Move up and Move down are gone. A long press on the header still opens reordering. There is no set menu: Delete set and Mark as not done sit at the open set's foot.
6. **Any exercise closes**, the one holding the live set included, and the state is saved with the draft.
7. **The open set closes.** A tap on its title row folds it into a row; a tap on a row opens that set and makes it the bar's set. At most one set is open. Closing does not change the bar's set, which stays marked by the rail. Open and closed fold with `Fold`.
8. **The bar names the values when they are not on screen** (the log bar table above). The rest row's next-set line uses the same text.
9. **The open set is flat.** No box, fill or outline; the accent rail on its leading edge is its one mark, in `accentText`, at 3:1 or more against the page in both themes. A screen reader still tells it from the rows: its title row is announced as expanded.
