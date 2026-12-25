# Alkion local storage foundation

This document describes the T2 production store boundary. Since T4 the
production runtime opens it at normal startup; integrated evidence is in
[acceptance](acceptance.md).
There is no account, transport, PowerSync queue, acknowledgement or server
allocation. The pinned driver is sqlite_async 0.14.7 / sqlite3 3.5.0 (connection pool 0.2.15), using T1's
qualified native factory configuration: WAL, synchronous FULL, foreign keys on
every connection, two readers. Production auto-checkpoint is 1000 pages.
Process-crash evidence is not physical power-loss or Android qualification.

## Ownership, opening and preservation

`AlkionProfile.open` receives an explicit canonical development support root.
It rejects inherited roots and links before adoption. The identity creation lock
precedes reading/creating metadata; temporary/corrupt/newer identity bytes are
retained. New metadata uses flushed temporary bytes, rename and libc directory
fsync. Store opening separately holds the canonical profile owner lock through
all reads, writes, watches, recovery and pool close.

The opened database file is resolved by `AlkionProfile.databasePath`:
`profiles/<profile>/alkion.sqlite` until a completed restore selects
`profiles/<profile>/generations/rs-<id>/alkion.sqlite` through
`selected-generation.json` ([recovery](recovery.md#store-generations)). The
owner lock stays `profiles/<profile>/.store-owner.lock` for every generation.

SDK `dart:ffi` calls libc `flock(LOCK_EX|LOCK_NB)`. Its open-file-description
semantics refuse a competing handle in the same isolate, another isolate in the
same process and another process. No new dependency/plugin is introduced.
Directory fsync and flock are implemented for Linux, Android and Apple systems;
Linux is the qualified scope. Other platforms fail visibly. On Apple systems a
plain fsync leaves bytes in the drive's cache, so every SQLite connection that
writes sets `fullfsync` and `checkpoint_fullfsync` (`store/writing_connection.dart`),
folders are flushed with `F_FULLFSYNC`, and so is a new file before it gets its
name (`flushFile`). Android installation, filesystem,
background and power-loss behavior remain unqualified. These are cooperative
local ownership locks, not a global offline-device writer barrier. An unrelated
program ignoring the lock is outside that barrier.

Before configuring an existing database, the opener holds ownership and records
the main/WAL/SHM existence and lengths. Total inspection input is bounded to
512 MiB; oversized input is preserved and refused. Main, WAL and SHM are then
copied into a fresh owned inspection directory in the system temporary
directory, the SHM under a name SQLite does not open. On Android this is
expected to be inside the app's own cache storage; that has not been verified
on a device. This capture exists only once every copy has its inventory
length; a copy of another length is refused at once as `inspection_source_changed`.
A copy that fails, a source file gone before its copy, or a temporary directory
that cannot be created is refused as `corrupt_schema_preserved` without a
comparison, also when the source changed meanwhile.
At two checkpoints, after the capture and last after inspection, each original
file must still be a regular file, not a link, with its inventory length and
bytes equal to its copy, and each file absent from the inventory must still be
absent; otherwise, or when a copy is missing or unreadable, the open is refused
as `inspection_source_changed`. The last comparison runs only when the capture
exists, and its refusal replaces any refusal from inspection. The comparison
reads both files in 64 KiB chunks and holds neither in memory; no store file is
hashed. A capture lost from temporary storage is a refusal, never an
acceptance, and so is an inspection directory gone from temporary storage: it
is refused as a changed source once the capture exists, and its absence at
cleanup is not an error. A source file that cannot be read at the last
comparison keeps its file system error form (see below); one that cannot be
read at the first comparison only is refused as `corrupt_schema_preserved`.
Inspection opens the copy
READONLY, observing committed WAL. It never uses an immutable main-only
inspection. SQLite can create disposable sidecars on the copy, including its own
SHM; original paths are untouched. The inspection directory is removed after
inspection, also after a refusal.

The WAL header and the frames of the current cycle are checked on the copied WAL,
after the capture and before the first checkpoint, so a failure to copy comes
before `corrupt_wal_preserved`. The check separates damage to a committed save,
which is refused, from what SQLite leaves in the file without ever committing it:

- A header that is short, unknown or has a wrong checksum is refused.
- Only whole frames are read. Bytes after the last whole frame are not damage:
  SQLite's size limit (`journal_size_limit`, 6 MiB) cuts the file inside a frame,
  and an app stopped while appending leaves an incomplete one.
- A frame with other salts ends the current cycle: normal checkpoint/restart can
  leave unchanged older-cycle frames when SQLite reuses the file without
  truncation. A rolled-back current cycle may contain no commit; native inspection
  then reads the checkpointed state.
- A page number 0 before the first wrong checksum, or in that frame, is refused.
- At the first current-cycle frame with a wrong checksum, that frame and all whole
  frames behind it are searched for a commit mark of the current cycle. Frames with
  other salts are skipped there and do not end the search: one lost 4,096-byte disk
  block damages the end of a frame and wipes the salts of the next. With a commit
  mark, a committed save is damaged and the store is refused; SQLite alone would
  silently drop that save and the ones after it. Without one, the frames belong to
  a save that was rolled back or never finished, and the log ends there.

A stop of the app or the power at the very end of a save can still leave a log
that is refused, because it looks like damage to a committed save: a commit frame
that is only half written, or a commit mark behind a frame that is half written or
whose checksum SQLite had not yet renewed. So can a header that is half written.
Some damage reads as a normal end of the log, and the store then opens without the
saves from there on: a wiped commit mark or header of the last commit
frame, and wiped salts of any frame while the frame before it is intact.
The check repairs and writes nothing. Native copied-WAL inspection
selects committed content; the original main/WAL/SHM inventory remains checked and
preserved.
See [SQLite WAL reset and reader rules](https://www.sqlite.org/fileformat.html#walreset).
Unsupported/newer/malformed schema, foreign profile/installation, altered SQL
shape, unknown migration history, malformed WAL and orphan WAL/SHM/journal bytes
are preserved and refused. A surviving hot rollback journal is unsupported and
preserved. No rejected existing store is wiped or recreated as empty. If a lost
historical WAL tail leaves a valid older main, native integrity cannot establish
that loss: no universal missing-history detection or completeness claim is made.
The missing-WAL fixture demonstrates refusal only when the surviving main is
observably unsupported. A later backup envelope establishes its own boundary.

### Where the open work runs

The preflight above (the capture, WAL checks, the two checkpoints, the
inspection and its checks, the legacy gate) runs on a short-lived worker isolate
(`Isolate.run`), and the opener waits for it. On the UI isolate it would block
input at every launch, after a restore and when a replace restore opens the
previous generation. With the byte comparison, the whole open took 98 to
122 ms for a 61.3 MB synthetic store and 92 to 134 ms for the 27.3 MB synthetic
year on the host (2026-12-15); with the three hash passes it took 1.19 to
1.56 s and 621 to 684 ms. A phone is likely slower. The worker gets only the
path, the profile and installation IDs, the schema registry, the gate flag and
the test-only preflight hook, which is null in production and a top-level
function in tests (a static would not cross `Isolate.run`). The open and pool
recovery pass the same hook. The opener holds ownership throughout, so while
the UI isolate handles other events no cooperating opener can enter, and the
open's steps and their order are unchanged. Pool recovery's preflight runs the
same way, with admission still closed. Migration 8's per-table row digests
(spec D6) are read and hashed on the migrating connection's own worker
isolate, inside the migration transaction. Running on a worker changes no
check, its order, its refusal code
or the preserved bytes.

Errors keep their pre-worker form. Inside the checks, a `StoreException`
keeps its category and any other error is refused as
`corrupt_schema_preserved`. An error from the cleanup after the checks (the
final checkpoint, including reading the source there, closing the inspection
reader, removing the inspection directory unless it is already gone) keeps
its own type and category: a `StoreException` `inspection_source_changed`, or
a `FileSystemException`. The worker hands each
one to the caller as the same type. A worker that ends without a result or
cannot start fails the open with an unclassified error, deliberately not a
`StoreException`: a replace restore treats almost every store category as an
unreadable previous generation and replaces it.

## Frozen repository boundary

`lib/store/local_store.dart` exports `LocalDatabase`, `LocalStore`, `LocalRead`,
`LocalTransaction`, `StoreToken`, `LocalStateKind` and `StoreException`.

* `get`, `getOptional`, `getAll`, re-listenable `watch`, and `readTransaction`
  provide profile-scoped reads and coherent snapshots.
* `writeTransaction` is for local state, import/restore and maintenance. Shared
  authored domain revisions require `apply(LocalAction, callback)`.
* A transaction context expires when its callback returns; it cannot be retained
  by an autosave or another owner.
* `StoreToken(profileId, generation)` is checked before a callback and against
  persisted metadata inside the transaction. Typed `LocalRef` lookups additionally
  check profile and expected kind before disclosure. One physical database holds
  one profile; every data/evidence table is linked to that sole metadata row.
* `LocalTransaction.writeRevision`, `putRecord`, `putLocalState`, `addReview`,
  `putArtifact` and `mapOrigin` are the retained adapters' bounded writing seams.
  Trusted repository SQL uses only the callback's context; it never leases the
  driver's pool directly. Each changed projection needs its immutable revision.
* `fenceForReplacement` atomically advances generation and fences the old store.
  Old callbacks/handles cannot read or write through the ordinary boundary.
* `backupTo` is the T1-supported coherent SQLite snapshot primitive under a
  drained owned read lease. It is not a published backup envelope, receiving
  verification, replacement selection or global device handoff.

Do not await another store operation from inside a store callback: its ordered
ownership barrier would wait on the active callback. Use its `LocalRead` or
`LocalTransaction` for all statements instead.

## COMMIT-error recovery

Only successfully awaited COMMIT publishes success. A callback-complete COMMIT
error unconditionally closes mutation admission. SQLite statement errors also
use this conservative recovery path. A later clean checkpoint or GC cannot
bypass recovery. The exact uncertain action object/bytes remain retained while
admission is closed; existing drafts, attempts and committed rows remain intact.

Owned reads/writes are serialized. Recovery invalidates old watch callbacks,
cancels subscriptions, closes the failed pool, preflights preserved bytes,
reopens with the qualified factory, checks integrity/FKs and current generation,
and reconciles the exact operation ID/input bytes against its durable result.
Active watches are recreated on the new pool before mutation admission reopens.
Queued writers/autosaves never enter the failed pool. The original error still
returns to the caller; retry uses the original action, not a fresh ID.

`admission`, `pendingRecoveryAction`, `reconciledOutcome` and `recoveryEvents`
report this state. Failed reopen/verification leaves admission closed. `recover`
retries preserved recovery explicitly. A failed pool close keeps the owner lock;
ordinary `close` releases ownership only after pool close succeeds.
`close(afterWatchDrain: ...)` optionally awaits an owned lifecycle barrier after
admission/watch drain, before pool close. Flush owed durable input before calling
close; this barrier cannot write through closed admission. An actual adapter
barrier fault proves retained lock/closed admission and later successful close
retry. A physical pinned-driver close failure has not been induced and is UNRUN.

## Schema and forward registration

Migration 1 is the frozen foundation in `lib/store/schema.dart`. Its SHA-256 is
`foundationMigrationDigest`; its resulting SQL shape is separately hashed with
`schemaSqlDigest`. `schema_migrations` retains each immutable SQL digest.

`SchemaRegistry(forward: [...])` takes `ForwardMigration(version, statements,
expectedSchemaDigest)`. IDs must be contiguous, at most 11:

| ID | Owner | Concrete scope |
| --- | --- | --- |
| 1 | T2 | Profile, frozen foundation projections and preservation/action/local-state ledgers |
| 2 | T3 | Catalog/plans/bodyweight/goals/settings additions actually required |
| 3 | T4 | Draft/workout/timer/history additions actually required |
| 4 | Flexible prescriptions | `day_template_items.rir_policy TEXT`; `day_templates.is_active INTEGER DEFAULT 1` |
| 5 | Catalog integration | Catalog bindings, tracking contexts and typed execution evidence |
| 6 | Animus recovery | Server attachment G, immutable operation O, durable API intents, archives, finite stages and response evidence |
| 7 | Animus attachment release | Capped, deduplicated released-attachment archive and a transient release lease; the attachment, intent and evidence retain triggers admit deletion only under that lease, of a ready, never-archived attachment and its settled intents, and never of a 2xx response on a non-discovery path |
| 8 | Legacy store removal | Drops the three `reps_compat1_*` views. The legacy columns (`exercises.muscle_group`, `base_weight_kg`, `plate_step_kg` and the like) stay in the tables. No model field reads them, and new exercise rows leave them `NULL` (catalog rows write `muscle_group=''`). Only the export and the Animus translation read them directly (2026-12-05, [store follow-ups](../specs/2026-12-05-store-follow-ups.md)). A guard rechecks the legacy predicate and compares per-table digests (excluding `schema_migrations`) inside the migration transaction |
| 9 | Storage footprint | No statement and no DDL: it only raises `user_version` and adds its history row, keeping version 8's SQL shape digest. It marks a profile that may hold [compact catalog set evidence](#compact-catalog-set-evidence-schema-9), so a schema-8 build refuses the store, or a backup snapshot of it, as newer |
| 10 | Sync engine | Adds tables, indexes and triggers only ([sync engine plan](../plans/2026-12-21-sync-engine.md) C1, [sync engine state](#sync-engine-state-schema-10)). Like 8, it compares per-table row digests of every table present at 9 inside the migration transaction (`migration_rows_changed`) |
| 11 | Supersets and drop sets | Three nullable columns ([supersets and drop sets](#supersets-and-drop-sets-schema-11)): `day_template_items.superset_id TEXT`, `day_template_items.target_drops INTEGER`, `sets.superset_id TEXT`. It changes no row |

Pass the same registry to `LocalStore.open(..., schema: registry)` on every open.
Each appended migration supplies a independently verified resulting sqlite_master
digest. Preflight validates every retained migration and the exact supported
version's SQL shape before configuration writes. All pending migrations, history
rows and version advancement run in one real SQLite transaction. Wrong shape,
statement error or deferred COMMIT failure preserves the previous supported
generation. No down migration or new empty replacement is permitted. Later tasks
append IDs; they do not edit earlier migrations or rewrite their identities.

Current runtime, native backup verification and restore use
`remoteRecoverySchemaRegistry()`, now an alias of
`supersetsSchemaRegistry()` (version 11). `syncEngineSchemaRegistry()` (10),
`storageFootprintSchemaRegistry()` (9) and
`compatViewRemovalSchemaRegistry()` (8) keep their exact history, and in-app
restore still accepts snapshots from schema 8 on (`restorableUserVersion`
stays 8). Schema 6 appended recovery
state to the supported schema-5 catalog store; every migration keeps its digest. `catalogExecutionSchemaRegistry()` (5), `domainSchemaRegistry()` (2) and
`workflowSchemaRegistry()` (3) retain their exact history for older snapshots.
Migration 5 appends `catalogBinding` and `trackingContext` to current domain
projections and adds nullable typed-execution columns; it does not rewrite
existing domain rows. Migrations 1–4 and their digests remain frozen. See the
[durable catalog integration contract](../specs/2026-10-30-catalog-in-alkion-dev.md)
(2026-10-30, Approved). Schema 4 added columns only: existing actions,
revisions, source artifacts and projections were unchanged. `rir_policy` null
retains legacy slot overrides and inheritance; `inherit` uses the exercise pair,
`off` suppresses RIR and `target` uses the slot pair. Only complete ordered 0–5
pairs resolve. Missing targets are absent; partial/invalid pairs and unknown
policy strings are unavailable, retained in raw evidence, and never become a
synthetic RIR target.

Saved days migrate to Active (`is_active=1`). Explicit 0 is inactive; null or any
other value is unavailable and excluded from fresh-workout eligibility. Management
and by-ID reads retain every saved day. `planSetActive` freezes only the status
against the observed day revision; its domain revision/outbox write is atomic,
shares editor conflict detection and never changes slots/history. Rotation uses
the full saved ordering and skips ineligible days, including after an inactive
last-trained day. Reorders must supply the complete owned list, including inactive
rows.

`settings` keeps profile-scoped creation defaults in the existing revisioned
semantic snapshot: `training_rep_entry` (`fixed`/`range`, initial `fixed`) and
`training_rir_controls` (`off`/`show`, initial `off`). The existing retry/flush
barrier applies; these are captured creation inputs, not live prescription
inheritance. Native backup includes the snapshot with all other local state.

## Sync engine state (schema 10)

Added 2026-12-21 by the [sync engine plan](../plans/2026-12-21-sync-engine.md)
(C1). Migration 10 only creates tables, indexes and triggers, fills the three
history tables from rows already stored, and rewrites no existing row (checked
by per-table digests inside its transaction). Records move only for a
profile with a signed-in connection.

| Table | Holds | Key |
| --- | --- | --- |
| `sync_accounts` | One row per server and account: epoch, feed cursor, last success, last full check, first connection done, revision-history position (`record_position`, `setting_position`), merge answer, the collections the last session named (`collections`) | `(profile_id, account_ref)`; unique server address, server ID, account ID |
| `sync_records` | Per record: local kind and ID, the server version the local copy is built on (the base of its next change) and its deletion, settled local revisions, the own revisions the server held as they were or whose replacement the user accepted, one per row (`matched_revisions`, [development](development.md); kept when a later server record replaces them, forgotten with the epoch), rejected (change, reason, detail, time) and missing-on-server marks | `(profile_id, account_ref, collection, wire_id)` |
| `sync_changes` | Frozen changes: exact canonical bytes, base version and whether the server held it deleted (`base_deleted`), local revisions, frozen time. Never updated | `(profile_id, change_id)` |
| `sync_change_answers` | The server's answer to a change, as a canonical re-encoding of what was parsed (not the bytes as received). Never updated | `(profile_id, change_id)` |
| `sync_change_states` | The one mutable part of a change: waiting, sent, answered, retired, forward only | `(profile_id, change_id)` |
| `sync_kept_aside` | A server copy kept aside (local work, missing dependency, unknown or malformed body), with its version, as a canonical re-encoding; a newer one replaces it, and an epoch change drops them all | `(profile_id, account_ref, collection, wire_id)` |
| `sync_revision_origins` | Which local revisions were written by applying a server record, with that record's own edit time (`edited_at`) and the server's epoch it was read under (`epoch`; both null for a copy hidden after a `duplicate` answer) and, for a catalog binding or tracking context, the revision label the record gave it (`label`), by which a selection names that revision whatever number this phone gave it; `record_revisions` is unchanged. Immutable | `(profile_id, kind, record_id, revision)` |
| `sync_setting_revisions` | Synced settings history: value, UTC millisecond edit time, origin `migration`, `local` or `server`. Immutable | `(profile_id, position)` |
| `sync_finish_times` | Finish-time evidence of each workout, one readable place: copied from the finish's journal row (`family`, `operation_id`), or, for a workout a server record brought, written with both null. Immutable | `(profile_id, workout_id)` |

Frozen changes, answers and states can be deleted only once their account row
is gone (disconnect or restore). The migration seeds a `migration` revision for
each synced setting already stored, with the row's last save time as its edit
time (an upper bound), so a first connection sends them like any local edit;
device-only keys get none. Each save of the `settings` or `units` row then adds
a `local` revision for every synced key whose value changed, in the same
transaction. Finish-time evidence is copied from the journal (`operations`) of
existing finishes, and an `AFTER INSERT` trigger on `operations` copies it for
new ones; a finish without evidence (resumed, or older builds) has none.

The base of a record's next change is `sync_records.server_version`
([protocol](sync-protocol.md) 8.2). It moves when the local copy adopts a server
record. When an answer or the feed brings a newer record that is not adopted
(the record was edited meanwhile, is in use, or its body cannot be read), the
base stays, that record goes to `sync_kept_aside` with its own version, and the
next change names the same base as the answered one (`sync_changes.base_version`).
A kept-aside copy with reason `unknown_body` (a newer body version, or a member
this app does not know) also holds back the record's own changes until a copy
the app can read replaces it.

A record whose newest revision a server record wrote is that server's copy until
the user edits it. When it is sent (to another server, or after an epoch
change), its change carries the edit time stored in `sync_revision_origins`, not
the time the revision was written. A setting's history already holds the
server's edit time in `sync_setting_revisions.edited_at`. The epoch says when
the server's current copy replaces it without comparing edit times: for the
same server, account, wire ID and epoch, since a server never goes back within
one epoch. On a first connection a delete never replaces a live copy, in any
epoch. A setting's history names no server and no epoch.

Backups carry the three history tables but no sync state: the snapshot copy
drops every row of the first six tables and the connection record
(`alkion.sync.connection/1`), and restore drops them again from the staged
copy, so a restored profile starts unconnected. The engine reads and writes this
state only through `lib/sync/engine/sync_storage.dart`
(`StoreSyncStorage` in `lib/sync/adapters/`).

## Compact catalog set evidence (schema 9)

Added 2026-12-05 by the [storage footprint spec](../specs/2026-12-05-storage-footprint.md)
(D1–D4, D6–D8). Only new writes change. No migration rewrites a row: set
evidence, pins, revisions and operations already stored keep their exact bytes
and stay readable, and the immutability triggers are unchanged.

- **Set evidence version 2.** New catalog sets store `alkion-catalog-set`
  version 2 in `sets.catalog_set_bytes` (canonical bytes):
  `{format, version: 2, selectionDigest, metrics}`. The metrics
  (`{state, raw, unit}`) are exactly version 1's. The embedded selection is
  replaced by its digest, the SHA-256 of the selection's canonical
  `localBytes` encoding. Set identity, order, warm-up flag and RIR stay in
  their columns. Version 1 rows, which embed the selection, are never
  rewritten.
- **Selection pins.** Each selection that version 2 evidence names is stored
  once per profile in `catalog_pins`, namespace `alkion-exercises:selection`,
  with `pin_id` and `digest` both its SHA-256 and `raw_bytes` its canonical
  bytes. A row is trusted only when `pin_id`, `digest` and the hash of
  `raw_bytes` agree and the bytes are a canonical selection.
- **Intents.** A finish, History add and History edit carry each set's
  evidence as its canonical version 2 object, never as a JSON number array,
  and each distinct selection once under `selections` (digest to canonical
  selection). `workoutSet` revision payloads carry the evidence object too.
  The executor writes missing pins with `INSERT OR IGNORE` in the same
  transaction as the rows and the outbox entry, then reads each pin back
  against its digest. A referenced selection the intent does not carry
  (`catalog_pin_missing`), a stored pin that fails its check
  (`catalog_pin_mismatch`) or a carried selection that nothing in the intent
  names (`malformed_catalog_set`) aborts the whole transaction. Pins are never
  deleted, so replaying the same prepared intent is idempotent. The generic
  `putDomain` number-array nesting of other kinds' byte fields is unchanged (a
  recorded follow-up).
- **Reads.** Every reader decodes stored set evidence through one resolver
  (`CatalogSetResolver`), which accepts versions 1 and 2. It loads the
  referenced pins in one batch from the same read or write transaction, or
  from a read that must still see the reader's store generation. A pin held
  only by another profile or by a fenced or replaced generation never
  satisfies a reference. An unresolved reference surfaces through the existing
  unreadable-evidence path; it is never skipped or shown as zero.
  Recorded muscle resolution (`resolveMuscles`) reads, hashes and decodes its
  pins on the read connection's worker isolate, and its successes are cached
  per store instance, profile and generation. That cache is valid only while
  `catalog_pins` and `record_revisions` stay append-only (their immutable
  triggers), so any feature that rewrites or prunes pins or revisions must
  invalidate it.
- **Hashed exact-context key.** Every newly written `exact-context`
  derivation, whatever its set's version, stores `sha256(compatibilityKey)`
  (lowercase hex) in the same `compatibilityKey` field. A session revision's
  derivations are written together, so one session never mixes forms. Older
  rows keep the raw key. Any Dart comparison of a stored key goes through
  `sameCatalogCompatibilityKey`, which accepts either form. The key names the
  exact context a set was made in, bundle included; sets are compared by the
  selection's `setupKey`, which is never stored, so a PR can be decided over
  several exact contexts of one setup. SQL keeps counting distinct values per
  session.
- **Compact finish recovery.** A finish's `recovery` snapshot carries its
  draft in the recovery form (`SessionDraft.toRecoveryJson`): each block's
  selection as its digest, each set's evidence as version 2, and of a set's
  raw fields only the ones it reads (a resumed set's stored row is never
  copied). The finish's `selections` carries every selection the snapshot
  names. The stored `finishedRecovery/last` adds the ones its draft names under
  the draft's `selections`, so it reads without the store. A snapshot in the
  older self-contained form still reads, stored unchanged.
- **Tombstones.** An edit or refinish writes every set in its input as a new
  version 2 revision, including sets it did not change. A set it drops gets a
  tombstone revision that keeps that set's own stored evidence form (a version
  1 set stays version 1): it records a deletion, not new evidence. Earlier
  revisions keep their exact bytes.
- **Schema marker.** Migration 9 marks a profile that may hold any of the
  above. A schema-8 build, which reads only version 1, refuses the store
  (`newer_schema_preserved`) and a backup snapshot of it
  (`backup_newer_schema`) at its version gate, before any row is read.

The measured footprint of a synthetic year is in
[acceptance](acceptance.md#storage-footprint-schema-9--2026-12-05).

## Supersets and drop sets (schema 11)

Added 2026-12-23 by the [supersets and drop sets plan](../plans/2026-12-22-supersets-and-drop-sets.md)
(T1); the rules are S1 to S5 of its [spec](../specs/2026-12-22-supersets-and-drop-sets.md).

- **Drops** lie inside their set's evidence and need no column. `drops` is an
  ordered list of at most 20 objects that hold `metrics` alone, in the form of
  the set's own metrics. It is written only when a set has drops, so
  `alkion-catalog-set` keeps its versions (1 in a draft, 2 in the store) and
  every other set keeps its bytes. Malformed drops make the set unreadable
  evidence. Code that changes the values of a stored set uses
  `CatalogSetEvidence.withMetrics`, which keeps its drops.
- **What a set with drops counts for.** One set. Its lifted weight is that of
  the set and of each drop (`catalogLiftedParts`), unknown as a whole when one
  of them cannot be counted. Top sets, records and last values read the set's
  own values (`catalogWorkingLoad`).
- **`superset_id`** is a shared ID, with a meaning only inside one day or one
  workout. `readSupersets` (`lib/domain/supersets.dart`) is its one reading:
  neighbouring exercises with the same ID are a superset, any other ID means
  nothing. Saving a day and finishing a workout write no ID that forms no
  superset; a set added in History takes the ID of its block. Reading writes
  nothing.
- **`target_drops`** is how many drops follow the last working set, 1 to 5.
  Another number is kept and read as none.
- **Payloads.** A row that uses none of the columns is written without them,
  so its next revision payload has the members it had before schema 11. In a
  payload an absent column is null.

## Covered layers and replacement rules

| Layer | Storage and replacement behavior |
| --- | --- |
| Current domain projections | Existing projections plus catalog-binding and tracking-context projections, TEXT kilograms, local revision and recoverable tombstone. Typed catalog evidence is separately versioned; legacy rows remain unclassified. Hard deletion is refused; immutable revision payloads retain history. |
| Original source evidence | Immutable artifact BLOB/digest/parser/disposition and observation evidence; scoped origin mappings, source revisions and versioned projections. Equal UUID/name/content in another namespace/kind is distinct. |
| Authored work | Immutable record revisions, corrections/availability and separately versioned derived results. Local revisions are never server bases. |
| Actions and review | Immutable operation/result bytes, same-family dependencies, reviews/decisions, separately immutable attempts/outcomes. No retention purge. |
| Local state | Revision/generation-checked keys for draft, finished recovery, timer, semantic setting, goal initialization, order resolution, catalog selection and onboarding. Each kind has its own replacement key; no fake public action. |
| Catalog | Immutable pins and separate selected-local-state keys. Refresh cannot evict attempts, drafts or prior pins. |
| Transfer | Artifact-backed nonselected/selected import generations, one selected generation per namespace, immutable import journal and scoped correspondence. Parser/promotion/reconciliation are T5. |
| Downloaded replicas | Only `replica_rows` and their dataset checkpoint/coverage are replaced together. This never clears authored work, pins, drafts, reviews or attempts. No replica transport is implemented. |
| Animus remote recovery | Backup-covered attachment/origin records, pre-I/O exchange intents, immutable full-state archives, finite comparison stages and append-only response evidence. Adoption changes only server G and the active stage pointer; it never replaces local authored, catalog or replica rows. An unverified wrong-account attachment moves into the capped released archive when another account discovers; captures reference that archive instead of copying it. |
| Restore | Immutable generation journal plus persisted profile fence. T6 adds coherent backup publication, newer-work reconciliation and generation selection without a migration ([backup](backup.md), [recovery](recovery.md)). |

Exact value types preserve decimal TEXT spelling, field missing/null/empty/invalid/
unavailable, calendar days and source time uncertainty. Own operation/ingestion
instants require offsets. Models retain raw evidence beside compatibility doubles;
untouched writes must use that evidence. Nullable/out-of-range RIR stays untouched.

Server G is separate from the local integer store generation. A nonsecret intent
commits before discovery, direct-read, action or status I/O; personal request bytes
remain in the immutable attempt, and tokens are excluded. An unsettled intent
independently blocks ordinary remote work. A small durable `capture_pending`
fence precedes the separate fallible full-state archive transaction. Failed
fence/archive writes cannot reopen remote work, while offline authored editing
keeps its existing transaction rules. Manual backup/restore covers these records
and all prior archive references. See [server recovery](recovery.md#animus-server-recovery).

Since 2026-12-22 nothing in the app reads or writes the `animus_*` tables or the
`animus.native-workout.*` local-state keys: the manual send, its recovery review
and the old connection are retired ([disposition](legacy-retirement.md#animus-connection-and-manual-send-retirement-2026-12-22)).
No migration drops or rewrites them. A profile that held them opens as before, keeps them
byte for byte, and backups still carry them; only the sync connection (its own
record and secret namespace) is offered.

## Quarantined workflow state

Added 2026-11-09 by the [unreadable workout state spec](../specs/2026-11-08-unreadable-workout-state.md),
without a migration: the store stays at the current schema. `local_state.status` and
`reviews.category` are free `TEXT` with no CHECK, and `review_decisions`
already exists, so these are content:

| Value | Where | Meaning |
| --- | --- | --- |
| `quarantined` | `local_state.status` of `draft/active`, `timer/active` or `finishedRecovery/last` | Retired at launch because this build couldn't read it; payload kept in place |
| `workflow_state_unreadable` | `reviews.category`, ID `wq-<40 hex>` | Exact copy of the damaged rows with the decoder record |
| `alkion-workflow-quarantine/1` | review evidence format | `{format, kind, reason, rows, decoder}`, plus `conflicts_with` on a fallback ID |
| `notice` | `review_decisions.decision_id` | `{format: 'alkion-workflow-quarantine-decision/1', decision: 'notice_acknowledged'}`; the notice was seen, nothing was decided |

`LocalTransaction.retireLocalState(kind, key, expectedRevision:)` is the only
writer of `quarantined`. It runs a status-only `UPDATE` (`revision+1`, new
`updated_at`) guarded by profile, revision and generation, then re-reads the
row and throws `stale_local_state` unless exactly that change happened. It
never rewrites `payload_bytes`, so a TEXT payload stays TEXT; `putLocalState`
is not used because it would store a `Uint8List`. Every other reader already
treats a non-`active` status as inactive: both loaders,
`issueNotificationAction`/`consumeNotificationAction` and the finish
transaction. `FinishedSessionStore.clearForSession` and History delete check
for `quarantined` before any cast or decode. Backups carry all of this in the
covered `local_state`, `reviews` and `review_decisions` tables; see
[recovery](recovery.md#unreadable-workout-state-at-launch) for the
classification, ID, notice and restore behaviour.

## Verification and sequential harness extension

Run through normal pinned FVM:

```sh
make -C app format
make -C app analyze
make -C app test TEST=test/alkion/store/
make -C app alkion-store-recovery ALKION_OUTPUT=/tmp/alkion-store-proof-20261013
```

The output must be fresh, strictly below `/tmp`, outside the checkout and free of
symlink components; collisions are refused. The production Dart adapter runs in
owned child processes, is SIGKILLed before/after COMMIT, and is independently
reopened twice. A split-transaction control must fail the atomic invariant.
Child boundary/error/timeout paths terminate only the parent's owned PID in
`finally`, await exit and stdout/stderr drain, and retain child-control evidence.
The timeout case first confirms a real child owns the profile lock, then proves
termination releases it through two independent reopens.
Actual deferred-FK COMMIT, SQLITE_FULL, successful/failed registered upgrades,
owner isolation, closed recovery, exact-byte replay and main/WAL/SHM refusal
preservation have their own cases. Full app/workout/transfer/backup acceptance
and Android remain later gates.

Checkpoint-reuse fixtures capture one idle pinned SQLite producer's stable
main/WAL/SHM before closing it, retain unchanged older tail bytes, observe the
copied WAL natively, and compare all covered rows/IDs/revisions/bytes through two
production reopens. Both a smaller committed write and a spilled then rolled-back
write without a current-cycle commit are covered. These add no process scenario.

T3/T4 extend only `registeredCases`, `prepareRecoveryCase`, `recoveryAction`,
`executeCase` and `validateRecoveryCase` for their actual repositories. CLI
`--case <registered-name>` is repeatable through `ALKION_CASE_ARGS`; generic T2
cases always run. Generic child start/kill, two-reopen, output ownership and split
negative-control behavior remain unchanged. Changes there require bounded
correction and independent re-review of affected T2 evidence.

## Legacy profile gate

`LocalStore.open` runs a read-only, version-aware legacy-profile check on every
open, last in preflight, after the integrity, foreign-profile, newer-schema,
history and digest checks, so those existing codes win. A profile is legacy if
it holds any (tombstoned rows included) of: an exercise without
`execution_definition_bytes`, a set without `catalog_set_bytes`, a
`day_template_items` row without `catalog_selection_bytes`, a `reps-compat/1`
derived result, a correction without `source_revision_id`, or any row in the
origin-mapping, source-artifact, source-revision, import-journal,
import-generation or correspondence tables, or a stored draft or
finished-recovery block without catalog selection ([spec D1](../specs/2026-11-23-legacy-store-removal.md)). Below schema 5 the
catalog columns do not exist, so any exercise, set or `day_template_items` row
counts. The check reads only; files, WAL and SHM stay unchanged. (A pending
older-build restore is abandoned before this check runs; see
[recovery](recovery.md#pending-restores-and-the-version-floor).)

The open then refuses with `legacy_profile_preserved`. Nothing is converted,
deleted or rewritten, and the refusal screen ([recovery](recovery.md#legacy-profile-refusal))
offers Start new, Restore backup and Save a copy. Pool recovery does not re-run
the check. A draft that cannot be decoded is left to the existing quarantine.

Migration 8 repeats the check inside its transaction and compares per-table
digests before and after. Any difference aborts with `migration_rows_changed`
and rolls back to version 7. A profile that is legacy at version 7 is refused
before migration 8 runs.

The data layer also refuses writes that would create such a row
([catalog send plan](../plans/2026-11-23-catalog-workout-send.md#amendments-2026-12-16),
amendment 14). `putDomain`, the one write path of exercise, plan slot and set
rows, refuses a resulting row without catalog bytes (`execution_definition_bytes`,
`catalog_selection_bytes`, `catalog_set_bytes`) with `catalog_bytes_required`,
inside the write transaction, so the whole action and its outbox entry roll
back; `putWorkoutSet` runs the same check. The refusal applies from schema 5
(`catalogExecutionVersion`), the boundary where the legacy gate judges these
columns; every production open migrates to the latest schema before a write.
History's editors count this refusal as permanent (`historyWriteIsPermanent`)
and do not keep retrying.

No app path builds, edits or shows as editable an exercise, plan slot or set
without catalog data
([catalog send follow-ups](../plans/2026-12-17-catalog-send-follow-ups.md),
D3): not the live workout, resume, the History editor, the day view, Today,
the slot summary or the day editor. A call that still arrives without a
catalog selection fails with `catalog_bytes_required` before anything is
stored in the draft, the store or the outbox, and the caller shows its
existing write-failed message. What remains for such rows is read-only
display in History and in the export, and the write refusal above.

In tests, the fixture store (`test/support/screen_harness.dart`) opens the
latest schema and applies the same refusal to its raw SQL writes. A test that
plants such a row on purpose opts out by name, with its reason
(`plantWithoutCatalogBytes`). `seedStoredRows` (`test/support/stored_rows.dart`)
writes stored records as given, and each of its callers that relies on rows
without catalog bytes says so.

In-app restore refuses, before a byte changes, a backup that this gate would
refuse at open ([catalog send follow-ups](../plans/2026-12-17-catalog-send-follow-ups.md),
D4). Backup verification applies the gate's own rule
(`LocalStore.legacyMarkerPresent`, the one predicate the open-time check and
migration 8 also call) to the inspection copy, over a read-only connection, at
the snapshot's own schema version, after the inventory check. It runs for
snapshots at schema 8 and 9, and only for the app's restore
(`restorableOnly`). A refused backup fails with `restore_backup_legacy_profile`,
and nothing is staged, moved aside or selected. Profile restore, first-use
restore and the legacy profile screen all verify before they act. As at open,
a tombstoned row counts and a draft that cannot be decoded does not. Below
schema 8 the too-old rule is unchanged: such a backup answers
`restore_backup_too_old`, and its rows are not checked. A pending restore that
an older build staged is not verified again; this build completes it and the
gate judges the result after selection. The host verifier reports this
refusal in its `in_app_restore` field ([backup](backup.md#version-floor)).
