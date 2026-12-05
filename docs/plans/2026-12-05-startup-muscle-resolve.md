# Muscle resolution off the UI isolate

Status: Approved by the owner 2026-12-05 (Standard lane). Branch
`perf/startup-muscle-resolve-20261205`, stacked on the
[storage footprint](2026-12-05-storage-footprint.md) branch and delivered after it.

## Outcome

Opening the app on a year of training must not freeze. On the owner's device
(storage footprint build 913f7108, the restored synthetic year), Today still
freezes when it appears after the initial load, and the reveal animation
stutters before it ends. The freeze was there before the storage work. It
is not the startup ANR that T6b fixed.

Cause: `CatalogExecutionRepository.resolveMuscles` reads every muscle pin the
selections name and, on the UI isolate, hashes it, decodes its JSON, validates
it and builds a profile. With the year's 24 pins, that is 6.9 MiB of pin bytes
copied to the UI isolate and parsed there. On the host, Today
(`today_screen.dart` `_loadWorkloadProfiles`) and Plan (`planned_workload.dart`
`PlanWorkloadInputs.load`) each take about 200 ms per call, and nothing is
cached, so every caller pays again. The phone is several times slower. History
body workload, Progress series and the active workout use the same call and
show the same stall on smaller inputs.

## Decisions

- **D1 Recorded resolution runs on a worker.** Reading the pins and the
  record-revision history, checking each pin's SHA-256, decoding it, and
  resolving the recorded profile all run off the UI isolate. The preferred
  route is the database worker (`computeWithDatabase`, as migration 8 does), so
  pin bytes never cross to the UI isolate. Only the compact per-key results come
  back. Comparing against the current bundle (`currentAssessment`) stays on
  the caller: the bundle is not sent to the worker, and that step is cheap.
- **D2 A per-generation cache of successful recorded resolutions.** Pins and
  revisions are immutable (UPDATE/DELETE triggers), so a recorded profile for a
  given selection key cannot change within one store generation and profile.
  The cache key includes the profile id and generation, so a restore or a
  profile switch drops it. Failed resolutions (a pin or revision that is missing
  or unreadable) are never cached, because a later write can supply what was
  missing.
- **D3 Same results.** Every caller gets the same `CatalogMuscleResolution`
  values and reasons as today, including on refusal paths (foreign namespace,
  history failure, digest mismatch, legacy v1 namespace lookup). A worker error
  keeps the current "unavailable" presentation; it never becomes empty
  workload.
- Non-goals:
  - shrinking the pins themselves: the shared `scopeDefinition` is D5 /
    public-catalog A-T1b;
  - changing the reveal animation;
  - deferring or restructuring the Plan tab, unless T1's device check still
    shows a freeze;
  - any schema or stored-byte change.

## Acceptance

- A1 While muscle resolution runs over a profile with a year-sized pin set,
  the UI isolate keeps running queued work at least every 100 ms. This covers
  the first call and later calls. The test uses the T6 probe pattern on a bulk
  synthetic store.
- A2 For the same inputs, `resolveMuscles` returns results equal to the
  pre-change implementation across these cases:
  - the existing resolver, workload and progress tests;
  - a recorded-equivalence test over v1 and v2 selections, current and
    incompatible bundles, and every refusal reason.
- A3 The second resolution of the same selections in the same generation does
  no pin decode work: the decode count is observable in the test.
- A4 After a restore (new generation), another profile, or a pin written after a
  failed resolution, the next call re-reads. No stale success or failure is
  served.
- A5 A worker failure reaches callers as the existing unavailable state.
  Today, Plan, History workload and Progress still show "unavailable", never
  zero.
- A6 Device: the owner opens the app on the restored year. Today appears
  without a freeze, and the reveal runs smoothly to its end. Plan, History body
  workload and the Progress chart open without a visible stall.

## Tasks

**T1 Off-isolate, cached recorded resolution** (implement Opus xhigh,
review Sonnet xhigh)
- Owned files:
  - `app/lib/data/catalog_execution_repository.dart`: split `resolveMuscles`
    into the worker phase (D1) and the caller-side current assessment;
    `_CatalogMusclePinRead` and `_resolveRecordedMuscle` run in the worker;
    add the D2 cache.
  - Callers only if their signature must change: `today_screen.dart`,
    `planned_workload.dart`, `body_workload_projection.dart`,
    `progress_sets.dart`, `active_session_controller.dart`.
  - New tests: `app/test/data/muscle_resolve_off_isolate_test.dart` (A1, A3,
    A4, A5) and `muscle_resolve_equivalence_test.dart` (A2). Use the existing
    `test/support/bulk_store.dart` and the synthetic catalog fixtures.
- Checks:
  - the focused tests above, plus the existing `catalog_set_resolver_test`,
    `progress_series_resolver_test` and workload tests;
  - `make -C app analyze`;
  - the full `make -C app test TEST=--concurrency=2`;
  - `alkion-store-recovery` for the workflow cases.
- Device: a new private dev APK (the storage footprint build recipe), installed
  over the restored year for the owner's A6 check.

## Task state

- T1: not started.

Next: T1 implementation.
