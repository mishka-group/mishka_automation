# 24. An open MCP runs as nobody

2026-12-13. #188 stage 7 (the plan in its comment of 2026-12-13): an MCP that needs no sign-in, so
an agent with no key reads what the site's public pages already show. The owner's three questions
in the plan are not answered yet; this is built on the plan's proposed answers: no stage 8 (an MCP
for all sites, "Copy to other sites" is a TODO.md line), Blog and Document open their published
posts and one post, categories, tags, and the published pages of public documents, and the hub
advertises nothing (no `llms.txt`, no `.well-known` entry).

## Why

A site that publishes docs or a blog wants agents to read them the way a visitor does, with no
account. Every hub path so far starts from a person: a key, a sign-in, a caller with a user, the
person's permissions as the wall. Opening that path "a little" would turn every staff read into a
risk, so a stranger needs its own path that can never reach anything a visitor cannot.

## The decision

1. **Four locks, each its own owner.** A tool is reachable by nobody only when all four hold:
   - the code declares it `open_to: :anyone` with `open_fields` (an allow list, at least one, each
     a public field) and `open_args` (the action's own arguments a stranger may send), and the
     catalogue's `Tool.open_problem/1` finds nothing: a read, no `needs`, not an outside server's,
     a real Ash `read` action, not `multitenancy :bypass`, a filter that does not name the actor,
     and, when the resource names its open actions (`agent_rules open [...]`), one of them;
   - a master opens the site (`automation.hub.open_sites`, a ToolChange line with a why);
     amended by ADR 0032 (2026-12-18): every site may, unless a master closed it
     (`automation.hub.closed_sites`);
   - an admin of the site puts the tool into a made MCP with `access: :open` (a why, read only
     forced, no people, every tool `:anyone` with the verdict Runs alone; its keys are revoked);
   - the read runs with `actor: nil`, under the action's own policy, so an Ash wall decides last.
   A tool that fails the first is dropped from the catalogue with one warning and telemetry
   (`[:mishka_cms, :automation_hub, :tool, :dropped]`), never offered.
2. **Nobody is a caller with no user.** `Hub.Caller` takes `open: true` and no user; `Rules` give
   it `who.nobody?`, under which an Asks-first or Only-a-person verdict is Never, and a tool that is
   not `:anyone` is Never (the hub's own rule). `Auth` never accepts a key or sign-in on an open
   group, and the controller ignores a Bearer header there.
3. **Its own read, not Ash AI.** `Hub.Open.run/3` is a plain `Ash.read` with `timeout: 5000`:
   Ash AI passes no timeout (spike 2). A stranger is shown only `Hub.Open.schema/1` (the
   `open_args` under `input`, the `get_by` fields, and for a read of many `limit` up to 20 and
   `offset` up to 500), and `Hub.Open.arranged/2` refuses anything else, a `filter`, a `sort`, a
   `load` or a `result_type` among them, with the names it does not take (2026-12-13: they were
   dropped in silence before, and the schema named every field). `Hub.Open.arguments/2` then keeps
   only those again. The answer holds the id and `open_fields` only, at most 64 KB.
4. **Its own small protocol.** `Hub.Protocol.Open` answers `initialize`, `ping`, `tools/list` and
   `tools/call`, one JSON message per POST (no batch, at most 16 KB, JSON only); anything else is
   `-32601`. The hub's Ash AI router is for signed-in callers and stays as it is.
5. **Limits before work, five counters.** Per MCP and address, per node and address, per MCP, per
   site and per node (`Hub.OpenLimits`, Hammer ETS). A master sets the ceilings; an admin sets an
   MCP's two (`calls_a_minute_each`, `calls_a_minute`) within them. Past one, 429 with
   `Retry-After`, and the minute's log row says "slowed". A stranger is counted by address before the
   hub reads anything; an unknown address still costs one look-up of the MCP.
6. **No row per call.** An open MCP's calls are counted in memory and written as one `HubCall`
   row a minute per MCP (`Hub.OpenLog`, the `:flush_open` scheduled action; `reason: "minute"`, its
   counts, how many were written as rows of their own, and its worst outcome), plus one refused
   row a minute per reason. The numbers sum the calls each row stands for (`HubCall.calls`), never
   rows, and its caller is drawn "Anyone (no sign-in)". The address is kept only as an HMAC that
   changes each day.
7. **No query to decide.** The open sites and the open MCPs of a site are kept in settings
   (`automation.hub.open_sites`, `automation.hub.open_index`, written in the MCP's own transaction
   and made visible after its commit), so the door, the catalogue and the made groups read memory.

## The spike (stage 7.0)

1. `actor: nil` under a policy answers an empty list for a read that does not authorize it (a
   filter), and an error for a filter that names `^actor`: hence `:needs_actor` in
   `open_problem/1`, and `authorize_with: :error` in the tests that want the Forbidden.
2. Ash AI's `execute/4` passes no `timeout`: the open read calls `Ash.read/2` with its own.
3. `Store.write/4` inside the transaction and `Store.written/4` after it make a value visible to
   the next request at once, on this node and through the settings broadcast.
4. The host's remote-IP plug reads `x-forwarded-for` only from its trusted proxies, so the
   address a limit counts is the visitor's, not the proxy's.

## What it costs, and what is left

- Counters live in one node's memory: on two nodes each limit is doubled, and each node writes
  its own minute rows. The last minute is lost on a restart.
- `HubCall`'s `:log` is reused for the minute rows; the switch lines are `ToolChange` rows (`from`
  is the count of sites taken off, `to` the count put on).
- An own tool's call answers the door's JSON (`status` and `result`), as the signed-in path does.
- The New MCP form's Open card is off on a site a master did not open; the checks of 7.10 (Chrome
  as master and site admin, an agent with no key, `curl`) are still to run.
