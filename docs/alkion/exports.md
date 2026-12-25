# Alkion history export

The app has one export, History sharing, in two file forms: JSON and a
spreadsheet (`app/lib/export/alkion_exports.dart`, `export_service.dart`,
`exact_json.dart`, `history_csv.dart`). The document is built inside one
`LocalStore.readTransaction`, so concurrent writes are wholly before or after
it. Callers flush owed durable input first (Profile runs the existing lifecycle
barrier). It is not a backup; manual backup, receiving verification and
restore are separate ([backup](backup.md)).

| Export | Format | Content |
| --- | --- | --- |
| History sharing | `alkion-history-export` version 2, `kind: history-share`, `importable: false` | Sessions with a qualified calendar day inside the requested inclusive range; undated/unqualified sessions are excluded. Catalog/mixed sessions group exercise names and sets by contiguous block/execution-context segments; stored rows without catalog evidence keep their exercise grouping. Set order is deterministic by `set_number`, then the stored ID (or ID when ordinals are unavailable); `order_uncertain` flags sessions with non-integer or tied ordinals. Typed sets retain exact quantity, state and unit with execution/context distinction, and `drops` when a set has any; an exercise in a superset holds `superset`; other stored sets retain exact load text or unavailable state, reps/RIR/warm-up/captured flags and validity. Coverage reports `sessions_without_qualified_date_excluded`, `sets_with_unavailable_load`, and `sessions_with_uncertain_order`. Excludes IDs, source evidence, drafts, outbox, attempts, reviews and recovery state. |

Two members appear only where they hold something, so a workout without either
exports byte for byte as before them:

- `drops` on a set: a list in order, each entry holding one drop's measurements
  in the form of the set's own `measurements`, such as
  `{"reported_load": {"state": "valid", "raw": "47.5", "unit": "kg"}, "repetitions": {…}}`.
  The set's `measurements` are its own values only, and it is one set.
- `superset` on an exercise: the number of its superset in that workout, from 1.
  Exercises with the same number were done in turns. An exercise in more than
  one entry (two setups, or a set added later) has it on each. An ID that forms
  no superset is left out.

The spreadsheet is CSV written from the same document, so both forms hold the
same sets in the same order; it adds the workout's notes and leaves out coverage.
One line per set and one per drop under its set (`type` is `warmup`, `working` or
`drop`; `set` counts per exercise in the workout). Column names are fixed English.
`resistance` tells added weight from help or a band.
Values are as recorded, in their own unit; an unknown or invalid value is an empty
cell, never zero. RFC 4180, CRLF, UTF-8 with a byte order mark. A text cell that a
spreadsheet would read as a formula starts with an apostrophe. A range without any
set saves no file.

Delivery (`ExportDelivery`) never alters bytes. `DirectoryExportDelivery` writes a
flushed temporary file and publishes it atomically without replacing any
existing name. Android uses the min24 NDK `renameat2(RENAME_NOREPLACE)` shim,
which consumes the temporary name, and so does iOS with `renamex_np(RENAME_EXCL)`;
Linux retains libc `link(2)`. The caller
removes its temporary name only if it remains, fsyncs the directory, re-reads
and compares the SHA-256; a failed write
removes only its own temporary file. Linux uses the documents directory. Android
and iOS keep that file in the private `document-exports` folder and save a copy
through the system's file dialog, which is read back and compared before it
counts as saved.

The app action is Profile → Data. The full-domain and Reps compatibility
transfer exports, which had no app action, and original-byte export of imported
artifacts were removed on 2026-11-24 with the Reps transfer code
([legacy UI removal](../plans/2026-11-23-legacy-ui-removal.md)); their
contract remains in this file's git history. Backup version 2 is the native
exact-round-trip recovery path for schema 5; its reader accepts backup versions
1 and 2, with schema-specific inventories for schemas 1–4 and 5. See the
[durable catalog integration contract](../specs/2026-10-30-catalog-in-alkion-dev.md)
(2026-10-30, Approved).

Verification: `test/alkion/export/export_test.dart` (history exclusions and
coverage, deterministic order with tied ordinals, drops and supersets, a plain workout
unchanged, the spreadsheet form, document delivery, atomic
non-overwriting directory publication).
