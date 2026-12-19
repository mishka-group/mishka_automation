# 34. Hub keys are AshAuthentication API keys

2026-12-18. F1, G1, G4, G5 of the owner's review of the MCP hub; the owner's word: "if we did
manual work do with Ash".

Status: accepted, on master since 2026-12-19. One stopgap waits upstream: `HubClient` names a
token resource only for the sign-out until team-alembic/ash_authentication#1282 ships ("Found on
the way").

## Why

An MCP hub access key (`mhub_…`) was our own code: `Hub.Key.new/0` made a random string,
`Hub.Key.digest/1` its sha256, `HubClient.key_hash` held it, and `HubClient :by_digest` looked it
up. AshAuthentication ships the same idea as its `api_key` strategy, with a key shape a secret
scanner can match and a checksum that refuses a mistyped key before any read.

## The decision

1. **The key is a row of its own, the client is the subject (D1).** `MishkaAutomation.HubKey` holds
   one key's sha256 (`api_key_hash`, sensitive) and when it stops (`retires_at`), with a foreign key
   to its `HubClient` (deleted with it). `HubClient` carries `AshAuthentication` with
   `subject_name :hub_client`, tokens off and one strategy, `api_key` over `has_many :keys`. Core is
   not touched: the key resource has to sit beside its strategy at compile time, and a client (one
   person, one site, one MCP, its rules and limit) is what the hub signs in, not a person.
2. **The shape is the library's.** `GenerateApiKey` (prefix `:mhub`) makes
   `mhub_<base62 of 32 random bytes and the row's 16-byte id>_<base62 crc32>`, matched by
   `\bmhub_[0-9A-Za-z]{60,70}_[0-9A-Za-z]{1,6}\b`. `SignInPreparation` decodes it and checks the
   checksum first, so a key with one changed letter is refused with **no query** (G1).
3. **Liveness stays at the door (D2).** The relationship's filter only carries rotation
   (`is_nil(retires_at) or retires_at > now()`). Revoked and ended stay on the `HubClient` and are
   judged by `Hub.Auth`, so a known but dead key still writes its refused row in the call log, and
   the same check serves OAuth agents and the pages. **Never mount `AshAuthentication.Strategy.ApiKey.Plug`
   on `HubClient`: the only door is `Hub.Auth`.**
4. **No actor runs the sign-in read.** `SignInPreparation` puts AshAuthentication's own context on
   the query, so `AshAuthenticationInteraction` passes for any caller who holds a key. A `policy`
   before that bypass forbids `:sign_in_with_api_key` to any actor (`forbid_if actor_present()`);
   only the door's system call (`authorize?: false`, no actor) runs it. `HubKey` itself is closed to
   every actor (`access_type :strict`, a read is `Forbidden`) but that interaction.
5. **The bad-sign-in limit stays at the door (D3).** It counts only failures, lets a good key
   through from a slowed address, and covers what never reaches an action (no header, a malformed
   one, a token over 8192 bytes, the OAuth JWT way). `ash_rate_limiter` hits on every run before
   the action, so it would stop every agent at 10 a minute; it does not fit.
6. **Rotate may keep the old key a while (D5).** `HubClient :rotate` takes `overlap_minutes`
   (0 to 10080). Unset, it reads the site's `automation.hub.rotate_overlap_minutes` (Settings →
   Limits, default 0). 0 deletes every key of the client; above 0 the live key gets
   `retires_at = now + minutes` and keys whose time has passed are deleted. The page's
   "Stop the old key now" rotates with 0, the way for a key that leaked.
7. **No backward compatibility (D6).** `key_hash` is dropped; old key clients have no key row and are
   deleted by hand on a local database.

## Cost

| | Before | Now |
|---|---|---|
| A good key's call | 3 reads | 4 reads: key, client, person, permissions |
| A mistyped key | 1 read | 0 |
| A well-formed key with no row | 1 read | 1 read |
| A new key | 1 write | 3: client, key, the client's prefix |
| A rotate | 1 write | 3 (delete keys, insert key, update client); 4 with an overlap (delete passed, retire, insert, update) |

`GenerateApiKey` hands the clear key only in the created row's metadata, so the prefix is written
by a second update. An upstream option to hand it to a `before_action` would bring a new key back to
2 writes (`FRICTION.md`).

## Found on the way

AshAuthentication 5.0.0-rc.22 raises on every sign-out of the host once `HubClient` is an
authenticated resource with tokens off: `Plug.Helpers.revoke_session_tokens/3` calls the raising
`authentication_tokens_token_resource!/1` for every resource. The fix (pass over a resource with
tokens off, as `revoke_bearer_tokens/3` already does) is filed as
[team-alembic/ash_authentication#1282](https://github.com/team-alembic/ash_authentication/pull/1282),
not merged or released yet. Until it ships, `HubClient` names core's token resource in its `tokens`
section with tokens still off, so the sign-out finds one and, with no `hub_client` session key,
leaves the session as it was (`hub_client_test`: "a person's sign-out passes over the key
clients"). That one line goes once a release with the fix is in `mix.exs` (`TODO.md`).
