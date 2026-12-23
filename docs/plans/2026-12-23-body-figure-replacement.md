# One new body figure, bundled in every build

2026-12-23 · Standard lane · Done 2026-12-23. Branch `feat/new-body-figure-20261223` from `ecf0d0fe`. `lib/`, `tool/` and `assets/` paths are relative to `app/`.
Parent: [character-body runtime](../alkion/character-body-runtime.md). Contract: [licensing](../alkion/licensing.md).

## Outcome

The two current body models are replaced by the standing figure made for the exercise pictures, drawn in the character style the app has today. The origin of the current models could not be confirmed, so they are never published. The new figure has known sources and a licence, so a plain checkout and every build show the 3D body.

## Acceptance

- **F1** The body looks as today in every way but its shape: same characters, light, colours, sizes, intro turn and gestures, in both themes, on Today, Plan, the workout summary, Progress and Explore.
- **F2** All 13 muscle groups are coloured from the real muscles under the skin. No colour on hands, feet, head or neck; no uncoloured gap inside a group; left and right match. Tapping a muscle in Explore still selects the right one.
- **F3** The figure stands with its arms slightly away from the trunk, so back and flanks are visible from the front, back and sides.
- **F8** (owner, 2026-12-23, after the first phone look) The arms stand a little further out: 7 cm at the wrist, about 8°. A coloured muscle fades at its borders, about 2 cm wide, into bare skin or the next muscle's colour, on every surface and in both themes.
- **F4** Every APK route includes the figure without a flag, and checks its files in the source and in the finished APK.
- **F5** The files are at most 8 MB (the current models: 41 MB), and the first picture on the phone is not slower than today.
- **F6** Sources and credits are named in a notice beside the files and in the root notice: BodyParts3D (CC BY 4.0), the scanned Doryphoros and MakeHuman (both CC0), the figure itself CC BY-SA 4.0. Each source's terms are read again at the source before publication.
- **F7** No current document says that the earlier models are the owner's own work. The published history is not rewritten.

## Not in this plan

A female figure, animated bodies, new exercise pictures, any change to scores or to which muscles an exercise trains.

## Decisions

- **D1** Until a female figure exists, the male and female settings show the same body. The exercise pictures keep both editions. A female figure from the same sources gets its own plan.
- **D2** The figure is taken from round 9 of the exercise figure, which the owner picked on 2026-12-23. A later change of shape is a new export with the same tool, not new app work.
- **D3** Licence CC BY-SA 4.0, as for the exercise illustrations and the catalog.

## Tasks

| Task | Owns | State |
| --- | --- | --- |
| T1 Figure export: pose, 180,000 triangles, muscle groups, clean edges (hands, lower chest, knee) | `android/app/src/main/assets/body_models/` | Done |
| T2 Renderer: one mesh for both styles, no shape corrections, muscle group from the mesh; remove the fields tuned to the old models | `assets/character_body/`, `lib/ui/body_figure.dart` (revision), `tool/check_character_body.mjs` | Done |
| T3 Build: file check in source and APK, no staging tool or flag, CI step | `Makefile`, `android/app/build.gradle.kts`, `tool/verify_body_models.py`, CI | Done |
| T4 Notices and documents | notices, licensing, runtime and build pages | Done |
| T6 Wider arms and soft borders (F8) | the figure files, `assets/character_body/`, the figure check | Done on the host |
| T5 Phone check: look, tapping, first picture time, frame times against today | acceptance record | Looked at by the owner; times not measured |

## Checks

The focused body checks named in the runtime page, one picture per muscle group from front, back and side compared with a list of expected groups, the APK file check on a release build, one independent review of the change, and the outgoing range check before any push.
