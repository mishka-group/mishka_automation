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

## Considered and left

- *Each canvas form as its own derived tool.* There would be 24 tools that each change one corner,
  with no undo step of their own and no dry run. One `workflows.apply` with ops and a dry run is
  what the page builder's agents use too.
- *`workflows.draft` writing around the builder with a stale check only.* That still leaves a
  person's open builder behind, and only a page reload would bring it in.
