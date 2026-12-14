# Handoff: agents in the workflow builder, stage 17 (#204) (2026-12-14)

Branch `stage17-builder` in the worktree `_wt_stage17`, rebased on master `418c5449` (stage 4).
Not pushed, not merged. Plan #197, issue #204. It needs the sibling `mishka_cms_builder` on
`feat/editor-agents` (stages 15 and 16: `AgentAccess`, `AgentKindDocument`, the KindHost
Assistant tab) as the path dependency. ADR 0031 holds the choices.

## Done

- **`MishkaAutomation.Builder.Agent`** (five generic actions, body in
  `Resources.Actions.BuilderAgent`): each runs the builder's `AgentKindDocument` on the kind
  `automation.workflow` as the caller. So the switch, the held session, Presence, one undo step
  per call, History naming the agent and the autosave are the builder's own.
  - `:read_graph` (`workflows.read_graph`): the draft as the builder holds it, its problems, its
    `stamp` (`draft_revision`) and the ops with the keys each needs.
  - `:apply` (`workflows.apply`): 14 workflow ops (`Builder.AgentOp`), each checked by the canvas
    form a person uses, folded on a copy so later ops see earlier ones, with a `dry_run`. A
    refusal names `ops.<i>.<field>`.
  - `:undo` (`workflows.undo`): one of the agent's own steps by `step_id`.
  - `:read_problems` (`workflows.check`): what stops a publish.
  - `:draft` (`workflows.draft`, re-pointed from `Workflow :save_draft`): a whole draft over the
    stamp read, checked as the Code view checks one, as one `replace` step. A stale stamp gives
    the code `stale` on `stamp` (`Hub.Error`). The draft's `meta` stays the workflow's.
- **Rules in the kind's `check/3`** (`Builder.Document`, for `ctx.agent`): no level raised, no
  limit raised or cleared (an empty limit counts as its default), and step or trigger settings
  must build. Lua keeps `ScriptWriter` and the `Script.Settings` bounds. They hold for raw
  `builder:kind:apply` too.
- **Reload line.** The open builder follows `automation:workflow:<id>`. A draft saved outside its
  session shows "A newer draft…" with Reload (`RunLog.newer_draft/1`). The check runs in a task
  after the session's own save.
- **Tools and skips.** `Hooks.HubTools` declares the four new tools (`needs: @workflows`). The
  reads land in `read`, the rest in `dev` and `all`. `Hooks.AgentActions` skips `Builder.Agent`
  (hand-written) and `Workflow :save_draft`/`:master_save_draft`. The 24 canvas forms keep their
  skip, with the reason now pointing at `workflows.apply`.
- **Connect.** `Hooks.BuilderAgentConnect` names the `dev` MCP for the workflow builder (the
  `content` one for the rest), followed by each agent's first Connect line.

## Tests

- `test/mishka_automation/builder/agent_test.exs` (12): switch off, read, add+set up in one
  call with History, dry run, form refusals by field, undo, check, level and limit refusals
  (raw ops too), a script without the permission and over its limit, a stale draft, another
  site's admin, a master acting on the site.
- `test/mishka_automation_web/builder/agents_test.exs` (5, LiveView): switch off; the agent's
  change on the holder's page and a watching one, History, page Undo; a person's change in the
  agent's read; a whole draft landing and a stale one refused; the Reload line.
- `automation_tools_test.exs`: the catalogue, the groups, and `workflows.draft` through the door
  (refused while off, then kept, then `stale`, then a bad op by field).
- `agent_actions_contract_test.exs` and `builder_agent_connect_test.exs` are updated.
- The hub and builder folders all ran after the rebase: 797 passed. Compile with
  `--warnings-as-errors` and the format check are clean.

## Open

- No Chrome check on :4030 yet (owner rule). Turn agents on in a workflow's Assistant tab, call
  `workflows.apply` from an agent and watch both pages.
- The full suite was not run, only the hub and builder folders.
