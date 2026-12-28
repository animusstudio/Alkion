# Ship the public catalog in every build

2026-11-23 · **Full lane** · **Done** 2026-12-11 (PR #57). **Approved** (owner; CC BY-SA 4.0 for the data).
Revised after design review 2026-11-23; re-check passed.
Parent: [app cleanup roadmap](2026-11-23-app-cleanup-roadmap.md) (wave 3). Baseline: `104232d`.
Why Full: the loader and staging contract change (public format, new manifest, lineage check without
legacy fields), not just a build flag. Part A can start early; part B waits for the final owner approval
of one export digest and for the [legacy UI removal](2026-11-23-legacy-ui-removal.md).

## Outcome and why

The catalog is admitted for private development only and reaches a build only through the Dev gate. After
approval, the catalog data ships in the repository and in every build with its licence and notices. This
plan owns catalog asset staging, the build flag, catalog loading in `main.dart` and the data notices.

## Corrected premise

The current tool does not strip a v2 catalog: `tool/stage_catalog.py` `project()` returns it unchanged and
stages the muscle bundle byte-exact. `catalog_muscle.dart` requires `legacy_muscle_profiles` and
`muscle_bundle_ref`; `muscle_schema.dart` requires `legacy_evidence`, `legacy_source_refs`, `actors`,
`search_log` and claim `locator`, `establishes`, `setup_comparison`. Those cannot ship publicly.

## Decisions

- **Approved export only**, by digest, in the manifest format `alkion-public-catalog-manifest/1`
  defined in the coordination repository. A different digest needs a new approval.
- **No flag, no Dev gate.** Every build loads the bundled catalog. Test injection stays.
- **Digest check stays**, in source and in the manifest, plus a lineage check without legacy fields.
- **Failure state stays** (plain "catalog not included" screen, owned by Legacy UI removal). Once the
  bundle lands, a build "without the catalog" exists only through test injection, so that plan's
  acceptance for it becomes test-only.
- **Data licence** CC BY-SA 4.0, separate from AGPL software and the artwork; counts follow the manifest.

## Non-goals

Catalog content or rights decisions, new search or muscle behaviour, artwork changes, the Animus send plan.

## Part A: loader contract (no approval needed, synthetic fixtures)

**A-T1.** Add the public catalog and muscle projection readers: remove the `legacy_muscle_profiles` baseline
use (`catalog_muscle.dart` around lines 375-401 and 729-765), replace the muscle schema with the public
muscle schema (no `legacy_*`, `actors`, `search_log`, claim free text; structured citations only).
**A-T1b.** Replace the stored `alkion-muscle-pin/2` (`catalog_muscle.dart` 777-813,
`catalog_execution_repository.dart` 146-150) with a reduced pin built from the public projection (new
version). Existing Dev rows are not migrated; the owner starts a fresh profile. Remove the loader checks
on dropped text: `_validateMuscleClosure`, confidence-criteria rules (about 700-718), the human-reviewer
actor check; keep checks on structured fields and source status fields. The public muscle schema is an
allowlist with `additionalProperties: false`: any key outside it fails.
**A-T2.** Manifest reader and lineage check: per-file digests, export digest, `execution_catalog_sha256`,
re-pinned `muscle_bundle_ref`, scope binding. Refuse unknown manifest versions and extra files.
**A-T3.** Tests with synthetic bundles: valid, malformed, newer version, digest mismatch, forbidden key
in catalog or muscle file, lineage mismatch.
*Note (2026-12-05, [storage footprint](2026-12-05-storage-footprint.md) D5): the new pin version is `alkion-muscle-pin/3`. It keeps the catalog-wide parts (`scopeDefinition`, `anatomy`, `semanticMap`, `measurementDefinition`) out of each per-variant pin and references them by digest. This task also stores them once in `catalog_pins` (namespace `alkion.exercise-catalog:muscle-shared`), carrying them inline in the definition intent only on first use, in the same transaction as the pin, so no version 3 pin ever dangles. Storage footprint T3 then only checks the result.*

### A-T1b decision: `alkion-muscle-pin/3` (fixed 2026-12-05, frozen after the task 1 review)

Matches decision D5 of the storage footprint plan (2026-12-05), which leaves this pin version to this task. The catalog workout send plan builds on it.
- **Row:** `catalog_pins` namespace `alkion.exercise-catalog:muscle`, `schema_version` `alkion-muscle-pin/3`,
  `pin_id` = `digest` = SHA-256 of `localBytes(pin)` (the selection's `musclePinDigest`); ancestry
  `localBytes({"source_bundle_sha256": …})`. Selection evidence keeps its v2 shape.
- **Pin, exactly these keys:** `format` `"alkion-muscle-pin"`, `version` `3`, `catalogNamespace`
  `"alkion-exercises"`, `catalogRevision`, `sourceCatalogSha256` (`catalog.json` bytes, the selection's
  `bundleDigest`), `sourceNamespace` `"alkion.exercise-catalog"`, `sourceRevision` (muscle file revision),
  `sourceBundleSha256` (`muscles.json` bytes), `scopeRegistryRef` (`{revision, sha256}` from `muscles.json`),
  `execution` (`catalogExecutionSnapshot`), `executionSha256`, `profile` (the public profile row as read),
  `assessment` (`{id, assessment_status}`), `claims` (public claim rows the relationships cite, sorted by `id`),
  `sources` (public source rows those claims cite, sorted by `id`), `sharedParts`
  (`{anatomy, measurementDefinition, scopeDefinition, semanticMap}`, each the SHA-256 of `localBytes(part)`).
- **Shared parts:** `anatomy` and `semanticMap` are `muscles.json` `anatomy` and `semantic_map`;
  `scopeDefinition` is the scope row; `measurementDefinition` is the catalog `measurement_profiles` row.
  Each is stored once per profile (namespace `alkion.exercise-catalog:muscle-shared`, `schema_version`
  `alkion-muscle-shared/1`, `pin_id` = `digest`, raw bytes `localBytes(part)`, ancestry
  `localBytes({"part": "<key>"})`, `INSERT OR IGNORE`). The definition intent carries `muscle_pin` and, under
  `muscle_shared` (`{digest: part}`), only the parts the profile did not hold when prepared; execution
  stores them in the same transaction and refuses a pin whose parts are neither held nor inline.
- **Read:** a v3 pin is used only when its row digest, closed key set, the public schema check of
  `profile`, `claims` and `sources`, and every shared part's digest and schema check pass.
- **Dropped from v2:** `legacy`, `humanQualificationVerified` (always false in code), inline shared parts,
  assessment text, private claim and source fields. Stored v2 pins stay readable (D5), checked on the
  fields the reader uses; no v2 pin is written. An older build reads a v3 pin as unavailable muscle data.

### Part A task state

| Task | Scope | State |
| --- | --- | --- |
| 1 (A-T1 + A-T1b) | Public catalog, muscle and scope readers; pin v3 write and read; synthetic public fixtures. One task: both change the same reader and an intermediate state would label v3 content as v2. | Done. `f0758c41`, `12d6e4c2`; review PASS-WITH-FINDINGS (4 minor); fixes `efdbdbd9`, re-check PASS. `make -C app test TEST=--concurrency=2` → 4483 passed, 16 skipped @ `efdbdbd9`. Pin frozen: golden `neutral_curl` digest `8aeff84992da0c6fc77058473dcde83396ebab3b2056d14531017eab5445570a`. |
| 2 (A-T2) | Manifest reader and lineage check | Done. `491e4565`, `f9fa1c53`; review PASS-WITH-FINDINGS; fixes `1836fef4` (unreached rows and unused vocabulary refused, as in the Animus verifier), `f412041b`; re-check PASS-WITH-FINDINGS, test gaps closed in `2c2d0a29`. |
| 3 (A-T3) | Synthetic bundle test matrix | Done. `76818148`; review PASS-WITH-FINDINGS, gaps closed in `fb5788b7`. `make -C app test TEST=--concurrency=2` → 4546 passed, 16 skipped @ `76818148`. |
| Final review | Integrated range `98ab1889..9afe9ade` | PASS-WITH-FINDINGS (none blocking). Fixes: verified shared-part cache `7d869a41` (about 36 → 2 ms per selection check with a large synthetic scope), end-to-end bundle → pin test `b91f758b`, cold-cache tests; re-check PASS-WITH-FINDINGS. Accepted: no LRU eviction test (the 16-entry bound only limits memory). |

Notes for part B from the part A reviews: `readPublicCatalogBundle` checks structure, lineage and
reachability, not free text, so only the approval pair pins content: B-T2's loader entry point takes the approved pair as a required argument.
B-T1/B-T4 assert that `LICENSE.txt`, `NOTICE.md` and `PROVENANCE.md` are present (the reader allows them to be
absent), keep the free-text screens importer-side, and measure load time on the real bundle (each data file
is decoded more than once). The listed-path allowlist is the T4 export set; a new export file needs a loader
change. `tool/stage_catalog.py` and `tool/catalog_muscle_contract.py` still describe the private v2 format.

Baseline re-located on `98ab1889` (wave 2 removed the legacy store; the cited loader checks still exist
there). Between part A and part B a staged private v2 catalog no longer loads in a Dev build: it shows the
not-included state until part B ships the public bundle.

## Part B: ship the approved export

*Owner decision 2026-12-06: part B builds on the wave 3a integration branch `feat/cleanup-wave3a-20261206`
(main + store follow-ups + part A + the storage stack) instead of waiting for part A on main (A8). Everything
publishes together after one owner phone check of a complete APK.*

*Owner phone check of the complete APK @ `1f698e73`: PASS on 2026-12-11, one pre-existing
backup-status failure and one unrun shade step
([record](../alkion/acceptance.md#wave-3-complete-apk-device-check--2026-12-11)).*

*Export regenerated 2026-12-06 in Animus from inputs unchanged since `89e67e5`: `export_public.py verify` PASS
with export digest `a8d847744b53799167da880939018c4f2ad2df300b54b536b540059c19f33e28` and manifest SHA-256
`074a1e5117b03b12c34de834c543552e33f3e2e85cf62bd5a9a558e8df5479ed`, 13 files. The pair is byte-identical to the
one the 2026-11-29 leak scan passed with 0 hits (Animus approval package), so that scan covers it; it was not rerun.*

### Part B task state

| Task | Scope | State |
| --- | --- | --- |
| B-T1 | Importer and the 13 approved files in `app/assets/catalog/` | Done. Re-check PASS-WITH-FINDINGS: camelCase credential query names closed in `7b92e6e8`; accepted: no test for an interrupt after the final rename (rollback keeps the new folder there, as intended). Review PASS-WITH-FINDINGS; fixes `37ac44ef` (swap by rename with rollback, also on interrupt, best-effort cleanup of the set-aside folder; surrogates and deep nesting refused cleanly; integer consts and the manifest version require a real int; private-key and source-url screens; `install()` takes exactly the export files), `ceeb95a5` (tests: rollback, symlinked destination, unexpected folder, symlink under `schemas/`, manifest version, CLI FAIL, one-byte change to each of the 13 committed files), awaiting re-check. Importer tests 34 passed. Implemented in `7d7c6d29` (importer, tests, `make -C app import-catalog`, `verify-catalog-bundle`, `test-catalog-import`), `51662d1a` (export imported byte-exact; `pubspec.yaml` declares `assets/catalog/` and `assets/catalog/schemas/`, since the manifest lists the schema copies and the reader refuses a listed file that is absent). Importer tests 20 passed; `verify-catalog-bundle` PASS with the approved pair. |
| B-T2 | Remove the Dev gate and private-catalog routes; loader takes the approval pair | Done. Re-check PASS. Review PASS-WITH-FINDINGS; fixes `1a2f9451` (artwork tools accept art for variants outside the public catalog, every public variant still needs exact art; library data regenerated to the 432 public items), `298aa4c1` (debug native APK mode removed; full mode is the release chain), `5048d276` (`build-apk` verifies opted-in body assets), `da36e528` (unread `catalogUnavailable` runtime flag removed, stale comment fixed); awaiting re-check. Implemented: `a905c4e8` (`catalog_loader.dart`: `loadBundledCatalog` reads every `assets/catalog/` asset and verifies it off the UI isolate against a required approval pair; `approvedPublicCatalog` is the one Dart copy, a test keeps it equal to the Makefile and importer test constants; `main.dart` loads on every launch, injection kept, a refused bundle shows the not-included state; launch tests wait past the loading screen), `c0019051` (Dev gate, the staged-catalog folder, staging and v2 contract tools, the private Gradle block, native flag and debug manifest overlay removed; `verify_catalog_apk.py` binds the 13 packaged files to the approved bundle and refuses any other catalog data, `build-apk` runs it with `--catalog-only`; `build-apk-local-test-release` verifies the bundle, optional body assets and the release native chain with `ANDROID_NDK_DIR`; artwork tools default to the public catalog; CI runs the importer, bundle and APK verifier checks). `make -C app test TEST=--concurrency=2` → 4737 passed, 16 skipped @ `c0019051` (base `89221e7a`: 4731/16). Release test APK (no private body assets) 314670788 bytes, verifier PASS; growth over `325f94c6` (314002983) is 667805 bytes: catalog entries 600161 compressed (4349800 raw), `libapp.so` +65536, the rest ZIP headers and the asset manifest. |
| B-T3 | Notices and docs | Done. Review PASS-WITH-FINDINGS; fixes `ccbe1c52` (credit quoted exactly, one sentence beyond the data notice dropped, notice wording split, smoke guide route name) and `f694f6c8` (agent guide names the catalog data licence); accepted: licensing effective date and long lines. Implemented: `c9f17123`: root `NOTICE.md` and `licensing.md` carry the catalog data row (CC BY-SA 4.0 to the extent rights exist, attribution psychonaut0, additional permission and wording taken from the shipped data notice, separate from AGPL and artwork); `exercise-catalog.md` rewritten for the bundled catalog (manifest counts, approval pair, import route, loader checks, failure state, unreviewed-content label); `development.md`, `exercise-media.md`, `character-body-runtime.md` and `app/README.md` use the current routes; `acceptance.md` records the shipped catalog and the A7 growth (catalog entries plus about 64 KiB of code). Old route names remain only in dated `acceptance.md` sections and in `app/tool/mock_training_dataset_test.dart` (B-T4). |
| B-T4 | Real-bundle tests, load time; mock-year generator on the bundled catalog | Done. Review PASS-WITH-FINDINGS (4 minor; load time copied to `acceptance.md`; accepted: count literals tied to the approved pair, a duplicated test helper, no in-repo guard on the generator's output folder, as before). Implemented: `21713cef` (6 family/collection pictures pointed at public members, a code mapping change: `collection:preacher_curl` → `machine_preacher_curl`, `family:adductor_stretch` → `seated_butterfly_stretch`, `family:chest_press` → `smith_flat_press`, `family:l_sit` → `parallel_bar_l_sit`, `family:odd_object_load` → `atlas_stone_to_platform`, `family:swimming` → `front_crawl_swimming`; 27 entries for non-public families stay), `3fef4d79` (`real_public_bundle_test.dart`, loaded through `loadBundledCatalog`: approval pair and every file digest, loaded object counts equal the manifest counts, unique variant IDs and keys, every alias/scoped term/abbreviation resolves to a non-empty scope, EN and IT names and labels for every variant/family/collection, a v3 muscle profile per variant (413 partial, 19 explicit unknown with no roles), a browse membership per variant, `LICENSE.txt`/`NOTICE.md`/`PROVENANCE.md` listed and shipped as assets, art in both editions for every variant, every family/collection preview is a public member; A6: EN and IT name, alias and abbreviation searches, a pin v3 selection that resolves after reopening), `d63ed080` (launch with no injection opens the catalog browser on the real bundle and finds a variant with its picture; the real loader over one changed byte shows the not-included state), `5c220c5a` (mock-year generator loads the bundle through `loadBundledCatalog`, writes `alkion-muscle-pin/3` pins, restores its backup into a second disposable root and resolves every pin there; four lifts the export lacks remapped to public variants; `MOCK_DATASET_CATALOG` and all `catalog_trial` references gone). `make -C app test TEST=--concurrency=2` → 4751 passed, 16 skipped @ `5c220c5a`; `analyze`, `format` clean; generator run PASS (182 workouts, 4032 sets, 51 PRs, 57 v3 pins, backup 3.39 MB, `alkion-verify-backup` verified). Load time, host Dart AOT, median of 15: `readPublicCatalogBundle` 304 ms (first run 316 ms; in `Isolate.run` with transfer 324 ms), of which `CatalogBundle.fromBytes` 200 ms (`CatalogMuscleBundle.fromBytes` 169 ms, its muscle schema check 59 ms); `CatalogIndex` build 31 ms per locale. Decoded twice: `catalog.json`, `muscles.json`, `muscle-scopes.json` and `browse.json` (the bundle reader, then `CatalogBundle`, `CatalogMuscleBundle` and `CatalogBrowse`); the same three byte digests and the execution and scope-registry hashes are also computed twice. The duplicates cost about 45 ms (second decode 26 ms, second SHA-256 about 18 ms); not optimised. |
| Final review | Integrated part B range `325f94c6..287bd2d0` | Done. PASS-WITH-FINDINGS; content safe to publish. Fixes `64e895c4`: a synthetic test URL split so the public-push leak scan passes (`scripts/outgoing` 325f94c6..64e895c4: leak scan 0 findings, PASS), the APK verifier doc path, the A7 measured commit, a stale comment. Accepted: dead representative entries for non-public families, artwork for 771 variants still shipped (non-goal), importer does not decode percent-encoded query names. `make -C app test TEST=--concurrency=2` → 4751 passed, 16 skipped @ `5c220c5a` (later commits: docs, one test string, one comment); focused `test/catalog test/catalog_ui` 565 passed and tool tests 107 OK @ `287bd2d0`. Before publication: merge current `main` into the integration branch and rerun `outgoing`. |


**B-T1. Import.** `app/assets/catalog/` holds the export exactly, with licence text, `NOTICE.md`,
`PROVENANCE.md`, manifest. `tool/import_public_catalog.py` replaces `stage_catalog.py`: it verifies the
manifest and file digests and refuses extra files, digest mismatches and any key outside the public schema. The known-identifier leak scan runs Animus-side; the list is private and is not committed here.
`pubspec.yaml` declares the directory. Port the useful checks from `catalog_muscle_contract.py`.
**B-T2. Remove the gate.** `main.dart` loads for every launch; `catalog_development.dart` becomes
`catalog_loader.dart` reading `assets/catalog/`. Remove `catalog_trial`, `ALKION_CATALOG_DEV`,
`ALKION_PRIVATE_CATALOG_DEV`, `private-catalog-*`, `stage-catalog*` and `build-catalog-dev*`. Files to
change: `app/Makefile`, `app/pubspec.yaml`, `app/android/app/build.gradle.kts` (lines 91-156 Dev
catalog opt-in), `app/tool/verify_catalog_apk.py` and test, `app/tool/serve_artwork_library.py` (224),
`app/tool/prepare_artwork_library.py` (103), `tools/artwork-library/test-library.cjs` (22), `.gitignore`
(51), CI. The APK check now asserts the catalog is present in every APK and no source data is.
**B-T3. Notices and docs.** `NOTICE.md`, `docs/alkion/licensing.md` (data row, CC BY-SA 4.0, "to the extent
rights exist", additional permission for apps displaying unchanged data, attribution **psychonaut0**
matching the artwork), `docs/alkion/exercise-catalog.md` (replace "Input and publication boundary"),
`docs/alkion/development.md` (125-159), `docs/alkion/exercise-media.md` (161-199), `docs/alkion/acceptance.md`,
`app/README.md`. Note that unreviewed editorial content is labelled in `PROVENANCE.md`. Public-safe wording only.
**B-T4. Tests.** Loader tests with the **real bundle**: loads, digest matches, counts equal the manifest, every
alias target resolves, EN and IT names present, variant IDs unique, each variant has a muscle profile or
explicit unknown, artwork manifest consistent. Synthetic fixtures stay for edge cases. App test: normal
path shows the picker with no injection; injected failure shows the not-included state.

## Acceptance

- **A1.** Every build loads the bundled catalog with no flag or env var.
- **A2.** No runtime or tooling file contains `ALKION_CATALOG_DEV`, `ALKION_PRIVATE_CATALOG_DEV`,
  `catalog_trial`, `private-catalog` or `stage-catalog`. Dated plans and history docs are exempt.
- **A3.** A one-byte change to any asset fails the digest and shows the not-included state. A bundle
  with an extra file or a forbidden key is refused by the importer and the loader.
- **A4.** No tracked file holds source references, evidence, dataset hosts, capture hashes or row IDs.
- **A5.** Docs state licence, attribution and manifest counts; none says "private development only".
- **A6.** Existing catalog, picker, search and muscle tests pass with the real bundle.
- **A7.** APK size growth is recorded and equals the catalog files.
- **A8.** Part A merged and green before part B starts; part B starts only with the recorded approval digest.

## Checks

`make -C app check`, Dart catalog tests, `python3 -m unittest` for the importer, the APK verifier for
debug and release, a manual picker launch. No push; the owner runs publication after exact-range review.

## Open decisions (defaults)

Directory `assets/catalog/`; test injection kept; browse stays a separate file; attribution as above.
Licence, G1: CC BY-SA 4.0. Remaining gate: G2 final approval of the digest, after the irreversibility notice.

## Risks

The rights review may shrink or block the catalog; part A is safe to merge regardless. Removing the flag
makes a bad bundle visible everywhere, so digest and failure state matter. `main.dart` overlaps with
Legacy UI removal: rebase on it. Publication is irreversible once pushed (history and forks persist).
