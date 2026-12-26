# Offline exercise media

2026-12-26 · [New exercise pictures and short films](../plans/2026-12-26-exercise-films.md) · Done.

Exercise media is bundled for local recognition: one still and one short film for
each exercise of the bundled catalog. It does not establish muscle evidence,
validate technique, or make coaching or medical claims. There is no network media
lookup. Only the film of the open exercise page plays by itself. An exercise
without media stays fully usable.

## Exercise stills and films

`app/assets/exercise_media/` holds:

- `stills/KEY.webp`: 453 pictures, 960 x 960, of the app's own 3D figure;
- `films/KEY.mp4`: 453 silent H.264 films of the movements, 960 x 960;
- `manifest.json`: the catalog revision and, for each exercise, its variant key,
  revision, equipment, facets, the person's place in the still and the SHA-256 of
  both files;
- `noise.png`: the noise the fine pattern is drawn with;
- `NOTICE.md`: the license and the credits.

The stills and films are licensed CC BY-NC-ND 4.0, without commercial use or
shared changed versions; `noise.png` is part of the software (AGPL-3.0-only). The
[notice](../../app/assets/exercise_media/NOTICE.md) and the
[licensing guide](licensing.md#exercise-pictures-and-films) give the terms. There
is one set for everybody.

### How an exercise finds its files

`app/lib/catalog/catalog_artwork.dart` gives a catalog variant its still and film
only when the variant has the exact registered key, revision, equipment and
complete facet map. A changed revision or equipment, a missing or additional
facet, an unknown variant and a custom exercise get none; names, family IDs and
fuzzy matches take no part. The catalog still supplies exercise identity and
behavior.

A family or a collection in navigation has no execution of its own. One table in
the same file names the exercise whose still stands for each of them, whatever the
locale or sort order. It registers nothing and changes no identity. The table of
exercises, `catalog_artwork_data.dart`, is generated from the manifest.

### How they are drawn

The files hold light and the share of the worked muscle, no colour. The phone
draws the ink, the accent colour chosen in Profile for the worked muscle, and a
fine pattern (`app/shaders/exercise.frag`). Where the shader cannot draw, a colour
matrix gives the same colours without the pattern.

Lists cut the still to the person, using the place in the manifest. The exercise
page shows the whole picture. The page opens from Library, the picker, the plan
and, in a live workout, from the exercise menu ("Show exercise").

### The film

The film plays on the exercise page, in the place of the still:

- It starts by itself, silent and in a loop. Music of other apps goes on.
- With reduced motion or battery saver it does not start; a tap starts it. The app
  reads these two settings on Android only so far, so on iOS it always starts.
- A tap pauses it, another continues it.
- It stops when the page is closed or covered, or the app is in the background.

### Without a file or a player

Linux has no video player and keeps the still, and so does a film that cannot
play. A missing still shows the unavailable-picture sign. The exercise, its
selection and its actions stay usable in every case.

### What the tool checks

`app/tool/exercise_media.py` needs Python's standard library only.

```sh
make -C app verify-exercise-media
make -C app test-exercise-media
```

It checks the manifest; that its revision and every exercise's key, revision,
equipment and facets equal the bundled catalog, with none missing or left over;
that the folder holds exactly the files above; every still's and film's SHA-256,
format and size, and the credit inside the file; that a film is one silent H.264
track the phones can play; and that the committed Dart table equals the manifest.
The APK builds run it before the build, and again with `--apk` to check the files
inside the result and that no earlier picture is in it. These checks grant no
rights and do not show how a picture looks on a device.

### Bringing in a new set

The tool does not make pictures or films, and the working files are not part of
this repository. A new set, or a new catalog revision, replaces `stills/`,
`films/` and `manifest.json` together. Then, from the repository root:

```sh
python3 app/tool/exercise_media.py --write
make -C app verify-exercise-media
```

`--write` runs the same checks and then writes the Dart table. A group added to or
removed from the catalog also needs its line in the table of representatives. Look
at the pictures and films in the app before publishing them.

The generated illustrations used before, and the numbered review library that went
with them, are no longer in the source tree; Git history holds them.

## Workout Guide movement frames (source only)

Since 2026-11-08 (owner decision, [polish plan](../plans/2026-11-08-alkion-polish.md)
T3b) the app no longer shows Workout Guide frames: the exercise details page
dropped its movement-frames disclosure, so the app's own exercise media is the
only one it shows. The app bundle no longer declares or ships them, and the generated
resolver (`lib/catalog/catalog_media.dart`) and its strings are removed. The
reviewed subset stays in `app/assets/workout_guide/` as source only, with its
[notice](../../app/assets/workout_guide/NOTICE.md). The rest of this section
describes that retained source.

The retained subset is separately credited: 196 exact variant registrations and
579 selected frames, from the initial 2026-11-01 catalog projection. This is
historical subset coverage, not a statement that the current catalog has 196
total media entries or that every current exercise has guide frames. While
shown, the frames retained explicit position selection and did not imply timing
or prescribed technique.

The retained source is [Workout Guide](https://github.com/bryllim/workout-guide)
by Bryl Lim at immutable commit
[`aac599224bb9780305239607ef98540b7e0ce389`](https://github.com/bryllim/workout-guide/tree/aac599224bb9780305239607ef98540b7e0ce389).
The original pose artwork includes Everkinetic-derived material. The retained
artwork is licensed **CC BY-SA 4.0**; the app's software license does not replace
that license. The registration preserves source repository/commit, full source
manifest digest, exact semantic guards, exercise and frame attribution, source
SVG/PNG locations and digests, and frame/master digests. Source muscle
metadata is omitted.

- `masters/<slug>/frame-N.svg` retains unchanged upstream SVG masters.
- `frames/<slug>/frame-N.webp` retains the transparent lossless frames the app once showed.
- `LICENSE-ASSETS.txt` carries the offline CC BY-SA 4.0 notice and terms link.
- `ATTRIBUTION.md` preserves upstream Everkinetic/Bryl Lim attribution and
  recorded first-pose adaptations.
- `LICENSE-CODE.txt` and `LICENSES.md` preserve the upstream software and
  documentation license notices separately from the artwork license.

While the frames were shown, the app displayed creator/source/license credit
for them, including on image failure. Any redistribution or later adaptation must retain applicable
credit, indicate changes, and follow the CC BY-SA terms. This guide-specific
notice covers only the guide assets; the app's own exercise media has its own
license, above.

The pinned upstream contains 302 exercises, 906 SVGs (25,898,785 bytes) and 906
retained PNGs (30,985,307 bytes). Each SVG uses one white even-odd path on a
512 × 512 canvas, with no external resources, embedded images or runtime SVG
features. Paths range from 8,159 to 173,302 bytes. Alkion retains the SVGs as
source masters and uses PNG-derived raster runtime frames, without an SVG
runtime dependency.

The reviewed subset is conservative, not a certification of technique. Its
retained pose counts differ where a source sequence changes exercise identity:

| Semantic variant | Retained upstream frames | Reason |
| --- | --- | --- |
| `cable_crunch` | 2 | Only this pose is clearly kneeling; other poses show a standing/squatting setup. |
| `floor_hollow_hold` | 1 | Later poses change to a bent-knee tuck. |
| `forearm_plank` | 1, 2 | Frame 3 rests the knees on the floor. |
| `l_sit_pull_up` | 1, 2 | Frame 3 loses the straight-leg L position. |
| `parallel_bar_l_sit` | 1 | Later poses bend the knees. |
| `hollow_body_rock` | 1, 3 | Frame 2 changes to a bent-knee tuck. |

The registry records original source frame indexes. While shown, app controls
numbered only the retained frames in display order, so app position numbers
could differ from source indexes. Neither numbering establishes timing, force, breathing or a
complete instruction.

Examples excluded from the guide subset after inspecting source art include a
standing pose for seated `arnold_press`, a barbell pose for dumbbell
`spider_curl`, a back-extension bench for `machine_reverse_hyperextension`,
and a supported training apparatus for `swimming`. The subset also excludes
front-foot-elevated split squats when the source elevates the rear foot,
machine hip kickbacks depicted with an ankle cable, and variants whose bar
shape or joint action is unclear (including `ez_bar_curl` and wrist curls).
An ordinary press, row, curl or bodyweight image is not substituted for a
different grip, attachment, incline, support, load mode or equipment variant.

### Workout Guide reproduction

The checked-in tool does not download or execute upstream code. With an
existing public checkout at the recorded pin, run from the Alkion repository
root:

```sh
python3 app/tool/prepare_workout_guide_media.py --source /path/to/workout-guide
python3 app/tool/prepare_workout_guide_media.py
```

Preparation uses Pillow 13.0.0 with libwebp 1.6.0 and encodes retained upstream
PNGs as RGBA lossless WebP (`lossless=True`, `exact=True`, `method=6`). There is
no resize, crop, color edit or geometry change. Decoded WebP pixels are compared
byte-for-byte with source PNG RGBA pixels, including transparency. Encoder
versions are guarded; SVG masters and source notices are copied verbatim. The
default verification uses Python's standard library and checks hashes,
dimensions, SVG structure, lossless WebP headers, notices and asset inventory.
It fails if `app/pubspec.yaml` declares any Workout Guide path, because the
media is source only. Preparation no longer writes a Dart resolver. Host
verification does not establish Android visual or device qualification.
