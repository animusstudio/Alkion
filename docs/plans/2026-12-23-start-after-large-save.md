# Start after a large save

Date: 2026-12-23. Lane: **Full** (preservation of training data), as one document. Status:
**Done** 2026-12-23, approved by the owner the same day.
Parent: [development](../alkion/development.md).
Related: [storage](../alkion/storage.md) (the start checks),
[startup and draft saving](../specs/2026-12-14-startup-draft-saving.md) (S1, the capture).
Written on `51489ba8`. Branch `fix/wal-start-refusal-20261223`.

## Outcome and evidence

Alkion can refuse to start with `corrupt_wal_preserved` although no data is damaged.
`_validateWal` (`app/lib/store/local_store.dart`) first requires the write-ahead log to be a whole
number of frames, and then that every frame of the current cycle has a valid checksum. Three
ordinary events break that:

1. **The log is cut.** `sqlite_async` sets `journal_size_limit` to 6 MiB. After a larger save
   (a restore, a first sync) the next commit in a restarted log cuts the file to 6,291,456 bytes,
   which is not a whole number of frames. The rest belongs to an older cycle. If Android then ends
   the app before the database is closed, every later start refuses.
2. **The last frame is incomplete.** The app is killed, or the battery ends, while a frame is
   appended. SQLite has no commit for it.
3. **An unfinished save left frames behind.** A large transaction writes frames before its commit.
   If it is rolled back and a smaller one commits, or the app dies inside it, whole frames with the
   current salts and a wrong checksum stay after the last commit. The design review reproduced it
   with the app's SQLite: of 304 stops during writes, today's check refuses 198 and SQLite reads all.

SQLite reads these files correctly. Afterwards Alkion does too, and still refuses real damage.

## Rules

- **R1** The walk goes over whole frames only. Bytes after the last whole frame are not a frame and
  are not, by themselves, damage.
- **R2** As today, a frame with other salts ends the current cycle; nothing after it is read. This
  holds until R3 finds a wrong checksum.
- **R3** At the first whole current-salt frame with a wrong checksum the walk goes on over the whole
  rest of the file, also past frames with other salts, which it skips: one lost 4,096-byte disk
  block damages the end of a frame and wipes the salts of the next. If that frame or a later
  current-salt one is marked as a commit (its database size field is not zero), the check refuses:
  committed data is damaged. Otherwise the log ends there: an unfinished save. A page number 0
  before that point refuses, and so does a header that is short, unknown or has a wrong checksum,
  as today.
- **R4** Nothing is repaired or written by the check. The capture, the comparisons before and after,
  the integrity and foreign key checks and every other refusal stay as they are.

An incomplete last frame was never committed by SQLite's own rule (a commit is a complete frame
with a valid checksum), so R1 drops nothing SQLite would have shown. It also means a committed log
that lost its end reads as the older valid state, as `storage.md` already says for a missing log:
that loss cannot be told from the file.

SQLite's own rule would take the valid start of the log and silently drop committed saves behind a
damaged frame. R3 refuses there instead.

## Known limits

- Some stops inside the last writes of a large save still refuse: its commit frame was half written,
  or was written before earlier frames got their final checksums. The files look like damage to a
  committed save. That save had not been confirmed and nothing committed before it is lost. A log
  header that was half written refuses too, as before this change.
- Damage that turns exactly the commit mark of the last save into zero, or wipes the header of its
  commit frame, looks like an unfinished save, so the store opens without that save, as SQLite does.
  That is the save before it only if the log was not yet checkpointed; otherwise the main file can
  already hold pages of the lost save, and only the integrity and foreign key checks guard the mix.
- Damage that wipes the salts of a frame and leaves the frame before it intact ends the log there
  (R2), as before this change, also when commits follow. A lost block does that when the frame
  before it ends in zeros, as the last page of a save can.

## Non-goals

The size limit itself, checkpoint timing, automatic repair, new wording for the refusal.

## Tasks

| Task | State |
| --- | --- |
| T1 design review of the rules | Done 2026-12-23: R3 rewritten, A3 and A5-A9 added |
| T2 `_validateWal`, tests, `storage.md`, the `partial-wal` case of `tool/alkion_store_recovery.dart` | Done 2026-12-23 |
| T3 final review of the change | Done 2026-12-23: a lost block hid later commits; fixed and re-checked (A10) |

## Acceptance

- **A1** A store whose log was really cut by SQLite's size limit (made by SQLite, not by hand)
  opens with all committed rows. The same test fails on `51489ba8`.
- **A2** A log cut at any place inside its last frame opens with every transaction committed before
  that frame.
- **A3** A flipped byte in the first, a middle or the last frame of a committed transaction, a
  damaged header and a zero page number refuse with `corrupt_wal_preserved`, also when the file has
  an incomplete rest.
- **A4** The refused or opened original keeps its bytes during the check.
- **A5** A large rolled-back transaction, then a small commit: a copy of the files opens with all
  committed rows. **A7** the same with an incomplete rest.
- **A6** A copy taken inside a large open transaction that rewrote its pages opens at the last
  commit.
- **A8** After A1 and A5 open, further writes past a checkpoint survive another copy and open.
- **A9** A bad frame followed by a commit of the current cycle refuses.
- **A10** One zeroed 4,096-byte block that damages a frame without a commit mark and wipes the salts
  of the next one refuses when a later commit follows. Frames of an older cycle behind the frames of
  an unfinished save, also when the size limit cut them, still open.
- The existing store, preflight and recovery tests pass.
