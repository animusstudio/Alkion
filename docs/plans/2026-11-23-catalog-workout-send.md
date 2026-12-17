# Send catalog workouts to Animus

2026-11-23 · Full lane · **Done** 2026-12-17 (PR #64). Approved by the owner on 2026-11-23 ("I confirm every decision"), with every recommended default. Implemented on `feat/catalog-workout-send-20261216` (T1 to T5); final review PASS with minors, the minors closed; the owner approved the range on 2026-12-17. Follow-ups: [catalog send follow-ups](2026-12-17-catalog-send-follow-ups.md).
Parent: [app cleanup roadmap](2026-11-23-app-cleanup-roadmap.md) (wave 3). Baseline: `104232d` when written; `7b628076` since the [amendments of 2026-12-16](#amendments-2026-12-16), which win over the text they correct. `lib/`, `test/` and `tool/` paths are relative to `app/`.
Private spec: "Catalog workout send" (Animus coordination repository, same date); this plan implements its client side.

## Outcome and why

Alkion keeps History workouts that use catalog exercises local, because the only send format (`alkion-native-workout-send/1`, see [the upload contract](../alkion/animus-workout-upload.md)) covers only native weight and reps. The owner starts a fresh profile and every workout is catalog-based, so the native send goes away with the legacy model. This plan sends one selected catalog workout under a new contract, `alkion-catalog-workout-send/1`, and makes the Animus screens simple: one status row in Profile, a few plain errors, and everything technical behind a collapsed Details.

## Sequencing

1. Waits for the [legacy store removal](2026-11-23-legacy-store-removal.md) (wave 2) to merge, and for the current Animus LAN follow-ups (including the sign-in timeout fix in `animus/` connection code and the auth flow redesign) to be delivered. This plan does not plan edits to sign-in, authorization, entry or the connection state machine.
   Between that merge and this plan (wave 3) the History send panel shows the existing unsupported state for every workout, because native-only send has no catalog-free workout left to send.
2. Starts client work only after the server's fixture capture task (its T4, the synthetic fixtures bundle) is accepted; the server plan states the same rule.
3. Rebases onto `main` by merge. Shared ARB files: only `animus*` keys.

## Decisions

- **One contract.** Remove `alkion-native-workout-send/1` and its capability preflight. The new preflight is the server capability for catalog sets; absent means the workout stays local with one plain reason.
- **Every exercise is a definition.** The server needs a definition record per block exercise. A catalog exercise is sent as a v2 definition holding stable identity only (exercise id, namespace, variant, profile; no family, corrected 2026-12-16); revision pins (digest, binding and variant revisions, muscle pin) travel only in the workout's selections; a custom exercise as a v2 definition with its measurement profile, `displayLabel` and `personalGroups` and no pins. Definitions go first, are pinned by acknowledged revision in the workout, as today.
- **Lossless, thin sets.** The workout carries each distinct selection once (the exact `alkion-catalog-selection` object, strict keys, v1 or v2 shape from `app/lib/domain/catalog_execution.dart`), and each set references it with set number, warm-up flag, RIR and typed metrics `{state, raw, unit}`. No unit conversion or rounding, no invented time.
  *Note (2026-12-05): "v1 or v2 shape" here means the selection object. Stored set evidence also gains its own `alkion-catalog-set/2` ([storage footprint](2026-12-05-storage-footprint.md) D2). T2 reads either set-evidence version through that plan's resolver.*
- **Normalize first.** The client applies the server finish rules before encoding (done sets only, warm-ups first, sequential numbers, RIR null on warm-ups) and compares the normalized form on read-back, using canonical JSON (`catalogCanonicalJson`), not byte order.
- **Digests.** `bundleDigest` is the SHA-256 of the bundle's `catalog.json`, as the app stores it in every selection (corrected 2026-12-16; the earlier text named the staged-projection digest); the client sends it as stored and never recomputes it from other files.
- **Persisted contract names.** Rename every persisted use of the native contract: binding `translation` (`workout_upload_repository.dart:32-33`, hashed into the binding id), the frozen selection format (`alkion-native-workout-selection/1`, new `alkion-catalog-workout-selection/1`) and `operation_attempts.translation_version` (`workout_upload_repository.dart:472,484`). A round-trip test covers a binding with the new translation; recovery behavior is unchanged.
- **Rejections.** The server adds a stable `reason`. On a server without v2 the client keeps its intent and operation ID, says Animus needs an update, and retries the same bytes after the upgrade. `unknown_catalog_revision` shows the same needs-update message and keeps the intent; measurement mismatch shows the generic "Couldn't send" with the reason under Details.
- **Same safety model.** Intent committed before discovery, original operation ID and bytes on retry, read-back verification, recovery stop on changed generation, reviewed retry. None of that changes; only the request body and read-back comparison do.
- **Simple front, details behind.** Profile shows one row ("Connected as X" or "Connect") with Disconnect and a Details toggle. History shows Send, Sent, Try again. Failures collapse to five plain messages: offline, sign in again, wrong account, Animus needs an update, "Couldn't send. Try again." Account/space, capability, recovery generation, verify, read-back, inventory and reviewed retry live under Details. Recovery review appears only after a failed or uncertain send, under Details.
- **Wording ownership.** Public English and Italian wording for these panels is set by this plan; Italian is owner-reviewed. German and Spanish follow meaning. No hosts, accounts or private paths appear in text or docs.

## Non-goals

Manual send of one selected workout only: no automatic, bulk or background send, no replica download, no routine send, no change to sign-in or auth flow, no new recovery behavior, no server deployment, no dependency on the catalog becoming public.

## Acceptance

- **C1** A finished catalog workout with reps/load, duration and custom exercises sends after one confirmation, and read-back matches what was sent (decimal text, RIR null versus 0, units, warm-up, order, pins).
- **C2** Server without the catalog capability or v2 versions, unknown catalog revision, measurement mismatch or oversize: nothing is sent or the server rejects it; the workout stays local with a plain message; no partial write is left unrecorded; after a server upgrade the same bytes retry.
- **C3** Retry and replay use the original operation ID and bytes; a replayed result does not create another workout; a failed read-back keeps "Sent" and offers a retry of the check.
- **C4** Wrong account/space or revoked grant shows the wrong-account message and sends nothing more.
- **C5** No native-only send code, tests or fixtures remain; no catalog-free workout can be sent.
- **C6** Profile shows one status row; Details holds technical state; recovery review is reachable only under Details after a failed send; recovery behavior is unchanged (existing recovery tests pass).
- **C7** EN, IT, DE and ES texts exist, no raw error text or identifiers shown on the front.
- **C8** Fixtures are synthetic, captured from a disposable API with a synthetic manifest built from the synthetic test catalog (`app/test/catalog/catalog_fixture.dart`); a scan finds no owner data, hosts, private paths, real catalog digests, variant IDs or labels.
- **C10** One workout with two setups of one exercise on different digests, after a binding upgrade, sends and reads back.
- **C9** Cases include a warm-up with RIR, a warm-up after working sets, a custom exercise, a v1 or deleted definition refusal and a binding round-trip with the new translation.

## Tasks

| Task | Work class | Owns | Acceptance |
| --- | --- | --- | --- |
| T1 Fixtures | standard | `test/fixtures/animus_catalog_workout_upload/` (bundle and manifest from the server plan), python integrity check next to the old one | C8, inputs for C1 to C4 |
| T2 Translation and sender | full (sync/replay) | `lib/animus/workout_translation.dart`, `workout_upload_repository.dart`, `workout_send.dart`, `workout_send_models.dart`, tests | C1 to C4 |
| T3 Remove native send | standard | the `alkion-native-workout-send/1` contract constants, native fixtures (`animus_v5_native_finish`, `animus_workout_upload`), native-only branches and tests, unsupported reasons that no longer apply. Before deleting any native finish fixture, check whether the recovery tests (`test/animus/paired_recovery_integration_test.dart`, `recovery_review_test.dart`, `remote_recovery_repository_test.dart`) use it or build `alkion-native-finish-time/1` data themselves; keep what they use | C5 |
| T4 Panels | standard | `lib/ui/animus_connection_panel.dart`, `animus_workout_send.dart`, `animus_recovery_review.dart`, `animus*` ARB keys | C6, C7 |
| T5 Docs and acceptance | docs | `docs/alkion/animus-workout-upload.md` (rewrite for the new contract, drop the catalog boundary), `animus-connection.md` wording, `acceptance.md` entry, plans guide | all |

### T2 notes
- Preflight reads `GET /v1/system/info` and requires the catalog capability and the v2 per-kind versions; no definition or workout POST before it passes.
- The translation is a pure function from stored set evidence; it refuses (stays local) a workout with a set missing required metrics or time evidence, as today.
- Reuse existing `AnimusCommandBytes` budgets (1 MiB wire, canonical budgets per kind).
- Read-back compares each set's evidence and measurement text, not only counts.

### T4 notes
- Remove the Verify, Check saved and Change account buttons from the front; a single Reconnect appears only when needed. Keep every verification step in code; surface it under Details.
- The error mapping lives in one function; unknown errors fall to the generic message and keep the technical text under Details.

## Checks

- Focused: `cd app && flutter test test/animus test/animus_workout_send_ui` (and the new fixture tests); `python3 -m unittest discover -s tests -p 'test_animus_catalog_workout_upload_fixtures.py'`.
- `make -C app analyze`, then the full suite `make -C app test`, run serially. Existing recovery tests must stay green.
- Record `command → result` at a commit SHA once run.

## Owner decisions (approved 2026-11-23, defaults)

Remove Verify, Check saved and Change account from the front; recovery review under Details only after a failed send; a short "what was sent" line in the confirm dialog; live phone check is a separate owner GO after both repositories merge.

## Amendments 2026-12-16

The server side is merged and its fixtures are accepted; the public catalog bundle, the store removal and the sign-in work are in `main`. The design was re-checked against `main` at `7b628076` (Opus `high`): PASS with amendments. The design holds; the notes below win over the task bodies and the task table above. Branch `feat/catalog-workout-send-20261216`, baseline `7b628076`.

**From the server-side design re-check of 2026-12-05:**

1. T4 keeps the shipped connection flow. Connect revokes the saved connection and `restore()` runs only on demand, so the front shows Reconnect (which calls `restore()`) in the disconnected state, and Connect only for a first or new account. History's sign-in-again message points to Reconnect. The confirmation step keeps account and space visible, `AnimusSignInHost` stays mounted, the status row keeps the sign-in states, and the `animusSignIn*` keys stay unchanged. There is no automatic restore.
2. T2 ports the 13 tests skipped by `_nativeReopenSkip` in `test/animus/workout_send_test.dart` (restart and replay, backup restore, the durable recovery foreground group) to catalog workouts and removes the skip. C6 adds: no skipped send tests remain.
3. New task T2b (full, data preservation), deferred here by the store removal plan: the data layer refuses writes whose resulting row has no catalog bytes.
4. T3 inventory: add `animus_workout_send_ui` (ported to v2, because the recovery review tests use it), the native case in `http_test.dart`, `workout_translation_test.dart` and `tests/test_animus_workout_upload_fixtures.py`. Remove the native definition-chain replay and the catalog refusal in `workout_upload_repository.dart`. Keep, and exempt from the C5 search: `alkion-native-finish-time/1`, `alkion-native-workout-binding/1`, the attachment format and `tool/animus_native_checkpoint.dart`.

**From the re-check of 2026-12-16:**

5. **Which workouts can be sent.** A catalog finish is stored as `catalogWorkoutFinish` and marked unsupported for send today (`lib/data/session_writer.dart`); the selector accepts only the native finish. T2 accepts the catalog finish. A workout edited in History or resumed after finishing still stays local with the existing unsupported state, as under the native rule: the server has only a fresh finish.
6. **Remote ids.** The server requires a catalog definition's target to equal the local exercise id, and each selection's exercise id to equal its block's exercise. The random remote id allocation goes; the attachment map is written as identity so the recovery inventory keeps working.
7. **Record shapes.** v2 responses carry position 0, `definition_v2` or `workout_v2`, `definition_bases` and no field attribution. The sender, the read-back and the whole recovery path (inventory, staged reads, review, probe, record members) read only v1 shapes today, and no task owned them. New task T2c owns them; without it "recovery unchanged" (C6) does not hold.
8. **Discovery and reasons.** The preflight checks that the per-kind `semantic_versions` include v2 and that the catalog capability is present. `catalog_pin_mismatch` and `unknown_catalog_revision` show "Animus needs an update" and keep the intent; `definition_not_v2` and `measurement_mismatch` show the generic "Couldn't send" with the reason under Details.
9. **Sets.** Stored set evidence is `alkion-catalog-set/2` (a selection digest plus metrics) or the older `/1` with the selection embedded; T2a reads both through `CatalogSetResolver`. A set whose metric state is neither valid, missing nor empty is refused locally. A custom exercise is sent as a v2 custom definition (`displayLabel`, `personalGroups`, `profile`) and its sets use a version 1 selection with every pin null.
10. **Persisted names.** Only the selection `format` value and the translation constant are renamed. The local-state keys, the binding, attachment and outcome formats keep their names: recovery and one historical migration read them.
11. **Fixtures.** The server bundle has 84 cases (141 files, about 1.8 MB) and covers C1, C2, C9 and C10. T1 copies it with public provenance only: no server test names, environment keys or commits that are not on a public branch; the app commit becomes `7b628076` and the hashes are recomputed. Cases the bundle does not hold are constructed in tests and say so: a revoked grant (C4), a profile mismatch, and actions under enforced recovery (C3, C6). Cases that were never prepared have no canonical hash; the checker allows that.
12. **T4** uses `Fold` for Details and `showWConfirm` for the confirmation. **T5** also updates the native-send wording in `AGENTS.md`, `app/AGENTS.md`, `app/README.md` and `docs/alkion/development.md`.

13. **Finish time** (from the T2a review). The finish sends the stored elapsed seconds and no start: the app keeps a finish instant and an elapsed timer, not a start, and a computed start would be an invented time. The captured requests carry a start and zero elapsed seconds, and the server records the same workout for both forms. A translated finish therefore differs from a captured request in those two fields; the tests compare the structure with them replaced, and the encoder alone reproduces every captured request's bytes and canonical hash.

14. **Writer refusals from schema 5** (T2b, coordinator decision of 2026-12-17). The refusal applies where the open-time legacy gate judges the catalog bytes columns: on a store at schema 5 or later (`catalogExecutionVersion`). Below 5 those columns do not exist, and every production open migrates to the latest schema before any write. The check sits in `putDomain`, the one write path of exercise, plan slot and set rows, inside the write transaction, so a refused write rolls back the whole action and its outbox entry. The test-only schema-4 fixture store (`FixtureDatabase.open`, `ScreenHarness.open`) stays exempt. Tests on the current schema that created rows without catalog bytes now write catalog or custom rows, or plant stored rows with raw revisions where those rows are their subject. Follow-ups outside this plan, in order:
    1. Move the tests on the schema-4 fixture store to the current schema.
    2. Then remove the native branches of the live workout controller (`addBlock` without a selection, `buildFromTemplate` for a slot without a selection, `prepareFinish` building sets without evidence in `app/lib/session/active_session_controller.dart`). No screen reaches them on a clean profile, but a block built that way would be stored in the draft, make the next open refuse the profile, and its finish would be refused and stay pending.
    3. Delete the unused raw SQL builders that write these tables without catalog bytes (`insertSetOp`, `updateSetOp`, `deleteSetOp` in `app/lib/data/session_repository.dart`; `slotUpsertOp`, `reconcileDay` in `app/lib/data/day_template_repository.dart`), after confirming nothing in `lib/` or `tool/` calls them.
    4. Restore applies no row-level check for rows without catalog bytes before staging a backup; such a backup restores and is then refused at the next open (existing behaviour, unchanged here).

**Tasks, in order** (one implementer and one review each; a final review covers the whole range):

| Task | Work class | Owns | Acceptance | Focused check |
| --- | --- | --- | --- | --- |
| T1 Fixtures | standard | `test/fixtures/animus_catalog_workout_upload/`, `tests/test_animus_catalog_workout_upload_fixtures.py` | C8 | `python3 -m unittest discover -s tests -p 'test_animus_catalog_workout_upload_fixtures.py'` |
| T2a Translation and v2 encoder | full | `lib/animus/workout_translation.dart`, its test | C1, C9 (bytes match the fixtures' canonical hashes) | `make -C app test TEST='test/animus/workout_translation_test.dart'` |
| T2 Sender | full (sync/replay) | `lib/animus/workout_upload_repository.dart`, `workout_send.dart`, `workout_send_models.dart`, `test/animus/workout_send_test.dart`, the native case in `http_test.dart` | C1 to C4, C10 | `make -C app test TEST='test/animus/workout_send_test.dart test/animus/http_test.dart'` |
| T2c Recovery over v2 | full (recovery) | `lib/animus/remote_recovery_repository.dart`, `recovery_review.dart`, `probe.dart`, `contracts.dart`, the `animus_workout_send_ui` fixture, the three recovery tests | C3, C6 | `make -C app test TEST='test/animus/recovery_review_test.dart test/animus/remote_recovery_repository_test.dart test/animus/paired_recovery_integration_test.dart'` |
| T3 Remove native send | standard | as above and amendment 4 | C5 | `make -C app test TEST=test/animus` |
| T2b Writer refusals | full (data preservation) | `lib/data/exercise_repository.dart`, `day_template_repository.dart`, `session_writer.dart`, `session_repository.dart`, their tests | a write without catalog bytes is refused; a fresh profile never becomes a preserved legacy profile through normal use | `make -C app test TEST='test/data test/alkion test/session'` |
| T4 Panels | standard | the three panels, `animus*` ARB keys | C6, C7 | `make -C app test TEST='test/ui/animus_workout_send_test.dart test/animus/profile_test.dart test/ui/profile_lines_test.dart test/layout'` |
| T5 Docs and acceptance | docs | as above and amendment 12 | all | `make -C app analyze` |

T2b comes after T3 because recovery and entry tests still create native exercises until then. T4 can follow T2.

## Task state

| Task | State | Commits | Review |
| --- | --- | --- | --- |
| T1 Fixtures | Done | `f2524d94` | PASS with minors (Sonnet); the checker's path patterns made generic in `1e18ea30` |
| T2a Translation and v2 encoder | Done | `414808fd`, `299c33b4` | FINDINGS (Sonnet): the finish time form and two encoding details, fixed in `fcb73914` and `01e45215`; re-checked with the T2 review |
| T2 Sender | Done | `fcb73914`, `01e45215` (T2a review fixes), `deeaaef7` | FINDINGS (Sonnet): untested read-back and replay guards, four sender fixes; fixed in `37a08aed`, `e0e75524`, `d010f025`; re-check PASS with minors (Sonnet), three tests added in `58b590af` |
| T2c Recovery over v2 | Done | `07de4f51`, `b6ce9761`, `253fd7fb` | FINDINGS (Sonnet): untested native-retry guard and v2 acceptance rules, one inventory fix; fixed in `e9e36429`, `0fd85905` |
| T3 Remove native send | Done | `c4a05dc9`, `6e1f0237` | PASS with minors (Sonnet) |
| T2b Writer refusals | Done | `2b965704` (test ports), `bb4fa256`, `7ae171f6` | PASS with minors (Sonnet) |
| T4 Panels | Done | `37501607`, `e53ad6f6` | FINDINGS (Sonnet), fixed in `8073fadb`, `27de03c0`, `39cf00c0`, `bd7926c3`, `4621387e` |
| T5 Docs and acceptance | Done | `a787ef13`, `4fae548e` | covered by the final review |

Polish step (from the T2c, T3 and T2b reviews): a recovery record whose ref id is not a string, and a staged workout read that is not a JSON object, are refused as `remote_inventory_invalid` (`15ac23e4`); a reviewed retry never offers an attempt whose translation is not the catalog send's (`2cd05a0b`); `send` refuses before any request when the finish or a definition operation holds an attempt of another translation, as it refuses a native selection (`d6b66c9b`); with no path left to it, the v1 record check and the test `3eb66f51` added for it are deleted (`74b81587`); a zero offset of either sign is pinned as `Z` in a v2 instant (`8462d504`); a set write that keeps its stored evidence also runs the catalog bytes check (`5877d9e0`). Checks at `5877d9e0`: `make -C app test TEST=test/animus` → +626 ~3; `make -C app test TEST='test/data test/alkion test/session'` → +2234; `make -C app analyze` → no issues; `make -C app format` → 0 changed; `make -C app test TEST=--concurrency=2` → +5819 ~6.

T4 note: list `catalog_bytes_required` in `historyWriteIsPermanent` (`app/lib/ui/set_editor_sheet.dart`), so History does not say it will retry. T5 note: `docs/alkion/storage.md` (about lines 435–438) still says the data layer does not refuse non-catalog writes.

T4: Profile shows one status row ("Connected as …" or the sign-in state) with Disconnect, or Connect with Reconnect (`restore()`) while disconnected, and a Details fold holding the account and space, the access result, Verify access, Change account and, without an account, Disconnect; a sign-in that waits for confirmation keeps its account and space on the front. The recovery review left Profile. History shows Send, Sent or Try again and one message from `animusSendMessage` (`app/lib/ui/animus_workout_send.dart`): offline, sign in again (Reconnect), wrong account, Animus needs an update, or "Couldn't send. Try again."; a refusal that repeats on every try says the workout stays on this device and offers no Try again. The reason, the server reason, the account and space, the selection, the copy check and, after a failed or uncertain send, the recovery review are under Details. The confirmation carries one line of what is sent. `catalog_bytes_required` is permanent in `historyWriteIsPermanent` (`37501607`). Checks at `e53ad6f6`: `make -C app test TEST='test/ui/animus_workout_send_test.dart test/animus/profile_test.dart test/ui/profile_lines_test.dart test/layout test/l10n test/animus/sign_in_screen_test.dart test/ui/history_write_permanent_test.dart'` → +295; `make -C app test TEST=test/animus` → +629 ~3; `make -C app analyze` → no issues; `make -C app format` → 0 changed; `make -C app test TEST=--concurrency=2` → +5831 ~6.

T4 review fixes: a failure another try does not fix (server-refused values, a recovery review first) says "Couldn't send. See Details." beside a disabled Send, and Try again shows only where it can be pressed; a sent workout stays Sent with no connection, read with no request; the wrong-account message says to change the account; a refusal of `select` clears when the connection changes or a send starts or ends; two texts reworded; the Details toggles' semantics pinned; the v1 result positions removed, a non-v2 result refused; the contract docs follow. Checks at `4621387e`: `make -C app test TEST='test/ui/animus_workout_send_test.dart test/animus/profile_test.dart test/ui/profile_lines_test.dart test/layout test/l10n test/animus/sign_in_screen_test.dart test/ui/history_write_permanent_test.dart'` → +300; `make -C app test TEST=test/animus` → +635 ~3; `make -C app analyze` → no issues; `make -C app format` → 0 changed; `make -C app test TEST=--concurrency=2` → +5841 ~6.

Polish re-check: PASS with minors (Sonnet). The `requireCatalogBytes` call in `putWorkoutSet` (`5877d9e0`) is a consistency call that cannot fire today (its "fix" subject overstates it); the finish-attempt guard in `send()` now runs before the invalid-values and binding refusals, which changes the refusal order only for hand-built states.

T5: the [contract](../alkion/animus-workout-upload.md) is rewritten for `alkion-catalog-workout-send/1`; [acceptance](../alkion/acceptance.md#catalog-workout-send-host-checks-2026-12-17) maps C1 to C10 to their tests and the fixture checker, with checks at `e53ad6f6` and `5877d9e0`; [storage](../alkion/storage.md#legacy-profile-gate) records the writer refusal from schema 5; [connection](../alkion/animus-connection.md#profile-controls) describes the Profile front; `AGENTS.md`, `app/AGENTS.md`, both READMEs, `development.md` and `legacy-retirement.md` name the catalog send. Checks at `4fae548e`: `make -C app analyze` → no issues; `python3 -m unittest discover -s tests -p 'test_*.py'` → 51 passed.

T4 fix re-check: covered by the final review. Final review: PASS with minors (Sonnet), minors closed in `8570614f`, `c6143f4d`, `556b598f`, `fe60e31f`. A profile holding the retired native send's attachment under the same account and space stays on this device with its own reason instead of the wrong-account message; the captured refusals 35 and 36 are replayed; Try again is checked against every send state; the read-back minute rounding is pinned with elapsed seconds that are not whole minutes; the contract and acceptance say what is captured and what is constructed, and that no capture proves the null-start form. The outgoing range review found the range publishable with notes. Checks at `556b598f`: `make -C app test TEST=test/animus` → +644 ~3; `make -C app test TEST='test/ui/animus_workout_send_test.dart test/animus/profile_test.dart test/ui/profile_lines_test.dart test/layout test/l10n test/animus/sign_in_screen_test.dart test/ui/history_write_permanent_test.dart'` → +302; `make -C app analyze` → no issues; `make -C app format` → 0 changed; `python3 -m unittest discover -s tests -p 'test_*.py'` → 51 passed; `make -C app test TEST=--concurrency=2` → +5852 ~6.

Next: none here; see the [follow-ups](2026-12-17-catalog-send-follow-ups.md).
