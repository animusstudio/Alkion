# Startup and draft saving

Status: **Done** 2026-12-15. Approved by the owner 2026-12-14 (Full lane: store open integrity check, catalog verification, draft
durability). Design review passed after two revisions. Spec: [startup and draft saving](../specs/2026-12-14-startup-draft-saving.md).
Branch `perf/startup-draft-saving-20261214`, started from the
[fast navigation](2026-12-14-fast-navigation.md) branch after its T2 (both change
`lib/main.dart`) and delivered after it.

## Outcome

Cold start on a year of data stops waiting on three full hashes of the store and on a catalog
check that starts late and decodes its files twice; a ruler drag in a live workout stops
writing the draft on every tick. On the host with the synthetic year the open of the runtime
takes 1.67 to 1.77 s today, of which about 1.1 s is hashing and 0.4 to 0.5 s the catalog check;
the expected result is about 0.3 to 0.4 s. The phone numbers come from the timing build of the
fast navigation plan.

Decisions (S1 to S8), boundaries and acceptance IDs (A1 to A18) are in the spec. The owner
decided on 2026-12-14: byte comparison instead of the hashes, the catalog check started at
process start, a moving unlogged value saved on the one second delay, and no skipping of the
loading mark without device evidence.

## Tasks

T1 and T3 touch disjoint files and may run side by side; T2 follows T1 only because both are
reviewed against the same startup record.

- **T1 Store open detector (S1 to S3; A1 to A8).** Capture main, WAL and SHM by copy; validate
  the WAL from the capture; replace both `_verifyCaptured` calls by the bounded comparison
  with the file-type recheck; remove the hash pass; thread the test-only callback through the
  open, the pool recovery path and the worker; add the negative tests; move the recovery
  tool's source-change case onto the callback; update `docs/alkion/storage.md`. Owns
  `lib/store/local_store.dart`, its preflight and recovery tests,
  `tool/alkion_store_recovery.dart`, `docs/alkion/storage.md`. Full lane. Checks: the A2 to A8
  tests, `make -C app alkion-store-recovery`, the store and recovery suites, the open time on
  the synthetic year recorded.
- **T2 Catalog check in parallel, one decode (S4, S5; A9 to A12).** Start the load at process
  start and keep its result for the first runtime open; build the bundle from the verified
  decoded values. Owns `lib/main.dart` (startup order only),
  `lib/catalog/catalog_loader.dart`, `lib/catalog/catalog_public_bundle.dart`, the muscle
  bundle builder they call, their tests. Full lane. Checks: equality of the loaded catalog
  with the current loader on the bundle and every fixture, every existing refusal fixture,
  the isolation tests, the counter test.
- **T3 Draft saving (S6, S7; A13 to A18).** The value-change entry on the controller and its
  two callers; the manager's handling of a value tick; the timer that is not pushed back and
  copies when it fires; the save before finish preparation. Owns
  `lib/session/session_manager.dart`, the save scheduling in
  `lib/session/active_session_controller.dart`, the two call sites in
  `lib/session/active_session_screen.dart`, the logged cue in
  `lib/session/confirmed_set_feedback.dart`, their tests and the notification mirror tests.
  Full lane. Checks: write-count tests for A13 and A14, the end-and-reopen tests for A15 on a
  real SQLite store, lifecycle tests for A16, the mirror cases of A17.
- **T4 Phone record.** The coordinator repeats the cold start and ruler drag records with the
  timing build on the synthetic year and writes them here, with what remains of startup. The
  owner then decides whether skipping the loading mark (spec S8) is worth its own change.

Integrated checks before delivery: `make -C app analyze`, `make -C app format`, the full
`make -C app test`, `make -C app alkion-store-recovery`.

## Design review

Independent review of the first draft on 2026-12-14: revise, with no objection to the three
owner decisions. What changed in the spec because of it:

- The WAL is validated from the capture, not from the source before the capture; otherwise a
  WAL changed in between would be inspected without validation (S2).
- The capture is defined (all three copies complete, lengths equal the inventory), and a
  missing capture is a refusal (S1). The statement on which refusal wins was corrected (A6).
- The test hook is a parameter that crosses the worker boundary; a static cannot (S3). The
  recovery tool's existing source-change case relied on hashing time and moves onto it.
- A value tick is named by the caller instead of guessed, and it leaves the manager's refresh
  bookkeeping alone, so a notification refresh already under way is not dropped (S6).
- The timer is not pushed back by later ticks. With a plain debounce a ten second drag would
  have saved nothing until it stopped, against the one second bound the owner accepted (S7).
- Finish keeps preparing before any await and settles an owed value on the persistence tail
  before its commit (S6); current-behaviour statements corrected; several acceptance items
  reworded to be testable and five cases added.

The re-check of that revision passed the store and catalog parts and asked for three more
changes to the saving rules, all made: a value tick must not advance the save epoch or it
would drop its own timed save; an owed value must get a timer again after callbacks unfreeze,
or it could stay unsaved past the one second bound; and the finish wording above. It also
asked for a defined refusal when a copy has the wrong length and a clearer file-type rule (S1).

Confirmed from the code by the review: nothing outside the preflight uses the digest; SQLite
never opens the source during the preflight; copying the state when the timer fires breaks no
existing case; the bundled catalog loader already returns its errors as a result.

Not checked by the review and owed in T1 or T3: where temporary storage lives on Android and
whether the system can trim it mid-open; whether any screen watches the stored draft row and
would now lag by up to a second.

## Risks

- Integrity code: a mistake in the comparison could accept a changed store. The negative tests
  at every boundary and the unchanged existing suites are the guard.
- Durability: the bounded loss in A15 is the accepted cost; anything beyond it is a defect.
- The catalog change touches verification that an earlier plan kept unchanged on purpose;
  results must stay equal on every fixture.

## Gates

The owner approved on 2026-12-14. One review per task and one final review of the whole range. No
device install or publication without the owner's word.

## Task state

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| Design review | Done | `178a2322`, `74ee1cf3`, `0ff159cd` | REVISE on the first draft; three saving findings on the second; PASS on the third |
| T1 Store open detector | Done | `3ac18ca9`..`f47cbb5c`, `1f2a768b`..`deab3e22` | PASS with minors, fixed; re-check PASS with minors |
| T2 Catalog check | Done | `391fc0dc`..`9dfd0e53`, `2492db81`..`2be61d42`, `f430c45e`..`850ac908` | PASS with minors, fixed (tests and documents only) |
| T3 Draft saving | Done | `383d44e1`, `c4a21bca`, `cb4311dc`..`ebd36326`, `ae9605fb`, `7d47975f` | PASS with minors, fixed; re-check PASS with minors |
| Final review | Done | `5f18c985`..`15f1fef2`; fixes `b7af8e34`..`7d47975f` | PASS with findings, fixed; re-check PASS with minors |
| T4 Phone record | Done | Phone record of 2026-12-15, below | Not a code change |

Notes:

- Fast navigation is merged in through its live screen fixes (`77fb4bac`).
- T1 on the host, seven runs each: the synthetic year (27 MB) opens in 92 to 134 ms, median
  109 (was 621 to 684, median 665); a 61 MB synthetic store in a median of 106 ms (was
  1,266). Not measured on a phone.
- T1 adds three test-only hook points before each copy, beyond the two the specification
  names, and reports two refusal-order consequences of running the final checkpoint only
  when a capture exists; both go to the task review.
- Owed from the design review, answered in part: the inspection copies live under the
  system temporary directory, on Android most likely the app's code cache; whether the
  system can trim it during an open is not confirmed. A capture that disappears is refused
  and the store bytes stay untouched.

- T1 review, 2026-12-15: the reviewer's own 2,420 cases over file lengths, positions and both
  checkpoints all refused or opened as specified; 21 mutations, two survivors that are
  second safeguards. Its host timing of the synthetic year: median 60 ms against 563 ms.
  The specification now names the five hook points, the code a failed copy reports, and a
  vanished inspection directory as a refusal rather than a cleanup error.

- T1 fixes: an inspection directory already gone at cleanup leaves the refusal standing; the
  captured WAL is told from the source WAL by tests in both directions; SHM lengths around
  a word and a chunk and replaced captures are committed tests (214 in the detector file).
- Fast navigation is merged in again through its T4 fixes before T3, which shares the
  workout controller with it.

- T1 re-check: 20 cases of the inspection directory removed or replaced at each hook point
  all refused and left nothing behind. The wording on a source that cannot be read is
  corrected: it keeps its file system error at the last comparison only. Untested: the
  existence check that keeps a cleanup error when the directory is still there.
- T3 on the host, with a notification active: a ten second drag of 100 ticks makes 10 draft
  saves and no notification post (was 100 saves and 100 posts); a logged set writes as
  before. Nothing watches the stored draft row, so no screen lags. Found in T3 and closed by its
  fixes: the logged cue polled owed saves and could be late if another ruler moved within
  about 120 ms of a log. Typed values and the effort chip on an unlogged set count as value ticks.

- T3 review: the bound is one second plus the write itself; 38 mutations, 29 killed, 7
  redundant guards, 2 test gaps to close. Typed values, removing an optional metric and the
  effort chip on an unlogged set share the one second window with the ruler; the owner is
  told. The logged cue waits on any owed save, so a tick within about 100 ms of a log delays
  it; it is to follow the logged set's own save.
- T2 on the host (test runner, real bundle): each file hashed and decoded once (the three
  large files were hashed and decoded twice); the load takes a median of 292 ms (was 352
  to 376); 50 accepted catalogs and 488 refusals equal the record taken before the change.
  The duplicated work measured about 60 ms, not the 250 ms the specification's background
  estimated. Started early, the first open of an empty profile takes 341 ms against 375 ms;
  the overlap is bounded by the store open, which T1 made short.

- T3 fixes: a set logged while any save is writing is pinned by store tests; the logged cue
  follows the write that contains the logged set (a tick 60 ms after the log no longer
  delays it); a refused save on leaving the screen is reported once; the timed interval
  has its own name. The live rebuild counts are unchanged.
- T2 review: 18 checks walked old against new; the record passes on the unchanged code at
  `391fc0dc` and was not edited after; a relaunch after a failure before the open must
  load afresh and had no test. On a first start the loaded catalog is held until the
  first-start screen is replaced.

- T2 fixes: a launch that fails before any open, then Try again, loads afresh (tested); the
  first open claims the started load also when it fails before the catalog (tested); a
  source test keeps raw decodes and hashes out of `lib/catalog`; the decoded entry points'
  own checks are tested. `main()` and the two connection choices pass the started load by
  source text only: driving them needs a seam the app does not have.

- T3 re-check: nothing to fix; six scratch tests on real SQLite agree with the committed
  ones and the rebuild counts are unchanged. Held by reading only: the cue's count is taken
  when the state is copied, and a replayed draft is not treated as current.
- Integrated checks at `15f1fef2`: `make -C app test` → 5,406 passed, 19 skipped;
  `make -C app alkion-store-recovery` → PASS (36 cases); `make -C app analyze` and
  `make -C app format` → clean.
- Final review of `5f18c985`..`15f1fef2`: no defect found that loses a logged set, opens a
  changed store or accepts a refused catalog; A1 to A18 each have a test that matches
  their words. To fix: the tests that keep the store check off the UI isolate no longer
  fail when it is moved onto it (the work is now too short for their threshold); the A1
  source test's name claims more than it scans (WAL validation still reads the captured
  WAL whole, as before this change); two launch tests need a root guard and a cleanup that
  cannot mask a failure; two catalog entry points reached only from tests are unmarked;
  the timing log's `store` and `catalog` phases now overlap, so the phone record needs the
  load's own duration. Tests to add: a timed write held across the selection upgrade, and
  a typed value driven as a tick on the screen. Left as recorded: the end of the app in
  A15 is a close and reopen on the host, not a killed process; A16 drives the session
  manager, not the runtime's observer; no runtime-level backup or close test has a value
  owed.
- For the owner, residual: a kill during a drag can lose up to about a second of an
  unlogged set's edits plus one write; a failed timed save is retried on the next tick,
  the next immediate event or leaving the app; a full or trimmed cache refuses the open
  and leaves the store untouched; the gain on a phone is not measured.

- Final review fixes (`b7af8e34`..`7d47975f`): the three tests that keep the store check
  off the UI isolate now read, through the preflight hook, which isolate each of the five
  points ran on, and fail when the check is run inline (their control writes about 0.55 GB
  to the temporary directory); the source test is named for what it scans; the file mode
  launch tests skip as root and unlock before cleanup; the timing build logs the started
  load's own duration on a line of its own (`started-catalog-load`), because the open
  line's `store` and `catalog` phases overlap; a timed write held across the selection
  upgrade and a typed value and the effort chip on the screen have tests. Not done: the
  muscle and browse bundles' bytes entry points stay unmarked, since the analyzer refuses
  a test-only member called from another test-only member.
- Re-check of the fixes: no defect; every mutation it tried fails the test meant for it.
  Not exercised: the root skip, and the effort chip's assertion on its own.
- Integrated checks at `7d47975f`: `make -C app test` → 5,415 passed, 19 skipped;
  `make -C app alkion-store-recovery` → PASS; `make -C app analyze` and
  `make -C app format` → clean. Host evidence is in [acceptance](../alkion/acceptance.md).

- Phone record, 2026-12-15: the owner's Android 17 phone at 120 Hz, the synthetic year
  (183 workouts), local release builds with the timing flag, driven over adb. Before is
  fast navigation at `863f284f`, after is this branch at `ceec5340`. Four cold starts
  each, median (range) in ms:

  | | Before | After |
  | --- | --- | --- |
  | Open of the runtime, total | 2,295 (2,129 to 2,329) | 842 (797 to 887) |
  | Store check | 1,043 (1,038 to 1,046) | 208 (190 to 251) |
  | Wait for the catalog | 1,113 (997 to 1,143) | 525 (509 to 585) |
  | First frame of the app since `main` | 2,391 (2,223 to 2,430) | 931 (884 to 981) |
  | Launch time reported by Android | 1,282 (1,273 to 1,286) | 451 (446 to 489) |
  | The catalog load on its own | not logged | 817 (801 to 846) |

  What remains of startup is the catalog load: it takes about 0.8 s on the phone (0.29 s
  on the host) and the open now ends when it does, so the host estimate of 0.3 to 0.4 s
  was too low. The loading mark is on screen for under a second. Every launch opened the
  store through the copy and the two checkpoints, so the temporary directory works on
  this phone; trimming during an open was not provoked. Tab changes, History and Progress
  on this build are within the spread of the fast navigation record. No crash, ANR or
  error screen.
- Ruler drag, second pass the same day, three scripted runs per build from a cold start:
  the worst build during a 3 s drag is 4.9 ms on this branch (2.9 to 8.6) and 4.9 ms on
  fast navigation (4.6 to 5.7); starting a workout 51.1 ms against 52.1; logging a set
  19.4 ms against 16.9. So the drag was already free of build work after fast
  navigation, and the fewer draft saves (10 for 100 ticks, counted on the host) do not
  show in frame times; they were never on the build path. The phone ran some of these
  runs at 60 Hz and the mode was not logged per run, so frame counts and raster times
  are not compared. The frame lines missing from the first pass were all there in the
  second (stream and dump captures agree); why they were missing was not found.
- Decided by the owner on 2026-12-15 (S8): the loading mark stays; with the first frame
  at about 0.9 s skipping it would save little. The catalog load of about 0.8 s on the
  phone is the larger remaining cost and has no plan yet.

Next: nothing in this plan. The catalog load of about 0.8 s on the phone has no plan yet.
