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
   (`MishkaAutomation.Hub.Strict.sentence/2`): the JSON-RPC envelope, the params of `initialize`,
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

## Consequences

- A call that sent a stray key beside `input` and worked before now fails, naming the key.
- An open MCP's limit over 20 or offset over 500 is refused instead of cut; a signed-in limit up
  to 10000 is taken and the hub still cuts it to 20.
- The host's body parser (8 MB) still reads a body before the hub's 1 MiB check (TODO.md).
