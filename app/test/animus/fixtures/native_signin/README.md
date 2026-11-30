# Native sign-in replay fixtures

These files replay real provider replies to the in-app sign-in
(`lib/animus/adapters/native_sign_in.dart`). Nothing in them is invented.

## Source

Each fixture comes from one capture of the isolated qualification harness:
pinned Authentik 2026.8.5 behind no edge, synthetic accounts only, driven by
the harness's Python mimic of this client (Animus native sign-in plan, task
T1, 2026-11-30). The harness passed every capture through its allow-list
redactor and a mandatory gate before it left the harness:

- hosts became `identity.example.test`, the client `test-client`, the flow
  slug `test-flow`;
- `state`, `nonce`, `code_challenge` and the code became `state-1`,
  `nonce-1`, `challenge-1` and `code-1`, consistently inside every encoded
  `next`, `query` and `to`, so the captured redirects still match byte for
  byte;
- every other string became `redacted`, and cookie names became `cookie-N`
  with their attributes kept (an `Expires` with commas, `Max-Age`,
  `HttpOnly`, `SameSite`, `Path`);
- the gate found no fixed private string, no UUID and no 32-hex value.

| Fixture | Capture | sha256 prefix of the capture | Exchanges kept |
| --- | --- | --- | --- |
| `happy.json` | happy | `5eb63489c17160a5` | 8 of 11 |
| `wrong-password.json` | wrong password, then the right one | `aca71ff1f9529af9` | 9 of 12 |
| `wrong-code.json` | wrong code, then the right one | `80db7634b3f7223a` | 9 of 12 |
| `notice-outside-group.json` | notice, account outside the group | `6a9a01e5c78b6c13` | 6 of 7 |
| `notice-over-300s.json` | notice, code sent after 300 s | `2a0a9f2d04916fd7` | 6 of 7 |
| `no-device.json` | account with no TOTP device | `60a78504ceb980af` | 4 of 5 |
| `inactive.json` | deactivated account | `6ad823cd41c564e1` | 3 of 4 |
| `rollback-first-prompt.json` | rollback blueprint, first Prompt | `88b2d7dbf3599e43` | 2 of 3 |
| `reforward.json` | forward blueprint re-applied | `212d4716b7240cd1` | 8 of 11 |
| `happy.trace.json` | the harness mimic's own structural trace of the happy run | — | 8 of 11 |

## Transformation from the capture

Done once, mechanically, for every capture:

1. Kept only the `authorize` and `executor` exchanges, the requests this
   client sends. Discovery, token and JWKS are the SDK's; host tests serve
   them from the synthetic `auth_fixture.dart`.
2. Kept, per request, `method`, `url`, `header_names` and `body_keys`; per
   reply, `status`, the `content-type`, `location` and `set-cookie` headers
   and the JSON body. A non-JSON body (every capture's was empty) became
   `null`.
3. Renamed the placeholder `cookie-2` to `authentik_csrf`, its public
   Authentik name: the harness records list the cookie names in the same
   order (`cookie-1` session, `cookie-2` CSRF, `cookie-3` user switching), and
   the client must see that name to send `X-Authentik-CSRF`. The other
   placeholders stay.
4. `happy.trace.json` is the `authorize` and `executor` slice of the mimic's
   trace, unchanged. The Dart trace must equal it.

## Mutations in tests

Negative cases the provider was not seen sending (a 200 login page, another
origin, `%2F` in the slug path, two `next` values, an error callback, a
denial at another step, more than 12 hops, an oversized reply, a Secure or
deleted cookie) are built in the tests from these captures by changing one
field, and say so where they are built. Expected `quote_plus` values come
from Python's `urllib.parse.quote_plus`.
