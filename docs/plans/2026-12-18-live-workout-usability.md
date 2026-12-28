# Live workout: fixes from the first real workout

2026-12-18 · Standard lane · **Done** 2026-12-21 (PR #67). **Approved** (owner, 2026-12-18: "I approve the plan"). Started on 2026-12-21 at the owner's word ("Ok, start"), on branch `feat/live-workout-usability-20261218` from `a7cf9cb8`, with three additions of the same day: A17, the removal named in D5 and the rail's contrast check in A15. T1 to T4 are implemented on that branch; not yet delivered. The owner trained with Alkion for the first time on 2026-12-18 and reported the findings below. Decisions D1, D6 and D10 are the owner's answers of the same day.

Parent: [Today and the live workout in the shared look](2026-12-17-today-ui.md), decision D10. Related: the [live set focus design](../superpowers/specs/2026-09-24-live-set-focus-design.md), the [workout usability brief](../alkion/workout-usability-brief.md) and the [glass study](../design/glass-study/README.md).

## Outcome and why

The live workout is harder to use than it was in Reps v0.18.1, although both have the same focused-set design. What differs, and what the owner saw:

- **An exercise with no history is empty.** Its rulers show `—`, its pending rows are blank and there is no reference line. Sets logged in this workout do not prefill the next ones, so the exercise stays empty to its last set. Reps opened every set with a value.
- **No thumbnail.** The live workout is the only exercise list without the artwork.
- **Too many menu rows, in the wrong order.** The exercise menu has eight rows and starts with three catalog rows; Add warm-up is in the set menu, where the owner could not find it.
- **An exercise that holds the next set cannot be collapsed**, so a workout's only exercise never can.
- **A set cannot be closed**, so there is no overview of the workout with everything closed.

After this plan every set opens with a value, the exercise header shows the artwork, one short menu holds the exercise's actions, and both an exercise and a set can be closed.

## Decisions

- **D1 A set never opens empty** (owner). The present order stays: the plan slot's value, the plan's fixed reps, the same-numbered set of the last session, the last session's top set. Two steps follow it:
  - *Carry forward.* When a set is logged, the still-untouched pending sets of the same kind in that exercise, whose value came from no plan and no history, take the logged set's values. A set added later takes them too.
  - *Seed.* With nothing else, repetitions open at the low end of the plan's rep range, or 8 when the plan has none, and the weight opens at 0 in the displayed unit. Only required measurements are seeded; an optional one stays unset. Other measurements stay unset as today.

  Where a pending set's value came from (the plan, history, a carried value or the seed) is kept with the set in the draft, so a resumed workout carries forward as it did before the app closed. A draft written before this plan has no such mark: a set that holds a value keeps it as a plan or history value, and a set that holds none is seeded or carried like a new one.

  A seeded or carried value that is logged is stored exactly as if it had been typed, like today's prefills. This replaces "missing values stay unset" in the usability brief for new sets only; stored evidence is never rewritten.
- **D2 Pending rows show their values**, dimmed, where they are blank today. This replaces the earlier owner decision that a pending set stays blank until logged.
- **D3 A first-time line.** Where the last-session line would be, an exercise with no earlier session in that setup says it is the first time.
- **D4 The exercise header shows the artwork** with the thumbnail the day view and History use, in the chosen body style, and the neutral tile where there is none. The set count moves to the start of the line under the name; when every set is done an accent check takes its place. The thumbnail is part of the header's tap.
- **D5 One exercise menu, five rows, each with an icon, in this order:** Add set, Add warm-up, Change execution/equipment (only where it shows today), Reorder exercises, Remove exercise. Add again, Use in this routine, Move up and Move down go. A long press on the header still opens reordering. The routine editor remains the place to save a setup to the routine, and Add exercise the way to add an exercise again. The plan-slot write that only Use in this routine called (`DayTemplateRepository.prepareSlotContext`) goes with the row, with its tests, if nothing else in `lib/` calls it.
- **D6 No set menu** (owner). No `⋯` on a set row or on the open set. The foot of the open set holds Delete set and, for a logged set, Mark as not done, with today's confirmation and Undo.
- **D7 Every exercise can be collapsed**, the one holding the next set and a workout's only exercise included. Moving on to a set in another exercise still opens that exercise. A resumed workout keeps the stored open and closed state.
- **D8 The open set can be closed.** A tap on its title row folds it into a row like the others; a tap on a row opens that set and makes it the log bar's set, as today. At most one set is open. Closing a set does not change which set the bar logs; that row is marked as next. Open or closed is in-memory state: a resumed workout opens its next set. After a log with the set closed, the next set stays closed.
- **D9 The log bar names the values when they are not on screen**: with the set closed or its exercise collapsed, the label carries the set's compact values. With the set open it reads as today.
- **D10 The open set is flat** (owner, 2026-12-18: "Go for flat"). No box, no fill and no outline: it is an inset section of its exercise, marked by a thin accent rail on its leading edge, with its rulers and text on the page like the rows around it. The rail takes the place of the outline as the open set's accent mark. This ends the live set's exception in the "lines by default" rule; inputs and floating surfaces keep theirs.
- **D11 Motion and words follow the app's rules.** A set opens and closes with `Fold`; nothing new moves. New and removed strings change in the four languages.

## Non-goals

- A floating tab bar and any glass surface. The owner deferred both on 2026-12-18 ("it needs a very deeper UI study and refactoring"); the tab bar stays docked. The glass study is kept as a starting point only.
- Supersets and drop sets. Swipe to delete. The header, the rest row and the position of the log bar.
- Any change to stored data, the draft's stored fields beyond what D1 needs, History editing or the summary.
- No device check in this plan; the owner looks at it on the phone.

## Acceptance

- **A1** An exercise with no history and no plan values opens every set with repetitions (the plan's low end, else 8) and weight 0 in the displayed unit; neither ruler shows `—`; the bar logs it without the "required" notice.
- **A2** After its first set is logged with changed values, its untouched pending sets of that kind show those values, and so does a set added afterwards. A touched set, and a set whose value came from the plan or from history, keeps its own.
- **A3** An exercise with plan values or history prefills exactly as before this plan.
- **A4** A pending row shows its values dimmed and a screen reader reads them with "not done"; logged rows are unchanged.
- **A5** The first-time line shows only where there is no last-session reference, in English, Italian, German and Spanish.
- **A6** Every exercise header shows the thumbnail or the neutral tile, the count under the name and the all-done check.
- **A7** The exercise menu holds exactly the rows of D5, in that order; Reorder is disabled with one exercise; Add warm-up adds a warm-up to that exercise.
- **A8** No set row and no open set has a `⋯`. Delete set and Mark as not done at the foot of the open set behave as the menu rows did: a logged set confirms first, Undo restores it, and the bar moves to the next set.
- **A9** A header tap opens and closes any exercise, the one with the next set and a single exercise included; the state is announced, and it survives a resume.
- **A10** A tap on the open set's title row closes it and a tap on a row opens it; at most one is open; closing does not change the bar's set. With every exercise collapsed the workout is a list of headers.
- **A11** With its set closed or its exercise collapsed, the bar's label carries the values, and a tap logs exactly those. A value still being typed or a ruler still gliding is settled first, as today.
- **A12** The rest row's and the notification's next-set line name the same set and values as the bar, seeded and carried values included.
- **A13** No removed string or unused key stays in the four languages. At 320 dp width and 2.0 text scale, in the four languages, nothing on the live workout overflows or is cut, and every tap target is at least 48 dp.
- **A14** The set's open and close use `Fold` and are instant under reduced motion; the fold, motion-source and live rebuild-budget tests pass.
- **A15** The open set has no bordered or filled container; its accent rail is its one mark, in both themes, and it is still told apart from the rows by a screen reader as today. The rail's contrast against the page is at least 3:1 in both themes, the check the outline had.
- **A16** `make -C app analyze`, `make -C app format` and `make -C app test` pass.
- **A17** A workout in progress that was saved by the build before this plan resumes with every stored value, the set order and the open and closed exercises unchanged; its pending sets that held no value open seeded, or carried after a log; a workout saved by this plan's build resumes with the same values and the same carry-forward as before the app closed.

## Tasks

| Task | Work class | Owns | Acceptance | Focused check |
| --- | --- | --- | --- | --- |
| T1 Values | standard | `lib/session/catalog_set_defaults.dart`, the set-building, logging and draft-reading parts of `lib/session/active_session_controller.dart`, their tests | A1 to A3, A17 | `make -C app test TEST='test/session test/data'` |
| T2 Header and menu | standard (UI) | the header of `lib/session/exercise_block.dart`, the two menus in `lib/session/active_session_screen.dart`, the write named in D5 in `lib/data/day_template_repository.dart`, the ARB keys of D5, their tests | A6, A7, A9, A13 | `make -C app test TEST='test/session test/catalog_ui test/layout test/l10n'` |
| T3 Rows and the open set | standard (UI) | `lib/session/set_line.dart`, `live_set_card.dart`, the sets of `exercise_block.dart`, `log_set_bar.dart`, the live-set state of the controller, the ARB keys of D3 and D6, their tests | A4, A5, A8, A10 to A15 | `make -C app test TEST='test/session test/layout test/theme test/l10n'` |
| T4 Docs | docs | `docs/alkion/acceptance.md`, `docs/alkion/workout-usability-brief.md`, an addendum to the live set focus design, the live-workout rules in `app/AGENTS.md`, this plan | all | `make -C app analyze` |

One implementer at a time in one worktree, in the order T1, T2, T3, T4: T2 and T3 share `exercise_block.dart`. One review per task.

## Risks

- **A set at 0 kg can be logged with one tap** on an exercise the user has never done. D9 keeps the values in view on the bar; the owner accepted the seed.
- **Closing sets changes the screen's central state.** The log bar, the rest row's "Next" line and the notification's next-set line all read the same set today; T3 keeps one source for it and only adds whether its editor is open.
- **The thumbnail adds an image to every header.** The live workout has a rebuild budget; A14 keeps its test.

## Checks

After T4: `make -C app analyze`, `make -C app format`, `make -C app test TEST=--concurrency=2`. Results go below as `command → result` at a commit.

## Task state

- Plan written 2026-12-18 on `a7cf9cb8`; approved by the owner the same day, with D10 changed to the flat open set.
- Started 2026-12-21 at the owner's word, on `feat/live-workout-usability-20261218`. Added the same day: A17 (the draft keeps where a value came from, and older drafts resume unchanged), the removal of the unused plan-slot write under D5, the rail's contrast check in A15.
- T1 Values done 2026-12-21: `7dfb8d87` (seed and carry, marks per metric in the draft), `4f3588ee` (A1, A2, A3, A17 tests, the `a7cf9cb8` draft fixture), `c07950ce` (tests that expected an empty new set). The screen passes the displayed unit to the controller (one line in the live header). `make -C app analyze` → no issues; `make -C app format` → 0 changed; `make -C app test TEST='test/session test/data'` → +1186; `make -C app test TEST=--concurrency=2` → +5841 ~6 at `c07950ce`.
- T2 Header and menu done 2026-12-21: `4ea90aac` (the five-row exercise menu, Add warm-up out of the set menu; Add again, Use in this day, Move up and Move down, their keys in the four languages, and `DayTemplateRepository.prepareSlotContext` with its execute branch and test go), `8578e851` (the header's artwork or neutral tile, the count or accent check under the name), `2fd8446e` (any exercise closes; `ActiveSessionController.setExpanded` saves it with the draft; an edit that moves the live set into another exercise opens it; logging does not scroll to a closed exercise's card), `e7bf64a7` (the scroll pin). `make -C app analyze` → no issues; `make -C app format` → 0 changed; `make -C app test TEST='test/session test/catalog_ui test/layout test/l10n test/data'` → +1818; `make -C app test TEST='test/shell test/theme test/alkion'` → +1337, at `e7bf64a7`.
- T1 review fixes 2026-12-21: `fc7d612a` (a seed fills only the required measurements, so an optional load or duration stays unset; D1 says so), `c16dba58` (added sets and exercises seed in the displayed unit, a resumed set keeps a held value and seeds only the missing one, a log never carries a value that is not valid). Each new test fails under its mutation.
- T3 Rows and the open set done 2026-12-21: `643e80d4` (the controller keeps in memory whether the live set is open; the bar's set stays `liveSet`), `29f47eb4` (the log bar names the values when the set is closed or its exercise collapsed; the rest row reads the same text), `e5183627` (pending rows show their values dimmed and read them with "not done"; the open set is flat, marked by the accent rail, opens and closes on a `Fold` and closes on its title row; Delete set and Mark as not done at its foot, no set menu; the first-time line; `sessionSetOptions` goes, `sessionDeleteSet` and `sessionFirstTime` come in the four languages), `1aa1b6c4` (a seeded load moves to the displayed unit before the bar, the rows and the rest row print it). At `29f47eb4` alone `test/session/log_set_bar_test.dart` does not compile (it already uses the open set's signature of `e5183627`).
- T2 review fixes 2026-12-21: `7dabdf7d` (a set added to a closed, finished exercise above the live one opens it), `a6342c74` (the unused `moveBlock` goes, its tests use `moveBlockTo`), `a889c1b9` (a closed `Fold` holds no keyboard focus), `5f4d47e8` (the header tap settles a gliding ruler; the header fixture holds a warm-up), `c3abde82` (a comment on the kept `catalogSlotContextSet` kind). Each new test fails under its mutation.
- Checks at `1aa1b6c4` (`42ea1a51` after it only corrects a test comment; analyze, format and that test file were run again): `make -C app analyze` → no issues; `make -C app format` → 0 changed; `make -C app test TEST='test/session test/layout test/theme test/l10n'` → +1274; `make -C app test TEST='test/shell test/alkion test/widgets test/catalog_ui test/data'` → +2575 ~1; `make -C app test TEST=--concurrency=2` → +5939 ~6.
- T4 Docs done 2026-12-21: `app/AGENTS.md` (the open set is flat with its rail, out of the bordered-box rule; the live set's editor and an exercise's sets in the `Fold` list, a closed fold holds no focus; the new `commitPendingInput()` callers; rules for values, the live set and the exercise menu; the known limits), an addendum to the [live set focus design](../superpowers/specs/2026-09-24-live-set-focus-design.md) with its body corrected, the [usability brief](../alkion/workout-usability-brief.md), a host-only entry in [acceptance](../alkion/acceptance.md), and the [Today plan](2026-12-17-today-ui.md) marked Done. Docs only.

Next: final checks, owner approval of the range, publication.
