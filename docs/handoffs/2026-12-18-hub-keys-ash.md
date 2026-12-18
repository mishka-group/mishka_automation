# Handoff: hub keys on AshAuthentication's api_key strategy (2026-12-18)

Lane A of the owner's F1/F2 plan (F1, G1, G4, G5), on the local branch `lanea/ash-keys` from
`fc362edd` (PR #212's branch). ADR 0034 holds the decisions and the costs.

## Done

- `MishkaAutomation.HubKey` (table `mishka_automation_hub_keys`): one key's sha256 and when it stops.
  `HubClient` signs in through the `api_key` strategy (`:sign_in_with_api_key`), `key_hash` is gone.
- A mistyped key is refused with no query; a good key costs 4 reads.
- Rotate keeps the old key for the site's `automation.hub.rotate_overlap_minutes` (default 0);
  "Stop the old key now" rotates with 0.
- The door's 401 says `error="invalid_token"` when a key was sent; every door answer is `no-store`.
- `Hooks.HubSecretShapes` adds `mhub_` to core's `"agent:secret_shapes"` (core PR #225), so no call
  log or receipt keeps a pasted key.

## Blocked

The host's sign-out raises with AshAuthentication 5.0.0-rc.22 once `HubClient` is an authenticated
resource (`FRICTION.md`, the first 2026-12-18 row of this change). The fix is prepared on a local
clone, not filed. Until it ships this branch must not reach the host.

## On a local database, once

Run the host's codegen (`mix ash.codegen hub_keys_on_api_key_strategy`, then `mix ash.migrate`).
Old key clients have no key row, so they can never sign in again. `HubClient` has no destroy
action; delete them with SQL in the host (their call-log rows keep, with `client_id` set to null) and make the
keys again:

```bash
mix run -e 'MishkaCms.Repo.query!("DELETE FROM mishka_automation_hub_clients WHERE kind = $1", ["key"])'
```

## Not done

- The three cross-site failures `Wait :document_cards` (`document_id`), `HubRule :keep` and a
  `HubMcp` row read in "a site reads its own rows…" were already there at `fc362edd`.
- G2 (GitHub secret scanning) is the owner's step; `TODO.md`.
