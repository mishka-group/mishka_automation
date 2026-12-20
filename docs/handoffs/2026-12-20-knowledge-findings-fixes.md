# Handoff: Knowledge findings from the Sonnet check (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). These fixes came out of Sonnet's browser check
of Knowledge on :4030. Each one has a test that failed first, and each was checked in the built-in
browser as a master (localhost) and as a site admin (127.0.0.1).

## What landed (master)

- `203854e5` **A private address is refused when it is added.** This covers a feed, a crawl, a
  captured link and the hub's `knowledge.add_source`. `Source.Link.check/1` runs
  `SafeFetch.check/2`, which resolves the name too, so `inside.example.com` pointing at 10.x is
  refused. The message is "The address points inside a private network." The hub's precheck
  refuses before the card (`KnowledgePrechecks`, `KnowledgeSourceAdd.refusal/1`). The check at
  fetch stays.
- `495095fe` **A link kept already is not kept twice in silence.** On the Capture page, a link
  that any note the person reads already keeps shows a box with the note's title and memory,
  plus "Open it" and "Keep another copy" (`Capture.kept_link/4`). In Add a note, the chosen
  memory refuses the link under the field unless "Keep another copy" (`again`) is on. No board
  had wording for this, so the wording is ours.
- `57c3d55f` **Capture → File uploads a new file.** "Or upload a new file" appears beside the
  library picker for a person who may add media (`admin:*:runtime:media`). The file is sent to
  the core's Media `:upload` action (accepted types and 50 MB come from the core; Knowledge's
  formats and 20 MB come from the form). The capture then reads it. A site admin without media
  access sees only the picker. No click in the picker navigates to the MCP hub (checked).
- `a6108ade` **See what it costs** waits until a model is picked. The button now sits inside the
  embedding form's placed body (`group :model`).
- `1ef91e92` **The eval case drawer** says where the note came ("Refund policy came at 4.") and
  lists every hit above it. A result keeps the titles down to the expected note, so a result
  now holds more than three titles when the note came lower.
- `21657205` **Weak match.** A hit that only the words arm found, whose best piece holds under a
  third of the question's words, gets `weak: true` and the label "weak match" on Find a note. It
  keeps its place and is never dropped. A question with a quote, a code or a number has no weak
  hit. The live suite on local-store gave 29/31, recall at 3 of 0.92 and MRR of 0.94 both before
  and after, with every case at the same rank. On a site with a live meaning space, meaning finds
  most hits, so the label shows rarely; the page test shows it on a site that searches by words.
- **gervaz PR #80** (`fix/fixed-filters-follow-url`): a table's `fixed_filters` now survive a URL
  change, so the Evals tabs and search narrow again. The cause was "argument suite_id is
  required" in the log after Do not pass. The main gervaz checkout is on that branch, because the
  host compiles it. Return it to master once #80 merges.

## Left alone, as decided

The 0.17 words score arithmetic, a note title not re-derived after a text edit, the stale-save
version number, and the MCP tools on page 2.

## Dev data

The leftover source `https://192.168.1.1/feed` (01a29441…) had already been removed (archived
16:22) before this lane reached it. The browser check left a personal note and media file
"shipping-times" on local-store.
