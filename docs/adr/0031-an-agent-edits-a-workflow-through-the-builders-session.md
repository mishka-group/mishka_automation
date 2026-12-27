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
   What the workflow's Settings tab holds is no part of it (2026-12-25): the run mode, the run limit
   and the like stay as they are, and the answer's `left_out` says so for each that was sent.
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

## Amendment (2026-12-14): the builder connects an agent in a dialog

Every editor (a page, a layout, an error page, a component and the workflow builder) connects an
agent in a guided dialog, "Connect an agent", opened from the Assistant tab's banner or by itself
the first time agents go on: turn on, pick the agent, sign in through the browser or make a key
here, copy the setup and test it. The document's waiting decision cards are answered in the
Assistant tab too.

- **The builder draws it, Automation answers it.** The builder fires five events
  (`MishkaCmsBuilder.AgentConnect`) and names no Automation module; with no plugin the dialog says
  no MCP hub is installed. Automation answers each in its own hook:
  - `"builder:agent:connect"`'s `guide` (`Hooks.BuilderAgentConnect.guide/3`): the editor's MCP
    (`content`, or `dev` in the workflow builder), every agent with its browser lines, whether the
    person may make a key (`AccessPermissions` on `HubClient.keys/0`), the tips that hold here
    (the change tool's rule: asks first, or only a person; a site user's read only sign-in; "your
    key acts as you"), and the topics to follow;
  - `"builder:agent:key"` (`Hooks.BuilderAgentKey`): a key for the person on that MCP, by
    `HubClient :issue` or `:master_issue` through `Scope.create/5`, so the key policy, the site and
    `HubWrites` decide as on the hub page; the token is shown once with the agent's key lines;
  - `"builder:agent:cards"` (`Hooks.BuilderAgentCards`): `Wait :document_cards`, the open hub cards
    whose call named the document (`decision.about.id`, written by `Hub.Call`) that the person may
    answer, by the deck's own rule (`actor_present()` plus `Preparations.MayAnswer`);
  - `"builder:agent:answer"` (`Hooks.BuilderAgentAnswer`): `Wait :answer` as the person, with the
    Decisions page's answer maps; a payload in an agent's context is refused before anything;
  - `"builder:agent:status"` (`Hooks.BuilderAgentStatus`): a broadcast of the person's browser
    sign-in or hub call since the test began turns it "Connected", with no query.
- **A person answers, never an agent.** The same rules and actions as Decisions: `MayAnswer`,
  `OwnHubCard`, `agent_rules :person`, `AnswerShape`. A refusal needs the person's words
  (`AnswerShape`), so the dialog's Reject waits for them; the reason chips are the deck's.
- **Live with no polling.** An editor with agents on follows `Topics.cards/1`, and a broadcast
  about any other card reads nothing (`cards: :unchanged`). The dialog's test follows the hub's
  `:created` topics only while it waits, and leaves them once its agent is seen.

Considered and left: sending the person to the hub page to make a key (the owner's brief: the
dialog makes it), polling for the first call, and a note-free refusal (a refusal tells the agent
why, so `AnswerShape` keeps the note required).

### Amendment (2026-12-14): a card a person reads, and who is working now

The owner read the editor's cards as raw arguments. Now:

- **A card says what is asked in words.** `Hub.Call` writes, when it opens the card, what the
  call is about (`Hub.Asked.about/2`: the record's id, section, title by one read of `name`, and
  its editor address through the core's `runtime:document:editor_url`, or the workflow builder's
  own path), the label it names, and the app the agent said it is. The card's title is one
  sentence in the site's language ("“Claude Code” wants to change the page “Home”: Add hero"); the
  editor shows its own, "this draft", in the person's language (`Hub.Asked.here/1`), with who asks
  (`Hub.Asked.who/1`: "Claude Code · key claude-code-builder-9f71"), when, and the arguments under
  a closed Details.
- **The app comes from the agent.** `Hub.ClientApp` reads MCP `clientInfo` (from `initialize`, or
  the newer `_meta` `io.modelcontextprotocol/clientInfo`) at the hub's door and keeps it on
  `HubClient.app`, written only when it changed, so a call costs no write. The connect guides'
  agent names label a known client.
  An agent may say any name, so (2026-12-27) every page that draws the card says under the title what
  the call came with: the key or the sign-in, and the person it acts as, named for the one who reads
  (`MishkaAutomationWeb.Decisions.Asker`). The agent's own word is cleaned, cut and can't write that part.
  Several agents may share a key, so a card names the app of its own call's session (2026-12-27). The hub still
  keeps no session: the `mcp-session-id` it gives with the answer to `initialize` holds the app, signed for that key,
  and comes back with every later request. A call whose session named no app, or that has no session, is taken all
  the same, and its card names the key alone. `HubClient.app` is the last app the key heard of, for the key's page.
- **Each side links the other.** A builder card opens its page on Decisions in a new tab; the
  Decisions page opens the document's editor from the stored address, a local "/" path only.
- **The activity row asks the hub through an event.** The builder fires `builder:agent:about` for
  a row's details and `Hooks.BuilderAgentAbout` answers the MCP and its address, the key's page on
  the hub and its calls today (one count). The builder does not depend on Automation; with no
  answer it shows what presence knows.
- **A revoked key leaves at once.** `HubClient :revoke` runs `Changes.HubLeaveEditors`, which asks
  the builder's agent presence to forget that client after the transaction, so no editor shows it.

Considered and left: writing the sentence in the builder from the tool's arguments (the builder
would learn every tool's shape; the hub already knows it), and a per-call write of the app (one
write a call for a value that seldom changes).

## Considered and left

- *Each canvas form as its own derived tool.* There would be 24 tools that each change one corner,
  with no undo step of their own and no dry run. One `workflows.apply` with ops and a dry run is
  what the page builder's agents use too.
- *`workflows.draft` writing around the builder with a stale check only.* That still leaves a
  person's open builder behind, and only a page reload would bring it in.
