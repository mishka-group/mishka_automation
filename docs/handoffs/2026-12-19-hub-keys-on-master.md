# Handoff: hub keys on AshAuthentication's api_key strategy reach master (2026-12-19)

The keys lane (`docs/handoffs/2026-12-18-hub-keys-ash.md`, ADR 0034) is rebased onto master and
pushed; its worktree and branch are gone.

## Done

- Rebased over master's newer hub work, keeping both: `HubClient` has `AshAuthentication` and
  `GuardedStruct.AshResource`, `list_mode` stays and `key_hash` goes; the door's 401 keeps the
  group's own metadata address and adds `error="invalid_token"` when a key was sent; the Limits
  settings list both the tool list budget's empty value and the rotate overlap.
- AshAuthentication's sign-out fix is filed (team-alembic/ash_authentication#1282), not released;
  rc.22 is still the newest. Until it ships, `HubClient` names `MishkaCmsCore.Accounts.Token` with
  tokens off, so a person's sign-out passes over the key clients (`hub_client_test`).
- Two hub tests fixed: the emptied leave-outs test picks the smallest extension; the Calls tab
  test waits on `render_async/1` after Show older calls (`--repeat-until-failure 50`).
- The :4030 host ran `mix ash.codegen hub_keys_on_api_key_strategy` and `mix ash.migrate`; the old
  key clients were deleted. Making, rotating and revoking a key work on the hub page as a master,
  with no error in the server log.

## Open

- Drop the `tokens` section of `HubClient` once a release with #1282 is in `mix.exs` (`TODO.md`).
- GitHub secret scanning for `mhub_` keys is the owner's step (`TODO.md`).

## Next

- Other hosts on a local database run the same codegen and delete their old key clients once
  (`docs/handoffs/2026-12-18-hub-keys-ash.md`, "On a local database, once").
