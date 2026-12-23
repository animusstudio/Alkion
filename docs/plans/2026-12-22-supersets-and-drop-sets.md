# Supersets and drop sets

Status: **Done** 2026-12-23. Approved by the owner 2026-12-23 with the recommended answer to each of O1 to O6.
Full lane (store migration, stored training data, sync bodies). Spec: [supersets and drop sets](../specs/2026-12-22-supersets-and-drop-sets.md).
Branch `feat/supersets-drop-sets-20261222`, from `390fd3f8`; it takes in current `main` before T1.

## Outcome

A person can plan supersets and drop sets in a training day, make or change them in the
middle of a workout, and find them again in History. The rest starts after a whole round. A
day or workout without either behaves, and is sent and exported, exactly as today.

Decisions (S1 to S17), boundaries and acceptance (A1 to A20) are in the spec.

## Owner decisions

The owner took the recommended column on 2026-12-23.

| | Question | Recommended | Instead |
| --- | --- | --- | --- |
| O1 (S12) | How does a superset look while training? | By round: the next set is always just below | By exercise, with a bracket; every log jumps to the other exercise |
| O2 (S2) | What does a set with two drops count for? | One set; the drops add to lifted weight; records look at the first part only | Each drop as a set: totals and weekly targets grow |
| O3 (S11, S9) | Where are the actions? | A sixth row in the exercise menu, and "Add drop" at the open set's foot; both amend the short menu of 2026-12-18 | The Plan editor only |
| O4 (S10) | What does a new drop open with? | Last time's drop, else 20 % less, rounded to a weight one can load | The set's own load, to turn down by hand |
| O5 (S8) | How long is the rest after a round? | The longest rest setting among its exercises | The rest setting of the round's last exercise |
| O6 (S4) | Where can drops be planned? | After the last working set, 1 to 5 | On any set, with a set-by-set plan editor |

## Tasks

T1 comes first. T2, T4 and T6 then own disjoint files and may run side by side. T3 follows T2
and T4. T5 needs only T1 and runs beside T3. Each task adds the strings it uses, in the four
languages, because a test fails on a string no code uses. T2 and T6 need none; T3 and T5 use
different key prefixes, and the ARB files are joined when the second one is merged.

- **T1 Stored data and counting (S1 to S5; A1 to A5).** `drops` in set evidence with its
  limits; one method that changes a set's metrics and keeps its drops, used at every place
  that builds changed evidence today; the lifted weight of a set with drops in all three
  readers; migration 11; the two columns of a plan item and the one of a set through the
  repositories, the workout writer, a set added in History and a copied day; the pure
  function that reads supersets by block, in its own file; restore's comparison and the
  backup verifier for schema 11. Owns `lib/domain/catalog_execution.dart`, a new
  `lib/domain/supersets.dart`,
  `lib/data/{models,progress_repository,day_template_repository,session_repository,session_writer}.dart`,
  `lib/store/schema.dart`, `lib/recovery/`, `tool/alkion_store_recovery.dart`,
  `docs/alkion/{storage,backup,recovery}.md`, their tests, and the evidence constructor calls
  elsewhere in `lib/` (mechanical). Work class: full. Checks: `test/data test/alkion/store
  test/alkion/recovery test/alkion/domains`, `make -C app alkion-store-recovery`,
  `make -C app alkion-verify-backup` on a schema 11 backup.
- **T2 Order, rounds, rest and drops in the live workout (S6 to S10, the actions of S11; A6 to
  A14).** The order as a pure function over the draft, in its own file, with the cases of A6
  as a table test; the live part and the next part; rounds: joining, leaving, adding, a set
  for one exercise, Undo; drops: add, value, log, undo, not done, delete, restore; one open
  state per superset; the rest decision with the waiting round, moved from the screen into
  the controller; the new optional keys of the draft and of the finish's snapshot; starting
  from a day, Resume, Finish and its question. Owns `lib/session/active_session_controller.dart`,
  a new `lib/session/workout_order.dart`,
  `lib/session/{resume,catalog_set_defaults,session_manager}.dart`,
  `lib/data/catalog_load_history.dart`, the rest and log calls in
  `lib/session/active_session_screen.dart`, their tests. Work class: standard, the hardest
  task here. Checks: `test/session test/data`.
- **T3 The live workout screen (S9, S11, S12; A7, A10, A12 to A15).** The superset section by
  round, drop rows, Add drop, the sixth menu row, Add round, the "No rest" state of the rest
  row, the RIR strip during drops, the reorder sheet with groups, the list's place after
  grouping, screen reader texts. Owns the screen and row files of `lib/session/` that T2 does
  not, a new `lib/session/superset_section.dart`, its strings, their tests. Work class:
  standard (UI). Checks: `test/session test/layout test/theme test/l10n`.
- **T4 The day editor and the day view (S13, the sheet of S11; A13, A16).** The Superset row
  and the shared sheet, the drops stepper, the superset card and its reordering, the
  unsaved-changes check, the day view's bracket and chips, the link icon. Owns
  `lib/ui/{day_editor,day_slot_card,day_view,slot_summary,slot_modes,editor_guard}.dart`,
  a new `lib/widgets/superset_sheet.dart`, `lib/theme/alkion_icon.dart` with its asset, its
  strings, their tests. Work class: standard (UI). Checks: `test/ui test/layout test/l10n`.
- **T5 History, summary and export (S14, S15; A17, and A3 on screen).** Drops after their set
  and the superset bracket in History and the summary; drops in the History editor; the
  export. The text of drops is a function of its own: `catalogSetCompact` stays as it is,
  because the live rows and the log bar use it. Owns
  `lib/ui/{history_screen,catalog_history_editor}.dart`,
  `lib/session/session_summary_screen.dart`, `lib/catalog_ui/catalog_set_format.dart`,
  `lib/export/`, `docs/alkion/exports.md`, its strings, their tests. Work class: standard
  (UI). Checks: `test/ui test/catalog_ui test/alkion/export test/data test/l10n`.
- **T6 Sync (S16, S17; A18 to A20).** The members in both body formats, read, written and
  compared; the protocol's sections 7.2 and 7.3, the version rule of 7.8 replaced, its
  schemas and examples; the test that finds a stored column no body carries or names; two
  devices through the reference server; one run of the new examples against the baseline's
  sync code, recorded here. Owns `lib/sync/bodies/`, `docs/alkion/sync-protocol.md`,
  `docs/alkion/sync-protocol/`, `test/sync/`. Work class: full. Checks: `test/sync
  test/sync_wire`, `node docs/alkion/sync-protocol/validate.cjs`.
- **T7 Records and the phone.** `app/AGENTS.md` (the exercise menu, the live part, the
  numbering at Finish, the verifier's range), [acceptance](../alkion/acceptance.md), this
  plan. Then, at the owner's word, a build on the phone. Work class: docs.

Models: T1, T2, T3 and T6 Opus `high`; T4 and T5 Opus `medium`; T7 Sonnet `medium`. Reviews:
Sonnet `xhigh` for T1, T2, T6 and the final one, Sonnet `high` for the others.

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
- **First new members in a released sync body.** An app from before this plan keeps such a
  record aside until it is updated; it loses nothing (A19). A phone that never had the day
  also waits with every workout started from it. So every phone gets the new build before
  the first superset or drop is saved.
- **Two devices changing one exercise.** Grouping edits every exercise of the superset, and
  the later edit of an item wins whole, as today (S17). A change made to one of them on
  another device before the next sync is then replaced, targets included.
- **By round is a new kind of list.** Long workouts, large text and narrow screens are in A15;
  how it feels between two machines only the phone check shows.

## Gates

The owner answers O1 to O6 and approves this plan before T1. One independent design review
before that, one review per task, one final review of the whole range. Publication, the
backup and the phone install each wait for the owner's word.

## Phone check

With the owner's own build and a verified backup: a day with a superset and planned drops,
one workout from it, a superset made in the middle, a drop added after a logged set, a
planned drop skipped, the app killed in the middle of a round, a finish by mistake with
Resume, History and one sync. Notes go into acceptance.

## Design review

2026-12-22 on `03b87bd2`: FINDINGS, 10 blocking and 8 minor. Each was checked against the code
and all of them held. The storage and sync model stayed. What changed:

- Finish keeps numbering sets exercise by exercise (S6), and an exercise is its block (S3).
- The live part survives a change of a superset (S11), and the exercises of one open and
  close together (S12).
- Rounds survive a finish and Resume, and every way to add or restore a set has a round (S7).
- What a waiting round is, what ends it and what Undo does (S8).
- One rule for the value of an untouched drop, never above the part before it (S10); a drop
  carries nothing, and the RIR strip stays open during drops (S9).
- What Resume does with drops (S14). Here the plan differs from the reviewer's proposal: open
  drops come back like open sets do, instead of being dropped.
- Merging and unreadable sets are described as they are today, without promises the code
  does not keep (S17, A2, A18, A19). The version rule of the protocol is replaced (S16).
- Strings per task, and T5 after T3.

Not taken: leaving out "Take this exercise out", and leaving out last time's drop as an opening
value, which is the owner's question O4.

Second look, at the changes of `945317c6`: 1 blocking and 3 minor, all in the wording of four
rules, and all of them held. Fixed: when a waiting round goes on and when it ends, also with
three exercises (S8); the order of an exercise's sets after an Undo (S7); last time's drop
counts whole or not at all (S10); a set added in History, then Resume (S14). For the last one
Finish gives the section its own ID, instead of a move as proposed, because moving the
superset past that section does the same harm. Third look, at the changes of `2433ef91`: PASS.

## Task state

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| Design review | Done | `945317c6`, `2433ef91` | FINDINGS on `03b87bd2` and `945317c6`, PASS on `2433ef91` |
| T1 Stored data and counting | Done | `1dfbb90e` to `698a9642`, fixes to `88aec777` | FINDINGS (1 blocking, 3 minor) on `698a9642`; three fixed and checked, the fourth is T6 |
| T2 Order, rounds, rest, drops | Done | `f2b2ce4f` to `7571d99a`, fixes to `6039b0b9` | FINDINGS (4 minor) on `7571d99a`; fixed and checked |
| T3 Live workout screen | Done | `2cb011c8` to `ca9e0f38`, fixes to `451737e9` | FINDINGS (4 minor) on `ca9e0f38`; fixed and checked |
| T4 Day editor and day view | Done | `0b50924b` to `664993b2`, fixes to `fe8ded67` | FINDINGS (2 minor) on `664993b2`; fixed and checked. Later found while building T3: a superset did not move up past one exercise; fixed in `d7689ce9`, `2f37f988` |
| T5 History, summary, export | Done | `37ccda15` to `1a598eec`, fixes in `5a347d5f` | FINDINGS (2 minor) on `1a598eec`; fixed and checked |
| T6 Sync | Done | `ad0f9fc5`, `89a58889`, fixes in `06ce2f97` | FINDINGS (3 minor) on `89a58889`; fixed and checked |
| T7 Records and the phone | Done; installed on a phone and looked at by the owner, not yet used in a real workout | `1ce25646` and later | |

Baseline run (A19), 2026-12-23: the sync code of `390fd3f8` kept the new day and workouts aside
whole, marked `unknownBody`, and synced the other records; a plain workout that names the day
waited. The same store opened by `89a58889` then took both in.

Integrated checks at `aa7a70db`: all PASS, figures in the [acceptance](../alkion/acceptance.md).

Final review of `390fd3f8..1ce25646`: FINDINGS, three minor, all wording in the documents, fixed; no
product fault. It followed one workout from the plan to a second device and a restored backup.

With *Use mine* (main at `88c67ed6`) merged in, a review of the two together at `af7f44ac` was
FAIL: after two devices changed the same superset, *Use mine* could end one both agree on, end one
without naming it, or leave an ID that joins nothing. Fixed by one rule for the whole record (S17)
in `9afce0a4`, tests in `8926b857`; re-check at `8684f7bb` PASS.

Known, all minor and after two devices changed the same superset:

- *Use mine* gives an exercise its old place back too. After a reorder on the other device that
  can end that device's superset although only a value was changed here; the sheet names it.
- If the superset change made here was on an exercise that did not clash itself, such as adding a
  third one, it is neither offered nor named, and the other device's superset stays.
- In a workout, an untouched exercise can count differently on the device that made the workout
  and on the one that received it, so *Use mine* can offer to bring a member back on one only.
- A swap of two members inside a superset is listed as a change of that superset.

Next: the first real workout with a superset and a drop set.
