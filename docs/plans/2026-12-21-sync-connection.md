# Sync connection: any server, the server's own sign-in

2026-12-21 · Full lane (sign-in, secrets) · **Done** 2026-12-22 (PRs #69, #71). **Approved** (owner, 2026-12-21).
Parent: [development](../alkion/development.md). Contract: [Alkion sync protocol](../alkion/sync-protocol.md), sections 1 to 5 and 12.

## Outcome and why

Today the server address, the sign-in provider and the data scope are fixed when the app is built, and sign-in works only against one kind of server. After this plan a user types a server address, the app reads what that server says about itself, signs in the way it asks (nothing, in-app steps, or the browser), and shows the connection in Profile. No workout data moves yet; the sync engine is the next plan.

The app keeps working with no server exactly as before.

## Decisions

- **D1 New code under `app/lib/sync/`.** A Flutter-free core (`lib/sync/core/`) holds discovery, session, server identity, the HTTP transport and the secret store interface. Screens live in `lib/ui/`.
- **D2 Behind a build flag until the engine lands.** `--dart-define=ALKION_SYNC=1` turns the new connection on. With the flag off, which is the default, the app is unchanged: today's Animus connection and manual send stay as they are until the sync engine plan retires them. Tests run with the flag on. Superseded 2026-12-22 (sync engine plan E13, C7): the flag, the Animus connection and the manual send are removed and the connection is in every build; `ALKION_SYNC_DEFAULT_SERVER` (D8) stays.
- **D3 Server identity** is the normalized address together with the server ID from discovery. A different ID at a known address, or a known ID at another address, is a new server.
- **D4 Secrets** go to the operating system's secret store under a new namespace, keyed by server identity and account. Nothing is read from or written to the existing connection's keys. A password or token is sent only to the address it was obtained for; an OIDC refresh token only to the issuer that server named. No redirect to another origin is followed with credentials.
- **D5 Sign-in methods,** as the server lists them:
  - `none`: no credentials.
  - `steps`: a generic engine for the kinds `credentials`, `code`, `choose`, `browser` and the final `refused`. An unknown kind offers the browser when the server also lists `oidc`, and otherwise says the server needs a newer Alkion.
  - `oidc`: authorization code with PKCE against the issuer, client and scopes from discovery, through the existing `oidc` dependency. Today's in-app screens for one provider stay as a browser replacement, falling back to the browser.
- **D6 Tokens** stay in memory until sign-in succeeds, then go to the secret store. The core offers a refresh call for the engine to use; nothing refreshes on a timer in this plan.
- **D7 Plain HTTP** is allowed for a user-entered server, in release builds too, after a one-time warning that says anyone on the network can read and change the traffic. Flag-off builds keep today's network rules.
- **D8 First page** with the flag on: Start on this phone, Sign in, Restore a backup. Sign in shows the server's methods. Server address is under Advanced, pre-filled from `ALKION_SYNC_DEFAULT_SERVER`; when that is empty the field shows directly.
- **D9 Profile** shows one row: server name, account and state, with Disconnect and Change server. Disconnect keeps all local data.
- **D10 No network before an explicit action** in this plan. Contact at start and resume arrives with the engine.

## Acceptance

- **C1** With the flag off, no behavior, screen or network call differs from today.
- **C2** A valid address shows exactly the server's sign-in methods. A `none` server connects with no credentials and shows its account.
- **C3** An address with no valid discovery document shows a plain message, stores nothing and leaves the profile unchanged.
- **C4** `steps` works against a credentials-only server and a credentials-then-code server. A wrong answer can be retried. An unknown kind offers the browser when `oidc` is listed and a clear message otherwise. No token is stored before success.
- **C5** A password or token never reaches another origin, including through a redirect. A known server ID reported from a different address gets no stored token.
- **C6** A plain HTTP address connects after the warning; the warning shows once per server.
- **C7** `forbidden` and `account_unavailable` show their own messages, distinct from "Sign in again".
- **C8** Disconnect removes the tokens and keeps local data. Signing in again to the same server and account finds the same identity.
- **C9** A revoked or expired token makes the session call report "Sign in again" and keeps everything local.

## Tasks

| Task | Delivers | Own review |
| --- | --- | --- |
| B1 | The core: address normalizing, discovery and session clients with strict parsing, server identity, the transport with the same-origin rule, the secret store interface and its adapter, the flag. Tests with in-test loopback servers. | Yes |
| B2 | Sign-in: `none`, the `steps` engine, `oidc` from discovery values with the existing in-app screens kept, the refresh call. Tests against the [reference server](2026-12-21-sync-reference-server.md) once it is merged. | Yes |
| B3 | First page, the Profile row, the HTTP warning, the step screens, copy in the four languages. | No |
| B4 | Release builds with the flag on allow user-entered HTTP servers (Gradle and network config). | No |
| Final | One review of the whole diff. | |

Checks per task: `make -C app analyze` and the tests of the touched directories only. The full `make -C app test` runs once, before the pull request.

## Non-goals

Sending or downloading records, background work, the removal of today's connection and manual send, account creation, a default hosted server.

## Status

| Task | State |
| --- | --- |
| B1 | Done 2026-12-21 (`b405de5c`, review fixes `8c2d1b62`). Review: passed, no blocking finding; six smaller findings applied (unknown collections skipped, no plain-HTTP issuer for an HTTPS server, direct connections, retry wait capped at 15 minutes, two tests, one comment). `make -C app analyze` → no issues; `make -C app test TEST=test/sync` → 38 passed, at `8c2d1b62`. The reference server branch is merged in (`d177e5ff`). Note for the engine plan: the core borrows `animus/strict_json.dart` and the adapter `animus/adapters/linux_secret_service_guard.dart`; both move before `lib/animus` is removed. |
| B2 | Done 2026-12-21 (`a249cdd2`). Review: passed with findings, one blocking; all applied in `efb65f83` (a late refresh answer is dropped and its transport closed on Disconnect, Cancel or Change server; actions asked for during a commit run after it; `checkSession` only from a settled state; a refreshed token the store refuses is kept for the run). After the fixes: `make -C app analyze` → no issues; `make -C app test TEST="test/sync test/sync_wire test/ui/sync_first_page_test.dart test/ui/sync_sign_in_screen_test.dart test/ui/sync_profile_section_test.dart"` → 158 passed. `none`, the `steps` engine (`lib/sync/core/sign_in_steps.dart`, Flutter-free, `SignInPresenter`), `oidc` through the unchanged in-app screens with the system browser as fallback (`lib/sync/oidc_sign_in.dart`), tokens and the refresh call (`lib/sync/core/tokens.dart`), the record in local state `alkion.sync.connection/1` and `SyncConnectionController` (`lib/sync/connection.dart`). Note for B4: the Android `INTERNET` permission is merged only in Animus-enabled builds (`src/animusConnection/AndroidManifest.xml`); the `oauth2redirect` scheme comes from `oidc_android` in every flavor. |
| B3 | Implemented 2026-12-21 (`bf35e08c`), no own review. With the flag on: the first page (Start on this phone, Sign in, Restore a backup; Sign in connects first with the record held in memory, then starts the profile and attaches it), the Sign in screen (`lib/ui/sync/`), the plain-HTTP warning, the step screens, one message per error, the Profile row with Disconnect and Change server, the controller created and restored (local only) when the profile opens. With the flag off nothing changes. Copy in four languages. `make -C app analyze` → no issues; `make -C app format` → 0 changed; `make -C app test TEST="test/ui/sync_first_page_test.dart test/ui/sync_sign_in_screen_test.dart test/ui/sync_profile_section_test.dart test/sync test/l10n test/alkion/recovery/first_start_screen_test.dart test/alkion/recovery/first_start_restore_test.dart test/widgets/alkion_entry_visual_test.dart` plus the Profile screen tests (`test/ui/profile_*`, `test/layout/profile_layout_test.dart`, `test/animus/profile_test.dart`, `test/alkion/workflows/account_free_screens_test.dart`, `test/main_routing_test.dart`) → 250 passed, at `bf35e08c`. If the app dies between the sign-in and the start of the profile, the tokens for that server and account stay in the OS secret store with no profile; the next sign-in to that server and account overwrites them. No workout data is involved. |
| B4 | Implemented 2026-12-21 (`aec6b8bd`), no own review. `ALKION_SYNC=1` is read by Gradle from the environment like `ALKION_ANIMUS_NATIVE`; it merges the `src/syncConnection` overlay (INTERNET, `usesCleartextTraffic`, a base-config cleartext network security config) into both flavors and every build type, and enables the OIDC redirect activity. `make -C app` routes `build-apk`, `build-apk-local-test-release` and `build-apk-local-test-profile` pass the matching dart-defines (`ALKION_SYNC_DEFAULT_SERVER` optional). Fail closed: the flag together with any Animus connection option is refused by the Makefile and Gradle. Flag off changes nothing in the manifest, permissions, network config or guards. Linux needs nothing. `make -C app analyze` → no issues; `make -C app test TEST=test/build_config` → 14 passed; `ANDROID_USER_HOME=<fresh tmp> ALKION_SYNC=1 ALKION_SYNC_DEFAULT_SERVER=http://192.0.2.10:8080 make -C app build-apk` → built; merged devDebug manifest has the sync network config and cleartext true. Release mode is checked statically only. |
| Final | Done 2026-12-21. Review of the whole stage: passed, no blocking finding; ten smaller findings applied in `736a871a` (a Disconnect asked for during a commit is never replaced; tests for a refused token write and a Disconnect during a refresh write) and `0b44a164` (a failed Disconnect says so; no tokens left behind when the profile does not start; Sign in again keeps the connection's address; step screens use the secure window and autofill groups; Back does not wait; the build guard reads its values safely; boundary tests widened). Full suite once: `make -C app test TEST=--concurrency=2` → 5991 passed, 6 skipped, 1 failed at `2ef55307`: AC-20 `runtime_boundary_test.dart`, which lists the files allowed to hold network and secret-store code. Fixed in `0b44a164` by moving the browser launch into an adapter and approving the sync adapters by name. After the fixes: `make -C app analyze` → no issues; `make -C app test TEST="test/alkion/acceptance test/sync test/sync_wire test/ui/sync_first_page_test.dart test/ui/sync_sign_in_screen_test.dart test/ui/sync_profile_section_test.dart test/build_config test/alkion/recovery/first_start_screen_test.dart test/main_routing_test.dart test/l10n test/animus/profile_test.dart"` → 243 passed, at `380e0767`. Not covered by a test: Back during a commit, and the cleanup when the connection record cannot be saved at profile start. Not published. |
