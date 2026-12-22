# Supersets and drop sets

2026-12-22 · Full lane (store migration, stored training data, sync bodies) · **Proposed**.
Plan: [supersets and drop sets](../plans/2026-12-22-supersets-and-drop-sets.md).
Baseline: `390fd3f8`, schema version 10. An interactive mockup and a comparison with other
workout apps, both of 2026-12-22, are kept outside this tree.

## Outcome

1. A person can do two or more exercises as a superset: one set of each, then one rest. They
   can plan it in a training day or make it in the middle of a workout, and change or undo it
   at any time.
2. A person can log a drop set: a set followed at once by lighter parts, each with its own
   load and repetitions. Drops can be planned after an exercise's last set, or added to any
   working set while training.
3. History, the summary, the export, backups and sync keep both. A day, a workout or a set
   that uses neither is stored, sent and exported byte for byte as today.

## Words

- **Part**: what one tap on the log bar logs. A warm-up, a working set's own values, or one drop.
- **Drop**: a lighter part done right after its set, without rest. It belongs to that set.
- **Superset**: two or more neighbouring exercises done in turns. The app uses this one word
  for any number of exercises.
- **Round**: in a superset, one set of each exercise with its drops. Outside a superset, one
  working set with its drops.

## Behavior before this change

- A day is a flat list of items (`day_template_items`). A workout is a flat list of sets
  grouped into exercises by `sets.block_id`. Nothing relates two exercises, and a set holds
  one group of measurements (`alkion-catalog-set` version 2 in `sets.catalog_set_bytes`).
- One stored row is one set: set totals, weekly sets per muscle, "last time", records and
  `set_number` all rely on it.
- The log bar logs the tapped set, else the first set not logged from the top, exercise by
  exercise (`liveSet`, `_firstPending`). Every newly logged working set starts a rest of its
  exercise's length (`_restSecondsFor`, `startRestAfterLog`).
- Three readers add up lifted weight, all from `catalogWorkingLoad`:
  `CompatibilityCoverage.sets`, `historyVolumeOf` and the exercise volume in
  `lib/data/progress_repository.dart`.
- An app keeps a downloaded record aside, whole and marked, when it holds a member the app
  does not know (`unknownBodyMembers`). A server stores a body as sent and keeps members it
  does not know, also when it merges ([sync protocol](../alkion/sync-protocol.md) 6.4, 7.8).
- The [live workout rules of 2026-12-18](../plans/2026-12-18-live-workout-usability.md) fix
  five rows in the exercise menu (D5) and allow no menu on a set (D6).

## Decisions

Those marked "owner" change what a person sees or what a number means. Each states the
recommendation; the owner answers before any implementation.

### Stored data

- **S1 A drop lives inside its set.** Set evidence gets an optional `drops`: an ordered list,
  each entry holding `metrics` in the form the set's own metrics have. A drop has no
  selection, RIR, warm-up mark or stored ID; its set's selection says how it is measured. A
  set holds at most 20. The member is written only when a set has drops, so
  `alkion-catalog-set` keeps its versions (1 in the draft, 2 in the store) and every other
  set keeps its bytes. A reader that does not know the member refuses the set as unreadable
  evidence, as today for any unknown key.
  *Why not one row per drop:* everything that counts a row as a set would need a filter, and
  each forgotten one would count one drop set as several sets, or restart the rest between
  drops. A reader that forgets drops inside a set shows too little weight and nothing else.
- **S2 What a set with drops counts for (owner).** One working set wherever sets are counted.
  Lifted weight is the set's own load × repetitions plus that of each drop, by the rule of
  `catalogWorkingLoad`; if the set or one of its drops cannot be counted, the set's weight is
  unknown, never partly counted. The top set, records, the estimated one-repetition maximum
  and "last time" read only the set's own values: a drop is done tired, so it is no measure
  of strength. The studies agree on no other set count for drop sets.
- **S3 A superset is a shared ID.** `superset_id`, nullable text, on `day_template_items` and
  on `sets`, where every set of an exercise carries the same value. One function reads it:
  neighbouring exercises with the same ID are a superset when there are at least two; any
  other ID means nothing, and an exercise whose sets disagree has none. An ID has a meaning
  only inside one day or one workout. There is no group record, name or size limit. Reading
  never rewrites; saving a day or finishing a workout writes no ID that forms no superset.
  *Why:* there is no second record to sync, merge or orphan, and a half-merged superset
  falls back to ordinary exercises with all their sets.
- **S4 Planned drops.** `target_drops`, nullable integer, on `day_template_items`: how many
  drops follow the exercise's last working set, 1 to 5; null is none. Any other value, and a
  value on an exercise that S9 offers no drops for, is kept and read as none.
- **S5 Migration 11** adds these three nullable columns and changes no row. Older builds
  refuse the newer store, as after every migration. `restorableUserVersion` stays 8. Restore
  treats the new columns, while null, as absent when it compares a backup with the current
  profile (`nullableCatalogColumns`), so an older backup shows no newer work that nobody did.

### The live workout

- **S6 One order.** The workout runs from top to bottom, exercise by exercise or superset by
  superset. A superset starts with the warm-ups of each exercise, then goes round by round:
  every exercise's set, each followed by its drops. One function gives this order, and the
  screen, the live part, the "Next" line, the notification and the rest all read it.
  The live part is the tapped one while it exists, else the first one not logged in this
  order. Without supersets and drops the order is today's.
- **S7 A set keeps its round.** Each working set of a superset holds a round number, in the
  draft only. A planned set takes its position. "Add round" puts one new set of every exercise
  into one new round. When an exercise joins a superset during a workout, its next open set
  goes into the current round, which is the first with an open set, else a new one. Its
  earlier sets go into the rounds before that; when those are too few, the superset's own
  rounds move later to make room.
  Deleting a set changes no other set's round. The screen numbers the rounds that exist, so
  a deleted round leaves no gap. A finished workout stores no rounds; Resume numbers them by
  position again.
  *Why:* with "the third set is round 3", a partner that joins in round 2 would send the
  person back to round 1 and start the rest in the wrong place.
- **S8 One rest per round (owner).** A rest starts when a newly logged part leaves nothing
  open in its round. It lasts the longest of the rest settings of the exercises with a set in
  that round. When something is still open, a running rest ends and the rest row says "No
  rest" with one action, "Rest now", which starts that rest early. Warm-ups start no rest, as
  today. Undoing a log stops the rest it started and brings none back, as today. Without
  supersets and drops every working set is a round of its own, so nothing changes.
- **S9 Drops while training.** The foot of the open part has "Add drop" when the exercise
  records a load and repetitions and the set is no warm-up. On an open set it adds a row
  below; on a logged one it opens the new drop, and ends the running rest if that set's round
  started it. The log bar, Undo, Mark as not done and Delete work on a drop as on a set, with
  the same confirmation. Deleting the last open part of a round that is waiting starts its
  rest: that is how a person skips a planned drop. The RIR strip stays with the set. Another
  variation or equipment for a set keeps its open drops with new opening values, or removes
  them when it records no load or no repetitions. Finish
  stores the logged drops of logged sets, and its question about sets not logged counts a set
  with an open drop as one.
- **S10 A drop opens with a value (owner: 20 %).** First the same drop of the same set in the
  last workout of that setup. Else, for an external load above zero, 80 % of the part before
  it in the displayed unit, rounded to 2.5 kg or 5 lb from 20 kg or 40 lb up and to 1 below,
  and at least one such step lighter; any other load opens as the part before it.
  Repetitions open as the part before it. A computed drop follows the part before it until it
  is touched or logged. A value from the last workout does not.
- **S11 Making a superset while training (owner).** The exercise menu gets a sixth row,
  "Superset with…", which reads "Edit superset" inside one; this amends D5. "Add set" reads
  "Add round" there. The row opens a sheet with the workout's other exercises: a tap adds one
  or takes it out, and closes the sheet. "Another exercise" adds one from the catalog. "Split
  the superset", or with three or more "Take this exercise out", undoes it. An added exercise
  moves to the end of the superset; one taken out moves to just below it; one that was in
  another superset leaves that. A superset of one ends. None of this changes a value, a log,
  the live part, the running rest or the plan, and the list stays on the superset just made.
- **S12 A superset is shown by round (owner).** One section holds a "Superset · Rest after
  each round" line, a row per exercise with its artwork, count and own menu, and then the
  rounds under small labels. A row names its exercise and values. The open part looks as it
  does today. The section folds as one, and folds when all of it is logged. The reorder sheet
  shows a superset as one item with its own handle; its exercises move only inside it.
  *Why not the exercises below each other with a bracket:* every log would then jump to the
  other exercise, further than the screen shows, with its name scrolled away.
- The look follows the rules in `app/AGENTS.md`: hairlines and labels, no box, no colour per
  group, `Fold` for what opens, no bare duration.

### The plan

- **S13 The day editor.** The open exercise card has a "Superset" row with its partners or
  "None", which opens the same sheet, and under More a "Drops after the last set" stepper
  where S9 would offer drops. A superset is one card with one handle; its exercises move only
  inside it. The day view shows a label and a bracket, and "2 drops" beside the other targets.
  Copying a day copies both. Starting it copies the supersets and puts the planned drops on
  the last working set. A new field counts as an unsaved change (`daySnapshot`).

### After the workout

- **S14 History, summary and Resume.** Exercises of a superset stand together under a label
  and bracket. A set's drops follow it, as in `60×8 ↓47.5×8 ↓37.5×7`. The History editor
  edits, adds and deletes drops, keeps the superset of an exercise it adds a set to, and
  makes no supersets; that goes through Resume, which brings back both.
- **S15 The history export stays version 2.** A set with drops gets `drops`, a list of
  measurements, and an exercise in a superset gets `superset`, its number in that workout. A
  workout without either exports as today.

### Sync

- **S16 Optional members, no new body version.** A split item may hold `superset_id` and
  `targets.drops`; a workout's set may hold `superset_id` and `drops`, a list of
  `{"measurements": {…}}`. The app sends them only when they hold something, and reads a
  missing member, null and an empty list alike. A set whose drops cannot be expressed travels
  as `stored_evidence`, whole. Protocol 7.8 gains one rule: a member that a body holds only
  when it uses a feature may be added without a new version, because an app that does not
  know it keeps that body aside by the first rule of 7.8 and every other body stays as it was.
  *Why not version 2:* a server that knows only version 1 may then judge the whole record by
  its edit time instead of merging it set by set, a merge of both versions needs a rule of
  its own, and an older app would be no safer than it is with an unknown member.
- **S17 Merging stays per item and set.** A drop is part of its set and a membership part of
  its item, so one server rule covers them. If one device groups two exercises while another
  edits one of them, the later edit of that item wins and the superset may end; no set, drop
  or target is lost.

## Not in scope

- Rest-pause, myo-reps, cluster sets, and a set type per set. Planned drops on other sets.
- A rest of its own per superset or between exercises. A setting for the drop percentage.
- A remembered superset outside a day. Suggestions of what to pair.
- Making or splitting supersets in History without Resume.
- Numbers a server computes from the bodies. Until a server reads `drops`, a drop set counts
  there with its own values only.

## Boundaries

Everything works offline and without an account. New columns live in tables keyed by profile,
and no query leaves the profile. Fixtures are synthetic. The store migration is forward only.

## Acceptance

**Data**

- **A1** A schema 10 store with a synthetic year opens at 11 with every row's existing columns
  unchanged. Its days and workouts give the same sync bodies and the same export, byte for
  byte, and nothing is marked as changed or sent again.
- **A2** Drops come back exactly as entered (text, unit, order) after a finish, a History edit,
  a resume, and a backup with its host verification and restore. A stored set with malformed
  drops (not a list, over 20, a metric outside its profile) is unreadable evidence: the rest
  of the workout still shows and nothing is rewritten.
- **A3** `60 kg × 8` with drops `47.5 × 8` and `37.5 × 7` counts one set in set totals and
  weekly sets, 1,122.5 kg in the summary, History and Progress alike, and `60 × 8` as top set,
  record and estimated maximum. A drop heavier than its set makes no record. A set with a drop
  that cannot be counted has unknown weight in all three.
- **A4** One ID on two separated exercises, on one exercise, or on some sets of an exercise
  reads as ordinary exercises in the day, the workout, History and the export. Reading writes
  nothing; saving the day drops the ID.
- **A5** Restoring a backup of schema 8, 9 or 10 onto an upgraded profile reports no newer work
  that came only from the migration. Restoring one with supersets and drops keeps them.

**Order and rest**

- **A6** The log order is right for: equal sets; unequal sets; drops in and outside a superset;
  warm-ups in a superset; a superset made after one logged set; a third exercise joining in
  round 2; a partner that is two sets ahead; a deleted set; a new round after unequal sets.
- **A7** In each case of A6 the rest starts exactly after the last part of a round and lasts
  the longest setting among that round's exercises. Rest now, Skip, +30 s, Undo and deleting
  the last open part behave as S8 and S9 say, also while a notification action is being saved.
- **A8** Without supersets and drops, the order, the rest, the draft's keys, the number of
  saves and the notification are as before; the present tests for them pass unchanged.
- **A9** After the app is killed in the middle of a round, the workout resumes with the same
  order, rounds, drops, values and live part. A finish that is interrupted and retried stores
  each set and drop once.
- **A10** The log bar and the "Next" line name the same part, and the notification names that
  part's exercise. Inside a superset the "Next" line always names the exercise.

**Drops and supersets while training**

- **A11** A drop opens as S10 says in kilograms and pounds, follows a changed or carried set
  until it is touched or logged, and never opens at or above its set for an external load.
- **A12** Add drop is absent on warm-ups, where no load or no repetitions are recorded, and at
  20 drops. Finish leaves out open drops and every drop of a set that is not logged.
- **A13** Making, changing and splitting a superset changes no value, log, live part, running
  rest or plan. The sheet shows members, exercises in another superset and the other actions
  as S11 says.
- **A14** Reordering moves a superset as one and never separates it. Removing an exercise from
  a pair leaves an ordinary exercise with its sets.
- **A15** At 320 dp and 2.0 text in English, German, Spanish and Italian nothing is cut or
  overflows, targets are at least 48 dp, a screen reader hears round, exercise, set or drop,
  values and state in log order, and reduced motion moves nothing.

**Plan, History, sync**

- **A16** A day with supersets and drops saves, reopens, copies, shows and starts as planned.
  Changing only one of them counts as an unsaved change.
- **A17** History, the summary, the History editor and Resume show and keep both. The export
  holds them as S15 says.
- **A18** Two devices exchange such records through the reference server unchanged. Edits of
  different sets, or a drop on one device and a value of another set on the other, are both
  kept. S17's conflict loses no set, drop or target.
- **A19** The sync code of the baseline keeps the new example bodies aside, whole and marked,
  and still syncs the other records.
- **A20** A body with a malformed `superset_id`, `targets.drops` or `drops` is refused whole and
  changes nothing. A stored column that a body neither carries nor names as local fails a test.
