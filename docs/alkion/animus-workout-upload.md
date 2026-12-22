# Catalog workout send contract

> **Retired 2026-12-22.** The manual send of one finished workout is removed
> from the app, with its translation, repository, sender, History panel and the
> synthetic capture fixtures (`app/test/fixtures/animus_catalog_workout_upload/`
> and their checker). The page stays as the record of the contract. Records now
> move through the [sync protocol](sync-protocol.md)
> ([disposition](legacy-retirement.md#animus-connection-and-manual-send-retirement-2026-12-22)).

Alkion sends one finished catalog workout to Animus, by hand, after one
confirmation. The translation contract is `alkion-catalog-workout-send/1`
([plan](../plans/2026-11-23-catalog-workout-send.md)). It sends v2 definition
and workout commands (`training-definition-v2`, `training-workout-v2`) and needs
the server capability `workout_catalog_sets_v1`. The native weighted send
(`alkion-native-workout-send/1`) is removed; what it stored stays as evidence
(see [what stays local](#what-stays-local)).

Code: `app/lib/animus/catalog_workout_translation.dart` (translation, encoding,
refusals), `workout_upload_repository.dart` (selection, attempts, outcomes),
`workout_send.dart` (sender, discovery check, read-back) and
`app/lib/ui/animus_workout_send.dart` (History panel).

## Which workouts can be sent

Only a fresh catalog finish: a workout finished in the app
(`catalogWorkoutFinish`, base revision 0) whose workout and sets still hold
their first authored revision, not deleted and not from a source. A workout
edited in History or resumed after finishing stays on this device, because the
server has only a fresh finish. Each block exercise must be a catalog exercise
or a custom exercise with its stored execution definition.

The translation is pure (no store, clock or random id) and refuses, before
anything is sent, a finish that:

- is not a fresh catalog finish (`unsupportedWorkout`);
- has no consistent time evidence: `alkion-native-finish-time/1` with an offset
  instant, an offset and timezone that match it, elapsed seconds, and the saved
  day equal to the instant's day (`missingTimeEvidence`);
- has a set without a valid value for a metric its profile requires
  (`missingMetric`), or a metric whose state is not valid, missing or empty
  (`metricState`);
- has unreadable set evidence, a selection of another exercise than its block,
  an id that is not a UUID, a label outside the server's bounds (1,024 UTF-8
  bytes, 100 personal groups), RIR outside 0–5, or no working set
  (`invalidValues`);
- has an exercise that is neither a catalog selection nor a custom definition,
  or whose selections do not give one definition (`unsupportedExercise`);
- has more than 100 blocks or 1,000 sets, or a command over its budget
  (`tooLarge`).

The History panel says "This workout stays on this device." for each of these;
the reason is under Details.

## What is sent

Remote ids are the local ids: the workout targets its session id, each block
and set keeps its stored id, and each definition targets its local exercise id. The attachment records these as identity allocations.

**Definitions first.** One v2 definition per block exercise, through
`POST /v1/data-spaces/{space}/training/actions`, `create` at base revision 0
or `edit` at the acknowledged revision. Its operation id is the local operation
of the exercise's current revision, so two workouts of the same revision share
it. A catalog definition holds stable identity only: `catalogNamespace`,
`exerciseId`, `variantId` and the measurement `profile`. A custom definition
holds `displayLabel`, sorted `personalGroups` and `profile`. Revision pins
(digests, binding and variant revisions, muscle pin) travel only in the
workout's selections. A definition this attachment already holds as
acknowledged, with the same body, is pinned and not written again. A definition
that another workout wrote later, or wrote over this selection's own
acknowledged write, is never pinned nor written over: the workout stays local.

**Then the finish.** One `training-workout-v2` command, `finish` at base 0 with
the local finish operation id. `definition_bases` pins each definition at its
acknowledged revision; `dependencies` lists the definition operations this send
acknowledged. The `draft` carries:

- `selections`: each distinct selection once, the exact stored
  `alkion-catalog-selection` object, with ids `s1`, `s2`, … in order of first
  use;
- `blocks`: thin sets with `id`, `is_warmup`, `rir`, `set_number`,
  `selection_id` and `measurements`, each metric as stored, with no unit
  conversion or rounding;
- `elapsed_seconds`, the stored timer, and `started_at: null`: the app stores a
  finish instant and an elapsed timer, not a start, so no start is invented.

`finished_at` is the stored instant. `workout` holds `split_label` and `notes`
as `{raw, state, value}` when the finish holds them; text it does not hold is
left out, which the server records as null. Stored set evidence of
`alkion-catalog-set/1` (selection embedded) and `/2` (selection named by digest,
carried by the finish) translate alike.

**Normalised first.** The client applies the server's finish rules before
encoding: done sets only, blocks in the order of their first stored set,
warm-ups first in each block in stored order, set numbers 1…N across the
workout, RIR null on a warm-up. A lone UTF-16 surrogate in text is sent as
U+FFFD, as the server reads it. A second translation gives the same bytes.

## Discovery and budgets

`GET /v1/system/info` runs before a selection is frozen and again before the
first write of every send, retry included. It must list
`workout_catalog_sets_v1` in `training.implemented`, `max_command_bytes` of
1 MiB, and `semantic_versions` holding `training-definition-v2` for
`definitions` and `training-workout-v2` for `workouts`. With recovery required,
the datasets must be exactly `definitions` (`create`, `edit`) and `workouts`
(`finish`). Otherwise nothing is written and History says "Animus needs an
update. The workout is kept to send later."

The wire limit is 1 MiB. The canonical limit is 64 KiB for a definition and
1 MiB for a workout. The translation checks the widest commands it can produce
(every definition a dependency, every revision 19 digits wide) before anything
is sent.

## Acknowledgement and read-back

An action's 200 reply must hold one `record`, no `related` records, a boolean
`replayed` and a `position` of 0 or more. The record holds exactly one member,
`definition_v2` or `workout_v2`, whose `ref` is the command's target, revision
the base plus one, the command's semantic version and no `deleted_at`. A
definition record must hold the definition as sent.

After the finish, the sender reads
`GET /v1/data-spaces/{space}/training/workouts/{session id}` and compares: the
same `finished_at` instant, `date` equal to the day of the sent instant,
`duration_min` as the elapsed seconds rounded to whole minutes, `split_label`
and `notes`, the same `definition_bases`, and `selections` and `blocks` equal
by canonical JSON (`catalogCanonicalJson`), not by byte order. Exact elapsed
seconds stay in local evidence.

A read-back that fails after an acknowledged finish keeps **Sent**. **Verify
sent copy**, under Details, reads it again after its own confirmation; it sends
nothing and allocates no other workout.

## Rejections

Each rejection is stored with its HTTP status and the server's stable `reason`;
the reason shows under Details as "Reason from Animus: …", never on the front.
The front message follows the stored issue and HTTP status. A reply met on
another workout's attempt (a definition write both workouts share, still
unresolved) is stored with that attempt; the workout being sent shows the
same message for it, though the reply is not stored with this workout.

| Server reply | Front message | Retry |
| --- | --- | --- |
| 401 after the one token refresh | Sign in again: tap Reconnect in Profile. | The same attempt: Try again stays pressable |
| 403 | Wrong Animus account. Change it in Profile, then try again. | The same attempt, once the account or access is right: Try again stays pressable |
| `unknown_catalog_revision`, `catalog_pin_mismatch` | Animus needs an update. The workout is kept to send later. | The same bytes, after the update |
| `measurement_mismatch`, `definition_not_v2`, or another 400 on the finish | Couldn't send. See Details. | None: the button reads Send to Animus, disabled; the bytes and reason stay |
| 409 | Couldn't send. See Details. | None: the button reads Send to Animus, disabled; the bytes stay |
| 413 | This workout stays on this device. | None |
| Other 400, 404, 422 | Couldn't send. Try again. | The same bytes |
| Other status, lost connection | Can't reach Animus. Check your connection and try again. | The same operation id and bytes |

A 409 means the frozen bytes conflict with what the server holds: a deleted
definition (`dependency_blocked`), a stale definition revision
(`revision_conflict`) or an operation id reused with other bytes
(`operation_id_reuse`). A retry would send the same bytes, so none is offered.
The captured 409 replies name the case only in `error`, which the app does not
store, so Details shows no server reason for a 409. When the 409 answers one
of this workout's own writes, it is stored with the workout: the workout stays
on this device with Send to Animus disabled, also after a restart. Details
shows its state, and nothing in the app sends it again.

When the 409, or a 401, answers another workout's unresolved definition write
that this send posts first, it is stored with that other write only. This
workout shows the same message, held in memory: after a 409 "Couldn't send.
See Details." with Send to Animus disabled until the app restarts. After a
restart it reads as not sent, with Send to Animus enabled. A new try does not
post the other write again, since its refusal is stored; it posts this
workout's own definition write, and the reply to that write is stored with
this workout as above.

After a 401 the front keeps "Sign in again" with Try again enabled until the
user tries again, even once Profile shows the connection as confirmed. Details
still shows the access-denied text for it.

Known limit: a definition the server does not have answers 403 `forbidden`,
the same reply, byte for byte, as a workout sent to another data space (cases
36 and 50). The app cannot tell them apart, so a missing definition also reads
"Wrong Animus account". A distinct reason from the server is needed to say
more.

A selection of another account or data space, or of another store generation,
also shows the wrong-account message; the sender sends nothing more while the
account is wrong. A send that waits for the recovery review also shows
"Couldn't send. See Details.", with the review under Details. A frozen
selection not yet sent, read with no confirmed connection, shows "Sign in
again: tap Reconnect in Profile." A rejected or uncertain attempt also adds a local
review record.

## Retry and replay

The sender commits the frozen selection and each attempt (operation id, exact
wire bytes and hash, binding) before its request. Retry and replay send the
original operation id and bytes; a frozen finish is never translated again,
even when its stored action no longer translates. A replayed reply
(`replayed: true`) returns the original record and creates no other workout.
Retry uses the frozen selection, not the edited History workout.

## History controls

Expand one workout in History and choose **Send to Animus**. Choosing it
freezes the selection, then one confirmation shows the workout label and day
and its exercise and set counts; Cancel sends nothing, though discovery may
already have been read. No startup, timer or background action sends workouts.

**Saved locally** always shows. The front then shows **Sending to Animus…**,
**Sent to Animus**, or one message. **Try again** goes with the five that
another try may fix: offline, sign in again, wrong account, Animus needs an
update, and "Couldn't send. Try again." A failure another try does not fix
(values the server refused, a conflict with what the server holds, a recovery
review that comes first) shows
"Couldn't send. See Details.", and a refusal that repeats on every try says
the workout stays on this device; for both the button reads **Send to
Animus** and stays disabled. Try again is disabled only while there is no
confirmed connection or another send runs.

A sent workout shows **Sent to Animus** with or without a connection: with
none, its state is read from local evidence with no request, and nothing asks
to connect. Any other workout read with no confirmed connection says "Connect
in Profile to send this workout." (or the sign-in-again message) and offers
**Open Profile**. A refusal of the selection itself, which freezes nothing,
shows until the connection changes or a send starts or ends.

**Details** holds the state (copy verified, result uncertain, needs review),
the reason, the server's reason, the account and data space, the frozen
selection with its exercises, **Verify sent copy** (only while connected) and, after a failed or
uncertain send, the [recovery review](#server-recovery-and-reviewed-retry).
Disconnect stops further requests and keeps uncertain evidence for retry. The
panels are in English, Italian, German and Spanish.

## Server recovery and reviewed retry

The sender commits a bounded nonsecret SQLite intent before discovery, direct
reads, actions and status. It retains validated responses as recovery evidence;
tokens and OIDC traffic are excluded. Personal requests carry current G, mutations
carry immutable O, and status uses the original O in `operation_generation`.
Exact request bodies and hashes remain unchanged. These intents, responses and
verified archives are included in manual backups. Recovery, its inventory and
its review read the v2 records (`definition_v2`, `workout_v2`, position 0).

Recovery errors or changed/unexpected G stop sending before ordinary conflict,
not-found or read-back handling. Keep **Saved locally** separate from remote
acknowledgement and uncertainty. Use explicit recovery review to compare finite
known targets and adopt the verified current-G stage. Coverage remains incomplete;
missing acknowledged work and missing old/unknown receipts stay unresolved.
Adoption neither rewrites O nor allocates replacement targets for old work.

One explicit reviewed retry submits the original ID/bytes/hash/O once under
current access and the server's scoped decision, after the same discovery check.
It is offered only for attempts of the catalog translation. Reusing that
confirmation sends nothing further; local dismissal grants no server permission.
A late response remains original-exchange evidence without changing the active
view. An attachment restored into another local generation remains blocked and
unsupported; no rebind is enabled. See [server recovery](recovery.md#animus-server-recovery)
and [qualification](acceptance.md) for the tested scope and remaining boundaries.

## What stays local

- A workout edited in History or resumed after finishing, a native or imported
  workout, and any workout the translation refuses.
- Evidence of the retired native send. A selection it froze
  (`alkion-native-workout-selection/1`) and attempts stored under
  `alkion-native-workout-send/1` keep their bytes and are never sent, retried or
  read back: a send whose finish or definition operation holds such an attempt
  is refused before any request, and the recovery review offers no retry of
  one. The binding names its translation, so an attachment the native send
  made does not match the catalog binding.
- Every workout of a profile that holds the retired native send's records.
  When the profile's attachment was made by the native send under the same
  account and data space, no catalog workout of that profile can be sent: the
  front says the workout stays on this device, Send to Animus is disabled, and
  Details says the profile holds send records from an earlier version of the
  app. Nothing is lost: nothing is sent, written, released or migrated. A
  native attachment of another account or data space still shows the
  wrong-account message.
- Persisted names that recovery and one historical migration read keep their
  native names: the local-state keys `animus.native-workout.attachment/1` and
  `animus.native-workout.selection/1/…`, the binding, attachment and outcome
  formats (`alkion-native-workout-binding/1`, `-attachment/1`, `-outcome/1`)
  and the finish time format `alkion-native-finish-time/1`. A new selection uses
  `alkion-catalog-workout-selection/1`.

## Fixtures and check

The synthetic fixtures (`app/test/fixtures/animus_catalog_workout_upload/manifest.json`, removed 2026-12-22)
(`alkion-catalog-workout-send-capture/1`) hold 86 cases captured over HTTP
from a disposable Animus server loaded with a synthetic catalog manifest of
two synthetic bundles: 84 on 2026-12-06, and cases 57 and 58 on 2026-12-17. Body bytes are unchanged; the manifest
records each file's SHA-256 and size, the HTTP status, selected response
headers and, where prepared, the wire and canonical sizes. Paths name the data
space `{space}`; credentials, origins and owner data are excluded. Cases marked
constructed (for example discovery without the capability or without v2
versions) were not captured. No action was captured under enforced recovery.

The app sends a finish with a null start and the stored elapsed seconds. Case
57 is that form, captured: a finish with `started_at: null` and
`elapsed_seconds` 2730, accepted, whose record reads back `duration_min` 46.
Case 58 is its replay with the same bytes. The app's own finish for a synthetic
workout with no start and 2730 stored seconds equals the captured request
bytes once the ids are mapped, and the replay is met by a retry after a lost
reply.

The other captured finish requests carry a start and zero elapsed seconds.
Where a test replays one of them, it rewrites the captured request into the
app's form before comparing. The read-back expects `duration_min` to be the
elapsed seconds rounded half up, `(elapsed + 30) / 60` in whole minutes: case
57 pins it with a captured record, and tests pin it with constructed elapsed
values against the other captured records. The encoder alone reproduces each
captured request's bytes and canonical hash.

Run the fixture check from the repository root:

```sh
python3 -m unittest discover -s tests -p 'test_animus_catalog_workout_upload_fixtures.py'
```

It checks every file against the manifest, the case blocks the client tests
read, and that nothing private is present (hosts, addresses, paths,
credentials, real catalog digests, ids or labels, owner data). It does not
recreate the server or qualify the sender, SQLite durability or a device. The
client tests are `app/test/animus/workout_translation_test.dart` and
`workout_send_test.dart`.
