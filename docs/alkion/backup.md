# Alkion manual backup and receiving verification

T6 implementation of the spec R7 manual Alkion backup over the accepted T1
coherent-backup primitive and the T2 store boundary. It is Linux/synthetic
development evidence, not a complete legacy backup, an off-device copy, a
scheduled job or device qualification. Status:
[integrated acceptance](acceptance.md).

Code: `app/lib/recovery/backup.dart` (format, covered inventory, writer,
receiving verification), `app/lib/recovery/recovery_host.dart` and the screen
`app/lib/ui/alkion_recovery/recovery_screen.dart`, reached from Profile → Data →
Backup & restore. Restore and forward recovery are in [recovery](recovery.md);
the store boundary is in [storage](storage.md).

## What a backup is

A backup is manual: the owner creates it, copies the file off the device and
checks the copy there. Alkion has no reminder, schedule, dashboard, upload or
service. Work committed after the last verified backup can be lost; the
destination, its protection and retention belong to owner infrastructure. A
share sheet, a copy or a sync folder is **not** backup proof; only a receiving
verification of the copy is. Seven-table JSON exports, replicas and hot copies
of the main SQLite file are not backups (see [exports](exports.md)).

## Format `alkion-backup/3`

One file, `alkion-backup-<profile8>-<UTC stamp>Z-<nonce>.alkionbackup`:

1. the ASCII line `alkion-backup/3`;
2. one line of canonical local JSON (recursively sorted keys): the manifest;
3. exactly one gzip member (`dart:io` `GZipCodec`, no extra dependency)
   holding the exact SQLite snapshot bytes (single file, rollback-journal
   mode), with nothing after it.

Versions 1 and 2, written by earlier builds, carry the same manifest without
the three compression fields and the snapshot bytes uncompressed in place of
the member. Readers accept exactly versions 1, 2 and 3 (an allowlist) and read
versions 1 and 2 as before. Any other version is refused with
`backup_version_unsupported`, never guessed. Builds that write version 2 accept
only versions 1 and 2, so they refuse a version 3 file the same way; the
schema-8 host verifier was checked to do so (storage footprint S9a in
[acceptance](acceptance.md#storage-footprint-schema-9--2026-12-05)).

| Manifest field | Content |
| --- | --- |
| `format`, `version` | `alkion-backup`, `3` (writer `alkion-backup-writer/3`). |
| `created_at` | Offset-bearing creation instant. |
| `tool` | Writer `alkion-backup-writer/3`, application ID of the version that wrote it, pinned `sqlite_async` 0.14.7 / `sqlite3` 3.5.0 and the native SQLite version. |
| `profile` | Profile ID, installation ID and store generation of the snapshot. |
| `schema` | `user_version`, application ID, every migration version/SQL digest and the resulting `sqlite_master` digest. |
| `boundary` | `sqlite_online_backup_single_owned_read_lease`; committed WAL content included; durable input flushed by the caller first; uncommitted keystrokes excluded. Work after this boundary is not in the backup. |
| `inventory` | For every preserved table: row count and SHA-256 of its canonical rows (BLOBs as `{"blob_base64": ...}`, rows ordered by primary key), total rows and an overall digest. |
| `database` | Snapshot length and SHA-256, always over the uncompressed snapshot. |
| `compression` | `gzip`, the only value version 3 allows. |
| `snapshot_bytes` | Uncompressed snapshot length; equals `database.length`. |
| `compressed_bytes` | Length of the gzip member, which runs to the end of the file. |
| `exclusions` | Credentials (none are stored), installation identity, locks, `-wal/-shm` sidecars (their committed content is inside the snapshot), other generations and staging, exported files, OS notifications/alarms (timer truth is in SQLite), device preferences (none outside SQLite). |

Covered state is the complete store: the seven domain projections with
tombstones; immutable revisions, corrections and derived results; source
artifacts with exact raw bytes, origin mappings, source revisions/projections,
import generations/journal and correspondence; catalog pins; operations,
dependencies, attempts, outcomes, reviews and decisions (including T5
quarantine evidence); local draft/finished-recovery/timer/semantic settings/goal
initialization/order/catalog selection/onboarding state; replica rows and
checkpoints; restore journal and profile metadata. The writer and verifier
refuse a snapshot containing a table outside this list, so a future table
cannot be silently omitted.

## Writer

`createBackup(store, destination)`; the runtime host first runs the app's
lifecycle flush barrier. The writer:

1. snapshots through `LocalStore.backupTo` (the T1-qualified sqlite3 online
   backup on an owned read lease, ordered after queued writers), so a commit
   that exists only in the WAL is included and later writes are excluded;
2. converts the private snapshot copy to rollback-journal mode and inspects it
   READONLY (schema, integrity, foreign keys, metadata, inventory);
3. compresses the snapshot into one gzip member, records its length in the
   manifest, and writes the container to a hidden `.<name>.partial-<nonce>`
   file and flushes it;
4. publishes it atomically without replacing an existing name: Android uses the
   min24 NDK `renameat2(RENAME_NOREPLACE)` shim, which consumes the temporary
   name; iOS uses `renamex_np(RENAME_EXCL)`, after a full flush of the file;
   Linux retains libc `link(2)` and removes its remaining temporary name.
   The writer then fsyncs the directory;
5. re-reads and verifies the published file like any received copy.

A failure removes only the writer's own unpublished temporary files. A published
name is never removed or rewritten. A SIGKILL can leave a hidden partial or work
directory; neither is ever named as a backup and the partial fails verification
while incomplete.

## Receiving verification

A version restores only its own backups (`backup_foreign_variant`), with one
exception: the store version (`com.animusbase.alkion`) also restores a backup of
the development version (`dev.animusstudio.alkion.dev`), so that its user can
move over. Never the reverse.

`verifyBackupFile(file)` runs wherever the copy is. It checks, in order: file
type and the 512 MiB bound; header and version; canonical manifest bytes;
the snapshot (below) and its SHA-256 (`backup_digest_mismatch`), all in
memory before any file is written; then, on a private inspection copy opened
READONLY, application ID, newer (`backup_newer_schema`) or unknown schema and migration
history, `integrity_check`, `foreign_key_check`, uncovered tables, single
writable profile metadata, and finally that profile, schema and the complete
recomputed inventory equal the manifest (`backup_inventory_mismatch`). The
check screen reports a verified backup of another profile under its own title,
"Backup from another profile", with the steps to use it (back up this profile,
clear Alkion's storage in Android settings or delete the app on iOS, choose Restore backup at first
start); there is no in-app replace. Verification evidence and restore evidence
are separate.

For versions 1 and 2 the snapshot is the rest of the file, checked against
`database.length` (`backup_truncated` if shorter, `backup_length_mismatch` if
longer). A version 3 snapshot is checked in this order, and the first failure
refuses the file:

| Check | Refusal |
| --- | --- |
| `compression` is `gzip`, `snapshot_bytes` equals `database.length`, both sizes are non-negative integers | `backup_manifest_invalid` |
| Declared `snapshot_bytes` and `compressed_bytes` within the 512 MiB bound | `backup_resource_limit` |
| Actual member length against `compressed_bytes` | `backup_truncated` (shorter), `backup_length_mismatch` (longer, such as bytes appended after the member) |
| Gzip header (`1f 8b`, deflate); a raw snapshot or a zlib stream fails here | `backup_corrupt` |
| Decompression. The member goes in 64 KiB input steps, except its final byte, which goes in on its own: within one step the decoder silently drops whatever follows a member that decodes to nothing. Each output piece is checked before it is kept, so the output never grows past the declared length, and the buffer grows with the actual output rather than the declaration | `backup_resource_limit` once the output would pass the bound, `backup_length_mismatch` once it would pass a smaller declared length |
| A stream the decoder rejects, at any point below. This includes a member cut inside its trailer: the sentinel's bytes are then read as the rest of that trailer and fail its check | `backup_corrupt` |
| Output shorter than `snapshot_bytes` once the whole body after the manifest is fed | `backup_truncated` |
| Sentinel: a fresh gzip member of one random byte is fed after the final byte, and the output must be exactly the snapshot followed by that byte. It decodes on its own only when the decoder is back at a member boundary, so it refuses an unfinished member or garbage after the member | `backup_corrupt` |
| The file's last 8 bytes are the member's trailer (CRC-32 and length of the snapshot). This refuses a complete empty member appended after the member, after which the sentinel still decodes | `backup_corrupt` |
| SHA-256 of the snapshot against `database.sha256` | `backup_digest_mismatch` |

The receipt, `verifyBackupFile` and restore all hand on the uncompressed
snapshot (`VerifiedBackup.databaseBytes`), whatever the container version, and
restore stages only those verified bytes. No new refusal code was needed. Each
of these refusals happens before an inspection copy or any staging file is
written.

What this guarantees: bytes after the member are refused in every shape the
tests try (garbage, a second member, an unfinished member, an empty gzip member
or zlib stream with or without junk after it, each ending in a copy of the
trailer), by the sentinel, the final-byte split and the trailer position, or as
output past the declared length. That is tested behavior, not a proof for every
possible tail. Nor is "exactly one member" enforced against crafted bytes
before it: an empty member padded to end on a 64 KiB input step is accepted.
The manifest is not authenticated, so anyone can write a
consistent manifest for any bytes. Against a deliberately crafted file, the
guarantee is that the restored snapshot has exactly the declared length and
SHA-256. Accidental damage to a file whose manifest is intact (truncation, bytes
appended or changed) is refused by the length, stream and digest checks.

## Where the work runs

Flutter on Android runs Dart UI work on the platform thread, so long
synchronous work on the UI isolate blocks input: restoring the synthetic
58.9 MB year on a phone raised Android's "not responding" dialog. Backup and
restore therefore do their byte and inspection work on short-lived worker
isolates (`runOffUiIsolate`, which is `Isolate.run`), and the UI isolate only
waits:

- `verifyBackupFile` runs whole in a worker, which reads the file itself:
  the type and size checks, the container checks, inflate, CRC-32, SHA-256,
  the inspection copy, `inspectSnapshot` and the inventory comparison. The
  verified backup, snapshot bytes included, moves back without a copy.
  `verifyBackupBytes` copies its bytes into the worker once.
- `createBackup`: the snapshot still runs in the store's own SQLite isolate.
  One worker reads the snapshot file, sets rollback-journal mode, inspects
  it, builds the manifest and its digests, compresses it and hashes the
  container; the readback is `verifyBackupFile`. The UI isolate writes the
  finished container, publishes it and runs the checkpoints.
- Restore: the staged snapshot is written from the UI isolate (one copy into
  the write request). One worker then reads its covered state, compares it
  with the verified backup, reconciles, runs the selection transaction and
  the integrity checks, and digests the staged inventory and file. A replace
  restore still reads the previous generation's rows in the store's read
  transaction; only the worker canonicalizes and hashes them, so they are
  copied into it once. The fence, and keep current's staging check and
  decision transaction, run in workers too.

Every check, its order, its refusal code and the guarantee that nothing is
written on a refusal are unchanged. A refusal thrown in a worker reaches the
caller as the same exception, so a `StoreException` keeps its category.
Checkpoints run on the UI isolate between worker steps. Keep current's
`restore-abandon-committed` now runs after the decision's connection closes
rather than just before. Each covered table is hashed once per covered
state.

`LocalStore.open` also keeps its whole-file work off the UI isolate: its
preflight (inspection copy, WAL checks, byte comparisons of the store with
its copy and integrity checks) runs in a worker, and migration 8's row
digests on the connection's own worker
([storage](storage.md#where-the-open-work-runs)). So opening the previous
generation in a replace restore, and the launch after any restore, no
longer block input.

## Version floor

The snapshot inside a backup carries its schema `user_version`. In-app
verification and restore accept only `user_version` 8 or newer
(`restorableUserVersion`; code `restore_backup_too_old` for older ones),
refused before any staging. A backup made by a build before the legacy store
removal is therefore not restorable here; keep it as the input for the later
one-shot migration. Below the floor the file is still a valid backup.

The host tool `make -C app alkion-verify-backup` (with `ALKION_BACKUP` and a
fresh `ALKION_OUTPUT`) verifies schema versions 1 to 11 in container versions 1
to 3 and prints an `in_app_restore` field: restorable, or "not restorable
here" for schema versions below 8. Its `container` field also reports
`compression` (`gzip`, or `none` for versions 1 and 2) and `snapshot_bytes`.
Run it on the copy you took off the device before installing a build that
cannot restore it. For a backup at schema 8 or newer the tool also runs the
app's own verification on the same staged bytes, so `in_app_restore` follows
the app's rule: a backup the app refuses as `restore_backup_legacy_profile`
(below) reads "not restorable here: restore_backup_legacy_profile, the
snapshot holds data the app refuses to open". The rest of the report, the
inspection of every version included, is unchanged.

Backups at schema 9 or newer can hold compact evidence ([storage](storage.md#compact-catalog-set-evidence-schema-9)),
which schema 9 marks. A build of schema 8 refuses such a
snapshot as `backup_newer_schema`, in a version 2 container as in version 3,
at its version gate before any row is read, and so never decodes the newer
evidence. Its verifier and restore refuse a version 3 container even earlier,
as `backup_version_unsupported`. Going back to a schema-8 build therefore needs
a backup that build made.

Backups at schema 10 hold the settings history, revision origins and
finish times but no sync state and no connection record
([storage](storage.md#sync-engine-state-schema-10)); restore drops any it
finds, so a restored profile starts unconnected. Restoring a backup older than
10 over a newer profile does not count the rows migration 10 derived as newer
work.

New backups hold schema 11 ([storage](storage.md#supersets-and-drop-sets-schema-11)):
supersets, planned drops and the drops of sets. A build of schema 10 refuses
them as `backup_newer_schema`. Restoring a backup older than 11 over a newer
profile does not count the columns migration 11 added as newer work while they
are null; one that holds a value is newer work.

A backup at schema 8 or newer whose snapshot the legacy check would refuse at
open (see [storage](storage.md#legacy-profile-gate)) is refused in the app as
`restore_backup_legacy_profile`, before anything is staged, moved aside or
selected. In-app verification applies the open-time check's own rule to the
inspection copy, after the inventory check. The screens say that the backup
comes from an older version of the app and cannot be restored, and to choose
a different backup. The host verifier reports the same refusal in
`in_app_restore`. Below schema 8
the answer stays `restore_backup_too_old`. A pending restore that an older
build staged is not verified again: the legacy check refuses the result at its
next open. A replace restore over a legacy-refused profile is refused with
`legacy_profile_preserved`.

## Backup screen

- **One pick.** On Android and iOS, *Choose backup file* (or the first Check or
  Restore) opens the Files picker once; the private copy's name and size are
  shown and reused by Check and Restore until another file is chosen. A
  cancelled picker changes nothing. Linux development keeps the path field.
  Restore's confirmation names the file and its creation date. Check, the
  screen's Restore and `RuntimeRecoveryHost.restoreBackup` each still verify.
- **Progress.** Create, Check, Restore and Keep all show a progress row with a
  live-region label while they run; it is a still line under reduced motion
  and disappears when the step ends. The restoring screen and the first-start
  restore show the same row.
- **Last backup.** "Last backup created: <date>" (or "No backup yet") at the
  top of the screen and in the Profile row comes from the newest
  `alkion-backup-<profile8>-<stamp>Z-<nonce>.alkionbackup` name of this profile
  in the private backup directory (`stored_copies.dart`). Other profiles'
  backups, unparseable names, partial files and links are ignored. Nothing is
  written to the database. A backup still counts only once copied off the
  device and checked there.
- **Stored copies.** A read-only section lists the sizes of the private
  backups (only Alkion backup names and the writer's leftovers count, since the
  Linux backup directory is the documents folder), exports and, on a phone,
  picked and saved document staging. A size Dart cannot read is omitted, links
  are never followed and nothing is deleted.
- **Errors.** Every failure goes through the shared error mapper: a localized
  sentence with the stable category as a small details line, never exception
  text. An open editor (`unsaved_editor_input`) says to save or discard and
  close the editor; `restore_interrupted`, `restore_target_not_empty` and
  `restore_staging_*` have their own sentences.

## Verification

```sh
make -C app format
make -C app analyze
make -C app test TEST="--concurrency=2 test/alkion/recovery/"
```

`test/alkion/recovery/backup_restore_test.dart` covers a WAL-only commit in the
backup, single publication and receiving verification, an injected disk-full
(`ENOSPC`) while writing (nothing published, source unchanged).
`test/alkion/recovery/backup_container_v3_test.dart` covers the version 3
layout and the uncompressed `databaseBytes`, an unchanged restore of a
schema-8 version 2 backup, the too-old refusal in versions 2 and 3, the host
verifier on versions 1 to 3, and every refusal in the table above before any
inspection copy or staging, with the bound injected in place of 512 MiB where
the output must pass it. It also appends nine shapes of bytes, each ending in
a copy of the trailer, to 300 random members of varied sizes (the decoder alone
takes many of them), checks that each is refused while the members alone pass,
and runs the host verifier on damaged version 3 files.
`test/alkion/recovery/older_build_refusal_test.dart` takes a schema-9 profile
holding version 2 set evidence and a registry cut at schema 8: verification
and restore refuse its snapshot as `backup_newer_schema` in containers 2 and
3, leaving no inspection copy, target or change to an existing schema-8
profile, and the store itself is refused as newer, byte for byte.
`test/alkion/recovery/off_ui_isolate_test.dart` builds a profile of about
10 MB of synthetic rows (`test/support/bulk_store.dart`) and requires a
periodic timer on the test's own isolate to fire at least every 100 ms while
`createBackup`, `verifyBackupFile`, a first-start restore, a replace
restore's staging and fence, complete and keep current run. A negative
control shows the probe catches a blocked isolate. It also checks that worker
refusals reach the caller as the same `StoreException` categories, that an
injected `maxBytes` still applies, and that a file system failure keeps its
type. The retired
proof target is described in [recovery](recovery.md#proof-target). Physical `ENOSPC`, power loss, Android
storage/share destinations and off-device media are UNRUN.
