# Alkion history export

The app has one export: History sharing (`app/lib/export/alkion_exports.dart`,
`export_service.dart`, `exact_json.dart`). The document is built inside one
`LocalStore.readTransaction`, so concurrent writes are wholly before or after
it. Callers flush owed durable input first (Profile runs the existing lifecycle
barrier). It is not a backup; manual backup, receiving verification and
restore are separate ([backup](backup.md)).

| Export | Format | Content |
| --- | --- | --- |
| History sharing | `alkion-history-export` version 2, `kind: history-share`, `importable: false` | Sessions with a qualified calendar day inside the requested inclusive range; undated/unqualified sessions are excluded. Catalog/mixed sessions group exercise names and sets by contiguous block/execution-context segments; stored rows without catalog evidence keep their exercise grouping. Set order is deterministic by `set_number`, then the stored ID (or ID when ordinals are unavailable); `order_uncertain` flags sessions with non-integer or tied ordinals. Typed sets retain exact quantity, state and unit with execution/context distinction; other stored sets retain exact load text or unavailable state, reps/RIR/warm-up/captured flags and validity. Coverage reports `sessions_without_qualified_date_excluded`, `sets_with_unavailable_load`, and `sessions_with_uncertain_order`. Excludes IDs, source evidence, drafts, outbox, attempts, reviews and recovery state. |

Delivery (`ExportDelivery`) never alters bytes. `DirectoryExportDelivery` writes a
flushed temporary file and publishes it atomically without replacing any
existing name. Android uses the min24 NDK `renameat2(RENAME_NOREPLACE)` shim,
which consumes the temporary name; Linux retains libc `link(2)`. The caller
removes its temporary name only if it remains, fsyncs the directory, re-reads
and compares the SHA-256; a failed write
removes only its own temporary file. Linux uses the documents directory;
other platforms write to the temporary directory and open the share sheet, and
share success is not backup proof.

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
coverage, deterministic order with tied ordinals, document delivery, atomic
non-overwriting directory publication).
