# Scripts

None of them runs in CI.

- `outside_shop.py` and `outside_mcp.py`: a made-up shop and a made-up MCP server, to test "Add a server" of the MCP hub
  by hand: [../docs/mcp-hub-by-hand.md](../docs/mcp-hub-by-hand.md).
- `hub_agent_check.sh`: a real Claude Code asks the hub five things, below.

## Real-agent check of the MCP hub

`hub_agent_check.sh` runs Claude Code headless (`claude -p`) from an empty temp folder outside the
source tree, so it has only the hub to learn from, with five fixed prompts: a simple read, the
versions, the same as Lua (the agent must end in one `lua_eval` unprompted), a refused tool and an
Ask first tool. After each prompt it reads the hub's call log (`mishka_automation_hub_calls`) from
that prompt on and prints `PASS` or `FAIL` with the expected and the actual rows.

One-time setup:

1. Run the CMS on `http://localhost:4030` with a site that has a few blog posts.
2. Add the hub: `claude mcp add --transport http mishka-all http://localhost:4030/mcp/all`
3. Sign in once: start `claude`, run `/mcp`, pick `mishka-all` and finish the sign-in in the browser.
   Approve the consent page; the token stays in Claude Code.
4. For prompts 4 and 5, set a rule on the MCP's Rules page first: `Never` on `blog:blog_post:destroy`
   and `Ask first` on `blog:blog_post:create` (or name other tools with `REFUSED_TOOL` and `ASK_TOOL`).

Run: `scripts/hub_agent_check.sh`. Variables: `PGHOST` (localhost), `PGUSER` (postgres), `PGDATABASE`
(mishka_cms_dev), `PGPASSWORD` or `~/.pgpass` when the database asks for one, `MCP` (mishka-all),
`MODEL` (for example `haiku` or `sonnet`). Nothing secret is kept in the script.

Prompt 5 asks the agent to create a draft; with the Ask first rule the call waits for a person on
the decision page, so nothing is created. Decline the card afterwards.
