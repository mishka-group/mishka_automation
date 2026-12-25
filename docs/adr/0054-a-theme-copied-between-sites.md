# 54. A theme is copied between two sites by name, as one import

2026-12-23. #215.

## Why

An owner builds a theme on one site with an agent and wants the same theme on another, often on another
server. An agent connected to the MCP of both could only copy it row by row with a script of its own: a
page's layout is an id that differs on each site, a component goes live the moment it is saved, and
half a theme stayed behind when the script stopped.

The issue proposed core tools. The core is a container and an extension adds its part by an installer
event, so the tools live here and the core's own actions do the work.

## The decision

1. **A bundle is one JSON object in which every link is a name** (`MishkaAutomation.Theme.Bundle`), with a
   format, a version stamp and the site's name. A site's file, its address and its own name on a
   component call are marks (`theme://…`) that the other site fills with its own.
2. **A part is a plugin** (`MishkaAutomation.Theme.Part`, event `automation:theme_parts`): its resource, what
   names a row on every site, the fields that travel and its links. Nine are the CMS's: stylesheets, JS
   hooks, components, layouts, error pages, head code, redirects, translations and pages. An extension
   (a builder, a blog) adds its own with one module, checked by `check!(:theme_parts, …)`.
3. **Only named fields travel.** Ids, people, preview addresses, signatures and times never do. A value
   that looks like a secret, or holds an id of the site, is left out and named. Files travel as names
   only: the comparison says which ones to upload. Settings are compared, never written.
4. **Five hub tools**: `themes.export`, `.compare`, `.import`, `.publish`, `.undo`. The first two write
   nothing and a read-only key may call them. An import is checked and *held*; nothing of it is on the site.
5. **Publish and undo ask a person every time**, whatever a site sets. The card names every change, part
   by part, and in a line of its own the code that will run in visitors' browsers. What a held import
   holds never changes: more of the same theme makes a new import in its place, so a person who said yes
   publishes what the card said.
6. **All or nothing.** Publish compares again with the rows locked and refuses, by name, when one is not as
   it was; then it writes everything in one transaction. "Inactive until publish" is this held import,
   for every part alike, so no part needs a draft of its own.
7. **One undo.** Each changed row goes back one version, each new one is removed, in one transaction. When
   a row was changed since, or another row uses one the import made, nothing goes back and each is named.
   It can be done for 90 days; a held import is dropped after 7.
8. **The person's rights on both sides.** Everything is read and written as the person the agent works
   for, through the resource's own actions and policies. A part they may not read is named in the bundle's
   `left_out`; one they may not write is blocked in the comparison. A held import is its person's alone: a
   workflow's run that acts for them reads none (ADR 0037), so no run publishes one.
9. **A bundle is data from outside.** Its size, depth, parts, fields and texts are checked before anything
   reads it, and unknown keys refuse it. Its rows are written as an agent's, so the core's rule holds: no
   Elixir, and only the HEEx an agent may write. A row that has more is blocked and a person copies it.

10. **On one CMS the bundle need not pass through the agent** (2026-12-24). `themes.compare` and
    `themes.import` take `from_site` in place of a bundle (`MishkaAutomation.Theme.Source`): the export
    runs as a call of its own through the hub's door, as the same caller. So only a master names it, the
    first site's rules hold, and its log has the row. An agent that carried a theme of 900 KiB itself
    took 85 steps and 9 minutes.

11. **What would break stays behind** (2026-12-24). An item that calls a component which is neither on the
    second site nor written with it is blocked, and so is what needs that item: a page would show an error
    in its place. The held import keeps what every call of it left out, and the card says how many and why.
12. **A large theme has a cursor** (2026-12-24). `themes.export` with `after` answers a piece and `next`
    (`MishkaAutomation.Theme.Cut`). Each item stands after what it needs, so no piece waits for a later one.
    `from_site` reads the same pieces on the server.

## Limits

One bundle that a call carries is at most 921,600 bytes of JSON, since the hub's door takes a call of 1 MiB. One
import holds at most 2,000 items, 16 MiB and 40 levels. A larger theme comes in several calls, each with the
`import_id` the one before answered. A host may change them (`config :mishka_automation, MishkaAutomation.Theme`).

A model that carries the bundle pays for every letter of it twice, so `themes.export` answers at most what an
agent reads well (nine tenths of `MishkaAutomation.Hub.AnswerSize`'s 30,000 bytes) and refuses more with the way
to take it in pieces. It is never cut, as other answers are: half a bundle would write half a theme. `whole: true`
lifts that to a call's size for a program.

A theme of 61 components and 302 pages, in four bundles of 2, 418, 78 and 78 KiB, on a laptop busy with other
work (load 50), each through the hub's door (`test/mishka_automation/theme/scale_test.exs`):

| Step | Time |
|---|---|
| export of a bundle | 0.1 to 0.2 s (the first 1.2 s) |
| import: the small parts, 61 components, 152 pages, 150 pages | 0.6, 1.1, 19 and 19 s |
| publish: the card, then all 370 rows | 0.1 s, 8 s |
| undo: the card, then all of it | 0.04 s, 2.6 s |

A comparison reads the site in 14 queries whatever the size. What takes the time of an import of pages is the
core's own check: it compiles the code of each different page once, about 0.13 s, and remembers it.

## What stays open

- A page made after the import that calls one of its components by name is not seen by the undo: the core
  keeps no list of who calls a component (#364).
- The imports have no page in the admin, since no board draws one (#364).
- Drafts do not travel, and neither do a file's bytes.
- A tool with which an agent dry-runs any tool is not part of this: comparing is this theme's own.

## Not chosen

- Tools in the core: it would hold logic of agents and themes that only an extension uses.
- A `dry_run` flag on the import: a tool that writes or does not by a flag cannot be read-only for a key.
- Drafts and "inactive" rows written on the site before a person said yes: an inactive component of the
  same name would still be in the way of the live one, and four parts have no draft at all.
- A checksum or signature on the bundle: it would say who made it, not that it is safe, and each row is
  checked as an agent's anyway.
