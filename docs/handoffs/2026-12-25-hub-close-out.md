<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The hub's close-out (#186, #197, #205)

What holds the hub's eight parts, and where to press to see each.

| Part of #197 | Held by | Walk |
| --- | --- | --- |
| 1. Every action is a tool, or skipped with a reason | `hub/coverage_test.exs`, `hub/derived_tools_test.exs` | guide, `#test-1` |
| 2. A master and a site | `hub/security_review_test.exs`, `hub/agent_actions_test.exs` | `#test-2` |
| 3. A wrong call is refused in words | `hub/derived_tools_test.exs`, `hub/docs_match_calls_test.exs` | `#test-3` |
| 4. What asks first, what only a person does | `hub/agent_rules_test.exs`, `hub/seen_test.exs`, `hub/waiting_cards_test.exs` | `#test-4` |
| 5. Lua | `hub/lua_test.exs` | `#test-5` |
| 6. A built-in MCP off and on | `hub_group_off_test.exs` | `#test-6` |
| 7. Every number is counted | `hub_real_test.exs`, `hub_page_numbers_test.exs` | `#test-7` |
| 8. An agent in the editors | `builder/agents_test.exs`, the builder's own suite | `#test-8` |

The walks are section 20 of `docs/artifacts/archive/mcp-hub-guide/index.html`; `hub_guide_links_test.exs`
fails when a part has no link, or a link leads to no page.

## Left, and who does it

- The full walk in a browser as a master, a site admin, a person with no rights, a second site's
  person and a phone, with an open MCP and a page of one person's MCPs in it (#186).
- For a later version: keys found in public code (#365), an outside server's prompts and resources
  (#355), a long result summed up by a model (#369), an open MCP on several sites and servers
  (#373), what waits for Ash AI (#374).
- The host lists the hub's body parser once Automation is one of its dependencies (#223).

Done since: the security pass by reviewers who did not write the hub, and a real Claude Code with a
key and with a browser sign-in (#186, #175).

## Gotchas

- A tool's page shows only what a site admin may see; a master picks a site first.
- With "Every tool: Asks first" on a site, no tool has a `cms.` path in Lua, so walk 5 needs a site
  with the hub's own rules.
