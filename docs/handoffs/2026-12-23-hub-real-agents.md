# Handoff: the hub under real agents (2026-12-23)

Claude Code and OpenCode did a site's work through the hub. What they ran into and what the code
does now; the reasons are in ADR 0030 and ADR 0036 (amendments of this date), `docs/mcp-hub.md` says
it for a caller.

## Done

- The card shows the values: `Hub.DryRun.writes/4` (a hub call) and the `hands/2` of the email and
  notification steps, all through `Tools.Handed`; the long ones are whole in the card's drawer.
- `Resources.Changes.Helpers.foreseen/2`: what a change refuses once it runs is asked before a
  person is.
- `forbidden` says the policy's own sentence or the permission that is missing (`DryRun.forbidden/3`,
  `Hub.Reach.missing/2`), and `not_found` what to do next.
- `Hub.AnswerData` makes every answer JSON, whatever a map holds; a read of one record that finds
  more says which to name; a record's related ones load whatever `fields` named.
- `Hub.AnswerSize`: 30,000 bytes by default, long texts cut, `text_from` to read on.
- A client's card counts what its key is really handed (`Hub.Page.Facts.tools_held/1`).
- `Hooks.BuilderEditCheck` names the wrong edit, its part and what is allowed;
  `Hooks.BuilderEditTool` gives `builder:document:apply` one example of each kind of edit.
- A script a limit stopped answers what its calls read so far (`partial`, ADR 0029).
- A channel's connection page gives the day of a refusal that was not today, and speaks of the
  latest call only for the latest call.

## How it is held

- `every_read_test`: every read of the catalogue with no arguments, with every field, and with one
  field beside each related record, as a site admin and as a master.
- `card_values_test`, `refused_before_asking_test`, `forbidden_words_test`, `builder_edits_test`.

## Open

- `builder:document:undo` of an agent's own edit can answer `not_found`: the fix is in the builder.
- The archived sites' reads (`runtime:site:archived`, `runtime:site:get_archived`) are offered to a
  master and refuse every call, since the door hands them a site
  (#352).
- What a generic action answers (`builder:document:read`) is not cut.
