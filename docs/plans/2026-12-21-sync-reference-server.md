# Sync reference server and wire suite

2026-12-21 · Standard lane · **Approved** (owner, 2026-12-21, as stage A of the sync protocol program: "it should be very effortless to build and we should not waste time on that").
Parent: [development](../alkion/development.md). Contract: [Alkion sync protocol](../alkion/sync-protocol.md).

## Outcome and why

The [sync protocol](../alkion/sync-protocol.md) says any server can serve Alkion. This plan adds the smallest server that does, and a suite that drives a server at the wire. The app's own sync tests run against this server, and a server author can run the suite against theirs.

It is a test and example tool. It is not a product: no TLS, no accounts to manage, no durability promise.

## Decisions

- **D1 One Dart program, `dart:io` only.** No new dependency. It lives under `app/tool/sync_reference/` and can also be started in-process by tests.
- **D2 Storage** is memory, with an optional JSON file given by a flag.
- **D3 Sign-in:** `none`, or one `credentials` step with a user and password given by flags. Tokens are random and opaque. No `oidc`.
- **D4 Two policies**, chosen by a flag: "last arrival wins", and a simple merge (different parts merge when the change names a version the server still holds; otherwise the later edit time wins; a delete beats an edit; `restore` revives).
- **D5 Epoch** is a flag value. A test hook resets the data and changes the epoch.
- **D6 The suite** is ordinary Dart tests under `app/test/sync_wire/`. It talks plain HTTP to the address in `ALKION_SYNC_WIRE_URL`; with none set it starts the reference server on a loopback port.
- **D7 No server internals are tested.** The suite checks only what the protocol document's "must" table says.

## Acceptance

- **R1** Discovery and session answer as the protocol document describes, for `none` and for the password step. A wrong password is refused and gives no token.
- **R2** Push: a change is stored; the same change ID with the same bytes returns the first answer and stores nothing twice; the same ID with other bytes is rejected as reused; a batch over the limit is refused.
- **R3** Deleted records: a delete for an ID the server never held is kept as a deleted record; a `put` never revives a deleted record and `restore` does; deleted records appear in the feed, the listing and fetch.
- **R4** Feed, listing and fetch: paging with an opaque cursor, nothing skipped between pages, an expired or foreign cursor answers the expired-cursor error, fetch names the IDs it does not hold.
- **R5** Epoch: a data call with a wrong or missing epoch header answers the epoch error with the current epoch and changes nothing; after a reset the old cursor is refused.
- **R6** Policies: under "last arrival" the last put wins; under "merge" two changes to different parts are both kept, the later edit wins for the same part, and a delete beats an edit. Two clients on one account read the same records.
- **R7** Everything above passes with `make -C app test TEST=test/sync_wire`, and `make -C app analyze` is clean.

## Non-goals

TLS, OIDC, more than one account, rate limits, a database, packaging, any change to the app's `lib/`.

## Task

**A1.** Owned files: `app/tool/sync_reference/**`, `app/test/sync_wire/**`, one Makefile target to run the server, `docs/alkion/sync-reference-server.md` (how to run it, what it is not), one link from the protocol document.
Checks: `make -C app analyze`; `make -C app test TEST=test/sync_wire`.

## Status

| Task | State |
| --- | --- |
| A1 | Done 2026-12-21 (`d3254057`, review fixes `9b49efae`). Review: passed with findings, all four applied (merge keeps each set's selection; replay test sends canonical bytes; a malformed change is rejected on its own; lenient answers for an external server). `make -C app analyze` → no issues; `make -C app test TEST=test/sync_wire` → 30 passed, at `9b49efae`. Deviation from D1: `crypto`, already an app dependency, checks PKCE. |
