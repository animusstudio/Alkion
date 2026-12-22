# Common exercises and shorter names in the bundled catalog

2026-12-22 · Standard lane · Implemented on `feat/catalog-basics-names-final-20261222` from `e2a9e113`. **The owner has not yet approved the export pair** (its rights review passed): nothing here is published before that approval. `lib/` and `test/` paths are relative to `app/`.
Parent: [common exercises first in catalog search](2026-12-22-catalog-search-order.md). Contract: [bundled public exercise catalog](../alkion/exercise-catalog.md).

## Outcome

The bundled catalog holds 21 more exercises, among them the flat barbell and dumbbell bench press, the barbell curl and the hammer curl. Names are short and read as people say them ("Bench press", "Panca piana bilanciere"). Every replaced name still finds its exercise, and saved data does not change.

## Acceptance

- **B1** The committed bundle is the export byte for byte, and the pair is equal in its three places.
- **B2** Every exercise has its picture in both editions.
- **B3** On each query set of the search order test the wanted exercise is first for at least 90% and in the top three for at least 95%. Every name of the earlier bundle leads to its exercise in English and Italian.
- **B4** Exercises, plan slots, drafts and sets saved with the earlier bundle open with the same bytes and the name they were saved with, and stay the same catalog exercise.
- **B5** `shoulder press` leads with the free weights in English and the machine in Italian; no other query changes.

## Tasks

| Task | Owns | State |
| --- | --- | --- |
| T1 Import | `assets/catalog/`, the pair, counts, `test/catalog/`, artwork review page | Done |
| T2 Saved data | `lib/catalog_ui/catalog_runtime_state.dart`, `lib/ui/day_view.dart`, `lib/session/active_session_screen.dart`, `test/catalog_ui/catalog_saved_with_earlier_bundle_test.dart` | Done |
| T3 Search | `lib/catalog/catalog_index.dart`, `lib/catalog/catalog_priority.dart`, search order test and fixtures | Done |
| T4 Docs | the catalog contract, this plan | Done |

## Results

First and top three on the search order queries, in picker order:

| Set | Earlier bundle | This bundle |
| --- | --- | --- |
| English (184) | 83.7%, 84.2% | 99.5%, 99.5% |
| Italian (127) | 85.8%, 86.6% | 100%, 100% |
| Common names (100) | 91%, 91% | 99%, 99% |

The two misses are `stairmaster`, which the catalog leaves out, and `Machine Seated Crunch`.

Before T2, a new bundle turned every saved exercise into a custom one: no picture or muscle group in Plan, no setups, and a second row in the picker. With T2 all 432 exercises of the earlier bundle, saved in a disposable store, stayed catalog exercises and moved to this bundle on new use with their saved name.

## Limits

- What a bundle change keeps, and its remaining limits, are in the [exercise catalog](../alkion/exercise-catalog.md#saved-data-and-a-new-bundle). Favourites, last values, best loads and synced exercises did not cross one before; the owner decided on 2026-12-22 that they are fixed before this bundle ships: [saved data across catalog bundles](2026-12-22-saved-data-across-catalogs.md).
- Two names per exercise can show for a while: saved ones keep their name.
- Two of the new pictures are flagged for manual review: the Pendlay row (male) and the band pull-apart (female).

## Checks

`make -C app analyze`, `format`, `test-catalog-import`, `verify-catalog-bundle`, `make -C app test TEST=test/catalog` and `TEST=test/catalog_ui`; the full suite once before delivery. A check on the phone stays with the owner.
