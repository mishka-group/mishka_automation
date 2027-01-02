# MCP hub: security review of the whole CMS surface

The review #205 asks for, of the hub once every CMS section is reachable (#197). It covers
the tools that Automation, the core and the builder give the hub in the suite: 2,023 Ash actions,
1,035 run by a hub tool and 988 skipped with a reason (counted 2026-12-24)
(`test/mishka_automation/hub/coverage_test.exs` prints the table). Reviewed 2026-12-18 on
`fix/hub-key-window`.

`test/mishka_automation/hub/security_review_test.exs` checks every tool at once, so a tool added
later is reviewed by the same test. It fails when a new site action reads past its tenant and
nobody has written its fence below.

## What was checked, and the test that holds it

| Question | Answer | Held by |
|---|---|---|
| Can one site read or write another through a derived tool? | No. The door always runs a site action under the caller's site as the tenant (`Hub.Tool.on_site/3`). No site action of a derived tool writes the tenant attribute (`site_id`). The 22 site reads that bypass the tenant each have a fence, listed below. | `security_review_test.exs` "one site never reaches another"; `agent_actions_test.exs`, per area (refused on another site); `cross_site_test.exs` |
| Is the `site` option a master's only? | Yes. Every one of the tools a site admin finds in the `all` group answers `{:refused, :site}` when it is sent `site` with another site's id, and runs nothing. | `security_review_test.exs` "the site option is a master's only"; `derived_tools_test.exs` "a dry run" |
| Does the Never list hold through `call_tool`, `lua_eval` and an MCP an admin made? | Yes. The verdict is one function (`Hub.Rules.verdict/4`) that the catalogue, `tools/list`, `find_tools`, `describe_tool`, the call and a Lua script all read. | `hub_rules_door_test.exs`; `lua_test.exs` "a tool outside the caller's group"; `hub_row_rules_test.exs` |
| Is a secret in a description, an answer, a dry run or the call log? | No. A sensitive input is left out of every tool's input schema (`Hub.Limits.put/3`). A sensitive field is never in an answer or the call log. A secret sent next to `input` is refused by its name and never logged. | `security_review_test.exs` "no tool's description names a secret input" (every tool); `derived_tools_test.exs` "a sensitive field is never in a description, an answer or the call log"; `call_test.exs` "a secret sent beside input is refused by its name"; `agent_actions_test.exs` "connections" |
| Does a built-in MCP that is turned off answer 404? | Yes, to its keys and its sign-ins. The other site keeps it, and turning it on again lets the key work. | `hub_group_off_test.exs` |
| Can an agent turn the editor's agents switch on for itself? | No. `builder:agent_access:turn_on` is kept for a person (`:person`, the builder's `"agent:actions"` rule). A rule only caps, so no site can loosen it, for a site admin or a master. | `security_review_test.exs` "what stays a person's" |

## Site reads that bypass the tenant, and the fence on each

| Tools | Fence |
|---|---|
| `runtime:*:for_tenant_with_globals`, `runtime:*:get_for_tenant_with_globals` (component, layout, JS hook, stylesheet), `builder:snippet:for_editor`, `builder:page_comment:for_editor`, `automation:skill:for_site`, `automation:skill_category:for_site` | `SiteWithGlobals`: the tenant's rows and the global ones. A `site_id` argument names another site only for a master. |
| `runtime:translation:tenant_read`, `tenant_get` | `TenantContext` and a filter on the tenant: the site's rows and the global ones. |
| `runtime:site:archived`, `get_archived` | Not offered, as every action of a master that names no site (`Catalog.above_site?/1`). `TenantContext` keeps them a master's too. |
| `runtime:page_draft:by_source_page`, `layout_draft:by_source_layout`, `error_page_draft:by_source_error_page`, `accounts:user:picker_read` | The read policy keeps a site user to rows of their own site (`site_id == actor(:site_id)`). Checked by hand for the user picker: a site admin's agent sees no person of another site. |
| `builder:agent_access:listed`, `get_listed` | `BuilderAccess` filters to the documents of the person's site and the shared ones. |
| `automation:hub_rule:archived` | `TenantContext`, `HubRuleScope` and its read policy: the site's rules and All sites'. |

## Findings

1. **Fixed: the kept rules' own rows were derived tools.** `HubRule :kept`, `:every_kept`,
   `:keep`, `:rewrite`, `:put_back`, `:take_away` and `:forget` are the system's, written behind
   `ToolChange :rule`. Their policy refuses every person, so no call could run, but they were
   counted as tools with no reason. `:keep` also bypasses the tenant and takes `site_id`. They are
   now skipped with a reason (`Hooks.AgentActions`), and the test checks that they are no tool.
2. **Fixed: the settings forms and computed lists were master-only tools** (#203). That was not a
   leak, but a site admin's agent could not do what that admin's page does. The forms now carry a
   tenant. Each save refuses a tenant that is not the person's own (`Helpers.FormSite`).
3. **Fixed, builder:** with no `section`, `builder:snippet:for_editor` and
   `builder:page_comment:for_editor` compared `section == nil` in their preparations, so Ash
   warned. They now add no `section` filter when it is missing, and the call answers
   `section: is required` with no warning (`mishka_cms_builder`
   `resources/site_with_globals_scope_test.exs`).
4. **Fixed 2026-12-22 (#186, ADR 0046):** an outside server's `readOnlyHint` is a claim. Its tool is
   a change in every door until a person of the site confirms it, and again once the server changes
   the tool; a `destructiveHint` makes it a permanent change (`hub/read_claim_test.exs`).
   An outside tool's description reaches `find_tools` only after a lead that names the server as
   its writer (`Hub.Servers`, `summary/2`).

   The descriptions inside its input schema say whose words they are too (`hub/servers_test.exs`).
5. **Fixed 2026-12-24 (#186, ADR 0061): a yes belongs to the record as the card showed it.** The
   card is compared when it is answered, when the call runs, and by the write itself; a yes lasts a
   day unless the site says otherwise, and works once (`hub/seen_test.exs`). Waiting cards have a
   limit for one key and for one person (`hub/waiting_cards_test.exs`). A card says which values it
   hides, names people and permissions by their words, and quotes what an agent wrote
   (`tools/handed_test.exs`, `hub/card_values_test.exs`, `hub/readable_cards_test.exs`).

6. **Fixed 2026-12-26: a second reader's list.** A key's rule follows the rule of making the key
   (`Validations.HubActsAs.may_give?/2`, `hub_row_rules_test.exs`), and so does raising its calls a
   minute (`hub_client_test.exs`). Every message of a signed-in caller is counted
   (`Hub.Call.message_room/3`, `hub_strict_door_test.exs`). An agent's sign-in ends with its
   person's other sessions, by the core's event `auth:account:signed_out`
   (`Hub.SignIns`, `hub/sign_ins_test.exs`). Rotates of one key at the same
   moment leave one (`hub/rotate_race_test.exs`). An outside tool whose name, input or choice
   cannot be shown as it is stays out, and its other words are shown without hidden letters
   (`Hub.Servers.Definition`, `hub/servers_test.exs`). A request has one time limit for its whole
   answer (`StepType.Net`, `step_type/net_request_test.exs`). A warning about something that could
   not be built or written names the kinds of its errors (`Hub.Error.Raised.kinds/1`).

## The wider surface, read on 2026-12-19

The doors around the tools, read in the code on local `master` (`3d1f300e`). No new finding;
each row names the code and the test that holds it.

| Checked | Finding | Held by |
|---|---|---|
| Keys | A key is kept only as its SHA-256 digest (`Hub.Key`) and looked up by it; a bearer of more than the longest key's bytes is refused before any read. A key works only while it is live (not revoked, not ended), its person is still of its site (or a master), its maker still holds the permission to make it and every permission the person has, and the person may still use its MCP (`Hub.Auth.caller_of/2`). Failed sign-ins are counted per site and address, then slowed. | `auth_test.exs`, `site_user_keys_test.exs`, `mcp_access_test.exs` |
| Roles and rules (#193) | One verdict (`Hub.Rules.verdict/4`) for the catalogue, `tools/list`, `find_tools`, `describe_tool`, the call and Lua; a rule only caps and the strictest wins (ADR 0023); a key's and an MCP's rules are `HubRule` rows read with the caller. | `rules_test.exs`, `agent_rules_test.exs`, `kept_rules_test.exs`, `hub_rule_case_test.exs` |
| Open MCPs | An open MCP runs as nobody (ADR 0024): only the tools its form ticked, arguments cut to what it opened (`Hub.Open.arguments/2`). Calls are counted per address (IPv6 by its /64), per MCP, per site and per node (`Hub.OpenLimits`), each ceiling capped for a master. The host reads the client's address behind its proxies (`plug RemoteIp`), so one address is one caller. The open log keeps only short scalar, non-secret arguments. | `open_mcp_test.exs`; open: counts in one node's memory (TODO.md, #188) |
| OAuth sign-in | A redirect address is checked against the client's registered ones (Ash AI's `Authorize`); a body is at most 16 KiB with bounded parameters; registration is 5 an hour per address and off unless the site opened it; refresh tokens rotate and are kept as digests. | `test/mishka_automation_web/hub_oauth_test.exs` |
| Outside servers | Only https (http only for a developer's `private_hosts`), no sign-in or fragment in the address, never an address inside the network (checked as each connection is made, every address a name resolves to), redirects never followed, answers capped at 4 MiB, each listed tool checked as a `Definition`. An outside answer reaches a model as data, under a lead that names its server. | `servers_test.exs`, `read_claim_test.exs` (what a server says of its own tool, finding 4) |
| An API as tools (#366, ADR 0083) | The scheme, host and port of a call are the row's, never the description's or an argument's; the path and query are set as fields of that address with every value encoded, and a value that holds a "." or ".." part, also behind an encoding, is not sent. No redirect of a call is followed. The key goes to the service's address only: the description is read without it unless it is at the same origin. A header the hub sets is no input, nor is what the address's own query says. The description is capped (16 MiB, 2,000 operations, 50,000 parts a tool), read one at a time on a node in a process of its own that ends at 300 MB (texts counted) or 20 seconds, with no atom made and no reference out of it followed. Which operations of a long one are tools is a person's pick, no agent's. | `servers/open_api_call_test.exs`, `servers/open_api_description_test.exs`, `open_api_server_test.exs` |
| Body parser | The hub's own parser reads at most 1 MiB to `/mcp/<group>` and answers a body that is not JSON with `-32700`, with no `rescue`. | `test/mishka_automation_web/hub_body_parser_test.exs`, `message_test.exs`; open: the host does not list it yet (TODO.md, MCP hub) |
| Code mode (Lua) | A script runs in Automation's sandbox (own process, the site's time and memory, an instruction budget, no `os`, `io`, `load` or `require`), and each `hub.call` passes the door as the script's caller, so Never, Ask first, the `site` option and the call log hold for every inner call. The script counts as one call. | `lua_test.exs`, `lua_surface_test.exs`, `lua_sections_test.exs` |
| Knowledge (#240) | `knowledge.search` and `knowledge.ask` read through the one door of search (`Knowledge.search/3`) as the key's person on the call's site, so the pieces' own read policy filters before ranking: a site user finds only their site's notes and their projects', a master the site the address or its `site` option names, never across sites. `knowledge.save` is the note's own `KnowledgeNote :add` (`:master_add` for a master), a change a read-only key never has; its risk asks first until a site lets it run alone, except for a note only its person reads (`Hub.AloneWhen`), and the note waits for a person while the memory's `bot_notes_wait` says so (`added_through: :agent`). | `knowledge_tools_test.exs`, `search_leaks_test.exs`, `knowledge/script_api_test.exs` |
| The call log | Arguments are kept only as up to 16 short scalar values whose names are not a secret's (`Redactor.secret?/1`); a sensitive field is dropped from every answer; an asked call's arguments wait sealed. A script (`lua_eval`) is kept sealed for its drawer, with keys and addresses written over, and never leaves on a PubSub message. | `call_test.exs`, `security_review_test.exs` |
| A keyed call (#273) | A key is looked at only after every check, so a caller who lost a tool learns nothing by sending an old key. It stands for one person, tool and input on one site; anything else is refused as `key_reused` with nothing of the first call. The kept answer is sealed, and no person, a master too, reads a claim. A claim that cannot be written runs nothing. | `call_key_test.exs`, `call_key_race_test.exs`, `cross_site_test.exs` |
| The builder's assistant (#323) | Its run may call four tools as the person who asked. `workflows.apply` is the one write of a sandbox run, only while the answer it belongs to works, only on that answer's document and only through the page of that person (`Builder.Door`, `Resources.Actions.BuilderAgent`); any other call of that run to the builder is refused. The site's rule for `workflows.apply` is read before a model is asked. `ai/assistant_test.exs`. |
| `workflows.step_types` (#323) | A read of the site's step types, the tools and the events its person may read of. A site user's own site, whatever tenant is named. `builder/step_search_test.exs`. |
| Agent steps (#260) | An `ai.agent` step calls a tool only through the door, as the person who started the run, on the run's site (`Hub.Caller.builder/1`, `Hub.Call.verdict/3` then `Hub.Call.run/4`), so Never, Ask first, the `site` option and the call log hold; a run started from outside acts as the workflow's owner, and one with no person to act as runs no tool. The model sees only the tools the step lists and the person may use; a made-up name is told unknown. A tool that asks first, one in `ask_before`, or one the level holds (`Trust.Gate.of_tool/1`, as it holds a "Use a CMS tool" step) waits on a Tool review card that only a person who may answer the run's cards on its site answers. A sandbox run calls read tools only. `AgentTurn` rows are written only by the engine and read by Usage's readers of their site. | `scenarios/ai_agent_workflow_test.exs` (another site's person cannot answer; a level 2 outside tool asks; a plugin refusal; an unknown tool); `ai/agent_test.exs` |
| Never allowed (#300) | What a site never allows its workflows (`BlockRule`) is part of the door's verdict for every call a run makes: an agent's tool, a tool step, a script, and a call over HTTP that carries the run's signed `x-mishka-origin`. No level and no approval changes it; when the rules cannot be read the call is refused. A client from outside a run is not held by it, only by the hub's own rules, and the page where a rule is made says so. Every road tried is in `ai-security-review.md` |
| A rule holds for the act (#302) | Some acts have more than one name: `runs.start`, `automation:run:start` and the step type `flow.subflow`. Never allowed, the hub's rules and the Library's choice read one table (`Hub.Rules.Names`), so a rule on one name holds for all of them, and the form, the drawer and the tool's page say which. `rule_names_test.exs` walks the catalogue, the step types and the script functions and fails on a second name nobody decided on. `workflows.dry_run` and `automation:run:start_from` are acts of their own |

## Plugin gates fail closed (2026-12-21)

Found by the check of #260: a `"automation:ai:tool:before_call"` plugin that raised stopped the
installer's chain and the call went on with the data unchanged, so a refusing plugin after it
never ran and the write went through. `"hub:checks"`, `"hub:rules"`, `"hub:open_gate"` and
`"automation:ai:before_call"` (the budget gate's event) had the same gap. Each gate now runs its
plugins one by one (`MishkaAutomation.Helpers.Chain`, the installer's rules), so a plugin that
raises or answers no reply stops the chain with its name, and the gate refuses or holds. The
installer's own `raised:` answer names no plugin. Every `Hook.call` of the repo was read on
`master` (`c3df5a07`); the ones that decide something:

| Event | Where | A plugin raises | Its plugins cannot run | Held by |
|---|---|---|---|---|
| `automation:ai:tool:before_call` | `AI.StepType.Agent.Tools`, through the site's pipeline (`Engine.Hooks.call/3`: a package the site switched off is skipped) | refused, "Refused: a plugin failed: <plugin>", also for a call that would have asked; `{:refuse, x}` with no sentence refuses too | refused | `scenarios/ai_agent_workflow_test.exs` "a plugin of the tool fence that fails" |
| `automation:ai:before_call` | `AI.Call`, the installer's chain | held, "Held: a plugin failed: <plugin>", nothing sent, no usage row | held | `ai/call_test.exs` "a plugin that raises before a stopping one" |
| `hub:checks` | `Hub.Call`, the installer's chain | refused, `{:check, sentence}` naming the plugin, also for a call that would have asked | refused | `hub/call_test.exs` "a check that raises before a refusing one" |
| `hub:card` | `Hub.Call`, the installer's chain | refused, `{:check, sentence}` naming the plugin, and no card opens (#215) | refused | `hub/theme_tools_test.exs` |
| `hub:rules` | `Hub.Rules.of/1` | one rule in their place: every tool Never on the site, its line naming the plugin | the same | `hub/rules_test.exs` "a plugin that raises before the others" |
| `hub:open_gate` | `Validations.HubMcpOpen` | the save refused, naming the plugin | refused | `hub/open_mcp_test.exs` "a plugin on hub:open_gate that raises" |
| `automation:step:before_run`, `automation:step:after_run` | `Engine.Hooks` | the step fails (unchanged) | the step goes on (unchanged) | `engine/step_hooks_test.exs` |
| `automation:run:before_start` | `Engine.BeforeStart` | the start refused (unchanged) | the run starts (unchanged) | `engine/` |
| `automation:guard:check` | `Guard.Limits`, through the site's pipeline | the message is held for a person, "A check of it could not run, so a person looks at it first." | the same | `guard/limits_test.exs` "holds with its own sentence, and one that raises or answers anything else holds too" |
| `automation:guard:reader` | `Guard.Reader`, through the site's pipeline | it answered nothing: the model is asked, and its answer is checked | the same | `ai/outside_reader_test.exs` "that raises answers nothing" |
| `automation:lessons:pick` | `Learning.LessonReach`, through the site's pipeline | the lessons stay as they were: each was approved by a person, and a plugin adds and rewrites none | the same | `learning/lesson_reach_test.exs` "that raises leaves the lessons as they were" |
| `automation:step:confidence` | `Trust.Gate.sure?/3` | not sure, so the gate holds (data keeps `sure: false`) | the same | closed by its data |
| `knowledge:item:before_index`, `knowledge:note:before_save`, `knowledge:space:before_swap` | `Knowledge.Index`, `BeforeSave`, `Embedding` | skipped or held for a person (`raised:`) | the same | closed already |
| `hub:sign_ins` | `Hub.Auth` | no client, so unauthorized | the same | closed by its data |
| `automation:models:test` | `ModelProviderConform` | the test fails | the same | closed by its data |
| `automation:models:key_check` | `Settings.ProviderKeys` | the key is sealed unchecked, as with no plugin (its documented design: a check of the key's worth, not a permission) | the same | its event's doc |
| `knowledge:search:before`, `knowledge:search:after` | `Knowledge.Search` | refused, "Refused: a plugin failed: <plugin>", for every reader of a search; a plugin whose module exports `optional?/0` is left out instead and said, and may only change the question or the hits' order and notes (#299). The reader's own read policy filters every hit before them | refused | `knowledge/search_plugins_test.exs` "a plugin that fails", `hub/knowledge_tools_test.exs` |

The other `Hook.call`s list or add things (step types, tool risks, sections, tiles, filters,
sinks) and decide nothing alone. `automation:tool_risks` names a tool's risk class: a raise keeps
each tool's own class, and the hub's rules and the level gate still hold.

An agent step's `read_skill_file` (#275) is no hub tool and passes no gate event: it reads only a
file a live skill of the step names in its `SKILL.md`, by its exact path, at most three a step.

An agent never changes a model provider's address or its keys (`:person`, 2026-12-22): that is where
a site's prompts and its key go. The AI part has a review of its own,
[ai-security-review.md](ai-security-review.md).

## Not covered here

- A real agent client (Claude Code or the MCP Inspector) signed in on `http://localhost:4030`:
  OAuth consent, `tools/list` as each role, and the same refusals over the wire.
- The Chrome pass of #205 part 3.
