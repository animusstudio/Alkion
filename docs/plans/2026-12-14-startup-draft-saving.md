# Startup and draft saving

Status: Proposed 2026-12-14 (Full lane: store open integrity check, catalog verification, draft
durability). Spec: [startup and draft saving](../specs/2026-12-14-startup-draft-saving.md).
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

Decisions, boundaries and acceptance IDs (A1 to A17) are in the spec. The owner decided on
2026-12-14: byte comparison instead of the hashes, the catalog check started at process start,
a moving unlogged value saved by the one second delay, and no skipping of the loading mark
without device evidence.

## Tasks

T1 and T3 touch disjoint files and may run side by side; T2 follows T1 only because both are
reviewed against the same startup record.

- **T1 Store open detector (S1 to S3; A1 to A7).** Copy main, WAL and SHM as the capture;
  replace both `_verifyCaptured` calls by a bounded chunked comparison of source and capture;
  remove the capture hash pass; add the test hook and the negative tests; update the wording
  in `docs/alkion/storage.md`. Owns `lib/store/local_store.dart`, its preflight and recovery
  tests, `docs/alkion/storage.md`. Full lane. Checks: the new A2 to A4, A6 and A7 tests,
  `make -C app alkion-store-recovery`, the store and recovery suites, the open-time guard on
  the synthetic year.
- **T2 Catalog check in parallel, one decode (S4, S5; A8 to A11).** Start the load at process
  start and hold its result or error for the existing await; let the bundle be built from the
  verified decoded values. Owns `lib/main.dart` (startup order only),
  `lib/catalog/catalog_loader.dart`, `lib/catalog/catalog_public_bundle.dart`, their tests.
  Full lane. Checks: equality of the loaded catalog with the current loader on the bundle and
  every fixture, every existing refusal fixture, the unhandled-error isolation tests, a count
  test for one hash and one decode per file.
- **T3 Draft saving (S6, S7; A12 to A17).** The manager flushes at once only for the events
  the spec lists; a value tick on an unlogged set leaves the save to the debounce and does not
  refresh the notification; the debounce copies the state when it fires. Owns
  `lib/session/session_manager.dart`, the save scheduling in
  `lib/session/active_session_controller.dart`, their tests and the notification mirror
  tests. Full lane. Checks: write-count tests for A12 and A13, the kill-and-reopen tests for
  A14 on a real SQLite store, lifecycle tests for A15, the mirror suite.
- **T4 Phone record.** The coordinator repeats the cold start and ruler drag records with the
  timing build on the synthetic year and writes them here, with what remains of startup. The
  owner then decides whether skipping the loading mark (spec S8) is worth its own change.

Integrated checks before delivery: `make -C app analyze`, `make -C app format`, the full
`make -C app test`, `make -C app alkion-store-recovery`.

## Questions for the design review

- Is anything outside the preflight relying on the captured digest, or on SHM not being
  copied into the inspection directory?
- Does the comment "the autosave writes the state it was scheduled for" protect a case that
  S7 breaks, such as a state change that does not notify?
- Which controller notifications must count as immediate under S6 beyond those listed, and how
  does the manager tell them from a value tick without guessing?
- Can an early catalog failure be held without the zone reporting it, on the worker isolate
  path as well?

## Risks

- Integrity code: a mistake in the comparison could accept a changed store. The negative tests
  at every boundary (A2 to A4) and the unchanged existing suites are the guard.
- Durability: the bounded loss in A14 is the accepted cost; anything beyond it is a defect.
- The catalog change touches verification that an earlier plan kept unchanged on purpose;
  results must stay equal on every fixture.

## Gates

Design review of the spec, then owner approval, before T1. One review per task and one final
review of the whole range. No device install or publication without the owner's word.

## Task state

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| Design review | Open | | |
| T1 Store open detector | Open | | |
| T2 Catalog check | Open | | |
| T3 Draft saving | Open | | |
| T4 Phone record | Open | | |

Next: design review of the spec, then owner approval.
