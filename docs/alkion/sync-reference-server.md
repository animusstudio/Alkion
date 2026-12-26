# Alkion sync reference server

Parent: [development](development.md). Contract: [sync protocol](sync-protocol.md).

The smallest server that speaks the [Alkion sync protocol](sync-protocol.md),
and a suite that checks any server at the wire. It is a test and example tool:
it lets the app's sync tests run without a real backend, and it shows a server
author what a minimal server does.

## Run it

```sh
make -C app sync-reference-server
make -C app sync-reference-server SYNC_REFERENCE_ARGS="--port 8080 --policy merge --sign-in credentials --user sam --password secret"
```

| Flag | Meaning | Default |
| --- | --- | --- |
| `--host`, `--port` | Where it listens. Use `--host 0.0.0.0` to reach it from a phone. | `127.0.0.1`, `8080` |
| `--policy` | `last-arrival`: the last change stored wins. `merge`: changes to different parts are both kept; for the same part the later edit time wins; a part one side removed stays removed, whatever the other side did to it and in either order; a delete beats an edit. | `last-arrival` |
| `--sign-in` | `none`, or `credentials`: one in-app sign-in step with `--user` and `--password`. | `none` |
| `--epoch` | The epoch to start with. | random |
| `--data FILE` | Keep the data and the epoch in one JSON file. | memory only |

In both policies a `put` never revives a deleted record (the server answers
`superseded`); `restore` does. A `delete` is stored with the sent body, also for
an ID the server never held. Everything is in memory unless `--data` is given,
and a restart without a file picks a new epoch, as the protocol requires.

The server is `app/tool/sync_reference/`; it uses `dart:io` and the `crypto`
package the app already has.

`app/tool/oidc_code_stand_in.dart --data FILE` serves the same file behind an
`oidc_code` sign-in with a page to tap. It is only for the iOS simulator check:
it accepts one return address and asks nobody who they are.

In-process tests have two hooks on `ReferenceServer`, neither reachable over
HTTP: `reset({epoch})` forgets all data and changes the epoch, and
`forget(collection, id)` loses one record without changing the epoch, as a
server restored from an older copy would. After `forget` the record is in no
listing, fetch or feed, and a later change for its ID is stored as a new
record.

## Check a server at the wire

The suite is ordinary Dart tests in `app/test/sync_wire/`. They speak plain HTTP.

```sh
make -C app test TEST=test/sync_wire
ALKION_SYNC_WIRE_URL=http://192.0.2.10:8080 make -C app test TEST=test/sync_wire
```

Without `ALKION_SYNC_WIRE_URL` the suite starts the reference server on a
loopback port. With it, the suite drives that address. If the server asks for
the `credentials` step, set `ALKION_SYNC_WIRE_USER` and
`ALKION_SYNC_WIRE_PASSWORD`. If its only sign-in method is `oidc`, set
`ALKION_SYNC_WIRE_TOKEN` to an access token you obtained yourself; the suite
sends it as the bearer token and never prints it. Tests that need the reset
hook, a policy or the reference server's own sign-in are skipped for an
external server, with the reason shown. The suite pushes every record under the
ID section 6.7 of the protocol prescribes for its collection (a goal under an
ID derived from a muscle name that is new in each run, a workout under a random
UUID) and does not clean up, so point it at a disposable server.

## What it is not

- No TLS, no accounts to manage (one fixed account `default`), no `oidc`, no
  refresh tokens, no rate limits, no database, no durability promise.
- It does not check bodies against their schemas; it stores them as sent.
- Its merge is deliberately plain: parts are the ones in section 6.2 of the
  protocol, and `fields` is one part.
- It is not a conformance certificate: the suite checks what the protocol's
  "what a server must do" table says, not every sentence.
