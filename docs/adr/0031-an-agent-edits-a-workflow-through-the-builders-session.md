# 31. An agent edits a workflow through the builder's session, while a person turns it on

2026-12-14. #197 stage 17 (#204). Stage 8 (`MishkaAutomation.Hooks.AgentActions`) skipped the
24 `MishkaAutomation.Builder.*` canvas forms, and `workflows.draft` wrote a whole draft with
`Workflow :save_draft` around the builder: a person with the builder open did not see it, could
not undo it, and the next autosave could write over it.

Read before deciding: the sibling page builder's stages 15 and 16 (`mishka_cms_builder` #80,
#81: `MishkaCmsBuilder.AgentAccess`, `AgentKindDocument`, `DocumentSession.apply_ops/4` and
`dry_run/3`, the KindHost Assistant tab), and the research comment "Research 4: MCP and realtime
in the two editors" on #197.

## The decision

1. **Every change goes through the builder's own session.** `MishkaAutomation.Builder.Agent` runs
   `MishkaCmsBuilder.AgentKindDocument` on the kind `automation.workflow`, as the caller, with
   the call's context. So the switch (`AgentAccess`, section `{:kind, "automation.workflow"}`),
   the held session (the `:single` hold, the one everyone with the workflow open follows),
   Presence, one undo step per call, History naming the agent (`context.shared.hub.client_name`)
   and the Keeper's autosave are the ones a person's change goes through. Nothing is written
   beside it.
2. **A person turns agents on per workflow, in its Assistant tab.** While it is off every tool
   of the builder, reads too, is refused with the builder's sentence. The tab names the `dev`
   MCP, whose tools these are, and each agent's line that adds it
   (`MishkaAutomation.Hooks.BuilderAgentConnect`).
3. **The agent's ops are the canvas forms' ops.** `workflows.apply` takes 14 workflow ops
   (`MishkaAutomation.Builder.AgentOp`: add_step, set_up_step, rename_step, move_step,
   remove_step, add_group, set_up_group, rename_group, remove_group, add_pipe, set_up_pipe,
   remove_pipe, set_trigger, set_inputs). Each is checked by the form a person uses (its guarded
   struct, its action, `Typed.ops/4`, the step type's own settings) and made into the builder's
   graph ops. Ops of one call are folded on a copy, so a later op sees what an earlier one
   added. A refusal names the op's place and field (`ops.1.seconds: ...`), and nothing is
   written. `dry_run` answers the draft as it would be, with its problems.
   - *Not the raw graph ops.* `builder:kind:apply` on the content MCP still takes them, so the
     kind's `check/3` keeps the rules below for both.
4. **The kind's `check/3` holds the rules for an agent** (`ctx.agent` set):
   - no group's level goes above where it was, and no new group goes above the workflow's;
   - no limit is raised or cleared (`max_run_seconds`, `step_seconds` where 0 is no limit,
     `max_steps`, `max_cost` where empty is no limit, `max_parallel`, `max_items`, `max_depth`,
     `max_branches`). An empty limit is compared as its default, so lowering it is allowed;
   - step and trigger settings it writes must build, as a publish asks;
   - a script needs the script permission (`ScriptWriter`), and its settings are the same
     guarded struct a person's are (code up to 20,000 characters, `time_limit_ms` 100..10000,
     `memory_mb` 2..64).
   A catch-up (a saved draft brought in) is never the agent's writing and is not checked.
5. **A whole draft keeps to the stamp the agent read.** `workflows.draft` takes the workflow's
   `draft_revision` as `stamp` (`workflows.read_graph` answers it). A newer one refuses the call
   with "is stale" on `stamp`, and the open builder keeps its work. A draft that passes is
   checked as the Code view checks one and lands as one `replace` step, so Undo takes it back.
6. **Publishing stays a person's.** No tool here publishes, and `automation:workflow:publish`
   keeps stage 8's `:person` rule.
7. **The open builder follows its workflow's row.** A draft saved outside its session (any other
   path) shows a line with Reload. The check runs in a task, after the session's own save, so
   the builder's own save never shows it.

## Amendment (2026-12-14): the hub lists every switch

The MCP hub gets an "Open to agents" section: a gervaz table of every document whose agent switch
is on (kind, name, site for a master, who turned it on and when), with a search, a Kind filter,
Turn off, Open in its editor, and "Open to agents…", a searchable, paged picker that turns one on.

- **The builder owns it.** The switch (`MishkaCmsBuilder.AgentAccess`) is the builder's, so the
  table, the form, the policy and the realtime are the builder's too: a `mishka_gervaz` block on
  `AgentAccess`, `MishkaCmsBuilder.OpenToAgents` and the section
  `MishkaCmsBuilderWeb.Live.OpenToAgents`. The builder adds the section to `automation.hub` on the
  core's `"dashboard:page_parts"` (`MishkaCmsBuilder.Plugins.HubOpenToAgents`, a wide `:panel` at
  order 45, after "Servers behind the hub"), the way the hub's moduledoc invites any extension to.
  Automation's code names no builder module for it, and the core gets no new code.
- **A kind's records come from the kind's package.** A workflow is Automation's, so the builder
  asks its new `"builder:agent:documents"` event for a kind's noun, names, sites and editor
  addresses, read as the person. `MishkaAutomation.Hooks.BuilderAgentDocuments` answers for
  `automation.workflow`, scoped as every workflow picker (`Pickers.workflows/2`). The switch's
  `:turn_on` and `:master_turn_on` ask the same event for the one record and refuse a workflow the
  person may not open, or one of another site than the switch.
- **The same policy as the editor.** Every change runs `AgentAccess`'s own actions as the person
  on the page. A site admin (and a master with one site picked) sees and switches its own site's
  documents, and sees a master's switch on a shared component without Turn off; a master on All
  sites sees every site's, each with its site, and the shared components.
- **Realtime both ways, one read per page.** The switch also publishes on
  `builder_agent_access:created` and `:destroyed` (and the site's own topic), which the hub's
  gervaz realtime follows; an open editor follows its document's topic as before. A page of rows
  is one read, plus one read per section on the page and one event per kind for the names.

Considered and left: a tab on the Content MCP and Automation MCP pages (a switch is not one MCP's:
the same switch opens a workflow to `dev` and a page to `content`), and the section written in
Automation reading `AgentAccess` (Automation would then depend on the builder's resource and keep
a copy of its policy).

## Considered and left

- *Each canvas form as its own derived tool.* There would be 24 tools that each change one corner,
  with no undo step of their own and no dry run. One `workflows.apply` with ops and a dry run is
  what the page builder's agents use too.
- *`workflows.draft` writing around the builder with a stale check only.* That still leaves a
  person's open builder behind, and only a page reload would bring it in.
