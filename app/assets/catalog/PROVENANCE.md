# Alkion exercise catalog data: provenance

## Authorship

Licensor and author: psychonaut0. The data was drafted with AI agent assistance under the owner's
direction: agents drafted most rows (exercise definitions, names in English and Italian, search terms,
measurement notes, muscle roles and their citations, browse groups with their names and synonyms in
English, Italian, German and Spanish, and the browse classification of every variant) and carried out
the rights review below. The owner directed the work and made the licence decision.

## What it contains

129 exercise families, 432 variants, 4 collections, 407 aliases,
1053 scoped search terms, 99 abbreviations, 8 measurement profiles,
432 muscle profiles with 1617 muscle roles, 4729 citation claims and 311 cited sources,
2 muscle scopes and 16 browse groups (names in English, Italian, German and Spanish).

## Categories of references

Muscle roles cite their sources through structured fields only: title, publisher, link and status.
No quotation, figure or study text is included. Cited sources by kind:

| Kind | What | Sources | Publishers | Publisher not identified |
| --- | --- | ---: | ---: | ---: |
| `anatomy_reference` | Anatomy references | 34 | 10 | 0 |
| `equipment_manual` | Equipment manuals and product pages | 37 | 20 | 0 |
| `official_reference` | Guidance and exercise pages of named publishers | 219 | 55 | 0 |
| `research_publication` | Research publications | 21 | 17 | 0 |
| | Total | 311 | 95 | 0 |

Exercise definitions, names and search terms cite no source rows: they are our own editorial work
and common exercise and equipment words.

## Third-party content

No third-party rows, text, instructions or media are included. Citations are bibliographic
references (title, publisher, link), not copied content.

## How rows were checked

Before export every row was traced: looked up in our decision records and provenance files. Rows
whose only origin was a third-party exercise dataset or spreadsheet, with no neutral definition
reference, were left out:
339 variants, 27 families, 0 collections and 85 search terms
that depended on them. Equipment kinds and facet values that no remaining row uses were then dropped
from the vocabulary: 2 equipment kinds and 80 facet values. Rows with no earlier decision record were
classified by rule, not one by one: as common facts (exercise names, abbreviations, equipment and
setup words, vocabulary values) or as our own grouping (families, collections, browse groups). An
independent agent reviewer, who wrote none of the rows, spot-checked a sample of those decisions.

MuscleWiki was consulted only for the rights assessment; no content used in any row.
The owner confirms this statement when approving publication of this export.

No legal review was obtained. This file is not legal advice and claims no legal clearance.

## Unreviewed editorial content

Rows counted as unreviewed are editorial candidates: drafted with AI agent assistance and not yet
accepted in a row-by-row human review. Exercise names, search terms, Italian, German and Spanish text,
browse groups and classifications, and muscle roles can be wrong. Counts per manifest class:

| Manifest class | What | Unreviewed | Total |
| --- | --- | ---: | ---: |
| `families` | Exercise families | 129 | 129 |
| `variants` | Exercise variants | 432 | 432 |
| `collections` | Collections | 4 | 4 |
| `aliases` | Aliases | 407 | 407 |
| `scoped_terms` | Scoped search terms | 1053 | 1053 |
| `abbreviations` | Abbreviations | 99 | 99 |
| `anatomy_nodes` | Catalog anatomy entries | 31 | 31 |
| `muscle_anatomy_nodes` | Muscle anatomy entries | 73 | 73 |
| `semantic_mappings` | Body-map mappings | 37 | 37 |
| `profiles` | Muscle profiles (muscle roles) | 432 | 432 |

Browse groups and classifications (`browse.json`) carry no row-level human review status, so all
of them count as unreviewed:

| Browse content | What | Unreviewed | Total |
| --- | --- | ---: | ---: |
| `group_names` | Browse group names (en 16, it 16, de 16, es 16) | 64 | 64 |
| `group_synonyms` | Browse group synonyms (en 32, it 26, de 28, es 27) | 113 | 113 |
| `variant_classifications` | Per-variant browse classifications | 432 | 432 |

A classification's `status` field (`reviewed` 382, `unresolved` 50) is the editorial status
of the classification pass that assigned browse groups. It is not a human review.

By kind of content:

- Names: 565 unreviewed families, variants and collections, with 1130 names in English and Italian.
- Aliases and search terms: 1559 unreviewed aliases, scoped search terms and abbreviations.
- Italian text: 1559 Italian names and search terms on unreviewed rows, anatomy names,
  browse group names and synonyms included.
- German and Spanish text: only in the browse groups, 44 German and 43 Spanish names
  and synonyms, none human-reviewed.
- Browse: 16 groups and 432 per-variant classifications, none human-reviewed (see the
  classification status note above).
- Muscle roles: 1617 roles in 432 muscle profiles awaiting human review.

## Licence

CC BY-SA 4.0, to the extent rights exist in this data; see `NOTICE.md` for the attribution,
the additional permission for applications and the product-name notice, and `LICENSE.txt` for the
licence text.

## Identity of this export

- Execution catalog digest (`execution_catalog_sha256`): `5551fde33061ae5f6baa0e68ec961759654d6e65ba55c83a58fb3c0cb3dc86e3`
- Catalog revision `2026-11-23-public-catalog.1`, search revision `2026-11-23-public-catalog-search.1`,
  muscle revision `2026-11-23-public-muscle.1`, scope revision `2026-11-23-public-scopes.1`,
  browse classification revision `2026-11-23-public-browse.1`
- The export digest is `export_digest` in `manifest.json`: a file cannot contain its own digest.
  An approval names the pair: the export digest and the SHA-256 of `manifest.json`.
