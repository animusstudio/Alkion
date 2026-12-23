# Supersets and drop sets

2026-12-22 · Full lane (store migration, stored training data, sync bodies) · **Approved** 2026-12-23.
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
   that uses neither keeps its content, its sync body and its export byte for byte.

## Words

- **Part**: what one tap on the log bar logs. A warm-up, a working set's own values, or one drop.
- **Drop**: a lighter part done right after its set, without rest. It belongs to that set.
- **Superset**: two or more neighbouring exercises done in turns. The app uses this one word
  for any number of exercises.
- **Round**: in a superset, one set of each exercise with its drops. Outside a superset, one
  working set with its drops.
- **Open**: not logged yet.

## Behavior before this change

- A day is a flat list of items (`day_template_items`). A workout is a flat list of sets
  grouped into exercises by `sets.block_id`. Nothing relates two exercises, and a set holds
  one group of measurements (`alkion-catalog-set` version 2 in `sets.catalog_set_bytes`).
- One stored row is one set: set totals, weekly sets per muscle, "last time", records and
  `set_number` all rely on it. `set_number` runs exercise by exercise through the workout and
  is the only stored order of exercises.
- The log bar logs the tapped set, else the first open set from the top, exercise by exercise
  (`liveSet`, `_firstPending`). Every newly logged working set starts a rest of its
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

Those marked "owner" change what a person sees or what a number means. The owner approved
them as written on 2026-12-23.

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
  of strength. No study tests how to count a drop set; one is the careful choice.
- **S3 A superset is a shared ID.** `superset_id`, nullable text, on `day_template_items` and
  on `sets`. An exercise of a workout is its block (`block_id`), at the place of its first
  set, and all its sets carry the same ID: whoever writes a set gives it the ID of its
  exercise. One function reads it: neighbouring exercises with the same ID are a superset
  when there are at least two; any other ID means nothing, and an exercise whose sets
  disagree has none. An ID has a meaning only inside one day or one workout. There is no
  group record, name or size limit. Reading never rewrites; saving a day or finishing a
  workout writes no ID that forms no superset.
  *Why:* there is no second record to sync, merge or orphan, and a half-merged superset
  falls back to ordinary exercises with all their sets.
- **S4 Planned drops.** `target_drops`, nullable integer, on `day_template_items`: how many
  drops follow the exercise's last working set, 1 to 5; null is none. Any other number, and a
  number on an exercise that S9 offers no drops for, is kept and read as none.
- **S5 Migration 11** adds these three nullable columns and changes no row. Older builds
  refuse the newer store, as after every migration. `restorableUserVersion` stays 8. Restore
  treats the new columns, while null, as absent when it compares a backup with the current
  profile (`nullableCatalogColumns`), so an older backup shows no newer work that nobody did.

### The live workout

- **S6 One order.** The workout runs from top to bottom, exercise by exercise or superset by
  superset. A superset starts with the warm-ups of each exercise, then goes round by round:
  every exercise's set, each followed by its drops. One function gives this order, and the
  screen, the live part, the "Next" line, the notification and the rest all read it.
  The live part is the tapped one while it exists, else the first open one in this order.
  Without supersets and drops the order is today's.
  Finish does not use it: it still numbers sets exercise by exercise, because History, the
  summary and the export start a new exercise wherever the block changes.
- **S7 A set keeps its round.** Each working set of a superset holds a round number, in the
  draft and in the snapshot of a finish that Resume reads. An exercise has at most one set in
  a round, and its sets stand in the order of their rounds.
  - A planned set takes its position. "Add round" puts one new set of every exercise into one
    new round at the end.
  - A set added to one exercise alone, as "Change variation or equipment" does, goes into the
    first round after that exercise's last set.
  - When an exercise joins during a workout, its next open set goes into the current round,
    which is the first with an open set, else a new one. The sets after it follow round by
    round, and its earlier sets go into the rounds before; when those are too few, the
    superset's own rounds move later to make room.
  - Deleting a set changes no other set's round. Undo puts it back where it was. If its
    exercise has a set in that round by then, it becomes that exercise's last set, in a new
    round at the end. The screen numbers the rounds that exist, so a deleted round leaves no
    gap.

  *Why:* with "the third set is round 3", a partner that joins in round 2 would send the
  person back to round 1 and start the rest in the wrong place.
- **S8 One rest per round (owner).** A rest starts when a newly logged part leaves nothing
  open in its round. It lasts the longest of the rest settings of the exercises with a set in
  that round.
  - When something is still open, a running rest ends and the round *waits*: the rest row
    says "No rest" with one action, "Rest now", which starts that rest early.
  - It waits until a rest starts or a part of another round is logged, and only while one of
    its logged parts has an open one in its round. That can end without a log: a part is
    deleted or marked as not done, or an exercise is removed or leaves the superset. Then the
    rest starts for the round that now holds the last of its logged parts; when none of them
    is left, nothing starts.
  - Undo of a log or of a delete stops the rest it started and brings back what the rest row
    said before, but no rest that had been running, as today.
  - Warm-ups start and end no rest, as today. Waiting is not kept when the app is killed, nor
    which set started the running rest: a drop added to that set then leaves the rest running.

  Without supersets and drops every working set is a round of its own, so nothing changes.
- **S9 Drops while training.** The foot of the open part has "Add drop" when the exercise
  records a load and repetitions and the set is no warm-up. On an open set it adds a row
  below. On a logged one it opens the new drop; if that set's round started the running rest,
  the rest ends and the round waits. The log bar, Undo, Mark as not done and Delete work on a
  drop as on a set, with the same confirmation, so a planned drop is skipped by deleting it.
  A logged drop carries no value to other sets. The RIR strip of a set stays open while its
  drops are logged; a drop has none. Finish stores the logged drops of logged sets, and its
  question about sets not logged counts a set with an open drop as one.
- **S10 A drop opens with a value (owner: 20 %).** First come load and repetitions of the same
  drop of the same set in the last workout of that setup. When its external load is not
  lighter than the part before the drop, neither is used. Then an external load above zero
  opens at 80 % of the part before it in the displayed unit, rounded: to 2.5 kg or 5 lb when
  that is 20 kg or 40 lb or more, else to 1. If that is not lighter, it is one such step
  less, and never below 0. Any other load, and the repetitions, open as in the part before
  it. An open drop that nobody touched is worked out again whenever the part before it
  changes.
- **S11 Making a superset while training (owner).** The exercise menu gets a sixth row,
  "Superset with…", which reads "Edit superset" inside one; this amends D5. "Add set" reads
  "Add round" there. The row opens a sheet with the workout's other exercises: a tap adds one
  or takes it out, and closes the sheet. "Another exercise" adds one from the catalog. "Split
  the superset", or with three or more "Take this exercise out", undoes it. An added exercise
  moves to the end of the superset; one taken out moves to just below it; one that was in
  another superset leaves that. A superset of one ends.
  None of this changes a value, a log, a running rest or the plan; only a waiting round may
  end by it (S8). The live part stays live, as if it had been tapped, and the list stays on
  the superset just made.
- **S12 A superset is shown by round (owner).** One section holds a "Superset · Rest after
  each round" line, a row per exercise with its artwork, count and own menu, and then the
  rounds under small labels. A row names its exercise and values. RIR, a setup that differs
  and the mark of a top set or record stand as small text under the name. The open part looks
  as it does today. The exercises of a superset open and close together, and the section
  closes when all of it is logged. The reorder sheet gives a superset a heading with a
  handle that moves all of it; its exercises keep their own and move only inside it.
  *Why not the exercises below each other with a bracket:* every log would then jump to the
  other exercise, further than the screen shows, with its name scrolled away.
- The look follows the rules in `app/AGENTS.md`: hairlines and labels, no box, no colour per
  group, `Fold` for what opens, no bare duration.

### The plan

- **S13 The day editor.** The open exercise card has a "Superset" row with its partners or
  "None", which opens the same sheet, and under More a "Drops after the last set" stepper
  where S9 would offer drops. A superset is one card whose heading has a handle that moves
  all of it; its exercises keep their own and move only inside it. The day view shows a label
  and a bracket, and "2 drops" beside the other targets.
  A copied day has both. Starting a day copies its supersets and puts the planned drops on
  the last working set. A new field counts as an unsaved change (`daySnapshot`).

### After the workout

- **S14 History, summary and Resume.** Exercises of a superset that stand together are under
  a label and a bracket. A set's drops follow it, as in `60×8 ↓47.5×8 ↓37.5×7`. The History
  editor edits, adds and deletes drops and makes no supersets; that goes through Resume.
  A drop added in History opens as S10 says, without the last workout's value.
  Resume brings back the supersets, the rounds and the drops. A logged set has the drops of
  its stored row, then those that were open at the finish, as planned sets come back today. A
  set added in History comes back as a section of its own at the end, as today, in no
  superset on screen. It still has its exercise's `block_id`. So in a workout with a superset
  Finish gives the later of two sections with one `block_id` a new one; else moving that
  section, or the superset past it, would end the superset by S3.
- **S15 The history export stays version 2.** A set with drops gets `drops`, a list of
  measurements, and an exercise in a superset gets `superset`, its number in that workout. A
  workout without either exports as today.

### Sync

- **S16 Optional members, no new body version.** A split item may hold `superset_id` and
  `targets.drops`; a workout's set may hold `superset_id` and `drops`, a list of
  `{"measurements": {…}}`. The app sends them only when they hold something, and reads a
  missing member, null and an empty list alike, also when it compares two bodies. A set whose
  drops cannot be expressed travels as `stored_evidence`, whole.
  Protocol 7.8 asks for a new version when an older app could not carry a change through.
  That rule changes: a member that a body holds only when it uses a feature needs none,
  because an app that does not know it keeps that body aside by the first rule of 7.8, and
  every other body stays as it was.
  *Why not version 2:* a server that knows only version 1 may then judge the whole record by
  its edit time instead of merging it set by set, a merge of both versions needs a rule of
  its own, and an older app would be no safer than it is with an unknown member.
- **S17 Merging stays per item and set.** A drop is part of its set and a membership part of
  its item. When two devices change the same item or set, the later edit of it wins whole, as
  today: the other version of that one item or set, with its targets, drops or membership, is
  no longer in the record, and a superset left with one exercise ends. No other item or set
  is touched.
  *Use mine* works out the supersets of the whole record as they are after it, by the exercises
  they join. An exercise whose superset is the same on both sides keeps the ID it has. The user's
  own superset comes back whole where its exercises are all there side by side, also those the
  other phone alone had taken out; where the user had changed other values only, a superset of
  the other phone is left alone. A superset that still ends, or a new one, is always named, and
  no ID is left that joins nothing.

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
  a resume, and a backup with its host verification and restore. Malformed drops (not a list,
  over 20, a metric outside the set's profile) make the set unreadable evidence, treated as
  any unreadable set is today; nothing is rewritten.
- **A3** `60 kg × 8` with drops `47.5 × 8` and `37.5 × 7` counts one set in set totals and
  weekly sets, 1,122.5 kg in the summary, History and Progress alike, and `60 × 8` as top set,
  record and estimated maximum. A drop heavier than its set makes no record. A set with a drop
  that cannot be counted has unknown weight in all three.
- **A4** One ID on two separated exercises, on one exercise, or on some sets of an exercise
  reads as ordinary exercises in the day, the workout, History and the export. An exercise
  with two setups, or with a set added later in History, is one exercise. Reading writes
  nothing; saving the day drops an ID that forms no superset.
- **A5** Restoring a backup of schema 8, 9 or 10 onto an upgraded profile reports no newer work
  that came only from the migration. Restoring one with supersets and drops keeps them.

**Order and rest**

- **A6** The log order is right for: equal sets; unequal sets; drops in and outside a superset;
  warm-ups in a superset; a superset made after one logged set; a third exercise joining in
  round 2; a partner that is two sets ahead; a deleted set and its Undo, also when its round
  is taken by then; a new round after unequal sets; a set added to one exercise alone. After
  Finish, History, the summary and the export show each case exercise by exercise.
- **A7** In each case of A6 the rest starts exactly after the last part of a round and lasts
  the longest setting among that round's exercises. A waiting round ends as S8 says: by a
  log, by Rest now, by deleting its last open part, by removing or taking out its exercise, by
  a split; and without a rest when the only exercise logged in it is removed. With three
  exercises it goes on waiting while one of two logged ones leaves. Undo brings back what the
  rest row said before. Deleting an open part of a round that does not wait starts nothing.
  Skip and +30 s work as today, all of it also while a notification action is being saved.
- **A8** Without supersets and drops, the order, the rest, the draft's keys, the number of
  saves and the notification are as before; the present tests for them pass unchanged.
- **A9** After the app is killed in the middle of a round, the workout resumes with the same
  order, rounds, drops, values and live part. A finish by mistake in the middle of a round or
  a drop set, then Resume, gives the same order, rounds and open drops, also when a logged
  drop was deleted in History in between. A finish that is interrupted and retried stores
  each set and drop once.
- **A10** The log bar and the "Next" line name the same part, and the notification names that
  part's exercise. Inside a superset the "Next" line always names the exercise.

**Drops and supersets while training**

- **A11** A drop opens as S10 says in kilograms and pounds, follows the part before it until it
  is touched or logged, and for an external load above zero never opens at or above that part
  or below zero. Logging a drop changes no other set.
- **A12** Add drop is absent on warm-ups, where no load or no repetitions are recorded, and at
  20 drops. The RIR strip stays open while the set's own drops are logged. Finish leaves out
  open drops and every drop of a set that is not logged.
- **A13** Making, changing and splitting a superset changes no value, log, live part, running
  rest or plan, and starts a rest only for a waiting round. The sheet shows members,
  exercises in another superset and the other actions as S11 says.
- **A14** Reordering moves a superset as one and never separates it. Removing an exercise from
  a pair leaves an ordinary exercise with its sets. The exercises of a superset are always
  open or closed together, also after a start, a log and a resume.
- **A15** At 320 dp and 2.0 text in English, German, Spanish and Italian nothing is cut or
  overflows, targets are at least 48 dp, a screen reader hears round, exercise, set or drop,
  values and state in log order, and reduced motion moves nothing.

**Plan, History, sync**

- **A16** A day with supersets and drops saves, reopens, shows and starts as planned, and a
  copy of it in the repository has both. Changing only one of them counts as an unsaved
  change.
- **A17** History, the summary, the History editor and Resume show and keep both, also when a
  set was added in History and its section or the superset is moved after Resume. The export
  holds them as S15 says.
- **A18** Two devices exchange such records through the reference server unchanged. Edits that
  two History editors make to different sets, a drop on one and a value on the other included,
  are both kept. A conflict in one item or set keeps its later edit and leaves every other
  item and set as it was.
- **A19** The sync code of the baseline keeps the new example bodies aside, whole and marked,
  and still syncs the other records. Only workouts that name a day it never received wait for
  that day, as today.
- **A20** A body with a malformed `superset_id` (not text), `targets.drops` (not a whole
  number) or `drops` is refused whole and changes nothing. A stored column that a body neither
  carries nor names as local fails a test.
