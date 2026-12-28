# Common exercises first in catalog search

2026-12-22 · Standard lane · **Done** 2026-12-22 (PR #72). **Approved** by the owner on 2026-12-22. Branch `feat/catalog-search-priority-20261222` from `a8ee89a4`. `lib/` and `test/` paths are relative to `app/`.
Parent: [public catalog bundle](2026-11-23-public-catalog-bundle.md). Contract: [exercise catalog, search and presentation](../alkion/exercise-catalog.md#search-and-presentation).

## Outcome and why

Typing a common word shows the exercise most people mean first, in English and Italian. Before this plan, equal matches were ordered by the number of execution details and then by a random ID, the live workout picker sorted every search by name, muscle words matched names instead of muscles, and `sit ups` or `skull crushers` found the exercise only where an alias happened to exist.

## Acceptance

- **S1** On three query sets over the bundled catalog (English, Italian, common names), the wanted exercise is first for at least 75% of each set, in the order the picker shows. An exercise the bundle does not hold counts as a miss. A short list of the best known words always leads with its exercise.
- **S2** Popularity only orders exercises that match equally well. Where it misleads (`chest press`, `floor press`), a small list of queries names the exercise that leads. Neither adds a result.
- **S3** A muscle word lists the exercises that train the muscle before exercises that only have the word in their name.
- **S4** Plurals and joined or split words find the same exercises. Shown names, personal names and alias scopes do not change.
- **S5** Search results keep the search order in every picker mode; without a query, lists stay alphabetical.
- **S6** A recently used exercise comes before others that match equally well, and never before a better match.
- **S7** In the Plan picker a query shows up to five exercises first, then the families and collections.
- **S8** Index build and search time stay about where they are.

## Non-goals

Catalog data files, renamed or added exercises, new aliases, German and Spanish vocabulary, usage analytics, online search.

## Tasks

| Task | Owns | Acceptance |
| --- | --- | --- |
| T1 Order and matching | `lib/catalog/catalog_index.dart`, `lib/catalog/catalog_priority.dart`, `test/catalog/` | S1 to S4, S8 |
| T2 Picker | `lib/catalog_ui/catalog_picker.dart`, `test/catalog_ui/` | S5 to S7 |
| T3 Docs | the exercise catalog contract, this plan | all |

## Checks

`make -C app analyze`, `make -C app format`, `make -C app test TEST=test/catalog` and `TEST=test/catalog_ui`; the full suite once before delivery. A check on the phone stays with the owner.

## Task state

T1 to T3 done 2026-12-22. First result on the bundled catalog, in picker order, before and after: English 33% to 84%, Italian 31% to 86%, common names 63% to 91%. On the host the median search went from 0.83 to 0.47 ms and the index build from 34 to 36 ms. Independent review PASS;
  full suite at `a9acd584` PASS (5861 passed, 3 skipped), catalog tests repeated after the review
  fixes. The phone check is open.

## Limits

- The priority is an editorial judgement from sources that lean towards strength training; recents correct it per person.
- Some of the best known exercises, such as the flat barbell bench press, are not in the bundled catalog. The priority list already names them, so they lead once a catalog brings them, and the thresholds of S1 rise then. Done in [Common exercises and shorter names](2026-12-22-catalog-basics-names.md).
