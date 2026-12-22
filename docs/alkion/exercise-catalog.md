# Bundled public exercise catalog

Every build of Alkion ships the same exercise catalog and loads it at launch, with
no flag, environment variable or private input. The data lives in
`app/assets/catalog/` and is licensed CC BY-SA 4.0 to the extent rights exist,
separately from the AGPL software and the artwork (see
[licensing](licensing.md#exercise-catalog-data)). The plan is
[Ship the public catalog in every build](../plans/2026-11-23-public-catalog-bundle.md).
Earlier plans ([integration](../plans/2026-10-29-exercise-catalog-integration.md),
[Catalog in Alkion Dev](../plans/2026-10-30-catalog-in-alkion-dev.md)) describe the
private staging this replaces; their commands no longer exist. Native and device
acceptance is separate from source and host checks ([acceptance](acceptance.md)).

## What the bundle holds

The bundle is 13 files: `catalog.json` (exercises, names, search terms and
vocabulary), `browse.json` (muscle and activity browse groups with a
classification of every variant), `muscles.json` (muscle profiles with structured
citations), `muscle-scopes.json` (muscle scope registry), `manifest.json`, five
schemas under `schemas/`, and the notices `LICENSE.txt`, `NOTICE.md` and
`PROVENANCE.md`. Counts, as `manifest.json` records them:

| What | Count |
| --- | ---: |
| Exercise families | 131 |
| Exercise variants | 453 |
| Collections | 4 |
| Aliases | 1036 |
| Scoped search terms | 1102 |
| Abbreviations | 99 |
| Measurement profiles | 8 |
| Catalog anatomy entries | 31 |
| Muscle anatomy entries | 73 |
| Body-map mappings | 37 |
| Muscle profiles (one per variant) | 453 |
| Muscle roles (relationships) | 1703 |
| Citation claims | 4951 |
| Cited sources | 317 |
| Muscle scopes | 2 |
| Browse groups | 16 |

Names and search terms are in English and Italian; browse group names and
synonyms are in English, Italian, German and Spanish. Muscle roles cite sources
through structured fields only (title, publisher, link and status); no quotation
or study text is included. The artwork set is wider than the public catalog, so
artwork files can exist for exercises the catalog does not contain.

Unreviewed editorial content is labelled in the bundle's
[`PROVENANCE.md`](../../app/assets/catalog/PROVENANCE.md) (and repeated in its
[`NOTICE.md`](../../app/assets/catalog/NOTICE.md)): in this export every counted
row is an editorial candidate drafted with AI agent assistance and not yet
accepted in a row-by-row human review, so names, search terms, translations,
browse classifications and muscle roles can be wrong. Muscle roles are
editorial; they do not state measured activation. Unknown coverage stays unknown
and implies no non-involvement.

## Approval

The bundle is pinned to one owner-approved export. The approval is a pair:

- export digest `9055c07639a9f488355afa3c1fe100f9765abbacc9fbdd730c9ebc299f4fe61d`
  (`export_digest` in `manifest.json`; a file cannot hold its own digest), and
- manifest SHA-256 `65d98d9922fd2a98541503bb3318e2be1e0f5aa15e5b3f21289048363fed11ea`.

The pair is written in three places that a test keeps equal: `app/Makefile`
(`CATALOG_APPROVED_EXPORT_DIGEST` and `CATALOG_APPROVED_MANIFEST_SHA256`),
`approvedPublicCatalog` in `app/lib/catalog/catalog_loader.dart`, and the importer
test constants. Revisions of this export: catalog
`2026-12-22-public-catalog.1`, search `2026-12-22-public-catalog-search.1`, muscle
`2026-12-22-public-muscle.1`, scopes `2026-12-22-public-scopes.1`, browse
`2026-12-22-public-browse.1`.

## Importing a newly approved export

A different export needs a new owner approval first. With the approved export
folder (an absolute path) available:

```sh
make -C app import-catalog CATALOG_EXPORT=/absolute/path/to/export
make -C app verify-catalog-bundle
make -C app test-catalog-import
```

`import_public_catalog.py` verifies the manifest, every file digest and the
export digest, refuses extra files, symlinks and any key outside the public
schemas, screens the free text, and replaces `app/assets/catalog/` by a swap that
rolls back on failure. It copies the export byte for byte and edits nothing.
`verify-catalog-bundle` re-checks the committed folder against the approved pair.
Importing a different pair also means changing the three constants above in the
same change, then updating the counts in this page, the notices and the
acceptance record. A new export file needs a loader change, because the reader
accepts only the listed public file layout. `pubspec.yaml` declares
`assets/catalog/` and `assets/catalog/schemas/`.

## What the loader checks

`loadBundledCatalog` (`app/lib/catalog/catalog_loader.dart`) reads every asset
under `assets/catalog/` and verifies it off the UI isolate, with the approved pair
as a required argument. `readPublicCatalogBundle` refuses:

- a missing manifest, or a manifest format or version it does not know;
- a manifest or data file outside its closed schema or not in canonical form;
- a file the manifest does not list, a listed file that is absent, and any file
  outside the public layout;
- a file digest, export digest or manifest digest that differs;
- schema copies that differ from the schemas this build embeds;
- any lineage mismatch between manifest and files, including counts, the
  catalog, muscle and scope bindings;
- claims, sources or scopes that no profile reaches, and vocabulary the rows do
  not use; and
- a browse file that fails to load.

A one-byte change to any bundled file fails the digest. The checks prove the
bundle consistent and equal to the approved pair; they do not judge free text,
which is screened at import. `build-apk` and `build-apk-local-test-release` run
`verify-catalog-bundle` first, then `tool/verify_catalog_apk.py`, which binds the
13 packaged files to the approved bundle and refuses any other catalog data.
Check any built APK with `make -C app verify-catalog-apk CATALOG_APK=<apk>`;
`test-catalog-apk` runs the verifier's tests.

## Failure state

If the bundle is refused for any reason, startup still succeeds. Local profiles,
workouts and History open normally, and the places that need the catalog show the
plain "Exercise catalog unavailable" state, so exercises cannot be added there.
Because every build bundles the catalog, this state occurs only after a damaged or
tampered package, or when tests inject it. Tests can inject a catalog without the
bundle; ordinary launches never do.

## Search and presentation

Supported English and Italian names, aliases, scoped terms and abbreviations
are searchable in every interface locale. Locale affects ranking and
presentation: built-in results use the localized canonical name, with English
fallback, and searching by a synonym does not change that title. Explicit
personal names stay verbatim. Execution qualifiers remain part of the identity
and matching contract. Search/index caches retain bundle, locale and profile
identity.

Built-in words are compared by one search key, for names and queries alike: English
plurals count as their singular (`sit ups`), two words the vocabulary also
writes as one are joined (`dead lift`), and an unknown word made of two
neighbouring vocabulary words is split (`situp`). Shown names never change.
Custom exercise names match as plain text, without these rules.

Results are ordered by how well the words match (exact, composed, prefix,
spelling; then direct, canonical and current-language matches). Between equal
matches the order is: exercises that lead for that query, the general priority
list, fewer execution details, then the name. The lead and priority lists are
editorial app code (`app/lib/catalog/catalog_priority.dart`) keyed by variant
key; they only order matches and never add one. A query that is a browse group's
name or synonym in the interface language, singular or plural, also finds that
group's target exercises and lists them before exercises that only carry the
word in their name.

The picker keeps this order in every mode, with recently used exercises first
among equal matches. Recents are read when the query changes, so a pick does not
move the rows. Where families and collections are offered, up to five exercises
come first and the families and collections follow. Without a query, lists stay
alphabetical. `app/test/catalog/catalog_search_order_test.dart` pins the order
of common English and Italian queries on the bundled catalog.

Browse groups come from `browse.json`: 13 muscle groups (chest, back,
shoulders, biceps, triceps, forearms, quads, hamstrings, glutes, calves, core,
adductors, abductors) and three activity groups (mobility, conditioning,
whole body). Each variant has one classification row with a target, secondary and
activity group list and a `reviewed` or `unresolved` status; unresolved rows have
no memberships. This status marks the classification pass, not human review. The
names are editorial labels and do not translate exercise names.

## Tests

Importer tests (`make -C app test-catalog-import`) cover the swap, rollback,
symlinks, unexpected folders, manifest versions and a one-byte change to each of
the 13 committed files. Loader tests use synthetic bundles for valid, malformed,
newer-version, digest-mismatch and forbidden-key cases. The APK verifier has its own tests
(`make -C app test-catalog-apk`).
