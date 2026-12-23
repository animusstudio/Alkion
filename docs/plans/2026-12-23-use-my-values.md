# Use my values after a sync clash

Date: 2026-12-23. Lane: **Full** (sync, preservation of training data), as one document. Status:
**Approved** by the owner on 2026-12-23 (the behavior below; the design review checks the rules).
Parent: [development](../alkion/development.md).
Related: [sync engine](2026-12-21-sync-engine.md) (E6, E-A18, E-A19, E-A21; this plan replaces
its Restore my version), [sync protocol](../alkion/sync-protocol.md).
Written on `26ee17ca`. Branch `fix/use-my-values-20261223`.

## Outcome and evidence

After two phones changed the same record, the record shows "Updated from the server" and offers
**Restore my version**. Three faults, each reproduced with two profiles and the reference server:

1. **It deletes.** A row that only arrived by sync has no revision written on this phone.
   `restoreOwnRows` reads that as "did not exist" and writes it deleted: four of six sets of a
   workout, the items of a day, the setups of a custom exercise. The deletion then syncs.
2. **It undoes old corrections.** The other rows go back to this phone's last revision, however
   old. A set the other phone corrected long ago, settled since, gets its former value back.
3. **It shows without a loss.** Each phone changed a different set, the merge kept both, and the
   mark still appears, because a set edit also writes a revision of the workout's own row.

Afterwards the app speaks only when a value of the user's was really replaced, names the values,
and puts back exactly those.

## Behavior

- **No clash, no mark.** Changes to different sets or items that the server kept both show nothing.
  A record's own fields (a day's name and weekday) are one part: the server keeps one side's.
- **Mark:** "Changed on your other phone", where "Updated from the server" stands now.
- **Sheet:** what clashed, one block per clash: the thing ("Bench press, set 1"), **Now** with the
  value shown on the phone and **Yours** with the value it replaced, "Removed" for a side that has
  none. Then **Use mine** and **Keep what's there now**. One tap answers the whole list.
- **Use mine** writes the listed values back as a new local edit. Everything else in the record
  stays. There is no second confirmation: the list is the confirmation.
- **Keep what's there now** ends the matter: the mark goes and does not return for these values.
- **The offer lasts until the record changes again,** here or on another phone, as today.
- The words "Restore my version" leave the app.

## Decisions

- **D1 One rule for a clash,** in the engine, read by the mark, the sheet and the action. A row
  clashes when all hold: its last own revision is directly followed by its current one; this
  account's server wrote that one, in this epoch and with the version the record now has; the
  server never held the own revision (D5); and their contents differ. Stamps (`updated_at` and the
  like) are not content. No open change may exist for the record, as today. Settings read their
  own history, which knows versions but no epoch, by the same rule.
- **D2 Only clashing rows are written.** `restoreOwnRows` never writes another row and never
  deletes one for want of an own revision. The one exception is the superset ID of an item or set
  ([supersets S17](../specs/2026-12-22-supersets-and-drop-sets.md)). A row the user had removed is listed as removed and may
  be removed again.
- **D3 A record deleted elsewhere while edited here** comes back as it stood before: every row
  whose current revision is that removal (current version, deleted, live before) returns to the
  revision before it. No screen lists such a record today, so this is the engine's answer only. A
  hidden `duplicate` gets no offer: sent again it would be hidden again; its history stays.
- **D4 What was shown is what is written.** Use mine and Keep hold the engine's cycle fence
  (`_running`, as Use the server's version does), so version, held revisions and open changes stand
  still. The sheet passes the revisions it listed; the engine works the clash out again and
  refuses when anything differs, and the write itself compares row revisions (a setting: its
  latest position). A record in use (editor, running workout) is left alone, as today.
- **D5 Held revisions are complete.** `matched_revisions` is written today only after an `applied`
  answer and a first meeting, so an own change the server kept in a `merged` answer looks lost
  after the next correction. After every adopted server record it also gets the own revisions the
  record left standing. **Keep** adds the replaced ones: the list means "own revisions whose
  replacement needs no mark". Device-only, no migration, nothing is sent, a new epoch forgets it.
- **D6 Nothing hides.** A clashing value without a line of its own shows as "Other details", so
  the list never leaves out something Use mine would change. Changed places in a list
  (`position`, `set_number`) show as one line "Order" for the record.
- **D7 The offer ends** when a later server version replaces the record, as today. History keeps the
  replaced values.
- **D8 Use the server's version** stays for rejected changes and waiting copies; its text names Use
  mine instead of the old words.

## Not in scope

Choosing per value; an offer that outlives later changes of the record (needs a column); bringing back what the old action already deleted (it is still in
`record_revisions`); a way to reach a record deleted elsewhere; protocol, schema and server.

## Acceptance

- **A1** Workout received by sync, set 1 changed on both phones, set 3 only on the other: the
  sheet lists set 1 alone; Use mine gives set 1 mine, set 3 theirs, the rest unchanged, no set
  deleted, and both phones agree after the next syncs.
- **A2** The same on a workout logged on this phone whose set 5 the other phone corrected earlier:
  set 5 keeps the correction.
- **A3** Different sets or items that the server merged: no mark, and the action answers that there
  is nothing to use. The other phone then corrects the set changed here, and this phone downloads
  that: still no mark. The same correction made on both phones: no mark.
- **A4** A day (changed item, item added elsewhere, weekday), a custom exercise with its setups, a
  weigh-in, a goal and a setting each show the clash and bring back only the clashing values.
- **A5** One side removed a set the other edited: both orders list "Removed" on the right side, and Use
  mine gives what is listed.
- **A6** A record deleted elsewhere while edited here comes back whole (engine). A hidden duplicate
  gets no offer and nothing is sent.
- **A7** Keep removes the mark, writes no record revision and sends nothing; it stays away after a
  restart, a full check and another sync. A later clash marks again.
- **A8** The record changes between opening the sheet and the tap: nothing is written and the user
  is told; a tap during a running cycle or an open editor likewise. A weigh-in or goal whose place
  another live one took says so.
- **A9** An interrupted Use mine leaves the record whole, old or new. A lost answer after it
  creates no duplicate. With a "last arrival wins" server the phones still converge.
- **A10** First connection after the server went back, and Use the server's version over a rejected
  or unsent edit: listed and brought back by the same rule.
- **A11** The sheet shows weights as the screen behind it shows them, fits at 320 and 412 dp
  with text 1.0 and 2.0 in English, German, Spanish and Italian without cut words, scrolls when long, and
  reads in order with a screen reader. Targets are at least 48 dp.

## Tasks

- **T1 Engine (A1 to A10).** The clash rule, the read of clashes with both contents, Use mine and
  Keep, the mark's rule reading the same function; workouts, days, exercises, goals, weigh-ins,
  settings. Owns `lib/sync/` and `syncRecordNotes`, `test/sync/`, `test/ui/sync_record_notes_test.dart`. Extend
  the existing tests; those that pin the old behavior change with a reason. Work class: Opus `high`.
- **T2 Screen (A1, A5, A7, A8, A11).** Lines per kind of record from T1's contents with the
  existing formatters, sheet, mark, four languages. Owns `lib/ui/sync/`, ARB files,
  `test/ui/sync_activity_test.dart`, `test/layout`. Work class: Opus `medium`. After T1.
- **T3 Records.** `docs/alkion/{development,storage,sync-protocol,acceptance}.md`, the sync engine
  plan's note, this plan. Work class: docs.

Reviews: this design (Sonnet `high`), T1 (Sonnet `xhigh`), T2 (Sonnet `high`), one final review
of the range. Integrated checks: `analyze`, `format`, full `test`.

## Task state

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| Design | Done | | FAIL on `e124eba8` (7 findings: held revisions incomplete, duplicate loop, D3, D4), all settled in D1 to D6 |
| T1 Engine | Done | `2cd66025`..`5225e84c` | FAIL at `d3ee6aa1` (cost quadratic, answers not adopted, first meeting, check to write, equal numbers), fixed; final review below |
| T2 Screen | Done | `85e9dfa4`..`3951081b`, `3a9527a0` | FAIL at `85e9dfa4` (a tap without effect, editors, unknown values), fixed; re-check PASS |
| T3 Records | Done | | |
| Final review | PASS with findings at `c3dca5ff` | | Number of a removed set after a renumbering save; a false mark after a lost answer and an equal save; fixed in `6856290e`, `b32cbd3d`, re-check PASS |

Known: a stored catalog exercise with a non-default setup shows no mark in the Library (older than
this plan). Values an older build merged were never recorded, so a later correction of one may be
listed once. A row is compared whole: when one phone adds a set above others and the other phone
corrects one of the moved sets, that set is listed with both values although only its place was
changed here. After such a merge two sets can hold the same number, as before.

Next: publishing needs the owner's word.
