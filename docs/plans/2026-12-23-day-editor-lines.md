# The day editor without cards

Date: 2026-12-23. Lane: **Standard**. Status: **Approved** by the owner on
2026-12-23.
Parent: [development](../alkion/development.md).
Related: [History and Progress UI](2026-12-11-history-progress-ui.md) (the line rules; its review
left the day editor's slots as a follow-up), [Today UI](2026-12-17-today-ui.md),
[supersets and drop sets](2026-12-22-supersets-and-drop-sets.md).
Written on `0fdf4e04` of the supersets branch, which changed the same rows; built on that branch
once finished (`3542a5f4`). Branch `feat/day-editor-lines-20261223`, delivered after the supersets.

## Outcome and evidence

The day editor still stacks cards. At `0fdf4e04`:

- Every exercise is a filled, outlined, rounded card with a gap (`DaySlotCard`,
  `ui/day_slot_card.dart`), a superset is a card around its rows (`DaySupersetCard`), and the
  open one has a stronger outline.
- Every row has a red bin on a filled square, and "Add exercise" is an outlined button right
  above "Save changes".
- The card's border and inner margin take width: at 412 dp the values of an ordinary exercise
  wrap to a second line, and Min and Max reps stand below each other inside a superset.

Afterwards the exercises are rows on the page with hairlines between them, as in the day view
and the live workout. Only what the user types into or picks from keeps a box.

## Decisions

- **D1 Rows, not cards.** An exercise has no fill, outline, rounding or gap. A `lineSection`
  hairline runs from edge to edge between two exercises, as in the live workout. Content stands
  16 dp in, in line with the fields above. The press highlight reaches the leading edge.
- **D2 The open exercise** is marked by its controls alone, as in the live workout: no outline.
  Its inner lines stay the weaker `line`, 16 dp in, so they do not read as the end of it.
- **D3 A superset** is its label, its handle and the bracket, which moves into the page margin,
  so all artwork stands in one line. No line runs between its exercises: the hairlines around it
  show where it begins and ends. Since the plan was written, the list became flat: a heading row
  (`DaySupersetHeading`) and a row per exercise, each drawing its part of one card (`_CardPart`).
  That drawing goes; the flat list and `SupersetList.moveRow` stay.
- **D4 Remove** is a plain bin in the quiet colour of the handle, still 48 dp. Red stays for
  "Delete day", which deletes stored data; removing an exercise takes effect only with Save.
- **D5 Add exercise** is the last row of the list with a plus, as in the live workout, and no
  longer competes with "Save changes".
- **D6 A dragged row** gets a fill and its shadow while it floats, because it moves over others.
- **D7 What stays:** the boxes of inputs and choices (name, focus, weekday, steppers, load, RIR),
  the small value chips and the artwork tile, which the day view has too, and both buttons
  at the end.

## Not in scope

The order and content of the controls, words, the weekday row's wrapping, the custom exercise
editor and other screens (no exercise cards there), stored data.

## Acceptance

- **A1** No exercise, superset or Add exercise row has a fill, outline or rounded corner at rest,
  closed or open. The page's background shows between the controls.
- **A2** Exactly one hairline stands between two neighbours of the day, none between the exercises
  of a superset, and one above and below Add exercise.
- **A3** Artwork of ordinary and superset exercises starts at the same place, 16 dp in. At 412 dp
  and normal text, sets with reps, RIR and one warm-up fit on one line.
- **A4** Opening, closing, More, removing, adding, the superset sheet, dragging an exercise, a
  superset and an exercise inside one, unsaved changes and Save work as before. A dragged row
  is readable over the rows below it.
- **A5** At 320 and 412 dp, text 1.0 and 2.0, in English, German, Spanish and Italian nothing
  overflows or is cut; targets are at least 48 dp; screen reader texts and order are unchanged;
  reduced motion moves nothing.
- **A6** Dark and light theme both hold A1 to A3.

## Tasks

- **T1 The flat day editor (A1 to A6).** `DaySlotCard` and `DaySupersetHeading` lose their surface;
  `DaySlotCard` becomes `DaySlotRow`, in a commit of its own. Owns
  `lib/ui/day_editor.dart`, `lib/ui/day_slot_card.dart` and their tests
  (`test/ui/{day_slot_card,day_editor_supersets,plan_layout}_test.dart`, renamed references in
  others). Work class: standard (UI), small. Checks: `analyze`, `format`, `test/ui test/layout
  test/theme test/catalog_ui test/shell`.
- **T2 Records.** The line rule in `app/AGENTS.md` names the day editor, the review row of the
  History and Progress plan is closed, [acceptance](../alkion/acceptance.md), this plan. Work
  class: docs.

One review of T1 against A1 to A6, with rendered pictures of both themes. Fixes get a check of
their diff. Then the owner looks at it on the phone.

Models: T1 Opus `medium`; review Sonnet `high`; T2 with the coordinator.

## Evidence so far

A trial of D1 to D6 on the base, not committed: rendered in the dark theme at 412 dp and at 320 dp with text 2.0,
nothing overflows. Of 351 tests around the editor 350 pass. The other one drags by a fixed
distance, which now covers one more, shorter row; it needs a distance taken from the rows.

## Task state

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| T1 Flat day editor | Done | `f44476b4`, `d0553693`, `4e294c7d`, `4590a563` | FAIL at `d0553693` (row height floor moved the open exercise; estimate too high; dragged fill; toggle height), fixed; re-check at `4590a563` PASS |
| T2 Records | Done | | |

Added while building: closed rows have a least height, so a tall row can be dragged up past a short
one. The dragged fill is `surface`, as in the reorder sheet.
Known: that height is kept while an exercise is open, so after adding exercises or an aborted drag it
can be out of date until one is closed or dropped in a new place. No stuck drag was seen.

Next: the owner's look at it on the phone, then the owner's word on publishing, after the supersets.
