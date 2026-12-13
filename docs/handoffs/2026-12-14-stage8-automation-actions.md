# Handoff: every Automation action is an agent's tool or skipped with a reason, stage 8 (#203) (2026-12-14)

Branch `stage8-own` in the worktree `_wt_stage8`, on master `b1959dd4`. Not pushed, not merged.
Plan #197, issue #203. Needs the core's `feat/agent-actions` (`MishkaCmsCore.Agent.Actions`,
mishka_cms_core#218) as the sibling path dependency.

## Done

- **The plugin.** `MishkaAutomation.Hooks.AgentActions` on `"agent:actions"`, supervised with the
  hub's hooks: every action of `MishkaAutomation` is declared (156 maps, `automation:<resource>:<action>`,
  group `dev`) or skipped with a reason (369 actions). Its moduledoc holds every choice: what is
  left out and why, and each rule. `MishkaCmsCore.Agent.Actions.report/1` says
  `uncovered: [], unknown: [], twice: [], undescribed: []`.
- **The forms.** The 70 resources with no table are decided one by one: the builder's 24 canvas
  windows wait for stage 17 (#204); pick and search boxes and checks that keep nothing are
  skipped; a form over a stored action is skipped and names the action the agent calls; the five
  settings forms whose work is theirs alone (`Settings.LimitsForm`, `JobsForm`, `StandInForm`,
  `Decisions.RulesForm`, `Triggers.DefaultsForm`) are declared with a description each; the six
  computed lists (`MemoryWorkflow`, `StepTypeField`…) are declared.
- **The rules.** `:person` for the hub's own security (keys, MCPs and their people, outside
  servers, sign-ins, tool policies, hub rules, open MCPs, built-in MCP on/off), people and trust,
  cards, publishing, a connection's secret and a webhook's, settings that loosen a limit, and
  every delete for good. `:ask` for a real start, a start from a failed run, a stop, and every
  change of what runs on its own. Reads, drafts and what only narrows (`lower_level`,
  `BlockRule :create`) have none.
- **The loop guard.** `Changes.HubStart` is now on `Run :master_start`, `:start_from` and
  `:master_start_from` too: a master's derived start runs the twin (ADR 0027), which skipped the
  guard before.
- **The levels' ledger.** `LevelChange :record` held the Ash rule "Raise a level or a budget"
  (`:person`), which the hub's context carried into every action that writes a row: an agent's
  workflow create, copy and lowered level failed with `forbidden`. The rule is on
  `Workflow :raise_level` and `:master_raise_level` now; the row's own policy still lets it be
  written only as the `:level_changed` listener.
- **Tests.** `test/mishka_automation/hub/agent_actions_contract_test.exs` (the core's
  `AgentActionsCase`, `summaries: :required`, and the rules) and `agent_actions_test.exs` (per
  area through the door: site admin, another site, staff without the permission, master by the
  `site` option; secrets and keys never in an answer or the call log; the loop guard through
  `automation:run:start` and `:start_from`, for a site admin and a master).
- **Page tests** that assumed only the hand-written tools now search or page to the tool they check
  (`hub_mcps_test`, `hub_page_numbers_test`), use words no summary carries (`catalog_test`,
  `hub_page_test`), a tighter selector (`hub_rules_page_test`), and a budget of their own for full
  lists (`hub_server_test`).

## Open

- TODO.md, MCP hub: a form with no table is a master's tool only (#203); seven stored resources
  without `GuardedStruct.AshResource` (#203 point 3, not built here); the builder's canvas windows
  (#204); the `dev` group is now over its budget too (the #199 line).
- No form was changed, so the forms' LiveView tests are as they were; no Chrome check.
- The full suite was not run; the hub, web and touched files were.

## Gotchas

- A fresh worktree needs `MIX_ENV=test mix ash.codegen setup` (gitignored migrations) and the
  local `mix.lock` copied in (never staged). Run `MIX_ENV=test mix format`: a plain `mix format`
  compiles the dev build (FRICTION.md).
- A derived tool of a resource with no tenant is `open_to: :master`: a site admin gets
  `{:refused, :not_found}` for the settings forms.
- A read the person may not make answers `[]`, not a refusal: the policy is a filter.
- `rule_when` is not read yet (#201), so `Run :start` is a plain `:ask`: a `when: [sandbox: [false]]`
  would let a start that sends no `sandbox` run alone once it is read. A try in the sandbox is
  `workflows.dry_run`, which runs alone.
