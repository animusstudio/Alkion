# Muscle resolution off the UI isolate

Status: Approved by the owner 2026-12-05 (Standard lane). Done 2026-12-06; integrated in wave 3. Branch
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

- T1: done. Commits (after restacking on the storage branch): `a67c1dc5` (A2
  equivalence pinned against the old algorithm), `babc058a` (read-transaction
  `computeWithDatabase`, outside the owned files, accepted in review),
  `bda1c986` (worker resolution + success cache), `938c730b` (A1/A3/A4/A5).
  Pre-restack the same code was at `ee1dab1b`.
- Host results: the longest UI-isolate stall per call was 180–227 ms before,
  9.6–17 ms after a cold 24-pin call and 0.9–1.6 ms after a cached call. A
  Progress-sized call (3,000 selections) took 47–57 ms before `muscleResolutionKey`
  became `late final`, and 0.5–1.7 ms after.
  - `make -C app analyze` → clean.
  - `make -C app test TEST=--concurrency=2` → 4555 passed, 16 skipped, 0 failed
    @ `ee1dab1b`.
  - `make -C app alkion-store-recovery` (8 workflow cases) → PASS, 52 cases
    @ `f1edf86d`.
- Review: PASS, no blocking findings. Fixes: `fd78583b` (key hashed once),
  `a9ef3878` (a write transaction refuses worker work), `e0d503c4` and
  `bbe5bc8d` (docs). Re-check: PASS.
  - Accepted: the success cache keeps about 35–42 MiB for the year's 24 pins.
    D5 / A-T1b shrinks each pin.
  - Not changed: the A1 100 ms bound has a thin margin under heavy contention
    (F3), and the generation tag has no test (F5).
- A6 device: a private dev APK built @ `ee1dab1b`, installed in place over the
  restored year on the owner's phone and checked by screen-recording cold
  launches, longest still during the 4 s reveal:
  - previous build `91548019` (3 launches): 419–548 ms, twice per launch;
  - this build (4 launches): 82–100 ms;
  - loading screen: 3.6–7.5 s on both builds.

  Plan, Progress Overview/Muscles and History open without a visible stall.
- Follow-ups:
  - `validateCatalogSelection` still decodes a pin on the UI isolate once per
    set at finish and history edit;
  - the `prepareSelection` upgrade path reads every pin on the UI isolate.

Next: delivery after the storage footprint branch.

**2026-12-06, wave 3 integration (coordinator):** merged into `feat/cleanup-wave3a-20261206` with the store follow-ups and public catalog part A (merge `a098d39a`; the muscle resolution worker now loads and verifies pin v3 shared parts, fixes `9ee4a7de`..`e65bbdff`, full suite 4731 passed, 16 skipped, 0 failed). The owner closed this session's work as done and replaced the per-plan device checks with one check of the complete wave 3 APK, after public catalog part B.
