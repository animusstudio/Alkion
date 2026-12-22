# Supersets and drop sets

Status: **Proposed** 2026-12-22, Full lane (store migration, stored training data, sync bodies).
Nothing is implemented. Spec: [supersets and drop sets](../specs/2026-12-22-supersets-and-drop-sets.md).
Branch `feat/supersets-drop-sets-20261222`, from `390fd3f8`; it takes in current `main` before T1.

## Outcome

A person can plan supersets and drop sets in a training day, make or change them in the
middle of a workout, and find them again in History. The rest starts after a whole round. A
day or workout without either behaves, and is stored and sent, exactly as today.

Decisions (S1 to S17), boundaries and acceptance (A1 to A20) are in the spec.

## Owner decisions

| | Question | Recommended | Instead |
| --- | --- | --- | --- |
| O1 (S12) | How does a superset look while training? | By round: the next set is always just below | By exercise, with a bracket; every log jumps to the other exercise |
| O2 (S2) | What does a set with two drops count for? | One set; the drops add to lifted weight; records look at the first part only | Each drop as a set: totals and weekly targets grow |
| O3 (S11, S9) | Where are the actions? | A sixth row in the exercise menu, and "Add drop" at the open set's foot; both amend the short menu of 2026-12-18 | The Plan editor only |
| O4 (S10) | What does a new drop open with? | Last time's drop, else 20 % less, rounded to a weight one can load | The set's own load, to turn down by hand |
| O5 (S8) | How long is the rest after a round? | The longest rest setting among its exercises | The rest setting of the round's last exercise |
| O6 (S4) | Where can drops be planned? | After the last working set, 1 to 5 | On any set, with a set-by-set plan editor |

## Tasks

T1 comes first. T2, T4 and T6 then own disjoint files and may run side by side, and so may T3
and T5 after them. T4 adds every new string of this plan, in the four languages, so no other
task edits the ARB files except T3 for a correction.

- **T1 Stored data and counting (S1 to S5; A1 to A5).** `drops` in set evidence with its
  limits; one method that changes a set's metrics or selection and keeps its drops, used at
  every place that builds changed evidence today; the lifted weight of a set with drops in
  all three readers; migration 11; the two columns of a plan item and the one of a set
  through the repositories, the workout writer and copying a day; the pure function that
  reads supersets, in its own file; restore's comparison and the backup verifier for
  schema 11. Owns `lib/domain/catalog_execution.dart`, a new `lib/domain/supersets.dart`,
  `lib/data/{models,progress_repository,day_template_repository,session_repository,session_writer}.dart`,
  `lib/store/schema.dart`, `lib/recovery/`, `tool/alkion_store_recovery.dart`,
  `docs/alkion/{storage,backup,recovery}.md`, their tests, and the evidence constructor calls
  elsewhere in `lib/` (mechanical). Work class: full. Checks: `test/data test/alkion/store
  test/alkion/recovery test/alkion/domains`, `make -C app alkion-store-recovery`,
  `make -C app alkion-verify-backup` on a schema 11 backup.
- **T2 Order, rounds, rest and drops in the live workout (S6 to S10, the actions of S11; A6 to
  A14).** The order as a pure function over the draft, in its own file, with the cases of A6
  as a table test; the live part and the next part; rounds, joining, leaving, adding a round;
  drops: add, value, log, undo, not done, delete, restore; the rest decision, moved from the
  screen into the controller; the draft's new optional keys; starting from a day, Resume,
  Finish and its question. Owns `lib/session/active_session_controller.dart`, a new
  `lib/session/workout_order.dart`, `lib/session/{resume,catalog_set_defaults,session_manager}.dart`,
  `lib/data/catalog_load_history.dart`, the rest and log calls in
  `lib/session/active_session_screen.dart`, their tests. Work class: standard, the hardest
  task here. Checks: `test/session test/data`.
- **T3 The live workout screen (S9, S11, S12; A7, A10, A12 to A15).** The superset section by
  round, drop rows, Add drop, the sixth menu row, Add round, the "No rest" state of the rest
  row, the reorder sheet with groups, the list's place after grouping, screen reader texts.
  Owns the screen and row files of `lib/session/` that T2 does not, a new
  `lib/session/superset_section.dart`, their tests. Work class: standard (UI). Checks:
  `test/session test/layout test/theme test/l10n`.
- **T4 The day editor and the day view (S13, the sheet of S11; A13, A16).** The Superset row
  and the shared sheet, the drops stepper, the superset card and its reordering, copying and
  the unsaved-changes check, the day view's bracket and chips, the link icon, the strings.
  Owns `lib/ui/{day_editor,day_slot_card,day_view,slot_summary,slot_modes,editor_guard}.dart`,
  a new `lib/widgets/superset_sheet.dart`, `lib/theme/alkion_icon.dart` with its asset,
  `lib/l10n/*.arb`, their tests. Work class: standard (UI). Checks: `test/ui test/layout
  test/l10n`.
- **T5 History, summary and export (S14, S15; A17, and A3 on screen).** Drops after their set
  and the superset bracket in History and the summary; drops in the History editor; the
  export. Owns `lib/ui/{history_screen,catalog_history_editor}.dart`,
  `lib/session/session_summary_screen.dart`, `lib/catalog_ui/catalog_set_format.dart`,
  `lib/export/`, `docs/alkion/exports.md`, their tests. Work class: standard (UI). Checks:
  `test/ui test/catalog_ui test/alkion/export test/data`.
- **T6 Sync (S16, S17; A18 to A20).** The members in both body formats, read and written; the
  protocol's sections 7.2, 7.3 and 7.8, its schemas and examples; the test that finds a
  stored column no body carries or names; two devices through the reference server; one run
  of the new examples against the baseline's sync code, recorded here. Owns
  `lib/sync/bodies/`, `docs/alkion/sync-protocol.md`, `docs/alkion/sync-protocol/`,
  `test/sync/`. Work class: full. Checks: `test/sync test/sync_wire`,
  `node docs/alkion/sync-protocol/validate.cjs`.
- **T7 Records and the phone.** `app/AGENTS.md` (the exercise menu, the live part, the
  verifier's range), [acceptance](../alkion/acceptance.md), this plan. Then, at the owner's
  word, a build on the phone. Work class: docs.

Integrated checks before the final review: `make -C app analyze`, `make -C app format`, the
full `make -C app test`, `make -C app alkion-store-recovery`, the protocol's `validate.cjs`.

## Risks

- **The store cannot go back.** After the first start of a build with this plan, older builds
  refuse the profile. A backup made and verified just before the install is a condition of
  the phone check.
- **The order is the centre of the live workout.** The log bar, the "Next" line, the
  notification and the rest follow it. It becomes one pure function with a table of cases,
  and today's tests for workouts without supersets stay as they are (A8).
- **A reader that forgets drops shows too little weight.** Three readers exist today; A3 runs
  one workout through all of them.
- **First new members in a released sync body.** Builds from before this plan keep such a
  record aside until they are updated; they do not lose it. A19 proves it with their code.
- **Drops and memberships that meet in a merge.** The later edit of an item wins and may end
  a superset (S17). The exercises and all their sets stay.
- **By round is a new kind of list.** Long workouts, large text and narrow screens are in A15;
  how it feels between two machines only the phone check shows.

## Gates

The owner answers O1 to O6 and approves this plan before T1. One independent design review
before that, one review per task, one final review of the whole range. Publication, the
backup and the phone install each wait for the owner's word.

## Phone check

With the owner's own build and a verified backup: a day with a superset and planned drops,
one workout from it, a superset made in the middle, a drop added after a logged set, a
planned drop skipped, the app killed in the middle of a round, History and one sync. Notes
go into acceptance.

## Task state

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| Design review | Pending | | |
| T1 Stored data and counting | Not started | | |
| T2 Order, rounds, rest, drops | Not started | | |
| T3 Live workout screen | Not started | | |
| T4 Day editor and day view | Not started | | |
| T5 History, summary, export | Not started | | |
| T6 Sync | Not started | | |
| T7 Records and the phone | Not started | | |

Next: design review, then the owner's answers and approval.
