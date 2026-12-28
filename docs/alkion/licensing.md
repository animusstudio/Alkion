# Alkion licensing and commercial options

Effective policy: 2026-11-04; for the exercise pictures and films, from their
first publication. This guide describes the grants identified by the
[root notice](../../NOTICE.md); the standard license texts govern. It grants
only rights the licensor controls and does not establish ownership,
copyrightability or exclusive rights in a product idea by assertion.

## Software and the legacy MIT boundary

Copyright (c) 2026 psychonaut0 for owner-controlled software contributions.
New owner-controlled software in the publication snapshot after public base
[`9366452b51e8d9f43a96ed361241ba90337dbc33`](https://github.com/animusstudio/Alkion/tree/9366452b51e8d9f43a96ed361241ba90337dbc33)
is licensed **AGPL-3.0-only**, using the unmodified GNU Affero General Public
License version 3 in [LICENSE](../../LICENSE). This covers owner-controlled
program code, build/test/tooling and associated software documentation, except
the legacy and separate material identified here and in its own notices.

Software already published under MIT at that public base, earlier MIT releases
and the portions incorporated from them keep those permissions. The exact
original copyright 2026 psychonaut0 MIT notice is retained in
[LICENSES/MIT-legacy.txt](../../LICENSES/MIT-legacy.txt). Recipients may continue
to use, redistribute or modify that material under MIT, retaining its notice.
The new grant neither revokes those permissions nor offers the new
owner-controlled additions under MIT. The combined current program includes
AGPL-covered work; the legacy MIT grant does not cover that new work.

AGPL permits commercial use, modification and sale. Its applicable conditions
include preserving notices, licensing covered conveyed works under AGPL and
providing Corresponding Source when required. Section 13 also requires a
modified version that supports remote network interaction to prominently offer
its interacting users access to that version's Corresponding Source. The
[official AGPL text](https://www.gnu.org/licenses/agpl-3.0.html) defines these
obligations. Compliance does not require payment to this project, project
affiliation or an upstream pull request.

## Exercise pictures and films

The grant covers exactly the 453 stills in `app/assets/exercise_media/stills/` and
the 453 silent films in `app/assets/exercise_media/films/` identified by the
checked-in [manifest](../../app/assets/exercise_media/manifest.json). The licensor
and attribution name is **psychonaut0**. Copyright (c) 2026 psychonaut0, to the
extent protected rights exist and are held by the licensor. The material is
licensed **Creative Commons Attribution-NonCommercial-NoDerivatives 4.0
International (CC BY-NC-ND 4.0)**; see the
[notice](../../app/assets/exercise_media/NOTICE.md) and
[full text](../../LICENSES/CC-BY-NC-ND-4.0.txt). The notice gives the example
credit.

In short, and the
[official legal code](https://creativecommons.org/licenses/by-nc-nd/4.0/legalcode)
governs, including its exceptions and limitations:

- You may view, copy and share the files unchanged for non-commercial purposes,
  with the credit.
- Commercial use is not permitted.
- You may not share changed versions.

For commercial use, ask the licensor for separate written permission. Anyone who
distributes Alkion commercially must take these stills and films out first or get
that permission. This restriction is on these files only. It does not limit the
rights the AGPL gives in the program, commercial use included.
`app/assets/exercise_media/noise.png` is part of the software (AGPL-3.0-only), not
of this grant.

The muscles come from BodyParts3D, © The Database Center for Life Science,
CC BY 4.0; the body shape from a CC0 scan of the Doryphoros; the base mesh and
head from MakeHuman, CC0. This license adds no limits to that source material.
The working files are not part of this repository. The pictures show how an
exercise looks; they are not coaching or medical advice.

### Earlier illustrations

Earlier published versions held generated exercise illustrations in
`app/assets/exercise_artwork/`, 771 lossless WebP files in each of two editions.
They are no longer in the source tree. They stay licensed
**CC BY-SA 4.0**, attribution psychonaut0, in the versions already published; the
[last commit with them](https://github.com/animusstudio/Alkion/tree/6a9ae598483cb33c7e3dd09d44ea0592f815fc55)
carries their manifests and notice. The
[license text](../../LICENSES/CC-BY-SA-4.0.txt) stays in this repository.

## Body figure

The 3D body figure in `app/android/app/src/main/assets/body_models/` is licensed
**CC BY-SA 4.0**, with **psychonaut0** as licensor and attribution name. It is
made from BodyParts3D muscles (CC BY 4.0, credit required), a CC0 scan of the
Doryphoros and the CC0 MakeHuman base mesh. The grant covers the three runtime
files; the working files are not supplied. Credits, changes and links are in the
[body figure notice](../../app/android/app/src/main/assets/body_models/NOTICE.md).
The earlier body models are not part of this repository and no licence is
granted for them.

The app shows this credit, and those of its other parts, on the licenses page at the
foot of Profile. A new bundled part with its own license needs a row there. Android
libraries are listed in `app/assets/licenses/android-libraries.md`; the release-mode
build fails when one is missing there (`make -C app verify-android-libraries`).
What the iPhone app contains beside the Dart packages is in
`app/assets/licenses/ios-libraries.md`, read by hand; no build checks it.

## Exercise catalog data

The exercise catalog bundled in every build lives in `app/assets/catalog/`: the
catalog, browse, muscle and muscle-scope data files and their schemas, listed
with SHA-256 digests in its `manifest.json`. The licensor and attribution name is
**psychonaut0**. The data is licensed **Creative Commons
Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)** to the extent rights
exist in it. This grant is separate from the AGPL-3.0-only software and from the
grant for the exercise pictures and films above; it adds nothing to either.

The data notice adds one permission: an application may display or bundle
unchanged copies of the data, with its notices intact, without that application's
code becoming subject to ShareAlike. The application's software licence and the
data licence stay separate. The example credit in the notice is "Alkion exercise
catalog — psychonaut0 (2026), CC BY-SA 4.0. Unmodified." The notice's wording
governs; this guide does not add to it.

Some search terms are product or brand names, kept only as search vocabulary; the
names remain their owners', with no affiliation or endorsement. The data comes
without warranty (section 5 of the licence text). Much of it is editorial content
drafted with AI agent assistance and not yet accepted in a row-by-row human
review; the provenance file counts it per class, and the data can be wrong. No
legal review was obtained.

Read the [data notice](../../app/assets/catalog/NOTICE.md),
[provenance](../../app/assets/catalog/PROVENANCE.md) and
[licence text](../../app/assets/catalog/LICENSE.txt) shipped with the data. They
travel with it. See [the catalog page](exercise-catalog.md) for the contents and
the import route.

## Separate material and rights

| Material | Terms and boundary |
| --- | --- |
| `app/assets/workout_guide/` | Existing CC BY-SA 4.0 artwork with Everkinetic/Bryl Lim attribution; upstream software/documentation MIT terms remain separate. Retain all [upstream notices](../../app/assets/workout_guide/ATTRIBUTION.md) and recorded changes. These are not the app's own exercise pictures. Since 2026-11-08 it is kept in source only and is not bundled in the app ([notice](../../app/assets/workout_guide/NOTICE.md)). |
| Glyphs in `app/assets/icons/` | The 51 pinned Iconoir originals (50 regular outlines and the solid star) retain their separate MIT grant. The 42 original Alkion category outlines (`alkion-*.svg`) follow the owner software AGPL-3.0-only grant. The bundled [NOTICE](../../app/assets/icons/NOTICE) and [source/provenance record](../../app/tool/iconoir/README.md) distinguish both scopes. |
| Fonts in `app/assets/google_fonts/`, `docs/assets/brand/fonts/` and study folders | Their accompanying OFL notices remain in force, including for font material used in brand assets. |
| Dependencies and third-party study material | Their own licenses/notices remain in force, including the [retained MakeHuman notice](../design/body-3d-study/assets/MakeHuman-LICENSE.md). The root grant does not relicense them. |
| Brand/launcher artwork, names, logos and trademarks | Outside the new AGPL/software grant and the exercise-media grants. Existing permissions are unchanged; no trademark or endorsement permission is added. |
| Distinct non-software artwork, external source inputs and other private content that no grant above covers | Outside these new grants. Existing source terms and staging/publication boundaries for distinct material remain; inclusion in a build or local access does not supply missing rights. |

Keep [NOTICE.md](../../NOTICE.md), the applicable license texts, the exercise-media,
body-figure and catalog-data notices, all third-party notices and required attribution available with source
redistribution. If distributing binaries or media separately, satisfy the
applicable licenses in that medium, including source and attribution duties;
the presence of source notices alone does not complete every distribution duty.
Existing dated records describe the terms and evidence at their recorded trees.

## Optional separate commercial arrangements

Users who comply with AGPL or CC BY-SA may use the material under those licenses
commercially without buying an exception. The exercise stills and films are
different: their license does not permit commercial use. A separate written
agreement may be possible for particular owner-controlled rights, for example
permission to distribute owner-controlled software under different source-sharing
terms, or to use the exercise stills and films commercially.

Contact [psychonaut0](https://github.com/psychonaut0), the repository owner,
through the contact route on that profile to discuss the material, intended use
and requested exception. This is an invitation to discuss terms, not a price,
binding sales agreement, automatic exception or promise that an exception can
cover the entire program. The standard licenses remain available independently.
See [GNU guidance on selling exceptions](https://www.gnu.org/philosophy/selling-exceptions.html)
and [CC guidance on separate agreements](https://creativecommons.org/faq/#can-i-enter-into-separate-or-supplemental-agreements-with-users-of-my-work).

Other contributors retain copyright in their contributions. An ordinary AGPL
contribution does not transfer copyright or silently authorize proprietary
relicensing. An exception covering another contributor's work requires the
necessary separate permission; otherwise retain its applicable license, exclude
it or replace it lawfully. The owner cannot waive third-party software, font,
Workout Guide or other source restrictions merely by offering
commercial terms. No contributor assignment or commercial contract is created
by this guide.

## License text verification and publication

The standard texts were downloaded as bytes from the official publishers on
2026-11-04 and copied without modification. SHA-256:

| Local file | Official source | SHA-256 |
| --- | --- | --- |
| `LICENSE` | [GNU AGPLv3 text](https://www.gnu.org/licenses/agpl-3.0.txt) | `0d96a4ff68ad6d4b6f1f30f713b18d5184912ba8dd389f86aa7710db079abcb0` |
| `LICENSES/CC-BY-SA-4.0.txt` | [CC BY-SA 4.0 text](https://creativecommons.org/licenses/by-sa/4.0/legalcode.txt) | `28a9529c7d0bb4dc51f4bf5c116a3d16ef247a052f7591466768ddf563fd1cf5` |

`LICENSES/CC-BY-NC-ND-4.0.txt` was added later. On 2026-12-26 it matched the
official
[CC BY-NC-ND 4.0 text](https://creativecommons.org/licenses/by-nc-nd/4.0/legalcode.txt)
byte for byte, SHA-256
`38762e3777f4ec00a6f769062a7c3f704fb78ce08303ecff88558da4c49cf9ea`.

The publication snapshot is being prepared directly after the public base above.
Original unpublished development history must be preserved privately before
local-main replacement; it is not intended for public ancestry or archive
publication. Dated qualification SHAs remain evidence references and are not a
promise that their commits will appear in public history. The prior public
ancestry and its MIT grants remain intact. Licensing approval does not itself
authorize a public push, deployment, signing or release; the owner's publication
hold requires final direction on the reviewed candidate.
