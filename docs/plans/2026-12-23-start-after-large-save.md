# Start after a large save

Date: 2026-12-23. Lane: **Full** (preservation of training data), as one document. Status:
**Approved** by the owner on 2026-12-23; the design review checks the rules.
Parent: [development](../alkion/development.md).
Related: [storage](../alkion/storage.md) (the start checks),
[startup and draft saving](../specs/2026-12-14-startup-draft-saving.md) (S1, the capture).
Written on `51489ba8`. Branch `fix/wal-start-refusal-20261223`.

## Outcome and evidence

Alkion can refuse to start with `corrupt_wal_preserved` although no data is damaged.
`_validateWal` (`app/lib/store/local_store.dart`) first requires the write-ahead log to be a whole
number of frames. Two ordinary events break that:

1. **The log is cut.** `sqlite_async` sets `journal_size_limit` to 6 MiB. After a larger save
   (a restore, a first sync) the next commit in a restarted log cuts the file to 6,291,456 bytes,
   which is not a whole number of frames. The rest belongs to an older cycle. If Android then ends
   the app before the database is closed, every later start refuses.
2. **The last frame is incomplete.** The app is killed, or the battery ends, while a frame is
   appended. SQLite has no commit for it.

SQLite reads both files correctly. Afterwards Alkion does too, and still refuses real damage.

## Rules

- **R1** The walk goes over whole frames only. Bytes after the last whole frame are not a frame and
  are not, by themselves, damage.
- **R2** As today, a frame with other salts ends the current cycle; nothing after it is read.
- **R3** As today, a **whole** frame with the current salts and page number 0 or a wrong checksum
  refuses, wherever it stands. So do a header that is short, unknown or has a wrong checksum.
- **R4** Nothing is repaired or written by the check. The capture, the comparisons before and after,
  the integrity and foreign key checks and every other refusal stay as they are.

An incomplete last frame was never committed by SQLite's own rule (a commit is a complete frame
with a valid checksum), so R1 drops nothing SQLite would have shown. It also means a committed log
that lost its end reads as the older valid state, as `storage.md` already says for a missing log:
that loss cannot be told from the file.

## Known limit

After a power loss a whole current-cycle frame can be half written when the log is reused. R3 keeps
refusing it, because it looks the same as damage inside committed data. Changing that is a separate
decision.

## Non-goals

The size limit itself, checkpoint timing, automatic repair, new wording for the refusal.

## Tasks

| Task | State |
| --- | --- |
| T1 design review of the rules | Open |
| T2 `_validateWal`, tests, `storage.md`, the `partial-wal` case of `tool/alkion_store_recovery.dart` | Open |
| T3 final review of the change | Open |

## Acceptance

- **A1** A store whose log was really cut by SQLite's size limit (made by SQLite, not by hand)
  opens with all committed rows. The same test fails on `51489ba8`.
- **A2** A log cut at any place inside its last frame opens with every transaction committed before
  that frame.
- **A3** A flipped byte in a whole current-cycle frame, in the header, and a zero page number still
  refuse with `corrupt_wal_preserved`, also when the file has an incomplete rest.
- **A4** The refused or opened original keeps its bytes during the check.
- The existing store, preflight and recovery tests pass.
