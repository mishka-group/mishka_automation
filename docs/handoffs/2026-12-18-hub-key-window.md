# Handoff: the New access key window on a made MCP (2026-12-18)

Branch `fix/hub-key-window`, from master `4b741fb5`, PR #212 (none was open), part of #188. The
main checkout is on this branch; its unstaged `mix.lock` is the owner's and stays out of commits.

## What was wrong

The owner opened New key on the MCP "popon" (key `ooii`, access `staff`) on :4030 and the keys
landed on "Everything" (`all`):

1. The window took the MCP as a default only. A buyer was refused (the error stood on `group`),
   the MCP's search box kept the focus with its text selected, and a retry ended on its first
   option. A master's Site was a choice too, so a key could also move to another site.
2. "It acts as" (`Pickers.people/2`) offered every site user whatever the MCP, and the refusal
   read only "This person may not use this MCP.", after the save.
3. `McpPage.users/1` and `people/2` loaded `:user` on the site's tenant, which drops a master
   (no `site_id`), while `Numbers.by_group` counts distinct `user_id`.

## Done

- `KeyWindow.for_mcp/3` (the MCP page's window): the MCP's name rides in the hidden
  `fixed_group` field; `group_fixed?/1` makes `group` and `site_id` `readonly` (gervaz leaves them
  out of a save and fills them from the defaults), `group_text/1` says "For popon: …".
- `Auth.refusal/2` names why a caller may not use a group (`:not_staff`, `:not_listed`,
  `:site_users_off`, `:open`); `may_use?/2` is `refusal/2 == nil`. `Auth.who_may_use/4` is the
  same rule as an Ash filter on `User` (an unrelated `exists(HubMcpPerson, …)`, the staff
  permissions as in `Settings.Roles.holders/3`).
- `Pickers.key_people/2` is the key form's `load`: `who_may_use/4` for a made MCP, `people/2` for
  a built-in one. The picker reads it again on every open, so an MCP change is followed.
- `Validations.HubGroup.refusal_for/3` and `refused/3`: the sentence by cause, on `user_id`.
  `KeyWindow.person_picked/2` asks it on a pick of the person or the MCP before the first save
  (gervaz shows no `live_errors` after a relation pick: `TODO.md`, FRICTION 2026-12-18).
- `McpPage.users/1` and `people/2`: the rows, then one read of their people by id with no tenant.

## Checks

Format, `compile --warnings-as-errors` (dev and test), credo `--strict` on the touched files.
Tests in a scratch copy `../mishka_automation_e9`, removed after (own `MIX_TEST_PARTITION=e9`, fresh
`mix ash.codegen ci`; the main checkout's ignored migrations hold two `setup` ones):
`test/mishka_automation_web/hub_key_window_test.exs` (9 pass, 8 red on master's code), and
`test/mishka_automation/hub` with every `hub_*_test.exs` and `pickers_test.exs`: 850, the only
failures `content_tools_test.exs`'s 14 from the unstaged lock (mishka-group/mishka_cms_core#223).

## Live on :4030 (master, local-store)

popon's New key: MCP and Site greyed, "For popon", "It acts as" finds no buyer. A key as Admin
and one as the master land on popon; its People tab says 2 and lists both. On the hub's New
access key, a buyer then popon shows "popon is for staff; Buyer1 is not staff. …" at once; a
save is refused with the MCP kept and the focus on "It acts as". No `[error]` or `[warning]` in
the log, no console error. The two test keys are revoked.

## Next

- File the gervaz issue for `live_errors` after a relation pick, then drop the hook's refusal
  (`TODO.md` MCP hub).
- The owner tests the PR; nothing else of this task waits.
