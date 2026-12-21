# Workout usability alignment

Parent: [development](development.md). Direction: [approved design](../specs/2026-11-01-usability-and-history-test.md).

Operate mode: a person holding an Android phone between sets must find an exercise,
adjust its current set, log it, rest and resume with the established open set.
The [live workout reference](../superpowers/specs/2026-09-24-live-set-focus-design.md)
and shared rulers govern the visual hierarchy. One open set, compact other rows,
last-session context and pinned Log/Finish remain consistent across exercises.
A new set never opens empty: the plan's or history's value, else the last logged
value of its kind in that exercise, else a seed of the required measurements
(the plan's low rep end or 8, a load of 0). A logged seed is stored as if typed;
stored evidence is never rewritten ([plan](../plans/2026-12-18-live-workout-usability.md)).

Workout actions belong to the workout menu; adding sets and warm-ups, setup,
order and removal to the exercise menu. A set has no menu: correction and
deletion sit at the open set's foot. Logged deletion confirms and offers Undo.
Catalog selection begins with results. Views and filters have separate scope.
Training preferences own RIR, rep presentation and rest; Appearance owns units.

Source baseline `09cc85c` confirms the missing-value typed-entry path and sampled
preferences. The installed owner APK was unavailable for comparison. Host tests
and native captures are separate evidence; the acceptance record owns results.
