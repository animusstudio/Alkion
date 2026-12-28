# Saved data across catalog bundles

2026-12-22 · Full lane · **Done** 2026-12-22 (PR #74). **Implemented.** The design and code reviews of 2026-12-22 passed with fixes, which are in this text. `lib/`, `test/` and `tool/` paths are relative to `app/`; line numbers are those before this plan's first code change.
Parent: [common exercises and shorter names](2026-12-22-catalog-basics-names.md), whose limits this plan removes before that bundle ships. Contracts: [exercise catalog](../alkion/exercise-catalog.md#saved-data-and-a-new-bundle), [storage](../alkion/storage.md), [sync protocol](../alkion/sync-protocol.md).

## Outcome

After an app update with a new catalog bundle, last values, best loads and progress lines continue for every exercise that did not change. Favourites and recents are still there. An exercise that came by sync with another bundle's selection can be used at once. No stored record is rewritten, and there is no schema, protocol or server change.

## What the code does today

- `compatibilityKey` (`lib/domain/catalog_execution.dart:232`) holds the bundle digest and the binding revision. An upgrade changes both and keeps the tracking context, so the reads find the older sets by `tracking_context_id` and then drop them (`lib/data/catalog_load_history.dart:85`, `:137`).
- Favourites and recents are one `local_state` row per bundle digest (`lib/data/catalog_personal_state.dart:40`).
- A muscle pin names its source bundle, so another bundle cannot rebuild it. `validateCatalogSelection` then throws `catalog_missing_pin` (`lib/data/catalog_execution_repository.dart:923`) before the upgrade check is reached (`:1489`).
- The same check guards the finish (`lib/data/session_writer.dart:404`), a History edit (`lib/data/session_repository.dart:756`) and saving a day (`lib/data/day_template_repository.dart:558`). A workout started from a synced plan slot keeps the slot's selection when its pin is missing (`lib/session/active_session_controller.dart:1836`), and **its finish is refused**. A probe with two stores and the reference server confirmed the refusal. This is a defect today, not only after a bundle change.
- A phone that got its records by sync late fails before the pin check. It holds only each setup's current revision, so `_selectionHistory` (`:857`) cannot find what an older set, an older plan slot or an unmoved setup quotes: a History edit and a day save give `catalog_context_mismatch`, picking an unmoved second setup gives `catalog_binding_mismatch`. A reinstall followed by a sync puts a phone in the same place.

## Decisions

**D1 · A second key, for comparison only.** `CatalogSelectionEvidence.setupKey`, computed once per instance, holds: exercise, context, binding ID, family, variant, variant revision, `executionSha256`, measurement profile, resistance source, load convention. It leaves out the bundle digest and the binding revision.

- A changed variant revision, execution digest, profile, resistance source or load convention still separates.
- The binding revision carries no other meaning: a binding is written again only for another bundle (`catalog_execution_repository.dart:1477`) or from a server record, and an upgrade refuses another variant revision.
- A version 1 catalog selection has no execution digest. Its `setupKey` keeps the bundle digest and binding revision, so it compares as today and keeps its own group. Only two paths make one: a build with an unassessed, non-public catalog (development builds before the public bundle), and a sync record another client wrote that way. The app's repository writes version 2 for every exercise of the public bundle, so records an import made through it are version 2. One bundle writes only one version, so nothing that is together today comes apart. A version 1 setup that moves to version 2 is a limit, below.
- Custom exercises hold null in every catalog field and are unaffected.

**D2 · `compatibilityKey` stays byte for byte.** Every stored value keeps its form and meaning, and stays readable by this build and the earlier one.

| Use | Stored? | Key |
| --- | --- | --- |
| Last sets, load observations, so best load, prefill and the Progress line (`catalog_load_history.dart:85`, `:137`; `progress_repository.dart:17`) | no | `setupKey` |
| PR grouping at finish, edit and sync apply (`catalog_load_history.dart:256`) | no | `setupKey` |
| `coverage_bytes.compatibilityKey` in `derived_results` (`:300`), read by `prUnitSql` (`:24`) | yes, hashed; raw before schema 9 | exact key of the set's own selection |
| Live workout: top set, PR count, next set's index, "already in this workout" (`exercise_block.dart:34`; `active_session_controller.dart:2460`, `:2537`, `:2820`) | no | `setupKey` |
| Draft and recovery maps for best, last metrics and last sets, and the carried values (`active_session_controller.dart:467`, `:576-611`) | yes, raw | exact |
| Setup rename guard (`catalog_execution_repository.dart:1746`): a rename must not change the bundle | no | exact |
| History's dependency cache (`session_repository.dart:92`, `:482`, `:547`): dependencies belong to one binding revision | no | exact |
| Block cutting in History, resume and the JSON export (`session_repository.dart:36`, `resume.dart:199`, `alkion_exports.dart:98`), set label (`active_session_screen.dart:1314`), day editor and Progress caches | no | exact |
| `ProgressSetRow.setupKey` (`progress_sets.dart:168`), no reader in `lib/` | no | the new key |

Sync bodies carry whole selections, never a key or a derived result; a downloaded workout's marks are derived on the phone. Backups copy the store's rows. Neither changes.

**D3 · PR marks.** New derivations compare by `setupKey` and keep the coverage's form. A group has one top set, so `COUNT(DISTINCT …)` still counts one PR per setup. Older derivations are not recomputed; an edit writes a new one, as today.

**D4 · Favourites and recents are read across, then written once.** With no row for the current digest, `loadIn` takes the most recently updated readable `exercise-discovery:<digest>:shared` row (`updated_at` as an instant, then the state key) and returns it with revision 0.

- One row, not a merge. Rows written before this change started empty, so an older one may hold more, but a favourite missing from the latest row can also be one the user removed there. The latest row is the last state the user saw.
- The read writes nothing. The first change writes the current digest's row; older rows are never touched. So the carry is idempotent, and an earlier build finds its own row.
- A choice whose variant the bundle lacks is left out, in this path only. Custom exercises and setups stay. A favourite marks an exercise, not evidence, so a changed variant revision keeps it.
- The saved `labels` map has no reader and is not carried. An older row that is unreadable or newer, also in a single choice, is skipped and kept, and the next older one is taken.
- The rows are never synced (protocol 6.6) and are in backups, so an older backup restored into this build carries them too. Changes made in an earlier build after a downgrade stay in that build's row.

**D5 · What may move without its pin.** Only a version 2 selection, only when the failure is `missing_pin` (never corrupt, conflicting, foreign or another namespace), and only when the variant revision, the selection's own `executionSha256` and its profile equal the current bundle's. `prepareSelectionIn` then writes what every upgrade writes: a new binding and context revision with the current bundle's pin. The old pin is not rebuilt. One shared function holds this rule and replaces `_sameExecution` (`catalog_runtime_state.dart:251`). With a pin present, today's stricter check stays.

- A setup's current context whose binding revision was never received here is accepted when the live binding has the same variant, variant revision, family, namespace and profile. The context itself must be the live row.
- A binding and a setup can come from different bundles; each is checked by the same rule before the move.
- A new setup starts from the current bundle instead of copying an older selection with its missing pin (`catalog_runtime_state.dart:411`).

**D6 · Plan slots and the workout start.** `resolveMusclesIn` gets an explicit mode for new use, taken by the workout start, Plan and Today: a selection that passes D5 gives the current assessment, with no recorded profile. History and Progress do not take it, so past sets show stored muscles or unknown.

- A phone that joined late may hold a slot quoting a context revision it never received. At workout start such a slot uses its setup's current selection when both have the same `setupKey`, then upgrades as usual.
- The slot itself is not rewritten. A refusal at any step keeps the selection the slot recorded and never stops the start.

**D7 · Saved work is never refused for what this phone did not receive.** Finish, History edit and day save accept a selection when its revisions match and its pin is only missing, or when it is identical to one already stored on that set, on another set of the same workout, or on the slot it came from. It also accepts a selection of which only the binding revision was never received: a revision of its setup must hold the whole selection, and the live binding must be the same exercise. The setup may have moved on since the workout took it. Setup rename accepts a live setup without its pin. A corrupt revision, or a corrupt, conflicting or foreign pin, is refused as today. The selection is stored as it is and its muscles stay unknown. This also covers a block edited before the deferred upgrade lands (`active_session_controller.dart:1942`), a failed upgrade and drafts that already exist. Sync already stores such rows.

## Acceptance

- **C1** With an unchanged exercise, best load, last values, last sets, prefill and the Progress line are equal before and after the upgrade, and a lower load is no PR.
- **C2** A changed variant revision, execution digest, profile, resistance source or load convention, or another setup, still separates.
- **C3** After opening, upgrading, finishing and editing, every earlier row in the store has the same bytes, and earlier raw and hashed keys, drafts and recovery snapshots still open.
- **C4** Favourites and recents of the latest earlier bundle show in order; missing variants are left out; a second launch gives the same; a removed favourite stays removed; the older row is byte equal.
- **C5** An exercise synced from a phone with another bundle can be picked, started from a synced plan and finished; the new sets have the current pin, the downloaded ones stay unknown. This holds for a default and a second setup when the other phone moved only one of them.
- **C6** A workout whose selection lacks its pin, or quotes a setup or binding revision this phone never received, can be finished, resumed and edited, and a day with such slots can be saved. Corrupt and conflicting pins are refused as before.
- **C7** After syncing back, both phones hold equal record bodies with no drift, with the reference server unchanged.
- **C8** On the synthetic year, the load reference, the Progress series and a finish take no longer than before, and the catalog state still opens in one store call.

## Results

The pair check passes from the published bundle to this one: all 432 earlier exercises continue. Host timings on its history of 835 workouts and 16,700 sets over four years, sets of the earlier bundle; the old key is one run with `setupKey` returning `compatibilityKey`, the new key three runs:

| | Old key | New key |
| --- | --- | --- |
| Load reference | 23 to 26 ms | 18 to 37 ms |
| Progress line | 26 to 33 ms | 18 to 48 ms |
| Finish | 169 ms | 161 to 255 ms |
| 20,000 comparisons | 75 ms | 0.6 to 0.7 ms |

- Runs differ more than the keys do: the reads cost the same, and only the comparison itself is faster. The slowest values are from the first run.
- After the change to this bundle, a load reference takes 17 to 19 ms, a Progress line 20 to 24 ms and a finish 147 ms.
- The first workout start after a bundle change took 1.7 s on this history, because each setup that moves read every stored pin. `prepareSelectionIn` now reads only the pins its selections name: 0.2 to 0.3 s.

## Non-goals

Rewriting or recomputing stored records, syncing favourites, rebuilding other bundles' pins, version 1 selections across bundles, merging favourites changed in an earlier build after a downgrade, moving a changed exercise, and new names on saved exercises.

## Tasks

| Task | Owns | After |
| --- | --- | --- |
| T1 Comparison key (D1 to D3) | `lib/domain/catalog_execution.dart`, `lib/data/catalog_load_history.dart`, `lib/data/progress_sets.dart`, `lib/session/exercise_block.dart`, the comparisons in `lib/session/active_session_controller.dart`, their tests | review |
| T2 Favourites and recents (D4) | `lib/data/catalog_personal_state.dart`, the personal state part of `lib/catalog_ui/catalog_runtime_state.dart`, their tests | review |
| T3 Missing pin (D5 to D7) | `lib/data/catalog_execution_repository.dart`, `session_writer.dart`, `session_repository.dart`, `day_template_repository.dart`, `planned_workload.dart`, `lib/ui/today_screen.dart`, the workout start, `materialize`, `test/sync/` | T1, T2 |
| T4 Real bundle pair, timing, docs | a check in `tool/` that takes the earlier bundle's folder as an argument, the three contracts, `docs/alkion/development.md`, this plan | T3 |

## Checks

- Synthetic earlier and next bundles in the committed tests, so nothing is pinned to the final export. Each separating field of C2 has its own case. The test that expects no favourites for another digest changes on purpose.
- Disposable stores with a synthetic history: the real earlier and new bundle for every shared exercise (T4), an earlier backup restored into this build, and two phones with different bundles in both directions through the reference server.
- A kill between the upgrade commit and the draft save, and during the first favourites write. An earlier backup with favourites, several setups and an active draft, restored and then upgraded.
- The bundle pair check fails when a shared exercise's measurement definition changes without a new variant revision. A history of several years with the real pair gives the timings.
- `make -C app analyze`, `format`, the owned tests per task, and the full suite once before the final review. A check on the phone stays with the owner.

## Risks

- **Load meaning without a pin.** The pin also holds the measurement definition (load policy, conventions); a selection holds only the profile. Without a pin, a changed definition under an unchanged profile goes unnoticed. The catalog contract requires a new variant revision for such a change, and the bundle pair check enforces it.
- **A phone on an earlier build** refuses an exercise the updated phone has moved, and cannot finish a workout with it, until it is updated too. New code cannot fix that; the release note must say: update every phone before the first workout.
- **Two phones on different bundles, both with this change,** can move a setup back and forth. Each move happens only on new use and adds one revision; comparison is unaffected.
- **Existing PR marks** made while an exercise was split stay as stored, so an old mark can be lower than an earlier best.
- **A reinstall followed by a sync** brings no pins, and the current bundle cannot rebuild earlier ones, so muscles of sets made with the earlier bundle stay unknown there. A backup restore keeps them.
- **An automatic move changes the exercise's record,** as any other change does. With a server that keeps whatever arrives last instead of merging, a move on one phone can remove a setup made offline on the other; its sets and their best stay. It could win over a rename in the same way, but the app cannot rename a setup today: a nickname is set only when the setup is created.
- **A version 1 setup that moves to version 2** starts its last values and best again, as today; History keeps every set. Joining the two needs proof that both ran the same execution, and no bundle writes both versions, so no pinned version 2 selection of the same bundle can give it.
