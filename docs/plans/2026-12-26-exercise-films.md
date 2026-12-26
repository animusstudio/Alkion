# New exercise pictures and short films

2026-12-26 · Standard lane · **Done** 2026-12-26, approved by the owner the same day. Branch `feat/exercise-films-20261226` from `6a9ae598`. `lib/`, `tool/`, `test/` and `assets/` paths are relative to `app/`.
Parent: [exercise media](../alkion/exercise-media.md). Contract: [licensing](../alkion/licensing.md). Related: [the new body figure](2026-12-23-body-figure-replacement.md).

## Outcome

Every one of the 453 catalog exercises shows a still of the app's own 3D figure. Opening an exercise plays a short film of the movement. The 1,542 generated pictures leave the app.

- The generated pictures often look wrong, and none of them moves.
- They take 282 of the 317 MB of the release APK, and 318 of the 771 pictures of each edition are shown nowhere.
- The new set is finished and was looked at by the owner: 453 stills (WebP, 26 KB on average) and 453 silent films (H.264, 960 px, 159 KB and 3.4 seconds on average), 86 MB together. It fits catalog `2026-12-22-public-catalog.1` exactly: nothing missing, nothing left over. The APK comes to about 122 MB.

## Decisions

- **D1 One set for both settings.** Both generated editions go. Until a female figure exists, both settings show the same person, as the 3D body already does. The Profile row "Artwork style" would then change nothing, so it goes too. Its stored and synced value stays untouched for a later female figure.
- **D2 Small video files, inside the app** (owner, 2026-12-26). One still and one film per exercise. No download: they work offline and need no server.
- **D3 The phone draws colour and pattern.** The files hold only the light and the share of the worked muscle. One shader draws them in the look the owner chose, at the screen's own pixels, so they stay sharp at every size. The worked muscle takes the accent colour from Profile; until now it was always coral. Where a film cannot go through the shader, a colour matrix gives the same colours without the pattern.
- **D4 Lists cut the still to the person.** The new stills show the whole machine, so at list size the person would be smaller and darker than today. The manifest holds the person's place in every still, taken from the 3D scene. Lists show that part, a little brighter, wherever it makes the person larger; checked for all 453, the person is always whole. The exercise page shows the whole picture.
- **D5 The film starts by itself on the exercise page**, as wide as the page and at most 60 % of its height. This replaces the rule "no automatic playback" of the media page, for this page only. One player at a time.
- **D6 "Show exercise" in the workout menu.** The exercise page opens today from Library, the picker and the plan, but not from a live workout, where a film helps most.
- **D7 `video_player`**, the Flutter team's package. On Android it brings AndroidX Media3 (Apache 2.0), an estimated 1 MB. iOS uses the system's player. Linux has none and keeps the still.
- **D8 Licence CC BY-NC-ND 4.0** for the stills and films (owner, 2026-12-24), with credit for BodyParts3D (CC BY 4.0). They get their own notice and are never mixed with the CC BY-SA material. The generated pictures stay CC BY-SA 4.0 in the versions already published.
- **D9 The set is committed once.** Its 86 MB stay in the public history for good. The proof on the phone (T1) comes first.

## Acceptance

- **A1** Every catalog exercise and every exercise group shows its new still wherever a picture is shown today. No generated picture is left in the source tree or in the APK.
- **A2** Stills and films have the chosen look in both themes and in all seven accent colours, and are sharp at every size.
- **A3** In lists the whole person is in the frame, never smaller than in the uncut still.
- **A4** On the exercise page the still is there at once. The film starts from the same moment, without a jump or a black flash, silent and in a loop. A tap pauses it, another continues it.
- **A5** With reduced motion or battery saver the still stays, and a tap starts the film.
- **A6** The film stops when the page is closed or covered, or the app goes to the background. Music from another app keeps playing.
- **A7** "Show exercise" in a live workout opens the same page. Typed values, the rest timer and the workout are unchanged afterwards.
- **A8** A missing or unplayable film leaves the still. A missing still shows today's sign. The exercise stays usable in both cases.
- **A9** On the phone, lists scroll as smoothly as today and the exercise page opens as fast, measured in release builds of both versions.
- **A10** The release APK is at most 125 MB, and the build checks all 906 files in it against the manifest.
- **A11** The licences page, the notices and the README name the licence and the credits of the new set and no longer describe the generated pictures as part of the app.
- **A12** A screen reader names the film and its play and pause. All new text exists in the four languages.

## Not in this plan

A female figure; which muscles an exercise counts for; pictures for custom exercises; the Workout Guide pictures (not in the APK); downloads or streaming; any change to stored data, backups or sync; the website.

## Tasks

| Task | Owns | Work class | State |
| --- | --- | --- | --- |
| **T1 Proof on the phone** (D3, D4, D5): a small separate test app with 12 exercises. Look, colours, black level, speed. Go if a film starts within half a second and loses fewer than 1 in 50 pictures, and the owner likes it | nothing in this repository | Standard code | Left out by the owner on 2026-12-26: the app itself went on the phone instead, and they approved it the same day |
| **T2 Files and table** (A1, A10): stills, films, manifest with checksums and the person's place, one tool that writes the Dart table and checks source and APK. Removes both generated editions, their three tools and the artwork-library page | `assets/exercise_media/`, `tool/exercise_media.py`, `lib/catalog/catalog_artwork*.dart`, `pubspec.yaml`, `Makefile`, CI, `tools/artwork-library/` | Standard code | Done, reviewed |
| **T3 Stills in the look** (A1–A3, A8): shader, lists and exercise page. The Profile row goes; the text for sync conflicts of its value stays | `shaders/`, `lib/catalog_ui/catalog_media_widgets.dart`, `catalog_artwork_edition.dart`, `lib/ui/slot_summary.dart`, `profile_screen.dart` | Standard code | Done, reviewed |
| **T4 Film on the exercise page** (A4–A6, A8, A12) | `lib/catalog_ui/`, `pubspec.yaml`, `assets/licenses/android-libraries.md` | Standard code | Done, reviewed |
| **T5 "Show exercise" in the workout** (A7, A12) | `lib/session/active_session_screen.dart`, `lib/l10n/` | Standard code | Done, reviewed |
| **T6 Notices and documents** (A11): notice and licence text, root notice, README, licensing, media page, `AGENTS.md` | notices, `docs/alkion/`, `lib/ui/licenses_page.dart` | Docs | Done, reviewed |
| **T7 Phone check and publication** (A9, A10): release build beside the numbers of today's build, the owner's look, range review, publication on the owner's word | `docs/alkion/acceptance.md` | Coordinator | Done; not measured (see [acceptance](../alkion/acceptance.md)) |

The files of the set were committed once, after the owner had seen the app on the phone (D9).

## Checks

- T2: the tool on the full set and on broken copies (missing, extra, changed, wrong size), the exact catalog match, `verify-android-libraries`.
- T3: the existing picture tests, extended; one sheet with all 453 list pictures drawn by the real widget, looked at.
- T4: widget tests with a fake player for A4–A6 and A8. Films in the iOS simulator run (`ios.yml`); if they do not play there, the still stays and the gap is noted.
- T5: the workout's menu tests, extended by typed values and a running timer.
- Before publication: the full suite once, a release APK, one independent review of each task, the outgoing range check.

## Results

At `0ae6f243`, with the set in the working copy:

- `make -C app test` → 6,645 passed, 5 skipped.
- Release APK at `c0bac9fd` → 121.5 MB, all 906 files checked, no new permission.
- The app itself on an emulator (OpenGL ES): the film takes over from the still without a flash or a jump and repeats. It pauses on a tap, under a dialog and in the background, also after two locks in a row, and goes on. With battery saver or reduced motion it waits for a tap. Fifteen players made, fifteen let go. A page scrolled halfway shows the same pattern, pixel for pixel. "Show exercise" leaves a typed weight as it was.
- The release APK at `b13e60c9` went on the phone on 2026-12-26, over the version before it. That one was not measured first, so A9 is judged by use. The owner approved the set and its publication the same day.
- One independent review of each task; findings fixed and checked again.
- The iOS run opens the exercise page and waits for its film. It played on the simulator at the first run (`ios.yml` 51963989795), in the same look.

## Risks

- The film with the shader has run on one phone and on emulators (Vulkan and OpenGL ES). If a phone shows dropped pictures, films use the colour matrix without the pattern; stills are not affected.
- iOS is known from the simulator only.
- Changing the look later is cheap, because colour and pattern are drawn on the phone. Changing the movements or the figure means new files, which grow the public history again.

## Next

Nothing in this plan. Later, each on its own: a female figure, and reduced motion and Low Power Mode on iOS.
