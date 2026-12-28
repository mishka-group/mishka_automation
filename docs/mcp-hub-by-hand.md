# Test the MCP hub's outside servers by hand

Read this before you test **Automation > MCP hub > Add a server** as a person would. Two small programs of this
repository play the outside service, so you need no real shop, no account and no key of yours. They keep nothing:
stop one and it forgets everything.

| Program | Plays | Address | Pick in "What is it?" |
|---|---|---|---|
| `scripts/outside_shop.py` | a shop with its own web service: 3 products, 3 orders | `http://localhost:8767/v2` | An API as tools |
| `scripts/outside_mcp.py` | an MCP server of somebody else, with 3 tools | `http://localhost:8766/mcp` | An MCP server |

A story to keep in mind: a customer has a shop. They give the CMS its address, and an agent can then answer "Which
orders are open?" and, after a person's yes, order two blue mugs.

## Start

1. The CMS allows a service on your own machine, in its `config/dev.exs`. This is for a developer's machine only:

   ```elixir
   config :mishka_automation, allow_private_hosts: true
   config :mishka_automation, MishkaAutomation.Hub.Servers, private_hosts: ["localhost"]
   ```

2. Start each program from this repository, in a terminal of its own. Python 3 is enough.

   ```bash
   python3 scripts/outside_shop.py
   ```

   ```bash
   python3 scripts/outside_mcp.py
   ```

3. `curl localhost:8767/seen` answers with counts, all 0. Now the shop is ready.

Restart the CMS after you change `config/dev.exs`. Without the first line, the shop shows **Unreachable** and
"The address points inside this network, which a step may not reach."

## The shop: an API as tools

1. **Add a server**. On the tab **Address**: Name `Shop`, **An API as tools**, **Address** `http://localhost:8767/v2`,
   **Address of the OpenAPI file** `http://localhost:8767/openapi.json`. The hint "Only https" does not count here.
2. Tab **Sign-in**: **One shared key**. **The key** `test-key-8767`, **Sent in the header** `X-API-Key`.
   The key is made up and opens nothing else.
3. Tab **Tools**: **Start of its tool names** `shop` (it must be filled). Press **Add the server**.
4. The server is **Healthy**, and its **Tools** tab lists 6 tools. The **Overview** says "7 operations, 1 of them
   cannot be a tool": `putPicture`, because "it sends a file".
5. On the **Tools** tab, at `outside:shop:listorders`, press **Confirm** after "Says it only reads". Write why, then
   press **It only reads**. It now shows **Read** and **Alone**.
6. Press the tool, then **Try it**. The box **Find, describe, call** of the hub opens. Press **call_tool**: 3 orders.
7. Open `createorder` the same way and press **Try it**: here a window opens. Give the sku `mug-1` and the quantity
   2, press **Call it**. It says "it waits for a person". Keep this window open: closed, nothing runs.
8. `curl localhost:8767/seen` says `"posts": 0`. Press **Open its card in a new tab**, then **Approve**. The answer
   shows in the window, and `seen` says `"posts": 1`.

## The MCP server

1. **Add a server**. Name `Issues`, **An MCP server**, **Address** `http://localhost:8766/mcp`.
   Tab **Sign-in**: pick **No sign-in**. Tab **Tools**: start of its tool names `issues`. Press **Add the server**.
2. Its **Tools** tab lists `list_issues` ("Says it only reads"), `close_issue` (**Outside**, a change) and
   `delete_everything` (**Permanent**). All three say **Ask first**.
3. Confirm `list_issues` as a read, open it, press **Try it**, then **call_tool**: "2 open issues: #4 and #7".

## Make something go wrong

Each command changes the running program at once. Then try a tool (`listorders`, `list_issues`), or press **Refresh
its tools** or **Check now** on the server's page.

| What happens at the service | Command | What the page says |
|---|---|---|
| it is slow, 6 seconds an answer | `curl 'localhost:8767/set?delay=6'` | the call answers late; still **Healthy** |
| every call fails | `curl 'localhost:8767/set?status=500'` | "The server answered with an error (HTTP 500)." |
| it refuses the key | `curl 'localhost:8767/set?refuse=1'` | "It refused the hub's key" |
| "Creates an order" now also pays | `curl 'localhost:8767/set?paid=1'` | "1 changed"; see below |
| "Creates an order" is gone: a workflow that uses it waits | `curl 'localhost:8767/set?gone=1'` | 5 tools left |
| all as it was, the orders too | `curl 'localhost:8767/set?reset=1'` | |
| the MCP server is slow | `curl 'localhost:8766/set?delay=6'` | **Check now**: "answered in 6,004 ms" |
| the MCP server is down | `curl 'localhost:8766/set?status=503'` | "1 failure", "Its last answers failed" |
| the MCP server is as it was | `curl 'localhost:8766/set?delay=0&status=0'` | |

- Slow: a server counts as slow when its answer takes longer than half of the time after which the hub gives up, 10 of 20
  seconds unless you changed its limits. So 6 seconds is late, but Healthy.
- The refused key: the line on the page stays after `reset`, until a call works.
- `paid`: first make a card (shop, step 7) and do not answer it. Run the command, then **Refresh its tools** in another
  tab. The card says "The tool changed after this was asked". Press **Reject with a reason**.
- The MCP server down: after 5 failures in a row the hub stops calling it.

A long file: on the shop's page press **Edit**, give `http://localhost:8767/openapi-long.json` as the file's address,
press **Save the server**. It has 800 operations, so none is a tool. Press **Pick its tools**, tick one, press
**Make them tools**, then **Done**. At most 200 can be picked.

## Stop

On each server's page press **Remove**, write why, press **Remove it**. Then press Ctrl-C in both terminals.
A server you leave there shows as unreachable while its program is off. That is right, not a fault.

## Next to this

- What each part of the page means: [mcp-hub.md](mcp-hub.md), "An API as tools".
- The same with a real Claude Code, judged by the call log: [../scripts/README.md](../scripts/README.md).
- Tests in code: `MishkaAutomation.Test.OutsideServer`, in [hub-plugins.md](hub-plugins.md).
