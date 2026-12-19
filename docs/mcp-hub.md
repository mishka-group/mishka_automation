# The MCP hub, in short

For an admin and a developer: what the hub is, how an agent gets in, and what holds it back. The
illustrated, section-by-section guide is [artifacts/mcp-hub-guide/](artifacts/mcp-hub-guide/index.html);
the step-by-step check with a real agent is
[artifacts/mcp-hub-real-agent-test/](artifacts/mcp-hub-real-agent-test/index.html).

## What it is

One MCP server per site, at `https://<site>/mcp/<group>`, that lets an AI agent (Claude Code,
Codex, any MCP client) use the CMS as one person of that site. Every Ash action of every installed
extension is a tool or skipped with a written reason (`test/mishka_automation/hub/coverage_test.exs`
prints the counts). An agent sees a few fixed tools (`find_tools`, `describe_tool`, `call_tool`,
`decision_status`, `lua_docs`, `lua_eval`) and finds the rest by search (ADR 0021). Every call,
from a tool or a Lua script, passes one door: `MishkaAutomation.Hub.Call.run/3`.

## Make an MCP and a key

1. Open **Automation > MCP hub** (`/admin/dashboard/automation/hub`). A master picks a site first.
2. Use a built-in MCP (such as `all`), or press **New MCP** and tick the tools or whole extensions
   it holds, and who may use it: staff, named people, or open to agents with no key (ADR 0022,
   0024, 0035).
3. Press **New access key**, pick who **It acts as**, the MCP, how long it lives, read only or not,
   and its calls a minute. The key is shown once. Keys are made only in the admin (AGENTS.md
   rule 27).

## Connect a client

With the key:

```sh
claude mcp add --transport http mishka-all https://<site>/mcp/all \
  --header "Authorization: Bearer <key>"
```

Or with no key: the client signs in by OAuth (`/.well-known/oauth-authorization-server`) and the
person approves it on the consent page. The MCP page's **Connect** tab shows the lines for each
client.

## What limits an agent

From the outside in; the strictest wins (ADR 0023):

- **The person it acts as**: their permissions and each resource's own policies, on their own site
  only. A master acts through the master twin and names a site with the `site` option (ADR 0027).
- **The key**: live or not, read only, calls a minute, its MCP's tools.
- **The rules** (Rules tabs, `HubRule` rows): per site, MCP, key or tool, each one Alone, Ask first
  or Never. Ask first opens a card a person answers.
- **What is never an agent's**: passwords, tokens and secrets are no tool; a person's own actions
  (such as turning on agents in an editor) stay a person's.
- **Open MCPs** run as nobody, only on the tools ticked, with calls counted per address.
- **The call log** keeps every call, refused ones too, with secrets left out.

The checks and the tests that hold them are in [hub-security-review.md](hub-security-review.md);
how to extend the hub is in [hub-plugins.md](hub-plugins.md).

## Known gaps

Every open gap is a line in the **MCP hub** section of [../TODO.md](../TODO.md), with its issue.
