# Design TODO: the MCPs section of the Hub board and the One MCP board

Tracked in mishka-group/mishka_automation#188 (stage 0). A gap is removed here and in the issue when it is drawn.

## Hub board (`pages/Hub.page`)
- [ ] Outside servers' tools are in the picker only as the Library's sample tools. The real picker lists `outside:<prefix>:<tool>` names of each server, with a chip for each server.
- [ ] An MCP for all sites (`global`) is not drawn. It is the last stage of #188 and may be dropped.
- [ ] The master only setting "MCPs without sign-in" is shown as a fact on the open MCP's pages, but its own page (in the Settings of the hub) is not drawn.
- [ ] The phone design of the two boards stacks their own parts. The admin chrome of the phone is the board "On a phone".
- [ ] The global search of the header does not find an MCP yet.

## One MCP board (`pages/Mcp.page`)
- [ ] "What I get" lists four sample people. The real page picks any person with the people search.
- [ ] A built in MCP shows its keys from the sample clients only, and cannot make a key here: "New access key" on the hub does.

## Hub board: "What an agent may do" (mishka-group/mishka_automation#193, stage 6)
- [ ] The sample's verdict reads the Library's choice and the board's own rules; the rules of an MCP and of a key are not drawn here (their boards are One MCP and Client, stage 8).
- [ ] "A source" in the Add rule form keeps the source's slug as a prefix (`mishka-blog.*`); the real form names the source's tool prefix (`blog:*`).
- [ ] The phone design of the card stacks the three boxes; the rules table on a phone is not drawn.
