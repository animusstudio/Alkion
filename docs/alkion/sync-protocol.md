# Alkion sync protocol, version 1

Parent: [development](development.md). Formats: [schemas and examples](sync-protocol/schemas/). Test server and wire suite:
[sync reference server](sync-reference-server.md).

Alkion keeps all its data on the phone and works fully offline. This document
defines how Alkion syncs that data, both ways, with a server. Any server that
follows it works with the unchanged app. Sign-in, conflict handling and storage
are the server's business: Alkion sends what changed, adopts what the server
answers and downloads what changed on the server. Animus is one example of a
server; a small self-hosted server with no sign-in at all is another.

Status: version 1, a draft defined together with the app's sync work. The app
speaks it, the six collections included, in every build; a profile with no
signed-in server sends and fetches nothing.

The key words MUST, MUST NOT, SHOULD and MAY are used as in RFC 2119 and RFC 8174.

## Terms

- **Server address:** the address the user types, for example
  `https://sync.example.org` or `http://192.0.2.10:8080/backup`.
- **Account:** whoever the server says signed in. A server with no sign-in has
  one fixed account.
- **Collection:** one kind of data: `exercises`, `splits`, `workouts`,
  `bodyweight`, `goals` or `settings`.
- **Record:** one item of a collection, for example one finished workout. Its ID
  on the wire is made by the app, or derived by a published rule (section 6.7).
- **Part:** a piece of a record with its own ID, for example one set of a
  workout. Parts travel inside their record.
- **Body:** the JSON content of a record. Each collection has one body format.
- **Version:** a string the server gives a record each time it stores it.
- **Change:** what the app sends when a record changed on the phone.
- **Feed:** the list of records that changed on the server, read page by page.
- **Cursor:** an opaque string that marks a place in the feed.
- **Epoch:** a string that names the server's current copy of the data. It
  changes when that copy is restored or reset.

## 1. Transport and paths

- All calls use HTTP with JSON bodies (`application/json`, UTF-8), except the
  sign-in requests, which are forms (sections 4.2 and 4.6).
- Plain HTTP is allowed. The app warns the user once that anyone on the network
  can then read and change the traffic. HTTPS is strongly recommended. The
  sign-in method `oidc_code` needs it (section 4.6).
- **Discovery:** `GET <server address>/.well-known/alkion-sync`. The app appends
  the path to the address exactly as typed, after removing a trailing slash. For
  an address with no path this is the RFC 8615 location.
- **API base:** the server address plus the API path prefix that discovery names
  for the chosen version (section 3). For example, address
  `http://192.0.2.10:8080/backup` and prefix `alkion-sync/v1` give
  `http://192.0.2.10:8080/backup/alkion-sync/v1`. The prefix is always relative;
  a leading slash does not make it absolute, and one trailing slash is dropped,
  so a call path never starts with two slashes. The API therefore always has
  the same origin as the address.
- Calls under the API base:

| Call | Path | Epoch header | Section |
| --- | --- | --- | --- |
| Session | `GET <api base>/session` | Not needed | 5 |
| Push | `POST <api base>/push` | Required | 8 |
| Feed | `GET <api base>/feed?cursor=<cursor>&limit=<n>` | Required | 9 |
| Listing | `GET <api base>/listing?collection=<name>&page=<token>&limit=<n>` | Required | 10.1 |
| Fetch | `POST <api base>/fetch` | Required | 10.2 |

- Authenticated calls carry `Authorization: Bearer <access token>`. A `none`
  server receives no `Authorization` header.
- Data calls carry the epoch in the `Alkion-Epoch` header (section 11).
- A server MUST ignore JSON members it does not know in requests, and the app
  ignores those it does not know in answers, except inside bodies (section 6.4).

## 2. Versioning

- The protocol has whole-number versions. This document is version 1.
- Discovery lists the versions a server speaks and one API path prefix for each.
  The app uses the highest version that both sides know. If there is none, it
  says the server and this Alkion do not share a version and stores nothing.
  (While version 1 is the only one, that can only mean the server needs a newer
  Alkion.)
- Additions that old apps can ignore (a new optional member, a new rejection
  reason, a new step kind, a new sign-in method) do not change the version.
  Anything else does.
- Bodies carry their own format name and version (section 7). A new body version
  does not change the protocol version.

## 3. Discovery

`GET <server address>/.well-known/alkion-sync`, unauthenticated.
Schema: [`discovery.schema.json`](sync-protocol/schemas/discovery.schema.json).

```json
{
  "protocol": "alkion-sync",
  "versions": [1],
  "api": { "1": "alkion-sync/v1" },
  "server": { "id": "example-server-0001", "name": "Example home server" },
  "sign_in": {
    "methods": ["steps", "oidc"],
    "steps": {
      "challenge_endpoint": "alkion-sync/sign-in/challenge",
      "token_endpoint": "alkion-sync/sign-in/token",
      "client_id": "alkion"
    },
    "oidc": {
      "issuer": "https://id.example.org",
      "client_id": "alkion",
      "scopes": ["openid", "offline_access"]
    }
  }
}
```

- `server.id` is a stable ID the server picks once. `server.name` is shown to
  the user.
- `sign_in.methods` lists `none`, `steps`, `oidc`, `oidc_code`, or methods added
  later. `none` MUST be the only method when present. Each listed `steps`,
  `oidc` or `oidc_code` method MUST have its object.
- The app leaves out methods it does not know. When it knows none of them, it
  says that this server needs a newer version of Alkion, and stores nothing.
- Discovery MUST NOT carry the epoch or any account data.
- **Server identity** is the normalized address (lowercase scheme and host,
  default port removed, no trailing slash) together with `server.id`. The app
  stores sync state and secrets under that pair and the account. A known ID at a
  new address, or a new ID at a known address, is a new server.
- A missing or invalid discovery document means "this is not an Alkion server".
  The app stores nothing and changes nothing.

## 4. Sign-in

Every method ends the same way: an access token, sometimes with a refresh token.
A `none` server needs neither.

### 4.1 `none`

The app sends no credentials. The session document still names an account
(section 5).

### 4.2 `steps`: in-app sign-in

The app asks the server what to show next, draws it with its own generic screens
and sends the answer, until the server issues a code. The exchange follows the
shape of the IETF draft "OAuth 2.0 for First-Party Applications"
(draft-ietf-oauth-first-party-apps, revision 04 of 2026-07-01, not an RFC). The
draft leaves what a step shows to each server; this protocol defines it.

**Request.** `POST <server address>/<challenge_endpoint>` as
`application/x-www-form-urlencoded`
([`step-request.schema.json`](sync-protocol/schemas/step-request.schema.json)
describes the decoded fields):

| Field | When |
| --- | --- |
| `client_id` | First request (from discovery). |
| `response_type=code` | Always. |
| `scope` | When discovery lists `steps.scopes`, space separated. |
| `code_challenge`, `code_challenge_method=S256` | Always (PKCE, RFC 7636). The same challenge for the whole exchange. |
| `auth_session` | Every request after the first one, the latest value received. |
| Answer fields | Only those the current step asks for (below). |

**Answers** ([`step-response.schema.json`](sync-protocol/schemas/step-response.schema.json)):

| HTTP | Body | The app |
| --- | --- | --- |
| 200 | `{"authorization_code": "…"}` | Exchanges the code for tokens (below). |
| 403 | `{"error": "insufficient_authorization", "auth_session": "…", "step": {…}}` | Shows the step and sends the answer. |
| 403 | `{"error": "redirect_to_web", "request_uri": "…"}` | Starts a fresh `oidc_code` or `oidc` sign-in if discovery lists one; otherwise says it cannot sign in here. Version 1 does not use `request_uri`. |
| 403 | `{"error": "access_denied", "step": {"kind": "refused", "message": "…"}}` | Shows the message. Final: the exchange ends. |
| 400 | `{"error": "invalid_session"}` | Starts again from the first request, once. A second `invalid_session` before any step was answered ends the sign-in with a message. |

**Step kinds.** Every step has `kind` and may have `message` (plain text shown
above the step) and `label`.

| Kind | Shows | Answer fields |
| --- | --- | --- |
| `credentials` | Username and password. `label` names the username field. | `username`, `password` |
| `code` | One field for a one-time code. `label` says where the code comes from. | `code` |
| `choose` | One button per entry of `options` (`id`, `label`). | `choice` (the chosen `id`) |
| `browser` | Opens `url` in the system browser. When the user comes back, the app sends the request again with no answer fields. | none |
| `refused` | Only in the final `access_denied` answer. | none |

A wrong password or code is not `refused`: the server sends the same step again
with a `message`. **Unknown step kind:** the app offers the browser when
discovery lists `oidc_code` or `oidc`; otherwise it says the server needs a newer
Alkion. It never guesses.

**Token.** `POST <server address>/<token_endpoint>` as a form with
`grant_type=authorization_code`, `code`, `client_id` and `code_verifier`, and no
`redirect_uri`. The answer is a standard OAuth 2.0 token response
([`token-response.schema.json`](sync-protocol/schemas/token-response.schema.json)).
No token is stored before this answer arrives.

**Where this follows the draft and where it is its own:**

| Follows the draft | Alkion's own |
| --- | --- |
| The authorization challenge endpoint, its form encoding and fields (`client_id`, `response_type`, `scope`, `auth_session`, PKCE). | The endpoint is named in Alkion discovery, as a path under the server address, not in OAuth server metadata. |
| `auth_session` is opaque, replaced by any newer value, and sent on every follow-up. | The `step` member and its kinds, and the answer fields `username`, `password`, `code`, `choice`. |
| 200 with `authorization_code`; 403 `insufficient_authorization`; 403 `redirect_to_web` with optional `request_uri`; `invalid_session`. | `invalid_session` uses status 400 (the draft names none). The final refusal is `access_denied` with a `refused` step. A `request_uri` is accepted and not used. |
| The code is exchanged at the token endpoint with the authorization code grant and no `redirect_uri`. | PKCE is always sent. DPoP is not used in version 1. Plain HTTP is allowed, where the draft requires HTTPS. |

### 4.3 `oidc`: browser sign-in

For two-factor sign-in, social sign-in, email codes or anything else a web page
can do, with no app change. The app holds the issuer's own tokens and sends them
to the sync server; with `oidc_code` (section 4.6) it holds the server's.

- Discovery names the `issuer`, the `client_id` and the `scopes`. A scope is
  one OAuth scope token (RFC 6749 section 3.3): no spaces and no control
  characters; the app refuses a discovery document that breaks this. The app reads
  `<issuer>/.well-known/openid-configuration` and signs in with the
  authorization code flow and PKCE (`S256`) in the system browser.
- The issuer's sign-in page MUST be on the issuer's own origin: the
  `authorization_endpoint` in its metadata has the same scheme, host and port as
  `issuer`. Otherwise the app refuses the sign-in before it opens anything. So a
  server cannot name another login's page as the page of its own issuer. The rule
  does not stop a page that redirects there (section 4.7). The app checks this at
  each new sign-in; a sign-in that exists goes on without it.
- The issuer SHOULD send `iss` in its answer to the redirect address (RFC 9207).
  Section 4.7 says why.
- The `token_endpoint` may be on another origin. The app requires HTTPS for both
  unless the issuer itself is plain HTTP.
- The app does not use the ID token. The account comes from the session
  (section 5).
- The app's redirect addresses are fixed. The server's operator registers Alkion
  at their issuer as a public client (no client secret) with these:

| Build | Redirect address |
| --- | --- |
| Android, release builds | `com.animusbase.alkion:/oauth2redirect` |
| Android, development builds | `dev.animusstudio.alkion.dev:/oauth2redirect` |
| iOS, development builds | `dev.animusstudio.alkion.dev:/oauth2redirect` |
| Desktop development builds (Linux) | `http://127.0.0.1:<port>/callback`, any port (RFC 8252 loopback) |

Changed on 2026-12-26, before the first release: until then this table gave
release builds `dev.animusstudio.alkion:/oauth2redirect`. No released app used
it, so an operator who registered it replaces it.

- The app sends the access token to the API as a bearer token. How the server
  checks it (signature, audience, scopes) is its business.
- A server MAY list `oidc` together with `steps`. A server may use its own
  native screens inside `oidc` too; the app falls back to the browser.

### 4.4 Tokens and refresh

- The app refreshes on its own during sync: before `expires_in` runs out, and
  once after a 401. It refreshes with `grant_type=refresh_token` at the
  token endpoint of `steps` or `oidc_code`, or for `oidc` at the token endpoint
  the issuer's metadata named when the user signed in.
- A failed refresh (for example `invalid_grant`) or a second 401 pauses sync
  with "Sign in again". Local data and waiting changes are kept.

### 4.5 Secrets

- A password, code or access token goes only to the origin of the server address
  it was entered or obtained for. The step and token paths of `steps` are under
  the server address, so they share its origin.
- With `oidc_code` the code, the PKCE verifier and every token go only to the
  origin of the server address. The app checks this at the exchange, at every
  renewal and at the end of the sign-in.
- An `oidc` refresh token goes only to the token endpoint of the issuer the server
  named when the user signed in.
- The app follows no redirect to another origin with credentials.
- The app keeps secrets in the operating system's secret store, under the
  server identity and the account.

### 4.6 `oidc_code`: browser sign-in with the server's own tokens

The user signs in at an OpenID Connect issuer, as with `oidc`. The app then hands
the code to the sync server, not to the issuer. The server exchanges it, checks
who signed in, and answers with tokens of its own. The issuer is asked once, at
the sign-in, and its tokens never reach the app.

```json
"sign_in": {
  "methods": ["oidc_code"],
  "oidc_code": {
    "issuer": "https://id.example.org",
    "client_id": "alkion",
    "token_endpoint": "alkion-sync/sign-in/token",
    "revocation_endpoint": "alkion-sync/sign-in/revoke"
  }
}
```

- `issuer` and `client_id` are as in `oidc`. The two endpoints are paths under the
  server address, as in `steps`. `revocation_endpoint` is optional.
- There is no `scopes` member. The app always asks for exactly `openid`, and
  ignores the member if it is there. So the issuer has no reason to give a
  refresh token to anybody.
- A server MAY list `oidc_code` next to `steps` and `oidc`. The app then never
  offers `oidc`. An app version from before this method uses the others, and with
  none of them says that the server needs a newer version of Alkion.
- **HTTPS only.** At a plain HTTP address the app treats `oidc_code` as a method it
  does not know, except on its own device (`localhost` or a loopback IP address).

**At the issuer.** The app reads the issuer's metadata, uses its own screens or the
system browser, and sends the authorization request with PKCE as in section 4.3,
with the same redirect addresses. Besides, it sends:

| Field | Value |
| --- | --- |
| `scope` | `openid` |
| `nonce` | Binds the sign-in to this server (below). |
| `prompt`, `max_age` | `login` and `60`: the user signs in now, and no older browser session is used again. A server can therefore ask for a recent `auth_time`. |

The app never reads the token endpoint that the issuer's metadata names.

**The nonce.** Whoever holds a code and its PKCE verifier can ask for tokens. A
dishonest server could name somebody else's issuer, wait for a user to sign in
there, and pass the code and the verifier on to the server that trusts this issuer.
So the app writes the address of the server it talks to into the sign-in. This
covers a code that the app itself asked for, not every code that reaches the app
(section 4.7):

```text
nonce = BASE64URL(SHA-256("alkion-sync-oidc-code/1" LF server address LF code_verifier))
```

`LF` is one line feed (byte 0x0A), with none at the end. The server address is the
normalized one of section 3, without a trailing slash and with its path if it has
one. `code_verifier` is the PKCE verifier. All of it is ASCII, and BASE64URL has no
padding, so the nonce has 43 characters. With the code verifier
`dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk`, the example of RFC 7636:

| Server address | Nonce |
| --- | --- |
| `https://sync.example.org` | `Sh0AG6FH0BPp-2GkLVwhD42vTAcBAgXn6QsjnGS733k` |
| `https://sync.example.org:8443` | `UPGvZWxraSR3LrYx9UD4Z3IiJynw5y6SCeOKBsRjbxw` |
| `https://example.org/alkion` | `E0g4FDv3eFcA2fzKSovF7wdUGyfVXMX3aApyhiGQM94` |

To check one:

```sh
printf 'alkion-sync-oidc-code/1\n%s\n%s' https://sync.example.org \
  dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk |
  openssl dgst -sha256 -binary | openssl base64 -A | tr '+/' '-_' | tr -d '='
```

The issuer returns the nonce, signed, in the **ID token** of its answer to the
exchange (OpenID Connect Core section 2).

**What the server must do with a code:**

- Compute the nonce from **its own** public address, never from a header or a field
  of the request, and from the `code_verifier` it received. It MUST refuse the
  exchange when the ID token is missing, holds no nonce or holds another one.
- Check the ID token as OpenID Connect asks: signature, issuer, audience and
  times. The person is the one the ID token names.
- Accept only its configured `client_id`, and only the redirect addresses of
  section 4.3.
- Keep the issuer's tokens to itself. It SHOULD NOT accept them for the sync calls.

**What the app does not believe.** Discovery is written by whoever runs the typed
address, so for this method:

| Discovery or the issuer's metadata names | The app |
| --- | --- |
| `scopes` | Ignores them and asks for `openid`. |
| An `authorization_endpoint` on another origin than `issuer`, or with a query | Refuses the sign-in. The origin rule is that of section 4.3; a query could add fields to the request. A page that redirects to another login is not noticed here (section 4.7). |
| The issuer's `token_endpoint` | Never reads it. |
| `token_endpoint`, `revocation_endpoint` | Accepts only paths under the server address, and follows no redirect. |
| `server.id`, `server.name` | Leaves them out of the nonce. Only the address counts. |

**Requests.** All are `POST` with a form (`application/x-www-form-urlencoded`), at
most 8 KiB, with no field twice and no `Authorization` header. Answers are JSON,
and SHOULD carry `Cache-Control: no-store`. The decoded fields are described by
[`oidc-code-token-request.schema.json`](sync-protocol/schemas/oidc-code-token-request.schema.json) and
[`oidc-code-revoke-request.schema.json`](sync-protocol/schemas/oidc-code-revoke-request.schema.json).

| Request | Fields | Success |
| --- | --- | --- |
| **Exchange,** `token_endpoint` | `grant_type=authorization_code`, `code`, `code_verifier`, `client_id`, `redirect_uri` | 200 with a [token response](sync-protocol/schemas/token-response.schema.json): `access_token`, `token_type` = `Bearer`, `expires_in` (at most 3600), `refresh_token` |
| **Renewal,** `token_endpoint` | `grant_type=refresh_token`, `refresh_token`, `client_id` | 200 with the same four. `refresh_token` is always there, also when it is the same one again |
| **End,** `revocation_endpoint` | `token`: any refresh token of this sign-in, also an older one. `client_id` | 200 with `{}`, also for a token the server does not know |

| Status | `error` | When | The app |
| --- | --- | --- | --- |
| 400 | `invalid_request`, `unsupported_grant_type` | A field is missing, doubled, too large or malformed. | Exchange: says the sign-in was refused; the user can try again. Renewal: pauses with "Sign in again". |
| 401 | `invalid_client` | Another `client_id`. | The same. |
| 400 | `invalid_grant` | Exchange: the code, the verifier, the nonce or the redirect address does not fit, or the sign-in is too old or too weak for this server. Renewal: the refresh token is unknown, ended or expired. | The same. |
| 403 | `account_unavailable` | Exchange only: the server cannot find exactly one data set for this person. | Says so, as for the session (section 12). |
| 403 | `forbidden` | Exchange only: this account is not allowed to sync on this server. | Says so, as for the session. |
| 404 | `not_found` | The server has switched this method off. | Exchange: says that it can't read the server's answer. Renewal: pauses with "Sign in again". |
| 503 | `temporarily_unavailable`, with `Retry-After` | The server or the issuer cannot answer now. | Exchange: says the server cannot be reached; the user can try again. Renewal: keeps its tokens and tries later. |

- An answer can get lost. The app then sends the same refresh token again, maybe
  hours later, because it does nothing while it is closed. A server that gives a new
  refresh token at each renewal SHOULD accept the one before it for as long as the
  new pair was never used.
- **Disconnect** ends the sign-in on the phone at once. The app then tells the
  `revocation_endpoint`, once, and does not wait for the answer. Without a network
  the server is not told.
- The app tells it in the same way when it gives up a sign-in after the exchange:
  the session call failed, the tokens could not be stored or the user cancelled.
- Signing in again at the same address, server ID and account goes on where the
  sync stopped: waiting changes keep their change IDs (section 8.2).

### 4.7 What the browser sign-in protects against, and what it does not

This is about `oidc` and `oidc_code`, and about a dishonest server whose address
somebody types into the app.

**The rules stop:**

- A server that names another login's sign-in page directly as the page of its own
  issuer: the origin rule of section 4.3.
- With `oidc_code`, a code and verifier that the app made for one server and that
  are used at another one: the nonce holds the server's address.
- With `oidc_code`, a code that was made for another purpose and is used for sync:
  its nonce is another one, or it has none.

**The rules do not stop:**

- **A redirect to a real login.** The dishonest server names its own issuer. The
  sign-in page of that issuer redirects to the real login of another server, with
  the app's `state`, `client_id` and redirect address, but with a PKCE challenge
  and a nonce of the dishonest server's own. The person signs in on the genuine
  page. The app takes the code for an answer of the issuer it asked and hands it to
  the dishonest server, which redeems it at the other server and gets that person's
  tokens. PKCE, the nonce and the origin rule do not help: the challenge and the
  nonce fit, and the page the app opened was on the right origin. With `oidc` it
  is the token endpoint of the dishonest issuer that gets the code and its
  verifier. It needs no challenge of its own and redeems them at the real login,
  for that login's own tokens.
- **The issuer's own tokens, with `oidc_code`.** A dishonest server that names a
  real issuer directly gets a code and its verifier, and can redeem them at that
  issuer's token endpoint, where nobody checks the nonce. `iss` does not help: it
  is the right issuer. So a sync server should not accept the issuer's own tokens
  (section 4.6), and an operator can close that endpoint to the outside when only
  the server needs it.
- **A copied sign-in form.** A dishonest server can make the app show its own
  sign-in form for the dishonest server's login, and collect what is typed there.
  A web page of its own can do the same.
- **The access token of `oidc`.** The app sends it to the server whose address was
  typed. With `oidc_code` the issuer's tokens never reach the app.

**For people:** only sign in at a server you trust.

**For operators:** an issuer that can send `iss` in its answer to the redirect
address (RFC 9207) SHOULD do so. The app compares it with `issuer` whenever it is
there, and refuses the sign-in when they differ, before it hands the code to
anybody. This closes the redirect to your login. It does nothing against a copied
form. Without `iss` the app cannot notice the redirect.

## 5. Session

`GET <api base>/session`, authenticated. It needs no epoch header and never
answers `epoch_mismatch`.
Schema: [`session.schema.json`](sync-protocol/schemas/session.schema.json).

```json
{
  "account": { "id": "account-7f3c", "name": "Sam Example" },
  "collections": {
    "exercises": { "writable": true },
    "workouts": { "writable": true },
    "goals": { "writable": false }
  },
  "limits": { "max_request_bytes": 4194304, "max_changes": 100, "max_change_bytes": 1048576, "max_fetch": 200 },
  "epoch": "e-2026-12-21-a"
}
```

- `account.id` MUST be stable for the account. A `none` server returns the same
  ID every time (`default` is recommended).
- `collections` lists only the collections this account may use. The app keeps
  the others local, with no error. A read-only collection is downloaded but not
  sent. A server may name a collection that this version
  of the app does not know; the app ignores it.
- `limits`: the most bytes in one push request, the most changes in one push,
  the most bytes of one change, and the most records one fetch may ask for.
- `epoch` is the current epoch (section 11).

## 6. Records

### 6.1 Envelope

Every record travels in the same envelope
([`record.schema.json`](sync-protocol/schemas/record.schema.json)):

```json
{
  "collection": "bodyweight",
  "id": "2026-03-15",
  "version": "v3",
  "deleted": false,
  "edited_at": "2026-03-15T07:01:00.000Z",
  "body": { "format": "alkion-bodyweight", "version": 1, "date": "2026-03-15", "weight_kg": "72.4" }
}
```

- **ID:** 1 to 64 URL-safe characters (`A–Z a–z 0–9 . _ ~ -`). Most IDs are
  lowercase UUIDs made by the app; some are derived by a published rule so that
  every device gives the same thing the same ID (section 6.7).
- **Version:** an opaque string made by the server, at most 256 characters. It
  MUST change every time the server stores a new state of the record. Clients
  only compare versions for equality.
- **Deleted:** a deleted record keeps its last body and stays readable.
- **Edit time:** a UTC instant with millisecond precision, written
  `YYYY-MM-DDThh:mm:ss.sssZ`: when the stored state was edited, as the server
  decides (normally the edit time of the change it stored).
- **Body:** the record's content (section 7).

### 6.2 Collections and parts

| Collection | Holds | Parts |
| --- | --- | --- |
| `exercises` | A custom or catalog-bound exercise, with its catalog binding and its tracking contexts. | `fields`, `binding`, `contexts/<id>` |
| `splits` | A training day with its items. | `fields`, `items/<id>`, `order` |
| `workouts` | A finished workout with its sets. | `fields`, `sets/<id>`, `order` |
| `bodyweight` | One weigh-in. | `fields` |
| `goals` | One weekly set target for one muscle. | `fields` |
| `settings` | One setting. | `value` |

`fields` means the record's top-level members. `order` means the sequence of the
items or sets. Parts keep their own IDs: a set keeps its ID when its workout is
edited. A catalog-bound exercise has exactly one binding, the part `binding`;
its default tracking context has the part ID `default`; contexts the user made
keep their own IDs.

Only `splits` and `workouts` have an `order` part. Where a list in a body has
none (an exercise's `contexts`, a workout's `selections`), the sequence of its
entries carries no meaning: a server MAY return them in any sequence, for
example after merging parts, and an app compares two such lists by the entries'
IDs, never by position.

In `splits` and `workouts` each item also holds its `position` and each set its
`set_number`, and an app sends them in agreement with the sequence. After a
server merged parts they can disagree, for example a reorder on one device
against an edit of a moved item on another. The app then shows items by
`position` and sets by `set_number`, ties by ID, and sends the sequence in
agreement again with its next change of the record.

### 6.3 References

A split item and a workout set reference an exercise and one of its tracking
contexts; a workout references the split day it came from; a set references the
split item it came from. All references use wire IDs (section 6.7).

- A reference to a deleted record is valid. A server that checks references
  MUST accept it.
- A set's link to its split item is history and never blocks anything.
- A server MAY accept a reference to a record it does not hold. It MAY instead
  reject the change with `missing_reference` (section 8.4).

### 6.4 Unknown fields

A server MUST store a body as it was sent, including members it does not know,
and return it unchanged in feeds and answers. A server that merges bodies MUST
keep unknown members of the parts it keeps. This lets a newer app add members
that older servers carry through.

### 6.5 Times and dates

- Edit times in envelopes and changes are UTC instants with milliseconds.
- An instant inside a body carries its own offset (`Z`, `+01:00`).
- A calendar day (`YYYY-MM-DD`) inside a body is the day on the user's own
  calendar where the workout or weigh-in happened. It is never converted between
  zones. When the app knows the phone's offset, the body carries it beside the
  day (`finish_time.offset_minutes` in a workout).
- A creation time (`created_at`) is the text the app recorded. For records
  imported from an older source it may be that source's text, unchanged.

### 6.6 What is never synced

Workouts in progress, rest timers, device state, the device-only settings
(section 7.6), backups, derived statistics, the app's built-in template rows,
catalog and muscle pins (the app rebuilds them from its bundled catalog),
exercise favourites, recently used exercises and catalog labels the user picked
in the exercise browser (kept on the phone as personal catalog state), the
phone's own import records (what a record was imported or restored from, kept on
the phone that imported it; the record itself is synced), and the app's own
sign-in and sync state.

### 6.7 Record IDs on the wire

Some things must get the same ID on every device, or two phones (or one phone
after a reinstall) would create two copies of the same thing. For those, the ID
is derived by a published rule. An app translates between its own local IDs and
these wire IDs at the sync boundary; local IDs never travel.

Derived IDs are UUID version 5 (RFC 9562) over this fixed namespace, written as
36 lowercase characters:

```text
namespace: 80d3ed94-d6dc-4f27-b428-340c9672e323
```

| What | Wire ID |
| --- | --- |
| A catalog-bound exercise | UUIDv5(namespace, `exercise:<catalog namespace>:<variant ID>`). It depends only on the catalog variant, never on the profile or device. |
| Its catalog binding | The single part `binding`. |
| An exercise's default tracking context (custom or catalog-bound) | The part `default`. |
| A tracking context the user made | Its client-made ID. |
| A custom exercise | Its client-made ID. |
| A goal | UUIDv5(namespace, `goal:<muscle>`), where `<muscle>` is the goal's `muscle` value as UTF-8, exactly as stored, without any normalisation. |
| A weigh-in | Its local calendar day, `YYYY-MM-DD`. |
| A setting | Its key. |
| Splits, split items, workouts, sets, blocks | Client-made IDs. |

The strings are hashed as UTF-8 with no added whitespace. Example: the catalog
variant `example-variant-press-barbell` in namespace `alkion-exercises` has the
exercise ID `46f25335-af1a-5d47-abdb-f65fc4c4e821`; the goal for
`example-muscle` has the ID `abd2cecf-f490-5421-94f1-96ea07434ded`.

The app allows one live goal per muscle and one live weigh-in per day, so these
keys are natural. A phone can still hold several local records for one derived
wire ID: a weigh-in that was logged, deleted and logged again on the same day,
or several live weigh-ins from an old import. Exactly one local record speaks
for each wire ID: the live one if there is one, otherwise the most recently
edited. The others are never sent. Deleted ones are left out silently; extra
live ones stay local and marked. So a push never carries two changes for the
same wire ID.

"Last saw deleted" is judged per wire ID, not per local record. When the server
holds a wire ID as deleted and the phone has a new live record for it, the app
sends that record as `restore` (section 8.1).

## 7. Bodies

Each body names its `format` and `version`. Bodies are derived from what the app
stores (`app/lib/store/schema.dart`, `app/lib/data/`, `app/lib/domain/`). Decimal
quantities are text, never JSON numbers; bodies hold no floating-point numbers,
only integers.
Objects marked opaque below are the app's own formats; a server stores them and
need not understand them. The schemas give every member; this section says what
they mean.

### 7.1 `exercises`: `alkion-exercise` version 1

[`body-exercises.schema.json`](sync-protocol/schemas/body-exercises.schema.json)

| Member | Meaning |
| --- | --- |
| `name`, `slug`, `equipment`, `compound` | The exercise's name and stored labels. |
| `defaults` | Default reps, warm-up and working sets, RIR range and rest seconds; each may be null. |
| `created_at` | As recorded. |
| `definition` | Opaque `alkion-execution-definition`: measurement profile, display label and personal groups. |
| `binding` | The catalog binding, or null for a custom exercise. It is the single part `binding` and its `id` is always `binding`. It holds a `revision` label, the catalog namespace, family, variant and its revision, bundle digest, label policy, stable label and measurement profile. |
| `contexts` | The live tracking contexts (parts `contexts/<id>`): the default one has the ID `default`, others keep their own. Each holds a `revision` label, `binding_id` (`binding` or null), a binding revision label, label, resistance source, load convention, and its `selection` (section 7.7). |
| `legacy` | Optional. Fields an older source recorded (for example `muscle_group`), kept unchanged. |

A part's `revision` is an opaque label: the number the sending app gave it.
Selections quote it. A server stores it as given; an app never compares it with
its own revision numbers (section 7.7).

### 7.2 `splits`: `alkion-split` version 1

[`body-splits.schema.json`](sync-protocol/schemas/body-splits.schema.json)

| Member | Meaning |
| --- | --- |
| `name`, `notes`, `focus` | Texts of the day. |
| `weekday` | Planned ISO weekday, 1 (Monday) to 7, or null. |
| `position` | The day's place among the account's days, lowest first. |
| `active` | Whether the day is in use. |
| `created_at`, `slug`, `cloned_from` | As recorded. |
| `items` | The live items in order (parts `items/<id>`): exercise, tracking context, `position`, `targets` (warm-up and working sets, rep and RIR ranges, and optional `drops`), optional `superset_id`, `rir_policy`, the `selection` (section 7.7), the opaque `metric_targets` and `created_at`. |

`superset_id` is an ID the neighbouring items of one superset share: text of at
most 64 characters. It has a meaning only inside this day and names no record. Two or more neighbouring items
with the same ID are a superset; an ID that no neighbour shares means nothing.
`targets.drops` is the number of drops planned after the item's last working
set. The app plans 1 to 5 and reads any other whole number as none, but keeps it.

The app sends both members only when they hold something. A missing member, null
and an empty text mean the same: none. Both belong to the part `items/<id>`, so a
server that merges parts keeps or replaces them with their item; a superset that
is left with one item ends, and the item stays. When it compares two versions of
an item to see who changed it, it MUST treat a member that holds nothing like a
missing one: the app leaves out a null another client wrote, and that is no
change of the item. It still stores the item it keeps as it was sent.

### 7.3 `workouts`: `alkion-workout` version 1

[`body-workouts.schema.json`](sync-protocol/schemas/body-workouts.schema.json).
Catalog selections and exact measured values keep the shape the app already
writes for them.

| Member | Meaning |
| --- | --- |
| `date` | Calendar day of the workout (section 6.5). |
| `finish_time` | When it was finished on the user's clock: `finished_at` with offset, `offset_minutes` (the phone's UTC offset, authoritative), `time_zone_label` (the phone's own zone name, free text such as `CET`, a label only) and `elapsed_seconds`; or null when the app holds no such evidence. |
| `finished_at`, `created_at`, `duration_minutes` | As recorded. |
| `split_label`, `notes` | Texts of the workout. |
| `split_id`, `original_split_id` | The split day it counts for, and the one it was started from (kept after that day is deleted). |
| `selections` | Each catalog selection the sets use, once: `{"id": …, "selection": …}` (section 7.7). Alkion uses the SHA-256 digest of the selection's canonical bytes as `id`; any ID unique in the body works, and the app may write its own digest in place of another client's ID when it next sends the record. Within one body the same `id` always means the same selection. A server that merges parts keeps every entry that a set of the result refers to, so a set is never separated from its selection. |
| `sets` | The live sets in order (parts `sets/<id>`): exercise, tracking context, `block_id` (one block per exercise in the workout), `set_number` (1 or more; 1, 2, 3 … across the whole workout for workouts this app finished), `is_warmup`, `rir`, `selection_id`, `measurements`, optional `drops` and `superset_id`, the split item it came from and its revision label, `created_at`, `updated_at`, and optional `legacy`. |

`measurements` holds each measured value by metric name (`reported_load`,
`repetitions`, `duration`, `distance`) exactly as entered:
`{"state": "valid", "raw": "62.5", "unit": "kg"}`. `raw` is the text the user
typed, never a converted number.

`drops` holds the lighter parts done right after the set without a rest, in
order, at most 20, each `{"measurements": {…}}` in the form of the set's own:

```json
"measurements": { "reported_load": { "state": "valid", "raw": "60", "unit": "kg" },
                  "repetitions": { "state": "valid", "raw": "8", "unit": "count" } },
"drops": [
  { "measurements": { "reported_load": { "state": "valid", "raw": "47.5", "unit": "kg" },
                      "repetitions": { "state": "valid", "raw": "8", "unit": "count" } } }
]
```

A set with drops is one set. `measurements` never includes them, so a reader
that does not know `drops` counts too little weight for the set and nothing else.
`superset_id`, text of at most 64 characters, is shared by the sets of neighbouring exercises (`block_id`) done
as a superset, with the meaning it has in a split (section 7.2) inside this
workout; all sets of an exercise carry the same one, and an exercise whose sets
disagree is in none. The app sends both members only when they hold something.
A missing member, null, an empty text and an empty list mean the same: none. Both
belong to the part `sets/<id>`, and a server that merges parts MUST compare two
versions of a set as it compares items (section 7.2): a member that holds nothing
is like a missing one.

Every set the app stores holds catalog evidence: the app refuses to open a
profile with a set that has none. If the app cannot resolve a set's selection
(its stored evidence names a selection the phone no longer holds), or a value of
the set or of one of its drops has no form in `measurements`, the set travels
with `selection_id` null, `tracking_context_id` possibly null, no `measurements`
or `drops`, and `stored_evidence`: the evidence object exactly as stored, its
drops included. So every finished workout can travel. Only evidence that is not
a JSON object at all, which no catalog build of the app writes, cannot be
expressed; such a workout stays on the phone and is marked.

### 7.4 `bodyweight`: `alkion-bodyweight` version 1

[`body-bodyweight.schema.json`](sync-protocol/schemas/body-bodyweight.schema.json).
`date` (local calendar day) and `weight_kg` (exact decimal text in kilograms, or
null). One weigh-in per local calendar day: the record ID equals `date`
(section 6.7).

### 7.5 `goals`: `alkion-goal` version 1

[`body-goals.schema.json`](sync-protocol/schemas/body-goals.schema.json).
`muscle` (its key, as the app stores it) and `target_sets` per week, 1 to 40. A
deleted goal holds 0: this is the one body that does not keep its last value
when deleted (section 6.1). One goal per muscle: the record ID is derived from
`muscle` (section 6.7).

### 7.6 `settings`: `alkion-setting` version 1

[`body-settings.schema.json`](sync-protocol/schemas/body-settings.schema.json).
One record per setting; the record ID equals `key`. Synced keys:

| Key | Value |
| --- | --- |
| `profile_name` | Text, at most 200 characters. |
| `unit` | `kg` or `lb`. |
| `mode` | `dark` or `light`. |
| `accent` | The accent colour as a 32-bit ARGB integer. |
| `locale` | A language code such as `en`, or null for the phone's language. |
| `body_style` | `male` or `female`. |
| `rest_compound_seconds`, `rest_isolation_seconds` | Whole seconds, 0 or more. |
| `training_rep_entry` | `fixed` or `range`. |
| `training_rir_controls` | `off` or `show`. |
| `training_muscle_targets` | `true` or `false`. |
| `bodyweight_goal` | `cut`, `bulk` or `maintain`. |

Never synced, because they describe one device or one installation:
`notifications_explained` (whether the notification explainer was shown),
`exact_alarms_offered` (whether Android's switch for exact alarms was offered;
added on 2026-12-27, before the first release, with no change for a server), the
goal set-up state, onboarding, order choices, and any key the app keeps for its
own connection. A server MUST keep a key it does not know; an app ignores a key
it does not know and keeps the record. A setting is never deleted: the app
sends no `delete` for one and ignores a setting record that is marked deleted.

### 7.7 Catalog selections

A selection says which catalog exercise, variant and setup a set or split item
used. It is the app's own `alkion-catalog-selection` object, in the shape the
app already writes:

```json
{
  "format": "alkion-catalog-selection", "version": 1,
  "exerciseId": "46f25335-af1a-5d47-abdb-f65fc4c4e821",
  "contextId": "default", "contextRevision": 1,
  "bindingId": "binding", "bindingRevision": 1,
  "catalogNamespace": "alkion-exercises",
  "familyId": "example-family-press",
  "variantId": "example-variant-press-barbell", "variantRevision": 3,
  "bundleDigest": "<64 hex characters>",
  "labelPolicy": "eligible-familiar/1",
  "displayLabel": "Example press", "contextLabel": "",
  "profile": { "format": "alkion-catalog-measurement-profile", "version": 1,
               "key": "load_reps", "requiredMetrics": ["reported_load", "repetitions"],
               "optionalMetrics": [], "progressionPolicy": "load_reps_only" },
  "resistanceSource": "external", "loadConvention": "reported_mass"
}
```

- `exerciseId`, `contextId` and `bindingId` hold wire IDs (section 6.7):
  `bindingId` is `binding` or null. A custom exercise's selection has null
  `bindingId`, `familyId`, `variantId`, `variantRevision` and `bundleDigest`.
- Version 2 adds `musclePinNamespace`, `musclePinDigest` and `executionSha256`,
  which name the muscle data the app resolved from its catalog.
- `contextRevision`, `bindingRevision` and `variantRevision` are opaque labels.
  A label written as a number and the same digits written as text are the same
  label.
- **A selection is self-contained evidence.** An app MUST NOT check a downloaded
  selection against its own revision history or local IDs; it checks it only
  against itself and its bundled catalog, found by catalog namespace and variant
  ID. A muscle or execution pin that the app cannot resolve means "muscles
  unavailable" for that record. It is never a reason to keep the record aside.

### 7.8 Body versions

- A server MUST keep members it does not know (section 6.4). An app that sends a
  record again MUST NOT drop members it does not know or cannot keep (for
  example `legacy` on a record type where it has no place for it). An app that
  cannot carry them through treats a body that holds such a member like a body
  of an unknown version: it keeps the body aside, marks the record and does not send that
  record. The version 1 app does this.
- A new member that a body holds only when it uses a feature does not raise the
  body version: an app that does not know it keeps that body aside by the rule
  above, and every other body stays as it was. Any other change that an older app
  could not carry through unchanged raises it.
- An app keeps aside a downloaded body whose version it does not know, and marks
  the record. It never applies part of it.

## 8. Push

`POST <api base>/push` with the `Alkion-Epoch` header.
Schemas: [`push-request.schema.json`](sync-protocol/schemas/push-request.schema.json),
[`push-response.schema.json`](sync-protocol/schemas/push-response.schema.json).

### 8.1 Changes

The app sends the current state of each record that changed since its last
accepted version, not a replay of every edit. Several edits to one record travel
as one change.

```json
{
  "changes": [
    {
      "change_id": "6f1d2c3b-0000-4000-8000-000000000101",
      "collection": "bodyweight",
      "id": "2026-03-15",
      "base_version": null,
      "edited_at": "2026-03-15T07:01:00.000Z",
      "kind": "put",
      "body": { "format": "alkion-bodyweight", "version": 1, "date": "2026-03-15", "weight_kg": "72.4" }
    }
  ]
}
```

| Member | Meaning |
| --- | --- |
| `change_id` | A lowercase UUID made by the app for this change. |
| `collection`, `id` | The record. |
| `base_version` | The last version of this record that the app's copy is built on (section 8.2), or null when there is none. |
| `edited_at` | When the user made the last edit in this change. |
| `kind` | `put` (create or edit), `delete`, or `restore` (revive a record the app last saw deleted). |
| `parts` | Optional: `added`, `changed` and `removed` part names. Absent means the whole record. |
| `body` | The full body after the change. A delete carries the last body. |

The epoch travels in the request header, never inside a change.

**Parts are advisory.** A server MAY compute the changed parts itself from the
body and the version it holds, and MUST NOT rely on the list for correctness. A
server MAY ignore `parts` and `base_version` entirely.

**Deletes and restores.**

- A server MUST accept a `delete` for an ID it has never held: it stores the
  record as deleted, with the sent body, so that references from old workouts
  resolve. On a first connection the app sends its locally deleted records this
  way, with `base_version` null.
- To revive a record it last saw deleted, the app MUST send `restore`, never
  `put`. A `put` against a record the server holds as deleted is the server's
  call: it may apply it (the record is live again) or keep the record deleted
  (`superseded`). Either way it answers with its record. Because the app's
  "Use mine" always sends `restore`, it cannot loop against a server
  that keeps deletes.

### 8.2 A change is frozen

- A change ID is bound to the exact bytes of its change. The app writes each
  change in the canonical JSON form of RFC 8785 (JCS), stores those bytes, and
  places them verbatim in the `changes` array of every push that carries the
  change. A server can compare the canonical form of what it parsed, or its
  hash, with what it stored.
- Bodies hold no floating-point numbers and every member name in version 1 is
  ASCII, so the canonical form here is simply: members sorted by name, no
  insignificant whitespace, UTF-8, and strings escaped only where JSON requires
  it (RFC 8785 section 3.2.2.2). A plain serializer that sorts keys and writes
  no whitespace is enough, provided it does not escape non-ASCII characters.
- The app stores a change before sending it and resends the same bytes until it
  gets an answer. An edit made meanwhile waits and becomes the next change.
- **The base of the next change** is the last version the app's copy is built
  on. After `applied` that is the returned version. After `merged` or
  `superseded` the app adopts the returned record, and its version becomes the
  base, unless the record was edited meanwhile: then the app keeps its own
  record, and the next change names the same base as the answered change did.
  Naming the returned version there would tell a merging server that the app had
  seen what the other side changed and had removed it. One limit remains: a part
  the app added in the answered change, and the other side removed before the
  next change, comes back, because the server sees it as newly added.
- **Replay:** a change ID the server already answered, with the same bytes, gets
  the original answer again, with the record as that answer gave it, even if the
  record changed since. Nothing is stored twice.
- **Plain JSON only.** A change is interoperable JSON (RFC 7493): no duplicate
  member names, no unpaired surrogates in strings, and no number that a double
  cannot hold exactly. A server may answer a change that breaks this `rejected`
  with `invalid_body`; it must not store an altered copy.
- **Reuse:** a known change ID with different bytes is answered `rejected` with
  the reason `change_id_reused`. Nothing is stored for it.
- A server MUST remember the change IDs it answered at least for the life of the
  current epoch.

### 8.3 Answers

The server answers 200 with one result per change, in request order:

| Result | Meaning | The app |
| --- | --- | --- |
| `applied` | Stored as sent. | Records the new version. |
| `merged` | Combined with other changes. | Adopts the server's record. |
| `superseded` | The server kept its own state. | Adopts the server's record; the phone's version stays restorable. |
| `rejected` | Not acceptable, with a `reason`. | Keeps its record and marks it with the reason. |

- `record` is the server's current record after the change. It is null only when
  the server holds no record with that ID (for example a rejected new record).
- To tell `applied` from `merged`, a server compares bodies as JSON values (same
  members and values), not as bytes.
- `applied` means the stored record is the sent body, with `deleted` true after a
  `delete` and false after a `put` or `restore`.
- `rejected` is final for those bytes: the app does not send the change again
  until the user edits the record. A network failure or an error status is not a
  rejection (section 12).

### 8.4 Rejection reasons

Reasons are an open set: a server MAY add its own, and the app treats an unknown
reason as a plain rejection. Any rejection MAY carry a `detail` text for the
user. Defined reasons:

| Reason | Meaning | Extra members |
| --- | --- | --- |
| `duplicate` | The server already holds the same data under another ID. | `duplicate_of`: that record's ID. |
| `missing_reference` | The body references a record this server requires and does not hold. | `missing`: list of `{collection, id}`. |
| `not_allowed` | This account may not write this collection or record. | |
| `too_large` | The change is over the server's limits. | |
| `invalid_body` | The body does not match its format, or the format version is unknown to a server that checks. | |
| `change_id_reused` | A known change ID with different bytes. | |

A server-specific example: `catalog_check`, when a server cannot verify a
workout's catalog selection.

After `duplicate`, the app hides its own copy in favour of `duplicate_of` and
keeps its copy restorable.

### 8.5 Order and limits

- A server processes changes in request order. Each change succeeds or fails on
  its own; a request is not one transaction.
- The app sends an exercise, deleted or not, before any workout or split that
  references it. When a change is rejected, the app holds back only the changes
  that depend on it.
- A server that cannot read one change, but can read its change ID, answers
  that change `rejected` with `invalid_body` and goes on. It answers 400 for
  the whole request only when the request is not a list of changes or a change
  has no readable ID. After a 400 on a push of several changes, the app sends
  them one request each; a change that gets 400 on its own is treated as
  rejected `invalid_body`.
- The app keeps every request within the session's limits. It treats a single
  change over `max_change_bytes` as rejected `too_large` without sending it. A
  request over the limits gets 413 `too_large` and nothing is stored. A server
  that still receives a single change over `max_change_bytes` inside an allowed
  request answers that change `rejected` with `too_large`.

## 9. Feed

`GET <api base>/feed?cursor=<cursor>&limit=<n>` with the `Alkion-Epoch` header.
Schema: [`feed-page.schema.json`](sync-protocol/schemas/feed-page.schema.json).

```json
{ "records": [ { "collection": "goals", "id": "…", "version": "v3", "deleted": false, "edited_at": "…", "body": { } } ],
  "cursor": "c-000042", "more": false }
```

- The feed holds every record of the account's usable collections that changed
  since the cursor, each in its latest state, deletions included as records with
  `deleted` true. No cursor means everything, in pages.
- `limit` is a wish; a server MAY return fewer records. `more` true means "read
  again now with the new cursor". The app keeps the last cursor for the next
  cycle.
- The cursor is opaque and bound to the epoch. A server MUST NOT accept a cursor
  from another epoch, and MAY expire old cursors. An expired cursor gets 410
  `cursor_expired`; the app then reads the feed again from nothing, and deletes
  nothing locally.
- **Cursor guarantee.** A server MUST NEVER issue a cursor that skips a change
  committed before it: every change committed before the server produced a
  cursor is either in a page up to the one that returned that cursor, or will be
  returned by reading from it. A counter assigned at commit time works only if
  the server never hands out a value beyond a transaction that has not
  committed yet.
- A record may appear again in a later page when it changed again. The feed
  includes the app's own changes; the app recognises versions it already holds.

## 10. Listing and fetch

### 10.1 Listing

`GET <api base>/listing?collection=<name>&page=<token>&limit=<n>` with the
`Alkion-Epoch` header.
Schema: [`listing-page.schema.json`](sync-protocol/schemas/listing-page.schema.json).

```json
{ "collection": "workouts",
  "entries": [ { "id": "00000000-0000-4000-8000-0000000000a1", "version": "v7", "deleted": false } ],
  "next_page": null }
```

- The listing gives the ID, version and deleted flag of every record of one
  collection of the account, deleted ones included, in pages. `next_page` is null
  on the last page.
- It is not a snapshot: a record that changes meanwhile may be listed at either
  version. The app uses it on a first connection, once a day while connected,
  and from Sync now, to find anything the feed missed.
- The app lists only the collections the session names. A collection that
  leaves the session is not listed, and its records are not reported missing.
- When a collection appears in the session that was not there before, the app
  lists it in that same cycle. A feed may leave out changes made while the
  caller could not read a collection, so the listing is how they arrive.
- A `page` token the server does not recognise gets 400 `invalid_request`; the
  app then lists that collection again from the start.

### 10.2 Fetch

`POST <api base>/fetch` with the `Alkion-Epoch` header. It downloads named
records, for example those the listing showed and the phone lacks.
Schemas: [`fetch-request.schema.json`](sync-protocol/schemas/fetch-request.schema.json),
[`fetch-response.schema.json`](sync-protocol/schemas/fetch-response.schema.json).

```json
{ "records": [ { "collection": "workouts", "id": "00000000-0000-4000-8000-0000000000a1" },
               { "collection": "bodyweight", "id": "2026-03-15" } ] }
```

```json
{ "records": [ { "collection": "workouts", "id": "00000000-0000-4000-8000-0000000000a1", "version": "v7", "deleted": false, "edited_at": "…", "body": { } } ],
  "missing": [ { "collection": "bodyweight", "id": "2026-03-15" } ] }
```

- A request names at most the session's `max_fetch` records. A longer request
  gets 413 `too_large` and returns nothing.
- The answer returns each record the server holds, deleted ones included, in
  the usual envelope, and lists in `missing` every requested record it does not
  hold. A record of a collection the session does not name is reported missing.

## 11. Epoch

- The epoch is an opaque string of printable ASCII, at most 64 characters.
- A server MUST change its epoch whenever its data is restored from a backup or
  reset, or otherwise goes back to an earlier state (for example an in-memory
  server that restarts).
- The session document returns it. Every push, feed, listing and fetch request
  carries the epoch the app holds in `Alkion-Epoch`.
- A server checks sign-in and permission first, then the epoch.
- A request with another epoch, or with no `Alkion-Epoch` header, gets 409
  `epoch_mismatch` with the current `epoch`, and the server changes nothing: no
  change of that push is stored.
- The app then forgets its cursor and last-seen versions for that server and
  treats the next cycle as a first connection. Changes that were waiting or sent
  but unanswered are retired (the app keeps them in its history), and their
  records go out again as new changes, under new change IDs, with no
  `base_version`. Nothing local is deleted. As on every first connection
  (section 15), a record the app holds deleted does not go out as a `delete`
  when the server holds it live: the app takes the server's copy.

## 12. Errors

Every API call that fails answers one shape
([`error.schema.json`](sync-protocol/schemas/error.schema.json)):

```json
{ "error": "epoch_mismatch", "message": "The server's data was restored.", "epoch": "e-2026-12-22-b" }
```

`message` is optional text for the user; `retry_after` (seconds) is optional. The
`error` code decides; the status gives the class. Sign-in calls use the OAuth
error shape (sections 4.2 and 4.6).

| Status | `error` | Meaning | The app |
| --- | --- | --- | --- |
| 400 | `invalid_request` | The request is malformed. | Final for that request. |
| 401 | `unauthorized` | Not signed in: token missing, expired or revoked. | Refreshes once; then pauses with "Sign in again". |
| 403 | `forbidden` | Signed in, but this account is not allowed on this server. | Pauses and tells the user the account is not allowed here. Signing in again does not help unless the user picks another account. |
| 403 | `account_unavailable` | The server cannot find exactly one data set for this account. | Pauses and shows the message; tries again on Sync now or the next start. |
| 404 | `not_found` | Unknown path or version. | Reads discovery again; if that fails, final. |
| 405 | `method_not_allowed` | A known path called with the wrong method. | Final for that request. |
| 409 | `epoch_mismatch` | The epoch changed, or the header was missing (section 11). | Treats the next cycle as a first connection. |
| 410 | `cursor_expired` | The cursor can no longer be read (section 9). | Reads the feed from nothing. |
| 413 | `too_large` | The request is over the limits. | Reads the session again and sends less. |
| 429 | `rate_limited` | Too many requests. | Retries later. |
| 500, 502, 504 | `server_error` | The server failed. | Retries later. |
| 503 | `unavailable` | Temporarily unavailable. | Retries later. |

- **Retry later:** network failures, timeouts, 429 and 5xx. The app waits longer
  after each failure, at most fifteen minutes, honouring `Retry-After` or
  `retry_after`, and returns to normal after a success.
- **Sign in again:** 401 after a failed refresh.
- **Not allowed:** 403 `forbidden`, shown as its own message, distinct from
  "Sign in again".
- **Final until something changes:** 400, 404 after a new discovery, and
  unknown 4xx codes.
- A server may check the sign-in before the path, so an unknown path can
  answer 401 to a caller that is not signed in and 404 to one that is.
- A reused change ID is not an error status: it is a per-change `rejected`
  answer (section 8.2).

## 13. What a server must do, and what it may ignore

| A server MUST | A minimal server MAY |
| --- | --- |
| Serve discovery, session, push, feed, listing and fetch as above. | Offer only `none` sign-in. |
| Accept a `delete` for an ID it has never held, and keep the record deleted. | Treat a `put` against a deleted record as a revival. |
| Change the epoch on any restore or reset, and refuse a mismatched epoch with nothing written. | Ignore `parts` and `base_version`: "last arrival wins" is a valid policy. |
| Bind each change ID to its bytes: replay returns the original answer; reuse is rejected. | Answer every acceptable change `applied`. |
| Never issue a cursor that skips a committed change. | Never expire cursors. |
| Return deletions in the feed and keep deleted records readable. | Keep every record forever. |
| Return a record's current state with every answer that has one. | Return pages of any size, down to one record. |
| Store bodies unchanged, including unknown members and opaque objects. | Not check bodies at all. |
| Accept references to deleted records. | Accept references to records it does not hold. |
| Give a new version to every stored state. | Use a counter as version. |

## 14. The smallest possible server

One process, one account, no sign-in, data in memory or in one JSON file:

1. Discovery: `methods: ["none"]`, `api: {"1": "alkion-sync/v1"}`.
2. At start, pick a random epoch. If data is in memory only, a restart then
   changes the epoch, as it must. If data is in a file, keep the epoch with the
   file and pick a new one whenever the file is replaced.
3. Session: account `default`, all six collections writable, generous limits.
4. On every push, feed, listing and fetch request, compare the `Alkion-Epoch`
   header with the current epoch. If it differs or is missing, answer 409
   `epoch_mismatch` with the current epoch and do nothing else.
5. Keep a counter. Push: for each change, look up its change ID; if known,
   compare the canonical bytes and replay or reject; otherwise increase the
   counter, store the body with `deleted = (kind == "delete")`, version and feed
   position both set to the counter, remember the change ID with its answer, and
   answer `applied`. A `delete` for an unknown ID is stored like any other
   change: a new record, deleted.
6. Feed: return records whose feed position is above the cursor, lowest first;
   the new cursor is the highest position returned (or the old cursor if none).
7. Listing: all records of the collection, in one page.
8. Fetch: return the named records it holds, deleted or not, and list the rest
   in `missing`.

This server does no conflict handling at all, and the app still converges
against it.

## 15. What the app does, as far as a server author needs it

- **One cycle at a time:** refresh the token if needed, read the session, push,
  read the feed, record the result. Triggers: a workout finish, app start and
  resume, an edit (a few seconds after the last), the connection coming back,
  every five minutes while the app is open, and Sync now. Nothing runs while the
  app is closed in this version.
- **First connection:** the app first lists what the server holds, for the
  collections the session names. On an empty server it sends every record of
  those collections, whatever its age, deleted records included (as `delete`
  with no `base_version`), exercises first. When both sides hold data, a record
  with the same ID is the same record and is sent only if it differs; everything
  the phone lacks is fetched. Derived IDs (section 6.7) make the same catalog
  exercise, goal or weigh-in the same record on every device. The result is the
  union; no delete comes out of a first connection.
- **IDs:** the app translates its local IDs to wire IDs when it sends, and back
  when it downloads.
- **Missing on the server is never a delete.** A record the app once synced and
  no longer finds is kept and marked; the user can send it again.
- **The server decides.** The app adopts `merged` and `superseded` answers and
  downloaded records. The version it loses stays restorable on the phone.
- **Checking downloads.** A body that does not match its format, or of a version
  the app does not know, is not applied; the record is marked and the rest of
  the page applies. A record whose references are not on the phone yet waits
  until they arrive. Selections are checked only against themselves and the
  bundled catalog (section 7.7); unresolved muscle data never holds a record
  back.
- **Records with local work are not overwritten.** A record with a waiting or
  unanswered change, or open in an editor, keeps its local state until the answer
  to that change settles it. A workout in progress is never changed.
- **Another account or server:** the app asks once before merging the phone's
  data into it.

## 16. Formats and checking

The schemas (JSON Schema 2020-12) and examples live in
[`sync-protocol/`](sync-protocol/schemas/): one schema per message and per
collection body, each with valid and invalid examples. Check them with:

```sh
node docs/alkion/sync-protocol/validate.cjs
```

It needs the `ajv` package (version 8) where Node can find it, for example on
`NODE_PATH`. An example named `<schema>.valid.json` must pass its schema and one
named `<schema>.invalid.json` must fail it.
