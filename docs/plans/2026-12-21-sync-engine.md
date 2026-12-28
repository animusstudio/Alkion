# Sync engine: two-way sync with any server

2026-12-21 · Full lane (migration, data preservation) · **Done** 2026-12-22 (PRs #70, #71). **Approved** (owner, 2026-12-21).
Parent: [development](../alkion/development.md). Contract: [Alkion sync protocol](../alkion/sync-protocol.md), sections 6 to 11 and 15. Builds on the [sync connection](2026-12-21-sync-connection.md) and is tested against the [reference server](2026-12-21-sync-reference-server.md).

## Outcome and why

After the connection plan the app can sign in to a server but moves no data. After this plan a connected profile sends its exercises, splits, finished workouts, weigh-ins, goals and settings, and takes in what changed on the server, so phone and server hold the same records. A profile with no server behaves exactly as today and makes no network request. The manual send of one workout is removed.

## Decisions

- **E1 Where the code lives.** A Flutter-free engine under `app/lib/sync/engine/`, the body formats under `app/lib/sync/bodies/`, the scheduler beside them. The engine reaches the profile store through one narrow interface, so a later background worker can call it. Screens stay in `lib/ui/`.
- **E2 One forward migration, ID 10.** It only adds: sync state per server and account (epoch, cursor, last success, last full check); per-record state (wire ID, local ID, the version the local copy is built on, what was last settled); frozen changes with their exact bytes and answers; server copies kept aside with the reason; revision history for the synced settings; a place for the finish-time evidence that today lives only in the change journal. No existing table changes shape and no row is rewritten. The old connection's tables stay.
- **E3 Local IDs never change.** Wire IDs are derived as the protocol defines and translated at the engine's edge. Exactly one local record speaks for a derived wire ID; extra live ones stay local and marked.
- **E4 Finding what changed.** The engine reads the append-only revision history from a stored position. Repositories and their write paths are not changed; they only nudge the scheduler.
- **E5 A change is frozen before it is sent.** Its bytes are stored, resent unchanged until answered, and an edit made meanwhile becomes the next change on top of the answer.
- **E6 Applying the server's record** writes a new local revision through the store's normal write path, recorded as coming from the server. The revision it replaces stays in history, which is what **Restore my version** writes back as a new change.
- **E7 One transaction per step.** The answers to a push, and each downloaded page with its kept-aside copies and cursor, commit together. Applying a page twice is harmless.
- **E8 Local work is never overwritten.** A record with a waiting or unanswered change, or open in an editor, is skipped by a download; the server's copy is kept aside. Editors of synced records hold a marker while open. A workout in progress is never touched.
- **E9 The server decides.** `merged` and `superseded` are adopted. `rejected` keeps the local record, marks it, and is not sent again until the record is edited. Nothing in the app depends on which policy a server uses.
- **E10 Missing on the server is never a delete.** Such a record is kept and marked; **Send everything again** sends it as new.
- **E11 A restored backup starts unconnected.** Restore drops sync state; the next connection is a first connection, which compares by ID and sends only what differs. Tokens were never in a backup.
- **E12 Startup rule changes.** A connected profile contacts its server at start and resume. A profile with no server still makes no request. `AGENTS.md` and the connection page are updated to say so.
- **E14 A collection that newly appears in the session is listed at once.** The feed never returns changes made while the collection was not readable, so the engine runs the full check for that collection in the same cycle. The protocol document gains this sentence in sections 10.1 and 15.
- **E15 Network code stays in named adapters.** Engine files that hold network or secret-store code are added by name to the approved list of `runtime_boundary_test.dart` (AC-20) and to its row in the acceptance page.
- **E13 Flag and retirement.** The engine runs behind `ALKION_SYNC` until the last task, which removes the flag, the manual send, its recovery review and its binding together. That task ships as a second pull request so the removal can be read on its own. The in-app sign-in screens and their adapters, which the sync connection uses (sync connection plan D5), move with the two borrowed files, and their `Animus*` names are kept for now.

## Acceptance

Tested against the in-process reference server, with both of its policies, on real SQLite stores in disposable directories.

**Local and offline**
- **E-A1** A profile with no server makes no network request on start, resume, edit or finish.
- **E-A2** With the server unreachable every local action completes as with no server, and its changes go out on the next successful cycle.
- **E-A3** A workout in progress, a timer, a device-only setting and a backup never appear in a request.

**Sending**
- **E-A4** Each trigger starts a cycle: workout finish, start, resume, an edit (a few seconds after the last), the connection returning, every five minutes while open, Sync now. Triggers during a cycle cause one more cycle, never a parallel one.
- **E-A5** With the server failing, retries slow down, never wait more than fifteen minutes, and return to normal after a success. An expired or revoked sign-in pauses sync with "Sign in again" and keeps every waiting change.
- **E-A6** A lost answer followed by a resend creates no duplicate. A lost answer followed by another edit sends the first change unchanged, then the edit on top of its answer; the server ends with the latest edit.
- **E-A7** A rejected change keeps the local record, shows its reason, offers **Use the server's version**, and is not resent until edited. Unrelated changes still go; its dependents wait, marked.
- **E-A8** A collection the session does not list stays local with no error. No request exceeds the session's limits.

**Downloading**
- **E-A9** A change made on the server to a record of any of the six collections shows in the app after the next cycle, without a restart.
- **E-A10** A delete on the server hides the record and leaves it restorable. A record absent from a full download is not deleted.
- **E-A11** A workout in progress is identical before and after any download. A downloaded delete of an exercise it uses applies when the draft ends, and the finished workout is still accepted.
- **E-A12** A download for a record open in an editor does not apply; saving succeeds and the server decides.
- **E-A13** A crash while applying a page leaves records, kept-aside copies and cursor consistent.
- **E-A14** A workout that arrives before its exercise applies once the exercise arrives; the cursor is not stuck.
- **E-A15** A malformed body, or one of an unknown version, is not applied and is marked; the rest of the page applies.
- **E-A16** An expired cursor leads to a full download with no local delete. A change the feed never delivered is found by the daily full check and fetched by ID.

**Conflicts**
- **E-A17** Different parts changed on each side: both changes are on both sides afterwards (merging policy).
- **E-A18** The same part changed on each side: the app shows the server's result, and **Restore my version** brings the local one back as a new change. Since 2026-12-23 this is **Use mine**, which brings back only the values that clashed ([plan](2026-12-23-use-my-values.md)).
- **E-A19** A set removed on one side and edited on the other ends removed. A delete against an edit ends deleted on both sides and restorable.
- **E-A20** The unchanged app converges against the "last arrival wins" policy.

**First connection and isolation**
- **E-A21** A first connection to an empty server sends everything, deleted records included as deletes. With data on both sides it ends with the union and no deletes; a record already there under the same ID is not stored twice. A `duplicate` answer hides the local copy in favour of the server's record and leaves it restorable.
- **E-A22** Signing in to another account or server asks once before merging. Declining leaves the app disconnected and sends nothing.
- **E-A23** An epoch change, also between two requests of one cycle, deletes nothing local; the next cycle merges, and a change left unanswered reaches the server afterwards once, as a new change.
- **E-A24** Two profiles on one account converge.
- **E-A25** A record once synced and now missing on the server is kept and marked; **Send everything again** restores it there.
- **E-A26** Disconnect keeps local data and sync state; signing in again to the same server and account resumes without sending everything again.

**Identity**
- **E-A27** The same catalog exercise chosen on two profiles is one record on the server and one exercise on each. A workout from either shows on the other with its exercise.
- **E-A28** The same muscle's goal, or the same day's weigh-in, made on two profiles is one record and stays editable on both.
- **E-A29** A workout that uses an exercise deleted before the first connection reaches the server.
- **E-A30** A workout with a set whose selection cannot be resolved reaches the server and is rebuilt on a second profile with that set's stored evidence.

**What the user sees**
- **E-A31** Profile shows the server, the account, the last successful sync and the number of changes waiting, and never says everything is synced. A record is marked only when its change was rejected, a copy is kept aside, it is missing on the server, or its change has waited more than a day. (Since 2026-12-22 Profile draws this on the Server group's label line, with changes waiting named only when there are any, and Send everything again is offered only on a record missing on the server: [Sign-in and Server look](2026-12-22-sign-in-and-server-look.md).)

**No drift**
- **E-A32** After the scenarios above, a full comparison of app and server records (IDs, versions, bodies) shows no difference for the usable collections, except records the app marks.

**Migration and retirement**
- **E-A33** A profile at schema 9 opens at 10 with every existing row unchanged, and a backup made before the migration restores.
- **E-A34** The manual send and its binding are gone. A profile that had a connection opens with its local data intact, keeps its old tables, and is offered to connect again.

## Tasks

| Task | Delivers | Own review |
| --- | --- | --- |
| C1 | Migration 10 (E2) with its store interface for the engine, restore handling (E11), and the migration tests (E-A33). | Yes |
| C2 | Engine core: change detection, building and freezing changes, answers, the feed with checking, skipping and dependencies, first connection, epoch, the full check, ID translation. Bodies are opaque here; tests use a stand-in format. | Yes |
| C3 | Scheduler: triggers, one cycle at a time, retry delay, token refresh, start, resume and connection hooks. The finish trigger is one call in the finish path. | No |
| C4 | Body formats for exercises, workouts and splits, with self-contained selections and unresolved sets. | No |
| C5 | Body formats for bodyweight, goals and settings. | No |
| C6 | Record marks, the "Updated from the server" note, Restore my version, Use the server's version, the Profile row's counts and Sync now, Send everything again, the other-account question, editor markers. Copy in the four languages. | No |
| Final 1 | One review of C1–C6, focused on data preservation. Full `make -C app test` once. First pull request. | |
| C7 | Retirement (E13): move the two files the connection borrows out of `lib/animus`, and with them the in-app sign-in screens and adapters it uses (D5; their `Animus*` names are kept for now), remove the manual send with its tests, fixtures and copy, remove the flag, update `AGENTS.md` and the connection pages (E12). Full `make -C app test` once. Second pull request. | Diff check |

Checks per task: `make -C app analyze` and the tests of the touched directories only.

Order: C1, then C2; C4 and C5 can run beside C3 once C2's interfaces exist; C6 after C3. The branch takes in the live workout usability work before C3 touches the finish path.

## Non-goals

Sync while the app is closed, real-time push, editing on a server's own screens, readings from scales or wearables, end-to-end encryption, any claim of backup or of complete sync.

## Status

| Task | State |
| --- | --- |
| C1 | Done 2026-12-21: migration 10, the engine's storage interface, backup and restore handling; reviewed, no blocking finding, test fixes applied |
| C2 | Done 2026-12-21: the engine core with its body-format and API interfaces, the HTTP adapter, the server-record write path and a small additive amendment of migration 10; stand-in tests against the reference server with both policies. Follow-ups the same day: the base of the next change (protocol 8.2), unknown members kept aside like an unknown version (protocol 7.8), a removed part stays removed in the reference server's merging policy (E-A19, both orders), and the unused origin writer removed from the storage interface. Review fixes: a first connection looks at every record and sends a server-written copy with its original edit time (two additive columns in migration 10), a live record the server holds deleted goes as `restore`, kept-aside copies go with the old epoch, and the limits, store failures and user operations named by the review. Second review fixes: the epoch is kept with each server-written revision (one more additive column), and the server's copy of the same server, account, record and epoch applies whatever the edit times say, while a first connection still never deletes a live record in any epoch (it is sent as `restore`); what another server wrote is sent when the phone returns to an account used before; a value a table constraint refuses costs its record, not the cycle; a change that already went out is not rejected locally; a collection dropped after a 413 is listed when it returns; each format says when two bodies are the same content, so a list without an `order` part (an exercise's contexts, a workout's selections) is compared by its entries and not by position. Stage final review fixes 2026-12-22: a record deleted on the phone that the server holds live, never met there, takes the server's copy and sends no delete; frozen changes are read by state; a malformed copy is not tried again at every launch; a change that went out stays sent after a 413; only a 400 rejects a change; one cycle reads a bounded number of feed and listing pages and the next reads on; a restore of an older backup keeps a server-brought finish time for review; Send everything again, Use the server's version and Restore my version are fenced against a running cycle, a stale copy and a record in use; a first-meeting match is recorded (`sync_records.matched_revisions`, one more additive column) so a later download shows no note. Re-check fixes 2026-12-22: the revisions the server holds are kept per record and forgotten with the epoch, and the note goes when a later server version arrives; a setting is noted like a record; a lone change refused without a rejection is held for the cycle instead of failing it; a record settled after a listing began is not marked missing; a full-check cycle tries malformed copies again |
| C3 | Done 2026-12-21: the scheduler (one cycle at a time, start, resume, finish, edit a few seconds after the last, every five minutes, Sync now, retry from 30 seconds doubling to fifteen minutes, pause), the engine's authorization over the connection with one refresh after a 401 or before expiry, the registry of records in use with the workout in progress, preferences reloaded after an applied setting, and the composition in `main.dart` behind the flag; `syncBodyFormats()` is empty until C4 and C5. Edits are found by watching the revision history, so no write path changed. No connectivity signal exists: resume and the retry timer cover the connection returning |
| C4, C5 | Done 2026-12-22, side by side. C4: `2fb88c84`…`dc27df39` and `7ab25996`. C5: `c3cc7978`, `68f5d39d` |
| C6 | Done 2026-12-21: Profile's sync rows (last success, changes waiting including edits not read yet, syncing, retry time, each pause with the action that resolves it, Sync now, Send everything again behind a confirmation), one shared record mark and sheet in History, the Library, Plan's days, weigh-ins and goals (rejected with the server's text and Use the server's version, kept aside with its reason, missing with Send everything again, waiting more than a day, Updated from the server with Restore my version after a `merged` or `superseded` answer), the other-account question asked once, editors holding their record while open, copy in the four languages; nothing shows without a running engine. Lists refresh through their existing watches. Reviewed with the stage (Final 1) |
| Final 1 | Two-part review at `7b6a9c11` FAILED (part 1: a first connection sent a delete over a live server record; part 2: the split weekday mapping, Restore my version of a setting, a downloaded unreadable set blocking start and finish), fixed. Re-check of `7b6a9c11..6c029a4e` FAILED on two knock-on effects (the note rule ignoring the epoch, a false PR after a skipped set), fixed. Re-check of `6c029a4e..81497dec` PASSED with two non-blocking findings (a server that refuses every push was hidden behind held changes; the engine stored a success time for a cycle that left pages unread), closed in `2214c17e`. Full suite: 6391 passed at `7b6a9c11`, 6428 at `6c029a4e`, 6440 at `81497dec`, 0 failed each time |
| C7 | Done 2026-12-22 locally on `feat/sync-retire-manual-send-20261222` (seven commits: move the sign-in stack, decouple its host, remove the manual send and old connection, remove the flag, remove the capture fixtures, docs, count; then the review round, which closed the leftover entry journal, the composite browser tests, dangling links and the sign-in title); full `make -C app test` once. Notes: the old tables and secrets stay unread ([disposition](../alkion/legacy-retirement.md#animus-connection-and-manual-send-retirement-2026-12-22)); E-A34 is `test/alkion/acceptance/old_connection_profile_test.dart`; the Android changes (INTERNET and cleartext in the main manifest, the offline body preview removing INTERNET): a debug APK was built at `76e57523` and its merged manifest checked; the Linux build was not run |
