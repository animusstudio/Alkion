# Startup and draft saving

2026-12-14 · Full lane (store open integrity check, catalog verification, draft durability) · **Approved** by the owner on 2026-12-14, implemented 2026-12-15. Design review passed after two revisions.
Plan: [startup and draft saving](../plans/2026-12-14-startup-draft-saving.md).
Source: a performance analysis of 2026-12-14, kept outside this tree. Owner decisions of 2026-12-14 are marked "owner".
Baseline: the [History and Progress UI](../plans/2026-12-11-history-progress-ui.md) branch, schema version 8.

## Outcome

1. Opening the store no longer hashes the whole store three times. The same question, "did the
   store change while its copy was inspected", is answered by comparing the store with the
   inspected copy byte for byte, at the same two points and with the same refusal.
2. The bundled catalog is verified while the store opens instead of after it, and each catalog
   file is hashed and decoded once per load instead of twice. Every check still runs.
3. In a live workout, a value that is still moving on a set that is not logged is saved at
   most once a second. Everything else saves at once, as today.

No stored byte, schema, refusal code or check is removed or weakened.

## Behavior before this change

**Store open.** The preflight in `lib/store/local_store.dart` runs on a worker isolate with
ownership held. It refuses a main file shorter than a database header and any of the main
file, `-wal` and `-shm` that is not a regular file, records the existence and length of each,
and refuses when the total exceeds 512 MiB. It then reads each file fully into memory and
stores its SHA-256, validates the WAL from the source (a fourth full read of the WAL), copies
main and WAL (not SHM) into a fresh inspection directory, and calls `_verifyCaptured`:
existence, length and a fresh SHA-256 of each source file against the recorded values,
refusing with `inspection_source_changed`. It inspects the copy READONLY (version,
application id, `integrity_check`, `foreign_key_check`, profile and installation, migration
history, schema shape, the legacy gate). In `finally` it closes the reader and calls
`_verifyCaptured` again, so a refusal from this final check replaces a refusal from the
inspection, as [storage](../alkion/storage.md) documents, and then removes the inspection
directory. SQLite opens only the copy, so nothing writes to the source during the preflight.
The digest is not stored and is compared with nothing outside this function. Pool recovery
runs the same preflight. No test under `app/test` names `inspection_source_changed`; the
recovery tool behind `make -C app alkion-store-recovery` has one case, which changes the last
byte of a 64 MiB main file as soon as the copy appears and relies on the hashing time for the
change to land before a check.

Cost on the host for a 60 MB synthetic store: the open takes 1.17 to 1.21 s, of which about
1.09 s is the three hash passes (361 to 382 ms each, pure Dart). Reading a file takes 9 ms, the
copy 12 ms, `integrity_check` 18 ms. A chunked byte comparison of a file of that size with its
copy takes 14 to 20 ms. The cost grows with the store, and each pass allocates the file size.

**Catalog verification.** `lib/main.dart` runs, in order, the store open, the kept-generation
local state, the settings loads, the loading mark (presented synchronously), then
`loadBundledCatalog`. Nothing in the catalog load depends on the store. The analysis measured the
load at 0.4 to 0.5 s on the host. The bundled loader catches its own errors, including those of its worker,
and returns them as a result; only an injected loader can throw, and such a throw fails the
runtime open. Inside the load the reader hashes every file once and decodes the four data
files once; building the bundle from bytes (`lib/catalog/catalog_public_bundle.dart`) then
hashes and decodes `catalog.json`, `muscles.json` (3.3 MB) and the browse file again, decodes
the scope registry again and computes the catalog execution hash twice. The analysis put that
at about 250 ms, two thirds of the load; measured when the work was done it is about 60 ms
(45 to 85) of a load of 0.35 to 0.4 s on the host.

**Draft saving.** Every change reaches listeners through `ActiveSessionController.notifyListeners`,
which copies the draft and re-arms a one second debounce. `SessionManager._onControllerChange`
listens to the same notification, bumps its callback epoch and calls `flushPersistence()` at
once, which cancels the debounce and saves. It then refreshes the workout notification, which
drains the notification journal, issues a notification token in a second write transaction
and asks Android whether notifications and exact alarms are allowed before finding nothing
changed. The comment there says why the flush is immediate: "OS mirrors wait for SQL". The
effect is that the debounce never applies. The manager also flushes on every non-resumed
lifecycle state. For a 7 exercise, 26 set workout the draft is 52,923 bytes; one ruler tick is
2 write transactions, thirty ticks are 31, a logged set is 4. Ruler movement arrives through
`markChanged()` and `updateCatalogMetric`, with nothing that tells the manager it was only a
value. The notification reads the workout name, the start, the rest, the stored token, the
next pending set, the alert state and the locale; a value on an unlogged set feeds none of
them.

## Decisions

- **S1 The detector compares bytes with the inspected copy (owner).** After the unsafe
  artifact check, the inventory of lengths and the size limit, the preflight copies main, WAL
  and SHM into the inspection directory, SHM under a name SQLite does not open. The capture
  exists only when every file in the inventory was copied (an absent WAL or SHM has no
  copy); a copy whose length differs from its inventory
  length refuses at once with `inspection_source_changed`. Each of the two existing
  checkpoints (after the capture, and last in `finally`) refuses with
  `inspection_source_changed` unless each file present in the inventory is still a regular
  file, not a link, with the same length and with bytes equal to its captured copy, and each
  file absent from the inventory is still absent. The comparison reads bounded chunks and holds neither file in
  memory. A capture that is missing or unreadable at a checkpoint refuses with the same code,
  and so does an inspection directory that is gone: its absence at cleanup is not an error,
  so the refusal stands. A source that cannot be read at the final checkpoint keeps its file
  system error form, as before; one that cannot be read at the first checkpoint only is
  refused as `corrupt_schema_preserved`.
  *Why this is not weaker:* the digest existed only to detect a change of the source during
  inspection, and byte equality with what was inspected decides that exactly. A change that
  reaches the source before the capture of that file completes is either copied whole, so the
  inspected bytes are the source's, or leaves the copy unequal and is refused.
- **S2 The WAL is validated from the capture.** WAL validation runs on the copied WAL, after
  the capture and before the first checkpoint, so the bytes that were validated are the bytes
  that are inspected and compared. One precedence changes: a failure to copy now comes before
  `corrupt_wal_preserved`. Every other check, its order and its code are unchanged, the final
  checkpoint's refusal still replaces an inspection refusal, and it runs if and only if the
  capture exists. It follows that a copy that fails, or a source file that is gone before its
  copy, reports `corrupt_schema_preserved` with no comparison, also when the source changed
  meanwhile; the open is refused either way and no caller treats the two codes differently. Error forms across the worker boundary stay as documented. The inspection
  directory is removed also after a refusal. A refused store is never modified.
- **S3 The refusal gets tests.** The preflight takes an optional test-only callback as a
  parameter, passed through the open and the pool recovery path to the worker; it is null in
  production. It is a top-level function that receives the source path, the inspection path
  and the point reached (before each of the three copies, capture complete, before the final
  checkpoint), so a test can change the source or the capture there. The storage document's list of what the worker receives
  gains it. The recovery tool's existing case moves onto this callback so it no longer depends
  on timing.
- **S4 The catalog load starts at process start (owner).** It is consumed where it is awaited
  today, by the first runtime open only; a relaunch, a restore and Try again load afresh. The
  early load is kept as a result value, never as a future that can complete with an unhandled
  error: an injected loader that throws still fails the runtime open at today's point, and
  when the store open fails first, or first start never reaches the catalog, nothing is
  reported. Failures are presented in today's order.
- **S5 One hash and one decode per catalog file.** The digest is checked on the bytes read; the
  models are built from the value decoded from those same bytes, treated as read-only, with
  the frozen copies kept as today. Digests passed on are computed from the bytes, not taken
  from the manifest. The catalog execution hash is computed once. No validation is skipped and
  nothing is trusted from an earlier run. The loaded catalog and every refusal equal today's.
- **S6 A moving, unlogged value is saved at most once a second (owner).** The controller gets
  one entry for a value change that names its set. Only when that set is not logged and no
  finish is pending is the change a value tick; every other notification, from any caller, is
  immediate by default. For a value tick the manager does not flush, does not refresh the
  notification and does not advance its callback epoch or its owed refresh, so a refresh
  already under way for an earlier event still lands. Immediate as today: logging or
  unlogging a set, a value on a logged set, any rest change, focus and RIR prompts, catalog
  selection changes, adding, removing or reordering exercises or sets, minimise, finish, and
  every non-resumed lifecycle state. Finish still prepares before any await. Before its
  commit, on the persistence tail, it saves a value save that is still owed, the way it
  settles an uncertain save today, so the stored draft equals memory while a finish is
  pending or has failed. `flushPersistence` keeps its meaning as the lifecycle, transfer,
  backup and close barrier. Leaving the live screen flushes owed work before the
  notification refresh, and a flush that fails there is reported once and skips the
  refresh. The "logged" cue waits for the write that holds the logged set, not for a
  value save that a later tick owes.
- **S7 The timed save is not pushed back and writes the newest state.** A value tick marks
  the save owed and arms the one second timer only when no timer is armed. It neither cancels
  an armed timer nor advances the save epoch; a timed save copies the state when it fires, so
  a tick needs no epoch of its own. The epoch still advances for immediate events,
  notification actions, finish preparation and dispose, which are what supersede a timed
  save, and an immediate event still cancels the timer and saves at once. Saves stay held
  while callbacks are frozen and failed work stays owed. A timer that fires while callbacks
  are frozen leaves the value owed; when callbacks unfreeze with a value save owed, the timer
  is armed again. While a finish is pending, its own save before the commit covers the owed
  value.
- **S8 Skipping the loading mark is not in scope.** Going from the splash straight to Today
  when the catalog is ready first (owner: only with device evidence, after S1) is decided
  after this plan's phone record and would be its own change.

## Boundaries

- No schema, stored-byte, backup or restore change. Draft format unchanged.
- No check moves to a later point, runs lazily or is cached across launches.
- No change to what the notification shows or when it changes for its own inputs.
- The capture is read back from temporary storage; losing it is a refusal, not an acceptance.
- Android installation, filesystem and power-loss behaviour remain unqualified, as today.

## Acceptance

Store open:

- A1 A healthy store opens with the same result as today and makes no full-file hash. The open
  time on the synthetic year is recorded on the host (expected under 150 ms), not asserted.
- A2 Negative: a byte changed in the main file, the WAL or the SHM after the capture and before
  the first checkpoint refuses with `inspection_source_changed`; the same before the final
  checkpoint. Covered at the first byte, the last byte, a chunk boundary and in a tail shorter
  than one chunk.
- A3 Negative: a source file that grows, shrinks, appears or disappears after the capture
  refuses with the same code; so does one replaced by a different file of equal length or by
  a symbolic link.
- A4 Negative: a captured copy that is changed, truncated or deleted before a checkpoint
  refuses with the same code.
- A5 A store with committed WAL frames and an SHM of arbitrary bytes opens as today: the
  copied SHM is never read by SQLite.
- A6 Every other refusal keeps its code; the final checkpoint's refusal replaces an inspection
  refusal as today; a malformed WAL is still refused as `corrupt_wal_preserved`. The existing
  preflight, recovery and worker-boundary suites pass, with the recovery tool's source-change
  case driven by the callback.
- A7 Isolation: after any refusal the source files are byte-identical to the state the test
  left and the inspection directory is gone. Pool recovery shows the same behaviour.
- A8 Memory: comparing a store near the size limit does not allocate the file size.

Catalog:

- A9 The catalog loaded with the early start equals the one loaded today, for the bundled
  catalog and for each existing fixture.
- A10 Negative: each existing tampered, mismatched or malformed catalog fixture is refused with
  today's error at today's point in startup, and an injected loader that throws fails the
  open as today.
- A11 Isolation: when the store open fails, the store failure is presented and no unhandled
  error is reported, whether the catalog load succeeds, fails or is still running. A second
  runtime open in the same process loads the catalog afresh.
- A12 Through a test-only counter in the loader: each catalog file is hashed once and
  JSON-decoded once per load, and the execution hash is computed once.

Draft saving:

- A13 A continuous drag on an unlogged set writes at most once per second while it lasts, and
  one second after the last tick the stored draft holds the last value.
- A14 Each event listed in S6 as immediate is written by the flush started from its own
  notification, with no debounce time elapsed, also when a value save is pending; the pending
  save is not written a second time. Covered for: log after ticks; ticks, then Finish
  succeeds; ticks, then Finish fails and is retried.
- A15 Replay: a process that ends without warning mid-drag reopens to a readable draft with
  every logged set, its rest state and the unlogged value as of at most one second earlier. A
  process that ends right after a set is logged reopens with that set.
- A16 A non-resumed lifecycle state with a value save pending writes it before the lifecycle
  barrier completes.
- A17 The notification is refreshed after every immediate event and never after a value tick,
  and what it posts equals today's. A set logged and then a tick before that refresh lands
  still shows the rest. A rest extended from the notification while a value save is pending
  keeps the extended rest in the stored draft, and a value moved during that action is stored
  within one second after it settles.
- A18 Negative: a save failure on the timed path is reported as today and leaves the work
  owed; the next flush retries it.

## Documents that change

[Storage](../alkion/storage.md): the capture and recheck wording ("SHA-256 digests", "the final
digest recheck"), the order of WAL validation, what the worker receives and the open timing.
[Acceptance](../alkion/acceptance.md) on delivery.
