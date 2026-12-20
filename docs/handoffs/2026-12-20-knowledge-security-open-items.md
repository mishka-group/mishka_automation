# Handoff: the two open items of the Knowledge security review (#246, 2026-12-20)

The review is `docs/knowledge-security-review.md` (findings 4 and 6); the decision is ADR 0037,
point 11. Both are on `master`.

## What changed

- **A run reads no personal note, not even its own person's.** `Knowledge.Reader` has
  `personal` (true unless made with `personal: false`). `RunReaders` (durable and memory runs),
  `Reader.for_run/4` and the eval suite's reader set it false. `Search.base/2` then adds
  `scope != :personal` before ranking (one filter beside the ladder; the ranking SQL of #248 is
  untouched), and `System.Filter.personal` carries it to a plugin store. `RunReaders.in_project/1`
  also drops notebooks from a run's memories, so Keep a note refuses one, and
  `Builder.KnowledgeSetup.choices/1` and the workflow page's "Knowledge it reads" offer none.
  Still found by the owner: the page, their agent key, Lua outside a run (a Test run, the third
  clause of `RunReaders.for_step/2`). `ef6b0848`'s "A personal note" title is gone: a suite never
  sees one.
- **`pdftotext` is killed.** `Parser.Pdf` runs it through a port: past `:timeout` or past
  `:max_bytes` (20 MB, the largest file a memory takes) it gets `kill -KILL` and the parse waits
  for its exit status before it answers.

## Tests

`parser/pdf_test.exs` (stand-ins `pdftotext_slow`, `pdftotext_huge` write their pid and the test
checks it is gone), `search_test.exs`, `workflow_steps_test.exs`, `script_api_test.exs`,
`security_review_test.exs`, `Test.KnowledgeSystemCase` (built-in and reference store).

## Gotchas

- The old `System.cmd` in a task left `sleep 600` running and the `mix test | tail` pipe open:
  a test of an external program must check the OS process, not only the answer.
- `hub/automation_tools_test.exs` fails on master already: `knowledge.add_source` is in the
  catalogue the test lists without it (not this change).
