# Startup and draft saving

2026-12-14 · Full lane (store open integrity check, catalog verification, draft durability) · **Proposed**.
Plan: [startup and draft saving](../plans/2026-12-14-startup-draft-saving.md).
Source: the 2026-12-14 performance analysis. Owner decisions of 2026-12-14 are marked "owner".
Baseline: the [History and Progress UI](../plans/2026-12-11-history-progress-ui.md) branch, schema version 8.

## Outcome

1. Opening the store no longer hashes the whole store three times. The same question, "did the
   store change while its copy was inspected", is answered by comparing the store with the
   inspected copy byte for byte, at the same two points and with the same refusal.
2. The bundled catalog is verified while the store opens instead of after it, and each catalog
   file is hashed and decoded once per load instead of twice. Every check still runs.
3. In a live workout, a value that is still moving on a set that is not logged is saved by the
   existing one second delay. Everything else saves at once, as today.

No stored byte, schema, refusal code or check is removed or weakened.

## Current behavior

**Store open.** The preflight in `lib/store/local_store.dart` runs on a worker isolate with
ownership held. For each of the main file, `-wal` and `-shm` it records existence and length,
refuses when the total exceeds 512 MiB, then reads each file fully into memory and stores its
SHA-256. It validates the WAL, copies main and WAL (not SHM) into a fresh inspection
directory, and calls `_verifyCaptured`: existence, length and a fresh SHA-256 of each source
file against the recorded values, refusing with `inspection_source_changed`. It inspects the
copy READONLY (version, application id, `integrity_check`, `foreign_key_check`, profile and
installation, migration history, schema shape, the legacy gate), and in `finally` calls
`_verifyCaptured` again before removing the inspection directory. The digest is not stored
and is compared with nothing outside this function. No test names `inspection_source_changed`.
Pool recovery runs the same preflight.

Cost on the host for the synthetic year (60 MB): the open takes 1.17 to 1.21 s, of which about
1.09 s is the three hash passes (361 to 382 ms each, pure Dart). Reading a file takes 9 ms, the
copy 12 ms, `integrity_check` 18 ms. A chunked byte comparison of a file of that size with its
copy takes 14 to 20 ms. The cost grows with the store, and each pass allocates the file size.

**Catalog verification.** `lib/main.dart` awaits, in order, the store open, the settings, the
first frame with the loading mark, then `loadBundledCatalog`. Nothing in the catalog load
depends on the store. The load takes 0.4 to 0.5 s on the host. Inside it the reader hashes
every file once and decodes the four data files once, and `CatalogBundle.fromBytes`
(`lib/catalog/catalog_public_bundle.dart`) then receives bytes and hashes and decodes
`catalog.json`, `muscles.json` (3.3 MB), the scope registry and the browse file a second time
before validating and building the models: about 250 ms, two thirds of the load.

**Draft saving.** `ActiveSessionController.notifyListeners` copies the draft and arms a one
second debounce. `SessionManager._onControllerChange` listens to the same notification and
calls `flushPersistence()` at once, which cancels the debounce and saves, then refreshes the
workout notification, which flushes again and asks Android whether notifications and exact
alarms are allowed before finding nothing changed. The comment there says why the flush is
immediate: "OS mirrors wait for SQL". The effect is that the debounce never applies. For a 7
exercise, 26 set workout the draft is 52,923 bytes; one ruler tick is 2 write transactions,
thirty ticks are 31, a logged set is 4.

## Decisions

- **S1 The detector compares bytes with the inspected copy (owner).** The capture is the copy:
  main, WAL and SHM are copied into the inspection directory, SHM under a name SQLite does not
  open. Each of the two existing checkpoints (after the copy, and last in `finally`) refuses
  with `inspection_source_changed` unless, for each of the three files, existence matches the
  capture, the length matches, and the source bytes equal the captured copy. Bytes are read in
  bounded chunks; no file is held in memory whole. *Why this is not weaker:* the digest existed
  only to detect a change of the source during inspection, and byte equality with what was
  inspected decides that exactly. It also refuses a copy that differs from its source, which a
  digest of the source alone accepts.
- **S2 Order, codes and limits stay.** Unsafe artifact check, the 512 MiB limit, WAL
  validation, every inspection check, its order and its code are unchanged. Error forms across
  the worker boundary stay as documented in [storage](../alkion/storage.md). The inspection
  directory is still removed, also after a refusal. A refused store is never modified.
- **S3 The refusal gets tests.** A hook in the preflight, reachable from tests only, runs
  between capture and each checkpoint so a test can change the source there.
- **S4 The catalog load starts at process start (owner).** It is awaited where it is awaited
  today, so the order in which failures are presented does not change: a store failure is
  presented first, a catalog failure at its present point. An error from the early load is
  held until that await and never surfaces as an unhandled asynchronous error, also when the
  store open fails first and the catalog result is never awaited.
- **S5 One hash and one decode per catalog file.** The digest is checked on the bytes read; the
  models are built from the value decoded from those same bytes. No validation is skipped and
  nothing is trusted from an earlier run. The loaded catalog and every refusal are equal to
  today's.
- **S6 A moving, unlogged value waits for the debounce (owner).** The manager flushes at once
  only when something other than a value on an unlogged set changed. A value tick on an
  unlogged set arms the controller's one second debounce and does not touch the notification.
  Logging or unlogging a set, any rest change, adding, removing or reordering exercises or
  sets, minimise, finish, and app pause or detach flush at once, as today. `flushPersistence`
  keeps its meaning as the lifecycle, transfer, backup and close barrier.
- **S7 The debounced save writes the newest state.** When the debounce fires it saves the
  state at that moment, so the copy is made once per save instead of once per notification.
  The save epoch rules that drop a superseded save stay.
- **S8 Skipping the loading mark is not in scope.** Going from the splash straight to Today
  when the catalog is ready first (owner: only with device evidence, after S1) is decided
  after this plan's phone record and would be its own change.

## Boundaries

- No schema, stored-byte, backup or restore change. Draft format unchanged.
- No check moves to a later point, runs lazily or is cached across launches.
- No change to what the notification shows or when it changes for its own inputs.
- Android installation, filesystem and power-loss behaviour remain unqualified, as today.

## Acceptance

Store open:

- A1 A healthy store opens with the same result as today. On the synthetic year the open makes
  no full-file hash and takes at most 150 ms on the host.
- A2 Negative: a byte changed in the main file, the WAL or the SHM between capture and the
  first checkpoint refuses with `inspection_source_changed`; the same between the first and
  the final checkpoint. Covered at the first byte, the last byte, a chunk boundary and in a
  tail shorter than one chunk.
- A3 Negative: a source file that grows, shrinks, appears or disappears between capture and a
  checkpoint refuses with the same code.
- A4 Negative: a captured copy that differs from its source refuses with the same code.
- A5 Every other refusal keeps its code and its precedence over the final checkpoint, as the
  storage document describes; the existing preflight, recovery and worker-boundary suites pass
  unchanged.
- A6 Isolation: after any refusal the source files are byte-identical to before and the
  inspection directory is gone. Pool recovery shows the same behaviour.
- A7 Memory: the comparison of a store near the size limit does not allocate the file size.

Catalog:

- A8 The catalog loaded with the early start equals the one loaded today, for the bundled
  catalog and for each existing fixture.
- A9 Negative: each existing tampered, mismatched or malformed catalog fixture is refused with
  today's error, presented at today's point in startup.
- A10 Isolation: when the store open fails, the store failure is presented and no unhandled
  error is reported, whether the catalog load succeeds, fails or is still running.
- A11 Each catalog file is hashed once and decoded once per load.

Draft saving:

- A12 Thirty value ticks on an unlogged set within a second produce no write while they
  arrive and exactly one write after one idle second, holding the last value.
- A13 Each event listed in S6 as immediate produces its write in the same turn as today, also
  when a debounced save is pending, and the pending save is not written a second time.
- A14 Replay: a process that ends without warning mid-drag reopens to a readable draft with
  every logged set, its rest state and the unlogged value as of at most one second earlier. A
  process that ends right after a set is logged reopens with that set.
- A15 App pause or detach with a debounced save pending writes it before the lifecycle
  barrier completes.
- A16 The workout notification changes exactly when its inputs change and is not consulted on
  a value tick.
- A17 Negative: a save failure on the debounced path is reported as today and leaves the work
  owed; the next flush retries it.

## Documents that change

[Storage](../alkion/storage.md): the capture and recheck wording ("SHA-256 digests", "the final
digest recheck") and the open timing. [Acceptance](../alkion/acceptance.md) on delivery.
