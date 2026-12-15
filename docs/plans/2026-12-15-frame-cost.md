# Frame cost on the tab screens

Status: Approved by the owner 2026-12-15 (Standard lane) as the follow-up of the fast navigation
phone record, measurement first. The fixes (T2) are written here after T1 and need the owner's
word before they start. Branch `perf/frame-cost-20261215`, stacked on the
[motion](2026-12-14-motion.md) branch and delivered after it. `lib/` and `test/` paths are relative
to `app/`.

## Outcome

Whole-screen motion on the tab screens (the settle of a tab change, a pushed page, a section
opening) runs at the display's rate on the owner's phone. Today it does not, and the owner sees it:
the settle "doesn't look smooth, like lagging or low FPS".

Measured on the phone on 2026-12-15, local release builds with the timing flag, the synthetic year:

| Observation | Number |
| --- | --- |
| Frames in the 120 ms settle of a tab change | 7 to 9, where 120 Hz gives 14 |
| Raster time of those frames | 9 to 17 ms, most over the 8.3 ms of a 120 Hz frame |
| Build time of an ordinary tab change | 3 to 8 ms |
| Build time of the first visit to a tab after launch | Profile 50 ms, Today 28 ms |
| Raster worst on tab changes before the motion plan | 20 to 45 ms: the same cost, seen as one frame of a cut |
| Display mode | 120 Hz in some runs, 60 Hz in others on the same build; not logged per run |

So the build side is in order after fast navigation, and the settle is not the cause. A frame of a
tab screen costs more to draw than a 120 Hz frame allows, on every build measured. What in the
frame costs it is not known. The candidates, from the code: the ambient canvas behind every tab (a
dot grid and glyph field under an opacity), the body figure (a native view composited into the
frame), the dot charts and glyph skeletons, and the fact that a moving layer is drawn again in full
in every frame.

## Decisions

- D1 Measure before changing. The timing build logs each frame after a navigation, and a private
  build turns the candidate layers off one at a time on the phone. The display mode is logged with
  every run.
- D2 Fix what the measurement names, in the order of its cost. The look does not change: existing
  goldens and captures stay equal. A fix that would change what the owner sees is listed for the
  owner first.
- D3 The refresh rate is part of the question: why the phone shows the app at 60 Hz in some runs
  (heat, a system setting, or the app not asking for the high rate). If the app can ask, it asks.
- D4 The first visit to a tab is measured too and fixed only if the fix is small; it happens once
  per launch.

Non-goals: cold start and the catalog load, the body figure's look, the motion design (durations,
curves, the settle distance), build-side work beyond D4.

## Acceptance

- A1 With the timing flag on, the dev build logs the build and raster time of each frame in the
  half second after a tab change, a section change and a pushed page, with the destination. With
  the flag off none of it is compiled in.
- A2 A phone record names, for each tab, what each candidate layer costs on the raster side (on
  against off), with the display mode of every run and at least three runs per case.
- A3 After the fixes, on the phone at 120 Hz: over ten changes to each tab, the median raster time
  of the settle's frames is at most 8.3 ms and at most one frame per change is over it. If T1
  shows this cannot be reached without a visible change, the plan states what can and the owner
  decides.
- A4 Nothing looks different: goldens and captures are equal, and a cached layer is redrawn when
  its inputs change (theme, accent, size, text scale, direction, reduced motion).
- A5 The rebuild and store call budgets of the fast navigation plan hold, and build times on the
  phone do not rise.
- A6 The app asks the system for the display's highest rate while it animates, if the platform
  offers that; otherwise the record says why the mode changes.

## Tasks

- **T1 Measurement.** The per-frame log behind the timing flag with its tests (A1); a private
  build, not committed, with switches for the candidate layers; the phone record (A2) and the
  refresh rate finding (D3), with the owner's go-ahead for the installs. Owns
  `lib/util/timing_log.dart`, the navigation call sites that mark a change, their tests. Ends with
  a ranked list of costs and the fixes proposed for T2. Standard code plus device work.
- **T2 Fixes.** Written here after T1, one task per cost, each with its owned files and checks.
  Needs the owner's word.
- **T3 After record.** The phone record of A3 and A5 on the same script, three runs per case, the
  mode logged per run; the numbers written here and in the acceptance record.

Integrated checks before delivery: `make -C app analyze`, `make -C app format`, the full
`make -C app test`.

## Risks

- The renderer may draw a moved layer again in full whatever the app does; then the gain has to
  come from making the layers cheaper, or from holding a static layer as one image.
- The native body view is composited by the system; if it is the cost, the choices are fewer
  (a still image of it while the screen moves) and may be visible. That goes to the owner.
- A 60 Hz mode chosen by the system for heat cannot be changed by the app; the record must
  separate it from the app's own cost, or the after record compares nothing.
- A cached layer that misses an input shows stale pixels (A4 is the guard).

## Task state

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| T1 Measurement | Open | | |
| T2 Fixes | Waits for T1 and the owner | | |
| T3 After record | Open | | |

Next: T1.
