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

## Waiting upstream

The host's sign-out raises with AshAuthentication 5.0.0-rc.22 once `HubClient` is an authenticated
resource with tokens off (`FRICTION.md`). The fix is filed as team-alembic/ash_authentication#1282,
not released; until it ships `HubClient` names core's token resource with tokens still off, so the
sign-out passes over it (ADR 0034). Drop that `tokens` section once a release with the fix is in.

## On a local database, once

Run the host's codegen (`mix ash.codegen hub_keys_on_api_key_strategy`, then `mix ash.migrate`).
Old key clients have no key row, so they can never sign in again. `HubClient` has no destroy
action; delete them with SQL in the host (their call-log rows keep, with `client_id` set to null) and make the
keys again:

```bash
mix run -e 'MishkaCms.Repo.query!("DELETE FROM mishka_automation_hub_clients WHERE kind = $1", ["key"])'
```

## Not done

- G2 (GitHub secret scanning) is the owner's step; `TODO.md`.
