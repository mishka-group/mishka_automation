# Handoff: Knowledge stage #240, the hub and Lua (2026-12-20)

The plan is #228 (`docs/knowledge.md`, "MCP", with an "As built (#240)" paragraph; ADR 0037).
This stage is on `master`.

## What is built

- **Three hub tools** on `"hub:tools"` (`Hooks.HubTools`), in the new `knowledge` group
  (`/mcp/knowledge`, `Hooks.HubGroups`) and in `all`:
  - `knowledge.search` and `knowledge.ask` are `Knowledge.Agent`'s `:read_hits` and
    `:read_answer`. That is a resource with no data layer, like `Builder.Agent`, so the Library
    scores both as reads. Each reads as the key's person on the call's site
    (`Knowledge.Reader`, `caller: :hub`). A master names another site with the `site` option.
  - `knowledge.ask` answers the hits' best passages as numbered sources
    (`Knowledge.ask/3`). Its `answer` stays nil until the AI step (#247).
  - `knowledge.save` is `KnowledgeNote :add` (`:master_add` for a master). Its risk is a
    change, so it asks first by default, and a read-only key never gets it. Once it runs, the
    note is `added_through: :agent` and waits while the memory's `bot_notes_wait` is on.
- **A script step** gets `knowledge.search(question, options)` and `knowledge.save(note)`
  (`Knowledge.ScriptApi`, on `"automation:script_api"` through `Hooks.KnowledgeScriptApi`).
  - It reads as its run's step (`Reader.for_run/4`, `caller: :lua`; `widest` narrows).
  - A note goes to the run's project memory unless the script names another memory. The run's
    `automation_origin` makes it an agent's note too.
  - `Script.given/1` now holds the run's `site_id`, `actor`, `run_id` and `step_id`.
- **In code mode**, `lua_eval` calls `cms.knowledge.search{...}` like any other tool.
  `describe_tool` and `lua_docs` show the schema hints (`query` maxLength 500).
- The tool page of `knowledge.search` opens as a read tool (`tool_page_test.exs`). The
  Knowledge page links to it under its search field.

## Hand check on :4030 (second.localhost, a site admin's key)

- **The key**: a throwaway key in the `knowledge` group, for a site admin with
  `knowledge:write` and `decision`. It was made through `HubClient :issue`
  (`Test.Hub.hub_key!/1`) in a `mix run` script in the host. The key went to a 0600 scratch
  file and was never printed.
- **The calls**: plain MCP HTTP to `http://second.localhost:4030/mcp/knowledge`.
  - `tools/list` lists `knowledge-search`, `knowledge-ask` and `knowledge-save`, beside the
    Knowledge resources' tools.
  - `knowledge-search` found the site's note with its citation (note path, version 1,
    piece 0). It did not find the master site's "ninety days" note.
  - `knowledge-save` answered `asked`. After the card was approved as the person (`Scope :answer`),
    `decision_status` answered the note with `state: needs_approval`,
    `added_through: agent` and "A note from an agent waits for a person.".
  - `lua_eval` with `cms.knowledge.search` returned the hit's title.
  - The searches log shows `caller = hub`. The server log has no error, and one warning for
    each malformed call I sent.
- **Not done**: Claude Code itself (`claude -p`) is not signed in on this machine, so the
  "Done when" check with Claude Code waits for the owner.
- **Host setup**: the host needed `mix ash.codegen knowledge_foreign_key_indexes` and
  `mix ash.migrate` for the other lane's index commit (`624c5ba0`). Other hosts on a local
  database run the same.

## Open

- **#240 stays open.** Two things are left:
  - `knowledge.add_source` waits for capturing sources (#238); see the TODO.md line.
  - The Claude Code hand check. To run it:
    - make a key in the admin hub, group Knowledge, for a site admin;
    - `claude mcp add --transport http mishka-knowledge http://second.localhost:4030/mcp/knowledge`
      with the key;
    - ask Claude Code to search and then save a note;
    - approve the card and see the note wait on the Knowledge page.
- **The hub's `knowledge.search` takes no `widest`**: a hub reader has no run (FRICTION).
- **`plugin_points_test`** ("every event has a probe") fails on master from the other lanes'
  new events. This stage added no events.
