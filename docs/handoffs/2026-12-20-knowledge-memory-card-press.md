# Handoff: Knowledge, a memory card's press (2026-12-20)

The owner pressed "Blog check" on Knowledge's Memories: the card lit faintly, and the page seemed
to jump to the top. Plan #228 (`docs/knowledge.md`); fixes on `master` (7c4a06fd, 8fb845eb).

## What it does now

- **A press brings the list into view.** The card's `phx-click` is
  `JS.push("knowledge_memory") |> JS.focus(to: "#notes-heading")`, so the browser scrolls to the
  Notes heading at once, before the reply. The heading reads "Notes in Blog check", with its count
  and Show all. Pressing the picked card again only clears (no focus). `?mem=` stays in the
  address, so a reload or a shared link opens the same way.
- **The picked card is plainly picked**: a two-pixel indigo border, a tint and a "Showing" badge
  with a check, plus `aria-pressed`, `aria-controls="notes"` and a focus ring. It is a `<button>`,
  so Enter and Space work.
- **A linked memory (Blog, Document, Site pages) lists its pages**: a read-only line naming its
  system, then `KnowledgeItem`'s new view `:memory_pages` (filter `memory`, every state but gone)
  drawn by `Templates.KnowledgeMemoryPages`: title, address (a link only for a site path or a web
  address) and In search / Waits / Failed / Skipped, 8 at a time with Show more pages. Each page
  is read as the reader may read it (the reach tags).

## Why the page jumped

1. `.mk-card:hover`'s box-shadow replaced the picked ring, so after a click the card looked
   barely picked.
2. A pick changes the memories table's `url_state`, so gervaz reads it again. The template drew
   its skeleton on that read too, which added a row of tiles above the list. The skeleton now
   shows only on the first read (`loading_type == :initial`).
3. A first try focused the heading from `phx-mounted`. That ran in the middle of the reply's
   patch and could leave the page near its top. The focus now happens on the press itself.

## Tests

`knowledge_page_test.exs` ("a memory card keeps the notes to it…", "an address with a memory
opens…"), `knowledge_linked_page_test.exs` (the pages listed, the read-only line).

## Checked in the built-in browser

Checked on a second host server, `:4031`, which compiled the new code; `:4030` runs a build from
before these commits until whoever started it restarts it. As master (localhost) and as the site
admin (127.0.0.1, its own cookie, so the master stayed signed in): Blog check, Docs check and
Site pages check (22 pages, Show more pages to 16), Operations (a built-in memory with no notes),
Enter and Space, a second press clears without scrolling, and a reload with `?mem=`. Phone width
375 too. The server log showed no error from these pages.

## Gotchas

- The host's code reloader does not reload path deps (`__extensions/*`). To run new Automation
  code without stopping someone else's `:4030`, clone `mishka_cms/_build/dev` with `cp -Rc`, point
  each `lib/*/priv` symlink at its absolute target (they are relative), link the tailwind and
  esbuild binaries next to the clone, and start `PORT=4031 MIX_BUILD_PATH=<clone> mix phx.server`.
- The sweep (32d48c05) added `swept_at` and `full_swept_at` to the memories. The host then needed
  a local migration (`20261220204547_knowledge_memory_sweep_cursor`, generated and run on the dev
  DB), or every page raised `PendingCodegen`.
