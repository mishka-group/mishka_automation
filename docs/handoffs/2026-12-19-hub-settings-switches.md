# Handoff: the Settings page's switches as hub tools, #225 (2026-12-19)

The panel parity pass of Automation: every operation of its admin pages was already a hub tool
but the Settings page's switches, which the page ran through plain functions.

## Done

- `MishkaAutomation.Settings.Switches`, a resource with no table and a tenant, its generic actions
  calling the page's own functions: `:state` (a read: Automation on and why not, the plugins, the
  providers and models, the hooks around a step), `:automation` (`Settings.Switch`), `:plugin`
  (`Installed.set/4`), `:provider` and `:model` (`StandIns.set_provider/4`, `set_model/5`),
  `:pipeline` (`Pipeline.save/3`). Every action takes Automation's settings area; the site is
  `Helpers.FormSite`'s, so a site admin's agent acts on its own site and a master's on the site it
  names. Each switch asks first (`Hooks.AgentActions`); an id the page does not list is refused
  with the ids it takes.
- Tests: `test/mishka_automation/hub/settings_switches_test.exs` (site admin, master, another
  site, a staff member without the settings area), the contract test's rules.
- TODO.md: the Blog and Document `master_*` include line is gone (mishka_blog#99,
  mishka_document#100 list the paths).

## Gotchas

- The main checkout still cannot run `mix test` (FRICTION.md, 2026-12-19): the tests ran in a
  scratch copy with `MIX_TEST_PARTITION=_autopanel` and a fresh `mix ash.codegen setup`.
