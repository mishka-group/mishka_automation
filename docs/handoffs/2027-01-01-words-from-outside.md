# Handoff: words from outside lower what a run may do

2027-01-01. The design and its reasons: [ADR 0100](../adr/0100-words-from-outside-lower-rights.md).

- **Done**:
  - The engine marks words from outside and keeps the mark through storing, retries, groups, loops, sub-workflows, agent
    turns, memory runs and what a run starts next (`Guard.Words`). A step type's author does nothing.
  - A step that sends marked words on, or does with them what cannot be undone, asks a person at every level
    (`Guard.Floor`, `Trust.Gate`, the hub's rule source `outside`). "I read it, go on" lifts it for the words the card
    named, in that run alone.
  - A run such words started reads through an agent what a signed-out visitor may (`Guard.Visitor`).
  - Every model step is handed such words as a reader of the page sees them (`Guard.Clean`). Classify and Extract are
    readers by themselves (`Guard.Reader`, event `"automation:guard:reader"`).
  - The Audit names a step that gives such words to an agent with tools, and a memory workflow that would send them on
    (`Guard.Ahead`).
- **Left as it is**: stored words keep no mark once they are read again
  ([#397](https://github.com/mishka-group/mishka_automation/issues/397)); limits for writers
  ([#392](https://github.com/mishka-group/mishka_automation/issues/392)).
- **For who adds a guest's run**: `Guard.Visitor` is the one place that says what such a run may read.
- **Checks**: the whole suite, lint and Dialyzer on GitHub for the branch; the tests it found red passed after their fix.
  Not opened in a browser.
- **Queries**: none more on a run (`guard/words_in_runs_test.exs` "the marks cost a run no query").
- **Migration**: one, `words_from_outside` (`touched` on step runs and gathered events), by `mix ash.codegen` in the host.
- **Guessed**: nothing.
- **Files for agents**: `CHANGELOG.md`, `docs/ai-security-review.md`, `docs/testing-plugins.md` and `GLOSSARY.md` updated.
  `TODO.md` and `usage-rules.md` are not needed.
- **Next**: look in a browser at a run page with marks, a card with "I read it, go on" on a computer and a phone, and the
  Audit line.
- **Questions for the owner**: none here; they stand in the lane's report.
