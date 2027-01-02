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
  - Where the words go decides (ADR 0100, "Amended: where the words go"). A step type says whom it reaches
    (`reaches/1`, `:anyone | :own_people | {:address, text} | {:sends, paths}`), `Guard.Floor.hold/3` and `held/2` read it.
  - Mail to people of the site alone goes by the level, to staff only, with a line above its text; the switch is in
    Settings, Limits (`SiteLimits.own_mail_asks?/1`).
  - A coding task of such words runs in the strict sandbox. An event nobody described counts as from outside.
  - A site trusts a connection or a signed webhook (`Guard.Trusted`, `:trust` and `:untrust`): the mark stays and names
    it, and only a step that cannot be taken back or has a risk class asks. The name in the mark is the source's as it was.
  - A note of Knowledge keeps `from_outside` and marks the run, the agent or the script that finds it. Notes written before
    the column count as the site's own.
  - The Guard tab, the level's drawer and the Audit say what the words change (`Builder.Guard.outside/3`, `Ahead.steps/3`).
  - A day's limits stand before every door of a trigger (`Guard.Limits`, [ADR 0110](../adr/0110-words-from-outside-have-a-days-limit.md)):
    `Limits.asked/2` is asked by `Actions.Fire`, `Triggers.Gather` and `Memory.Fire`, `Guard.Counts` counts in ETS and writes every
    five seconds, `Guard.Held` keeps, asks for and lets go what waits, `Guard.Known` knows the known writers.
- **Left as it is**: other stored words keep no mark once they are read again
  ([#397](https://github.com/mishka-group/mishka_automation/issues/397)). "Read a file" counts a file of the media library
  as staff's, since the library keeps no writer.
- **For who adds a guest's run**: `Guard.Visitor` is the one place that says what such a run may read.
- **Checks**: the whole suite, lint and Dialyzer on GitHub for the branch; the tests it found red passed after their fix.
  Not opened in a browser.
- **Queries**: none more on a run (`guard/words_in_runs_test.exs` "the marks cost a run no query").
- **Migration**: by `mix ash.codegen` in the host: `touched` on step runs and gathered events, `trusted_at` and
  `trusted_by_id` on connections and triggers, `from_outside` on notes and their items; for the limits the tables
  `mishka_automation_guard_counts` and `mishka_automation_guard_writers`, `trigger_id`, `held_why`, `held_until` and `held_writer` on runs,
  `trigger_id` on usage and `limits` on triggers.
- **Guessed**: nothing.
- **Files for agents**: `CHANGELOG.md`, `docs/ai-security-review.md`, `docs/testing-plugins.md` and `GLOSSARY.md` updated.
  `TODO.md` and `usage-rules.md` are not needed.
- **Next**: look in a browser, on a computer and a phone, at the trust of a connection and a webhook, the Guard tab of a step
  that reads such words, a mail to staff, the Audit's lines, the Limits and Known writers windows of a trigger, and the page of
  a run that waits at a limit.
- **Questions for the owner**: none here; they stand in the lane's report.
