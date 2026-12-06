# Catalog workouts in History volume, and a realistic synthetic year

Status: **Done** (owner, 2026-12-06; integrated in wave 3). Approved by the owner 2026-12-06 (Standard lane). Branch
`fix/catalog-history-volume-20261206`, stacked on
[muscle resolution off the UI isolate](2026-12-05-startup-muscle-resolve.md) and
delivered after it.

## Outcome

Found during the storage footprint device check on the restored synthetic year:

1. **Catalog workouts never show weights in History or in the workout
   summary.** Every one says "No weights to count", and volume is "—".
   - History (`SessionRepository.watchSessionStats` → `historyVolumeOf`), its
     last-4-weeks tile and the summary (`CompatibilityCoverage.sets`) count a
     set only from the `sets.weight_kg`/`reps` columns.
   - Catalog sets leave those null by design. The load lives in the catalog
     set evidence (`reported_load`, `repetitions`).
   - Progress and PRs already read the evidence through
     `catalogLoadObservations`, so History and Progress disagree.
2. **The synthetic year has no top sets, no PRs and no load chart.**
   - The generator (`app/tool/mock_training_dataset_test.dart`) saves every
     setup with `resistanceSource`/`loadConvention` "unknown".
   - The app derives `external`/`reported_mass` for weighted equipment through
     `catalogResistanceSource` in `catalog_runtime_state.dart`.
   - So every derived result has `supported: 0`, Progress says "Load
     progression isn't available" and no PR is ever found. The year does not
     test those screens.

## Decisions

- **D1 One load rule.**
  - A catalog working set counts toward volume exactly when Progress and PRs
    would count it:
    - the selection supports load progression (`load_reps`, `external`,
      `reported_mass`);
    - `reported_load` has an exact kg value;
    - `repetitions` is a valid positive integer.
  - Contribution: exact load × reps.
  - Any other catalog set (bodyweight, assistance, band, unknown, invalid
    values) counts in the total and never as zero, the way an unknown legacy
    set is treated today.
  - Warm-ups never count.
  - Legacy sets keep their current rule unchanged.
- **D2 Same numbers everywhere.** The History card, the last-4-weeks tile and
  the workout summary use the same per-set rule and give the same totals for a
  session. The last-4-weeks tile already sums the session values.
- **D3 Evidence through the resolver.**
  - History resolves version 2 set evidence through `CatalogSetResolver` over
    its read, as the rest of the app does since the storage work.
  - No stored bytes, schema or derived results change. Volume is a read-time
    computation.
- **D4 The generator mirrors the app.**
  - Setups get their resistance source and load convention from the same
    `catalogResistanceSource` rule the app uses, never a hard-coded value.
  - The year is regenerated into a new dated private output folder
    (`MOCK_DATASET_OUT`). The 2026-12-05 output stays.
- **D5 Plate-loaded bars count as weighted** (owner, 2026-12-06, "publish with
  the current batch").
  - `catalogResistanceSource` derives `external` for the loaded-bar equipment
    the staged catalog uses: `ez_bar`, `trap_bar`, `safety_bar`, `axle`,
    `neutral_grip_bar` and `landmine`.
  - `sled` also derives `external`. It gains load progression only where its
    measurement profile is `load_reps`, which `supportsLoadProgression`
    already requires.
  - Weighted pull-ups and dips (bodyweight plus added load) and other
    implements stay as they are: sandbag, medicine ball, atlas stone, yoke and
    tire.
  - Explicit `resistance_source` facets in the catalog still win.
  - Existing stored setups keep the resistance they were saved with. The rule
    applies to setups created from now on, the same as any catalog setup
    decision.
- Non-goals:
  - changing how PRs or top sets are derived;
  - unit conversion rules;
  - Today's weekly muscle-set volume, which counts sets, not tonnage;
  - any migration.

## Acceptance

- A1 A finished catalog workout with weighted-equipment sets shows a History
  volume equal to Σ load × reps over its working sets, with full coverage.
  Warm-ups are excluded.
- A2 Sets that are bodyweight, assistance, band, unknown-resistance or have
  invalid values count in the "Based on K of N" total. They are never added as
  zero, and a workout with only such sets still reads "No weights to count".
- A3 For the same session, the History card, the last-4-weeks tile and the
  workout summary agree on volume and coverage.
- A4 Version 1 (embedded selection) and version 2 (selection reference)
  evidence of the same sets give identical results.
- A5 Legacy (non-catalog) sets and mixed legacy/catalog workouts keep the
  current behaviour. Existing History, summary and coverage tests stay green.
- A6 The regenerated year stores external/reported_mass for weighted
  equipment and the derived resistance for the rest. Its derived results
  include supported top sets and PRs, and the Progress exercise chart has
  points.
  - The generator's storage report is rerun.
  - The S1 figures in the storage plan are updated if they move.
- A8 A new setup for an EZ-bar, trap-bar, safety-bar, axle, neutral-grip-bar,
  landmine or sled variant derives `external`/`reported_mass`. Bodyweight,
  band, assistance and explicit facets are unchanged. In the regenerated
  year, the EZ-bar exercises have top sets, PRs and a load chart.
- A7 Device: the regenerated year restored on the owner's phone shows
  - History volume on its catalog workouts;
  - PRs in History and Progress;
  - a load chart for a barbell exercise;

  with no visible stall when History opens.

## Tasks

**T1 History and summary volume from catalog evidence** (implement Opus xhigh,
review Sonnet xhigh)
- Owned files:
  - `app/lib/data/models.dart`: the per-set load rule shared by
    `historyVolumeOf` and `CompatibilityCoverage.sets`; reuse
    `catalogLoadObservations`' rule rather than restating it.
  - `app/lib/data/session_repository.dart`: `watchSessionStats` includes the
    catalog evidence and resolves it.
  - The summary's set source, only if it lacks evidence.
  - Tests next to the existing History, summary and coverage tests.
- Checks:
  - the focused tests;
  - `make -C app analyze`;
  - `make -C app test TEST=--concurrency=2`;
  - `make -C app alkion-store-recovery` with the workflow cases.
- Host timing: the longest UI-isolate stall while History's stats stream
  resolves a year, before → after. If it exceeds about 50 ms, report it rather
  than optimising inside this task.

**T2 Realistic resistance in the synthetic year** (implement Opus xhigh,
review Sonnet xhigh)
- Owned files:
  - `app/tool/mock_training_dataset_test.dart`;
  - a focused generator test if one exists or is cheap.
- Regenerate into a new dated private output folder with its README
  updated.
- Rerun the storage report and record the figures here.
- Checks: the generator run itself, `make -C app analyze`, and the A6
  assertions read from the generated snapshot.

**T4 Plate-loaded bars as weighted equipment** (implement Opus xhigh, review
Sonnet xhigh)
- Owned files:
  - `app/lib/catalog_ui/catalog_runtime_state.dart`: the equipment list in
    `catalogResistanceSource`;
  - its tests;
  - any doc that lists the weighted equipment.
- Regenerate the synthetic year into the 2026-12-06 folder: the generator
  follows the app's function. Update its README and the storage figures.
- Checks:
  - the focused tests;
  - `make -C app analyze`;
  - `make -C app test TEST=--concurrency=2`;
  - the generator run with its checks.

**T3 Device check** (coordinator)
- Build the private dev APK at the final commit.
- Install it in place.
- Restore the regenerated year on a fresh install (the restore path on the
  current build), then run A7 over adb with screen recording.

## Task state

- T2: done. `195791d8` derives each setup's resistance through the app's
  `catalogResistanceSource`; the year was regenerated into the 2026-12-06
  output folder.
  - Setups: 52 external, 4 bodyweight, 3 unknown (EZ-bar).
  - Derived results: 4,032 in all, 3,607 supported, 1,003 top sets, 47 PRs.
    Every external setup has chart points.
  - Training content is identical to 2026-12-05.
  - The backup verified, schema 9, container v3.
  - Storage: snapshot 59.9 MB, backup 10.6 MB. Without D5: 25.01 MB (vacuumed)
    and about 2.8 MB backup. It grew because weighted finishes now carry the
    reference values a live workout records.
  - Review PASS. Fixes in `68155b35`: count checks tied to the stored setups,
    and a comment corrected.
- T1: done. `d2e0e08e` shares `catalogWorkingLoad` between Progress, PRs and
  volume; `42d4be0e` counts catalog sets in History and the summary, with the
  evidence resolved over History's read; `dfe98426` pins A1–A5 and the History
  card, 4-week tile and summary agreement (kg and lb). `de444ddd` passes
  History's resolver to the unreadable-evidence fallback (a suite guard).
  - Host timing: History's longest UI-isolate stall over a year went from
    8–14 ms to 28–48 ms, from decoding the evidence JSON and hex on the UI
    isolate. Under the 50 ms bound; the device check decides on a follow-up.
  - Review: PASS, no blocking findings. Fixes in `e6624421`: warm-up evidence
    is not read, and the rows no longer keep the raw evidence JSON.
    Re-check: PASS.
  - `make -C app analyze` → clean. `make -C app test TEST=--concurrency=2` →
    4575 passed, 16 skipped, 0 failed @ `e6624421`.
- T4: done. `9785a1f3` adds `ez_bar`, `trap_bar`, `safety_bar`, `axle`,
  `neutral_grip_bar`, `landmine` and `sled` to `catalogResistanceSource`, with
  tests. Review: PASS.
  - The year was regenerated into the 2026-12-06 output folder (the T2
    output replaced). Setups: 55 external, 4 bodyweight. Derived
    results: 4,032 in all, 3,789 supported, 1,077 top sets, 49 PRs. The EZ-bar
    curl chart has 44 points. The backup verified and restores.
  - Storage: snapshot 60.0 MB, backup 10.6 MB. Without D5: 25.10 MB (vacuumed)
    and about 2.9 MB backup, just over the storage plan's S1 bound of 25 MB.
    The owner counts S1 as met (2026-12-06).
- T3: in progress (owner go-ahead to wipe and restore, 2026-12-06).

Follow-ups:
- Profile decodes the same evidence again for its own volume.
- History could decode the evidence on the connection worker if the device
  shows a stall.
- Weighted pull-ups and dips (bodyweight plus added load) have no load rule.
- The generator's load-convention helper could move next to
  `catalogResistanceSource`.
- Existing stored setups keep the resistance they were saved with (D5).

Next: T3, then reconcile with main and publish (owner, 2026-12-06).

**2026-12-06, wave 3 integration (coordinator):** merged into `feat/cleanup-wave3a-20261206` with the store follow-ups and public catalog part A (merge `a098d39a`; the muscle resolution worker now loads and verifies pin v3 shared parts, fixes `9ee4a7de`..`e65bbdff`, full suite 4731 passed, 16 skipped, 0 failed). The owner closed this session's work as done and replaced the per-plan device checks with one check of the complete wave 3 APK, after public catalog part B.
T3 (device check) is replaced by the wave 3 complete APK check.
