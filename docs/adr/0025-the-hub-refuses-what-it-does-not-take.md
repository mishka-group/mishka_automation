# 25. The hub refuses what it does not take

2026-12-13. The owner: the MCP hub runs on a server, not only locally, so every place where outside
input enters it needs strict validation, with guarded_struct.

## Why

Until now the hub checked types where a library did (Ash AI checks the keys inside a call's
`input`) and passed everything else as it came. A key beside a proper `input` was dropped without
a word, so `{"input": {"limit": 5}, "status": "draft"}` answered every post, and the agent never
learnt its filter was not read. Envelopes, params, OAuth parameters and what outside servers list
were not bounded in size or depth.

## The decision

1. **Closed shapes refuse, by name.** Where the MCP schema (2025-03-26 to 2026-07-28) closes a
   shape, a key it does not name is refused with one sentence that names it
   (`MishkaAutomation.Hub.Strict.sentence/3`): the JSON-RPC envelope, the params of `initialize`,
   `ping`, `tools/list` and `tools/call` (`Hub.Message`), the hub's fixed tools' input
   (`Hub.DoorInput`, on Ash AI's `tool_argument_transformer` and the open MCP's flat schemas), and
   the keys beside a tool's `input` (`Hub.Tool.arranged/2`, `{:beside, keys}`).
2. **Open shapes pass, bounded.** What the spec leaves open passes as it came, within a size and a
   depth (`Hub.Strict`'s derive extension): `capabilities`, `experimental`, `_meta`, a client's
   extra `clientInfo` fields, `task` at 16 KiB and 8 levels; a tool's arguments at 1 MiB and 32.
   Real clients (Claude Code, Cursor, VS Code, OpenCode) send all of these.
3. **OAuth ignores what it does not read**, as RFC 6749 and RFC 7591 ask, and bounds what it does
   (`Hub.OAuth.Request`).
4. **Outside servers are outside input.** A tool definition that does not build
   (`Hub.Servers.Definition`) is left out with one warning a read; structured data over its bounds
   is not encoded again.
5. **One sentence, once.** A refusal is a JSON-RPC error (`-32600`, `-32602` for params), a tool
   error, or the OAuth error vocabulary; logged once as a warning; never an Ash error dump; no
   query added and no `rescue` on the path. Every shape is a guarded_struct.

## Amended 2026-12-13: one shape and one row for every refusal

A live check against the local CMS found two shapes: a tool's own arguments refused in the door
(a key beside `input`, a `limit` out of range, an unknown key) came back as a result with
`isError: false` and `{"status": "failed"}`, while a fixed tool's input refused by Ash AI's
`tool_argument_transformer` came back with `isError: true`; the call log showed the first as
`failed` and the second not at all.

6. **Input is a tool error, the envelope a protocol error.** The MCP spec (2025-11-25, "Error
   Handling" of Tools) lists input validation errors ("value out of range") among tool
   execution errors, sent in a result with `isError: true` so a model can correct itself, and
   keeps JSON-RPC errors for a request that fails the `CallToolRequest` schema. So every refusal
   of a tool's input, fixed tool or not, signed in or open, is a result with `isError: true`
   whose text is the error table holding the sentence (`Hub.Call`'s
   `{:refused, {:invalid, sentence}}`, answered as `Hub.Strict.Refused`, which Ash AI says through
   `AshAi.ToToolError`; the table is ADR 0030 point 6). A refused message stays
   `-32600` or `-32602` with `400`, and a body too big `413`; its error always carries `"id"`,
   `null` when the hub could not read one, as JSON-RPC 2.0 asks (`Hub.Protocol.refused/4`).
7. **A refused input is a refused row.** Each one writes one `refused` row (reason `invalid`)
   that keeps the sentence as its answer (`HubCall.said/1`), shown in both call drawers, so the
   Calls tab and the Refused number agree. One insert, as before; the sentence names keys only
   (each at most 64 letters, ten at most, no control letters), never a value. A fixed tool's
   refused input is counted against the key's calls a minute before its row is written
   (`Hub.Call.refused_input/3`), as its call would have been: over the limit, no row, so a loop
   of bad input cannot fill the log. An open MCP counts it in its minute, one row a minute.
8. **A refused message leaves no row.** A `400` of `Hub.Message` and a `413` come after the key
   is known but before any tool, and they are not counted against the calls a minute (checked:
   `Hub.Auth.caller/2` then `Hub.Message.check/2`, and `Hub.Call.room/2` runs only for a tool).
   A row each would let one key write a row for every request it can send, at the speed of the
   HTTP door; the warning in the server log is their record.
9. **Batches follow the version the request names.** A batch on `MCP-Protocol-Version`
   2025-06-18 or later is refused at the door (`Hub.Message.check/2`, Ash AI's own rule) with its
   sentence and one warning, like every other refusal, instead of by Ash AI with none.
10. **Sentences follow the field's rule.** guarded_struct's errors name the rule, not its bound,
   so `Hub.Strict.sentence/3` reads the refused field's `derives` in its shape
   (`GuardedStruct.Info.field/2`): a number its range, a text its letters, a list its items.

## Amended 2026-12-13: the leftovers of the live re-check

A second live check against the local CMS passed every case and found four leftovers.

11. **A refused input says what it did wrong in a word.** One reason, `invalid`, keeps its kind
   beside the sentence in the row's `answer` (`HubCall.said/2`, `Hub.Strict.kind/2`):
   `unknown` (a key the tool does not take), `value` (missing, out of range or of the wrong
   type) or `long` (a text, a list or an open object over its bound). The Calls list and both
   drawers say "refused: a key the tool does not take", "refused: a value out of range or of
   the wrong type" or "refused: input too long", and the sentence under it stays. Separate
   reasons were weighed and not taken: the agent's answer (`"reason": "invalid"`), an open
   MCP's one refused row a minute a reason and the counts would each have split in three, for a
   word the page can read from the row it already writes. The list now selects `answer` with
   the row (one column, no query).
12. **Every refused envelope answers alike.** A message with no `method` that is not a client's
   answer (no `result`, no `error`) is "method is missing." (`-32600`, `400`, one warning) at
   the door, not Ash AI's own `-32600` with `200` and none. A body that is not JSON is the
   JSON-RPC Parse error `-32700` with `"id": null`, `400` and one warning, answered by the door
   once the key is known, as every other refused message: the hub's own parser
   (`MishkaAutomationWeb.Hub.BodyParser`, listed before `:json`) reads a body to `/mcp/<group>`
   up to the hub's 1 MiB, before the host's 8 MB, and decodes it with Elixir's `JSON`, which
   answers an error instead of raising, so the path holds no `rescue`; it keeps what it found
   on the request, and over the limit it reads no further and the door answers `413`. The
   host's endpoint runs before any route, so only a parser it lists can do this: the suite's
   endpoint lists it, and the host's must too once Automation is one of its committed
   dependencies (TODO.md, FRICTION.md). Until then a body that is not JSON gets the host's
   plain `400`.
13. **A catalogue read leaves no row.** `find_tools`, `describe_tool`, `lua_docs` and
   `decision_status` read and change nothing, so they write no row: ADR 0021 already said a
   find costs no query beyond the sign-in, and a row each would be a write per lookup, a loop
   of finds a loop of inserts. They still count against the key's calls a minute (ADR 0021,
   2026-12-13), so the limit holds. A tool's call (`call_tool`, a full-mode tool), a Lua script
   (`lua_eval`, which runs calls of its own) and a refused input each leave a row. The hub
   page's call log says so under its title, so its counts make sense.

## Consequences

- A call that sent a stray key beside `input` and worked before now fails, naming the key.
- A client that reads only `isError` sees every refused input; one that read
  `{"status": "failed"}` in the text of a refused call now reads the sentence alone.
- An open MCP's limit over 20 or offset over 500 is refused instead of cut; a signed-in limit up
  to 10000 is taken and the hub still cuts it to 20.
- The host's body parser (8 MB) still reads a body before the hub's 1 MiB check until the host
  lists `MishkaAutomationWeb.Hub.BodyParser` (point 12, TODO.md).
