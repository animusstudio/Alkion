# Frame cost on the tab screens

Status: Done 2026-12-16. Approved by the owner 2026-12-15 (Standard lane) as the follow-up of the fast navigation
phone record, measurement first. The owner approved the fixes T2a to T2d on 2026-12-15, after T1. Branch `perf/frame-cost-20261215`, stacked on the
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
- **T2 Fixes.** Proposed after T1 (2026-12-15), in the order of what the owner sees; each needs
  the owner's word, and T2a and T2b start with a probe on the phone.
  - **T2a Body view off the frame path.** Run the platform thread apart from Flutter's UI thread
    (one manifest entry of the embedding), after checking the native code that assumes they are
    one. If Today and Plan do not reach 13 frames in a settle, pause the body's render loop
    while a settle or a route moves; the body would stand still for up to 120 ms, which is the
    owner's call. Owns `android/app/src/main/AndroidManifest.xml`, `lib/ui/character_body.dart`
    and its native view. Standard code plus device work.
  - **T2b Ask for the high rate while animating.** The Flutter surface states a frame rate of
    120 while something moves and none at rest, through the activity. Owns `MainActivity` and a
    small channel. Standard code plus device work.
  - **T2c Ambient canvas.** Not drawn where a tab covers it (Profile); the dot grid in one draw
    call or one held image, redrawn when theme, size or density change (A4). Owns
    `lib/theme/workout_canvas.dart`, `lib/shell/app_shell.dart`. Standard code.
  - **T2d Dot charts.** One draw call per colour in place of one per dot, goldens equal. Owns
    `lib/widgets/dot_chart.dart`. Standard code.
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
| T1 Measurement | Done, with gaps listed below | `87f8f087`, `a2654a57` | PASS with minors, none to fix |
| T2a Body view | Done | `8e751e1a` | PASS with minors, none to fix |
| T2b High rate | Done | `afed70c2`, `d8f91aa8` | PASS with minors, none to fix; the cap re-checked |
| T2c Ambient canvas | Done | `09b770d5` | PASS with minors, none to fix |
| T2d Dot charts | Done | `f8f0b05a` | PASS with minors, none to fix |
| T3 After record | Done 2026-12-16 | | |

Notes:

- T1 code: the timing build logs one line per frame for the half second after a tab change, a
  Progress section change, the backup page and the workout route opening or closing
  (`alkion-timing frame to=… i=… build=… raster=… vsync-gap=…`). At `a2654a57`:
  `make -C app test` → 5,626 passed, 19 skipped; `make -C app analyze` → no issues;
  `make -C app format` → 0 changed. The source guard's list gained the half-second window.
- T1 record, 2026-12-15, a private build with switches for single layers, 14 cases, three runs
  each, ten tab changes per run, the display mode logged with every run (120 Hz in 87 of 92
  samples, thermal status normal):

  | Tab | Frames in the 120 ms settle, median (range) | Gap between frames |
  | --- | --- | --- |
  | Progress | 14 (13 to 14) | 8.3 ms |
  | History | 14 (10 to 15) | 8.3 ms |
  | Today | 7 (6 to 10) | 12.5 ms (8.3 to 16.6) |
  | Plan | 10 (6 to 11) | 8.3 ms (8.3 to 24.7) |
  | Profile | 12 (11 to 13) | 8.3 ms |

  With the body view removed, Today and Plan reach 14. With the body kept but not painted
  they stay at 8: the cost is the live native view, not drawing it. On those two tabs frames
  are missed while build takes about 1 ms and raster 5 to 7 ms. So the settle the owner saw
  as low FPS is the body view holding up frames on Today and Plan; the measurement that
  opened this plan (7 to 9 frames on every tab) was taken while the phone ran the app below
  120 Hz.
- Per frame, at rest and repainting: the ambient canvas costs about 1.5 ms on Progress and
  History, the dot charts 1.8 ms on Progress, the tab bar about 1 ms; with all of them off a
  frame costs 2.1 ms. The settle's own layer, the repaint boundaries, the canvas opacity and
  the stat band cost nothing measurable. The raster time in the timing log follows the frame
  interval on this phone (the clocks slow down to fill it), so it does not measure cost; CPU
  cycles from a trace do, and on History they split as content 45 %, canvas 25 %, tab bar
  15 %, fixed 12 %.
- Refresh rate (D3): the app's window and surface state no preference. The system showed the
  app at 90 Hz for some minutes after an install and launch, through an override whose source
  was not found, and at 60 Hz only while nothing moved. No link to temperature was seen.
- Not measured, because the phone was needed back: the Progress section change and a pushed
  page, the first visits after launch (once only: History 11 and 39 ms build), a trace of the
  main thread during a Today change (so the mechanism behind the body view's cost is likely,
  not shown), and whether stating a frame rate changes the mode.

- T1 review: with the flag off nothing is marked, registered or scheduled, and the tests show
  it; the four call sites behave as before. To confirm on the phone with the next record:
  that the first logged frame follows the tap (the mark and the frame report take their
  frame numbers from two engine sources).

- T2a, from the embedding's source before any probe: the platform thread cannot be run apart
  from Flutter's UI thread on this Flutter version (the manifest entry is refused at launch),
  so that part of T2a is dropped. A second cause was found in the framework: while the settle
  moves the body view, its position is sent to the native side after every frame, which lays
  the native view out again on the main thread. The probe therefore compares: holding those
  position messages until the settle ends, holding the body's own update until then, both,
  and the other way of composing native views that the embedding offers.
- T2c (`09b770d5`): the dot grid is one draw call (702 before at phone size) and the canvas
  is not painted under Profile, or under Plan's day view and editors, once a tab change has
  stopped and no workout is minimised. Old and new canvas are equal byte for byte at two
  sizes, two pixel ratios and both themes, also after each input changes. The glyph field
  was already one recorded picture and is left as it is.
- T2d (`f8f0b05a`): at most five draw calls per chart and two per bar (864 and 68 before),
  equal byte for byte for every chart in use, mid-sweep included; a chart whose columns
  would overlap draws dot by dot as before. `drawRawPoints` was the only batched call equal
  to the old one on both test renderers.
- Checks at `f8f0b05a`: `make -C app test` → 5,661 passed, 19 skipped; `make -C app analyze`
  → no issues; `make -C app format` → 0 changed. The tab change budget is unchanged.

- T2c and T2d review: no way found to skip the canvas while it shows or to leave it off; no
  assertion weakened. Open for the phone: equality is shown on the host renderers only, so
  T3 compares a screenshot of History and Progress at rest before and after these two
  commits on the phone.

- T2a and T2b probe, 2026-12-16, a private build with run-time switches, three runs per case,
  ten tab changes per run 1.2 s apart (so the display rests between taps, as in use), every
  input behind a foreground check. Frames shown in the 120 ms settle, median (range):

  | Case | Today | Plan | History | Progress |
  | --- | --- | --- | --- | --- |
  | As built | 5 (3 to 9) | 5 (3 to 7) | 4 (4 to 6) | 7 (7 to 9) |
  | Rate of 120 stated while the settle moves | 8 (5 to 10) | 7 (5 to 11) | 10 (9 to 12) | 12 (11 to 12) |
  | Rate of 120 stated always | 8 (5 to 11) | 8 (6 to 11) | 11 (9 to 12) | 11 (11 to 12) |
  | Rate always, body update held | 9 (3 to 12) | 9 (4 to 12) | 9 (8 to 10) | 12 (11 to 12) |
  | Rate always, position messages held | 7 (5 to 13) | 7.5 (5 to 10) | 8 (7 to 8) | 10 (10 to 13) |
  | Rate always, both held | 9.5 (3 to 12) | 9.5 (4 to 11) | 9 (8 to 10) | 12 (11 to 13) |
  | Rate while moving, both held | 10.5 (6 to 13) | 10 (6 to 12) | 8 (7 to 9) | 12 (10 to 12) |
  | Body update or position messages held, no rate stated | 5 to 6 | 5 to 7 | 5 to 9 | 7 to 8 |

  The display rests at 60 Hz between taps and does not rise for a tap, because the app states
  no rate: that is the low frame rate the owner saw, on every tab. Stating 120 while the
  settle moves does as well as stating it always. On Today and Plan, holding the body's
  update message until the settle ends brings the usual gap between frames from 16.6 ms to
  8.3 ms; holding the position messages alone changes nothing, and pausing the body's own
  render loop adds nothing. With the rate stated, the first two frames after a tap still
  take two or three intervals on every tab (the frame that builds the change). The other
  way of composing native views ends the app about 3.5 s after launch inside the system
  WebView on this phone, so it is not an option.
- Chosen for T2a and T2b: state the display's highest rate while the app moves and none at
  rest; hold the body's update message while a tab settle moves. The position messages stay
  as they are.

- T2b (`afed70c2`): the embedding offers no way to state a frame rate, so the vote goes on
  the Flutter surface. The app counts as moving while a pointer is down or a ticker runs,
  and as at rest 300 ms after both stop; one message per change. Timers that only request
  a frame (the ambient canvas, the glyph skeleton, the clocks, the text cursor) do not
  count. Two things keep the rate up for longer than a motion: the rest countdown line of
  the open workout screen, for the length of the rest, and a spinner for as long as it
  shows. The first is listed for the owner.
- T2a (`8e751e1a`): the shell hands its tab clock down to the tab content; a visible body
  waits with its update while that clock moves and sends the latest state once at its
  end. A hidden or backgrounded body never waits, so the tab being left stops at once.
- Checks at `8e751e1a`: `make -C app test` → 5,669 passed, 19 skipped; `make -C app analyze`
  → no issues; `make -C app format` → 0 changed.
- T2a and T2b review: no way found for the rate or the hold to stick. For the phone: that
  the vote takes effect and drops at rest, and how the body of the tab being entered looks
  during the hold.

- T2b cap (`d8f91aa8`): motion that runs on tickers alone for more than three seconds stops
  counting until a touch or a rest, so the workout's rest countdown and a spinner no longer
  hold the high rate. Checks at `d8f91aa8`: `make -C app test` → 5,675 passed, 19 skipped;
  `make -C app analyze` → no issues; `make -C app format` → 0 changed.
- T3 record, 2026-12-16, the build of `8e751e1a` against the build before T2a to T2d
  (`75e47f41`), same phone and hour, three runs each from a cold start, taps 1.2 s apart,
  the display at 120 Hz at every sample, thermal status normal. Frames shown in the 120 ms
  of a change, median (range), repeat visits unless stated:

  | Change | Before | After |
  | --- | --- | --- |
  | To Progress | 9 (6 to 11) | 15 (14 to 15) |
  | To Profile | 12 (9 to 13) | 14 (13 to 14) |
  | To History, first visit | 7 (6 to 8) | 11 (8 to 11) |
  | To Today | 6 (4 to 9) | 9 (7 to 12) |
  | To Plan | 5 (4 to 8) | 10 (9 to 12) |
  | Progress section, Overview | 9 (8 to 10) | 14 (13 to 14) |
  | Progress section, Muscles | 5 (5 to 5) | 8 (7 to 9) |
  | To Profile, first visit | 4 (2 to 6) | 7 (5 to 8) |
  | Progress section, Bodyweight, first visit | 4 (3 to 5) | 5 (5 to 5) |

  The usual gap between frames is 8.3 ms on every repeat change (was 11 to 25 ms). The
  surface states 120 Hz from the tap and nothing at rest, read from the system's layer
  list. Every tap is followed by one frame group of its destination. Build times did not
  rise (first frame of a change 3 to 13 ms, as before).
- A3 as written is not met and cannot be judged by raster time, which follows the frame
  interval on this phone. Measured in frames shown: the tabs without the body show all or
  nearly all frames; Today and Plan show 9 and 10 of 14 because of the body's native view,
  and the frame that builds a change still takes two or three intervals. The owner had the
  build on the phone and approved publishing on 2026-12-16 with these numbers.
- A4 on the phone: Progress at rest is equal pixel for pixel before and after; History is
  equal except eight pixels on one icon's edge that differ by at most 3 of 255.
- Left open: the body view's cost on Today and Plan; the first visit to a tab or section
  after launch (Profile builds for 44 ms, the Muscles and Bodyweight sections show 4 to 5
  frames); the vote is lost with its surface if the app goes to the background mid-motion,
  until the next motion.

Next: nothing; delivered with this branch.
