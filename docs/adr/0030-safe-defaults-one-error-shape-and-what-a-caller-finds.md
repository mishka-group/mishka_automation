# 30. Safe defaults, rules about input, one error shape, and what a caller finds

2026-12-14. #197 stage 4 (#201). Stage 3 derived a tool from every Ash action (ADR 0026), and
stage 8 added Automation's own (#203). A fresh site then gave an agent whatever each tool's
class said. A rule an extension declared for some values only (`rule_when`) held for every call.
A staff member found tools whose policies refuse them. A refusal answered plain text, and
`describe_tool` said nothing of an action's limits.

Read before deciding: the MCP spec's tool errors (2025-11-25, "Error Handling"),
`Ash.Policy.Info.policies/1`, `AshArchival`, `AshAi.Tool.Errors` and `AshLua.Error` codes, and
guarded_struct's `__derive_ops__`.

## The decision

1. **A removal's class follows its undo.** A destroy of a resource that archives
   (`AshArchival`) and has an `unarchive` action is a change, with that undo, and runs alone. Any
   other destroy is permanent and asks first, a real delete beside an archive too: the action itself is
   asked whether it keeps the row (`soft?`), never its resource (2026-12-28, a workflow's `:destroy`). `permanent_destroy` is a person's
   (`MishkaAutomation.Tools` `risk/3`). Before, every removal was a person's, so a site saw it
   as Never and the tool was hidden.
2. **The hub keeps its own defaults as a `"hub:rules"` plugin.** `Hooks.HubDefaultRules` names
   what an agent is kept from on top of the classes, by tool name, with `*` for one word of a
   name:
   - **Never:** passwords, tokens, recovery codes, second factors, API keys and a provider's
     secrets.
   - **A person's:** payments, refunds, payouts, publishing a workflow, answering a decision
     card, and removing a site or a user.
   - **Ask first:** permissions, extensions turned on or off, and a tool's policy.

   The rules are plain plugin rules (source `:plugin`), so the strictest still wins (ADR 0023)
   and a site may add stricter ones, never looser. The hub page's Rules section lists each rule
   with "An extension" as its source, locked. Automation's own keys and connections are not on
   the Never list: an agent may list them, their secrets are sensitive fields (point 7), and
   making or changing one is a person's by Automation's rules (#203).
3. **A rule about input holds only when the call matches.** A rule with `when` (`Hub.Rule`,
   `{:ask, when: [status: ["published"]]}`) is left out of the tool's verdict. The door adds it
   when the call's input matches (`Rules.with_input/6`, step `matched` of `Hub.Call`), reading
   the action's own default for an input the call left out. So `Run :start` with
   `{:ask, when: [sandbox: [false]]}` asks first for a call that sends no `sandbox`, and a
   sandbox run of stand-ins runs alone. A dry run says which rule matched (`"rule"`). With no
   conditional rule there is nothing to read and no lookup. A workflow's tool step asks the same
   question (`Rules.called/6`) with the values it hands its tool, for the run's site and for one
   the values name, and the editor's Audit says before a run what a fixed value will do and what a
   value of the run may do. `hub/input_rules_contract_test.exs` holds every file that calls a tool
   to it, so a new way in needs its case there.
   An extension's own rule (`rule_when`) is about what readers already see as well (2026-12-26): it
   also holds when the record the call changes has one of its values now, so a published post's
   words ask first, setting it back to a draft asks, and a draft's words run alone.
   `Hub.Rules.OnRecord` reads those attributes once, as the call itself finds the record, and only
   when the rule could still make the verdict stricter. A record that is not there or that the
   person may not read leaves the call to its action's usual answer; a read that fails asks. A
   plugin's rule with `when` stays about the input alone.
   What a call may not make alone and what may not be changed alone are two lists since ADR 0098: a
   rule's `on` (`rule_on`) names the record's, so marking a comment as spam asks and the words of
   what is spam already do not. A rule that names no `on` is about both by its `when`.
   What the call leaves out counts as the action gives it: a new record its default, so a page made
   with no word of `active` is active and asks; a changed record only its `update_default`. A
   default that is a function, or an attribute a `create` sets with `set_attribute`, holds: nobody
   knows it before the call runs.
4. **The catalogue leaves out what a caller certainly cannot run, with no query.**
   `Hub.Reach.plan/2` keeps each action's policies when the catalogue builds. `refused?/2` then
   runs, per caller, only the checks it can answer without a record or a query:
   - `AccessPermissions`, `actor_present`, static checks, and the action and its type;
   - `actor_attribute_equals` for a site user;
   - `accessing_from`, which is false for the door's own calls.

   A tool is hidden only when a policy that certainly applies certainly forbids it, and no
   bypass before it may pass. Anything unknown leaves the tool shown, and the policy still
   decides each call. A call by name to a hidden tool answers `not_found`, as `find_tools` does.
5. **A master's twin update or removal by id stays on the named site.** When the tool reads
   through a twin, the resource has a tenant, and the call names an `id`, the door reads the
   record once. A record of another site is refused as invalid input, saying the id is not on
   that site. One read, only on that path.
6. **One error table at the door.** Every call the door does not run answers
   `{"class", "errors": [{"code", "fields", "message"}]}` (`Hub.Error`), the shape `ash_lua`
   gives an Ash error, so `call_tool`, the MCP result and code mode agree:
   - The MCP answer is a result with `isError: true`, the table as text and as
     `structuredContent`.
   - An Ask first card keeps its id, and an `ok` answer stays a status map.
   - An action's own failure comes from Ash AI as text, one line per error. Each line maps to
     `AshLua.Error`'s codes (`required`, `not_found`, `forbidden`, `no_such_input`, …), with
     its field.
   - The door's own input checked by guarded_struct (`Hub.Strict.errors/3`) gives
     `unknown_key`, `required`, `too_long`, `too_short`, `out_of_range` or `invalid_value`, with
     the keys.
   - The door's other checks of a call's arguments give theirs too (`Hub.Error.invalid/3`): a key
     the tool does not take is `unknown_key` (named as sent, `input.<key>` inside the wrapper), a
     `fields` name it does not answer is `unknown_field` on `fields`, and a `site` that names no
     site or a twin's record of another site is `not_found` on `site` or `id`. `Hub.Call.run/4`
     answers them `{:refused, {:invalid, sentence, table}}`, so the table reaches the agent whole.
   - `Hub.Call.run/4` keeps its answers (Lua, the `tool_call` step and the tryout read them).
     The table is built at the door and protocol.
7. **`describe_tool` shows the limits, and no sensitive field reaches an agent.** `Hub.Limits`
   adds to each schema what the action checks:
   - from Ash: `one_of` as an enum, and `string_length` as `minLength` and `maxLength`;
   - from a guarded_struct field's derives: `enum`, `max_len`, `min_len` and `not_empty`.

   A `sensitive?` attribute or argument is left out of the schema, of `fields`, of a read's
   select and of the call log. A secret an agent sends is dropped before the action.
8. **A group is drawn as it is listed.** A `:full` group over its token budget is drawn as
   searched, with no wire names (`Full.as_listed/2`), and a not-found refusal in it points to
   `find_tools`. Tools only a person runs are counted as "a person's", apart from Never and off,
   on the server rows, the client tabs and the Library.
9. **A search reads each tool's words once.** The catalogue keeps each tool's split name and
   summary (`Tool.words`) when it builds, so `find_tools` and `lua_docs` split nothing per
   search.

## Not done

- `Reach` knows a few checks. A policy built on another check (a filter, or a custom check that
  reads the record) leaves the tool shown, and the call is refused when it runs.
- An action's own error codes are read from Ash AI's text, not from the Ash error. A message no
  code matches is `invalid_attribute` with its field, or `failed` with no field (TODO line).
- The door's own argument checks (an unknown argument, a `fields` name, the site check) answer
  `invalid_input` with no `fields` (TODO line).

## Amendment, 2026-12-14: a rule about input says when the action asks

Point 3 promised that a sandbox `Run :start` runs alone, but its class is a permanent change (no
undo), whose default is Ask first, and a rule may only make that stricter: every start asked.

1. **The class yields to the rule about input.** A tool whose extension declares an Ask first
   rule with `when` (`rule_when`) has the default "runs alone" instead of the class's Ask first
   (`MishkaAutomation.Hub.Catalog`): the extension has said for which input the action asks. A
   call the rule matches still asks, whatever the site chose; one it does not match runs as the
   site sets the tool. So a sandbox start runs alone and a real one asks, for a site admin and a
   master's twin.
2. **Only the default.** A site's own choice (Asks first, Never) still holds over it, a `:person`
   or `:never` rule with `when` changes nothing of the default, and a tool with no rule about
   input keeps its class's default.

## Amendment, 2026-12-14: the door is honest before and after it asks

A live check of the hub found Ask first cards opened for calls that could never run, one card a
call for the same request, and answers that told an agent untrue or unreadable things.

1. **A certain refusal opens no card.** Before an Ask first call opens its card, the door asks the
   action's own prechecks (`"agent:prechecks"`, an event of the core, `MishkaCmsCore.Agent.Prechecks`).
   A call the action certainly refuses is `{:refused, {:check, sentence}}` with the action's
   sentence: the core answers a settings save that sets a secret, clearing a secret, and a
   download from an address `SafeFetch.check/2` refuses. A call that runs alone is left to the
   action, so no precheck costs a call that needs no person.
2. **The same call waits on one card.** The same key, person, tool and arguments while that card
   is open answer the first call's id and card; the repeat is logged `asked` with reason
   `waiting` and nothing to run, so only the first id ever runs.
3. **Point 6 holds on the wire.** A tool error over MCP carries its error table as
   `structuredContent` too, and no text an agent reads carries bidi isolates.
4. **Words true for the caller.** A record an action did not find says so as a record, not as a
   tool; an id that is no id is `invalid_input` naming its field; a site's caller reads a
   derived tool's summary for its site, never its master twin's; a read's `limit` says the most
   one call answers (`maximum`); a call's unknown-key hint names the required arguments first.
5. **One answer for a bad request id.** A request with a null `id` is refused like any other id
   the hub does not take: HTTP 400 with `-32600`.

## Amendment, 2026-12-14: the second live check

1. **A precheck covers a reset and a stranger's record.** The core refuses an agent's reset of a
   secret setting, and a save or reset of a key that is no setting. Before a site user's change
   or removal by `id` that would ask first, the door reads whether the record is on the caller's
   site (one `Ash.exists?/2`, only on that path, the dry run of such a tool included); when it is
   not, or the id is no id, the call is `{:refused, {:check, sentence}}` and no card opens.
2. **A read is a read.** A generic action the core's `"agent:actions"` serves as a read (its
   `reads` option: the settings' `read`, `languages` and `widget_settings`, a kit's `kits` and
   `plan`, the artifact's `status`, `me`, a version's `preview_version`) is a read tool, risk
   `:read`, run alone, whatever its name says.
3. **A malformed id answers the same for a master.** A master's twin with `site` and an id that
   is no id is left to the action: `invalid_input` naming `id`, as a site admin is told.
4. **Bounds as they hold.** `limit` is a whole number from 1 to 20 and is refused outside them
   (this replaces point 4's larger limit that answered 20); `offset` from 0 to 10000. A read by
   id sent as `{"input": {"id": …}}` is told `id` goes at the top level. A script that returns a
   second value (`return collectgarbage("count")` answers two) is told to return one, since
   `ash_lua` reads a second value as the script's error.
5. **No site user's summary speaks of a master.** The core's `AgentActionsCase` fails on one.

## Amendment, 2026-12-23: what real agents ran into

Claude Code and OpenCode worked on a real site through the hub, and three of their loops came from
its sentences.

1. **What can be known to fail is refused before a person is asked.** `Hub.DryRun.check/3` built the
   action's changeset; it now also asks the action's changes what they refuse only once they run
   (`Resources.Changes.Helpers.foreseen/2`: a run of a workflow that was never published, a publish
   of a draft that cannot run, a stop of a run that has ended). A new change that refuses in a
   `before_action` registers its refusal there, once, and the action and the card use the same one.
2. **A refusal says what is missing and what to do.** The refusing policy's own `error_message`
   first ("Agents are off for this workflow…"), then the permissions one of which the person lacks
   (`Hub.Reach.missing/2`). A record the caller cannot read stays the same `not_found` as one that is
   not there: no sentence says that it exists.
3. **The card shows the values.** `Hub.DryRun.writes/4` hands what the call writes, beside what the
   record holds, to the parts a workflow step's card uses (`Tools.Handed`).
4. **A dry run of a refused tool** answers `{:refused, {:check, sentence}}` where it answered
   `{:refused, :forbidden}`.
