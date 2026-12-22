# A centred first page and sign-in, and a one-row Server group

2026-12-22 · Standard lane · **Done** on the host (approved by the owner, 2026-12-22, from a mockup); the phone check is open. Branch `feat/sign-in-look-20261222` from main `fc855e4d`. `lib/` and `test/` paths are relative to `app/`.
Parent: [Sync connection](2026-12-21-sync-connection.md) (its screens) and [Sync engine](2026-12-21-sync-engine.md) (this plan replaces how E-A31 is drawn in Profile, not what it promises).

## Outcome and why

- **First page and sign-in.** The first page is the app's landing page, yet its logo is small in a corner, and the sign-in pages are top-aligned forms with no logo, in two different styles. After this plan they are one family: the arm, the title and the form in one centred block.
- **Profile, Server.** Five rows, two of which only show a value and one of which only starts a sync that already runs on its own. After this plan it is one row, with the sync state on the group's label line.

## Decisions

- **D1 First page.** Centred: the arm (about 216 dp), "Alkion", "by Animus", "Make every workout count.", then Start on this phone (filled), Sign in (outlined) and Restore a backup (text button). The explaining paragraph goes. The opening's arm and lettering hand off to the page's. An interrupted restore keeps its own text and actions, in the same centred layout.
- **D2 Sign-in pages.** Every page (server, method, HTTP warning, username and password, code, server steps, connected, sign in again, failure) uses one shared frame: Back at the top left, then the arm (about 112 dp), a centred title, at most one short line, the form and the main action. The server page's line becomes "Connect this phone to your server." No panel around the fields. Lists of choices stay left-aligned hairline rows.
- **D3 Show password** becomes an eye button inside the field, with the same spoken labels.
- **D4 Keyboard and small screens.** The block centres in the space left above the keyboard; with the keyboard open the arm shrinks to about 72 dp, and is left out when the form would not fit. The page scrolls when it still does not fit.
- **D5 Server group.** The label line shows at its right, before a refresh button: "Last synced 14:05"; "2 changes to send · 14:05" when changes wait; "Syncing…" while it runs; "Not synced yet" before the first time. The time is short: the clock time today, else the date. The rows Last synced, Waiting to send and Sync now go.
- **D6 Refresh** does what Sync now did and is disabled while a sync runs. Its icon turns in steps meanwhile, and stands still under reduced motion.
- **D7 The server row** keeps the name, account and state; a tap still opens Change server and Disconnect. Problems (a retry, a pause and the action that resolves it, a setting's note) still show under it, only when there is one.
- **D8 Send everything again leaves Profile.** It repairs a server that lost data, which nobody meets in normal use. It stays where that is seen: in the sheet of a record marked "Not on the server". The engine is unchanged.

## Non-goals

No change to sign-in steps, addresses, tokens, autofill, screenshot protection, the engine, the scheduler or what is sent. No account creation, no new server features.

## Acceptance

- **A1** With the keyboard closed, the logo, title and form are centred in both directions on the first page and every sign-in page, at 412 dp and on a wide screen.
- **A2** At 320 dp and text scale 2.0, in the four languages, nothing overflows or is cut. With the keyboard open the focused field and the main action are visible or can be scrolled to.
- **A3** The three choices of the first page, an interrupted restore, its Details and its errors behave as before.
- **A4** All sign-in behaviour tests pass: autofill keeps both fields, a wrong password or code, the countdown, Back, the HTTP warning, screenshot protection.
- **A5** Connected, Profile's Server group is its label line and one row. The line shows each state of D5, and no text says that everything is synced.
- **A6** The refresh button has a 48 dp target and a spoken name, starts one sync, and cannot start a second while one runs.
- **A7** A retry, every pause reason and its action, and setting notes show as before. Send everything again is only in the sheet of a record missing on the server, and still asks first.

## Tasks

| Task | Owns | Acceptance | Focused check |
| --- | --- | --- | --- |
| T1 First page and sign-in pages | `lib/ui/sync/sync_sign_in_screen.dart`, `animus_sign_in_screen.dart`, a new shared frame, `lib/ui/alkion_recovery/first_start_screen.dart`, `lib/widgets/alkion_brand.dart`, `alkion_entry_opening.dart`, eye icons, their strings and tests | A1 to A4 | `test/ui/sync_sign_in_*`, `sync_first_page_test`, `test/alkion/recovery/first_start_*`, `test/widgets/alkion_entry_visual_test` |
| T2 Server group | `lib/ui/sync/sync_activity_rows.dart`, `sync_profile_section.dart`, `lib/ui/profile_rows.dart`, their strings and tests | A5 to A7 | `test/ui/sync_activity_test`, `sync_profile_section_test`, `profile_*`, `test/layout` |
| T3 Docs | acceptance, the engine plan's E-A31 note, this plan | | none |

T1 and T2 run side by side on their own branches; T2 merges into this one (only the string files overlap). One review per task. The full suite runs once, before publishing. A phone build and publishing wait for the owner's word.

## Task state

| Task | State |
| --- | --- |
| T1 | Done `378b1a42`, icons `711232e4`. Review found split titles at large text, a check that missed them and a form that moved under the countdown; fixed in `454d7409` and `05304798`, re-check PASS. The countdown and progress sit under the block, outside the centring. |
| T2 | Done `8908c3bc`. Review PASS with three minor findings, fixed in `3c48495c`. |
| Added | `d48f0b57`: the dialog, Plan editor and Workload titles no longer split at large text; review PASS. |
| T3 | Done: [acceptance](../alkion/acceptance.md), the E-A31 note. |
