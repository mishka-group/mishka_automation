# Handoff: an AI step in the Builder (#266, first half, 2026-12-21)

The Step tab of `ai.generate`, `ai.extract`, `ai.classify`, `ai.compare` and `ai.agent`, the
Sandbox's "Run it for real", the Audit's lines and the Library's "How one step is put together".
The other half of #266 is the run's Cost tab, its Facts and the cost columns of Runs and Workflows
(`2026-12-21-run-costs.md`).
`docs/ai.md`, "The steps in the Builder", says how it works.

## Where things are

- `lib/mishka_automation/ai/builder/`: the forms (`prompt_setup.ex`, `tools_setup.ex`,
  `skills_setup.ex`, in the domain `MishkaAutomation.AI.Builder`), what they offer (`offers.ex`,
  `shelf.ex`) and the check of typed rows (`rows_fit.ex`).
- `lib/mishka_automation_web/ai/step_inspector.ex` and `ai/inspector/`: the chips and the field
  types; `ai/step_audit.ex`: the Audit's lines (`ai/hooks/audit.ex` adds them).
- `lib/mishka_automation_web/ai/library.ex`: the Library's Tools and Skills tabs
  (`ai/hooks/library.ex` adds them).
- `lib/mishka_automation/builder/setup_form.ex`: how any step type's own form saves.
- `lib/mishka_automation_web/builder/step_inspector.ex`: the contract of `inspector/0`.
- `lib/mishka_automation_web/library/anatomy.ex`: the Library's step.
- `workflow/sample.ex` `prompt`, `skills` and `models` read the steps' own settings
  (`Workflow.Page.ai_models/2`).

## Numbers

The Library's tabs: the same reads as the chips, when a tab opens; none for a search, a page or a
press. Prompt: seven queries when it opens (five for the jobs and models, two for what the step cost a run
lately; one of those two before the first run), none while typing; a comparison two more for each change of its
candidates. Skills: one query. Tools: at most one. Audit: none without an AI step, else five, two
more a comparison, up to two for the people agent steps name. Library: six. A workflow's page: two
for its models, none without an AI step.

## Left

- The first browser check's findings are fixed (2026-12-22, below); they were proven by tests, so
  look at them once more in the browser, as a master and a site admin and on a narrow screen.
- Rows of labels and fields move (#289), and the Library has its Tools and Skills tabs (#284), once
  a host runs mishka_gervaz 0.0.17 and mishka_cms_builder 0.0.6 (their open PRs 82 and 90). Until
  then both are off by themselves. After the releases: raise both in `mix.exs`, then drop
  `ai/builder/rows_move.ex`, what `ai/inspector/picks_handler.ex` works around and
  `Builder.Library.draws_tabs?/0`.
- The Checks chip (#41); a prompt's Versions and tests
  (#43); My own agent and Server agent (#40, #71).
- Two field types are not only for AI and belong in gervaz one day: a label with a line at its
  right (the prompt's tokens), and a picker that searches and pages a list and asks one choice of
  each pick (`ai/inspector/picks.ex`).

## Fixed after the first browser check (2026-12-22)

- The settings struct refuses a most cost of 0 or less; the other caps already did. A limit is said
  with its numbers and the field's own label (`StepType.Page.Fields.plain/3`), a list's rows with
  what each needs (the step type's `row_words/0`).
- What holds a publish is one rule, `Builder.Publishing.holds?/1`: an error, or the first try in the
  sandbox. The Publish button's look, the publish window (its own block with "Try it now", and why a
  press was refused) and the Audit's summary follow it. The try stays a warning in the Audit, since
  the builder refuses the Preview while an error stands.
- `ai/inspector/picks_handler.ex` holds a comparison to three models, says a pick that does not fit
  at once, and leaves the list open or shut when a chip is taken off.
- "From its runs" and the Overview's last runs count runs outside the sandbox alone.
- A run's Input and Output show a number of tokens (`Engine.Lines`): a whole number under a listed
  name, never a text and never another name.
- The "Checks and evals" tab has no count, and its samples carry the Sample chip.

## Host

No migration: the forms have no table.

## Gotchas

- A gervaz field type that draws its own label puts `data-role="automation-own-label"` on its
  root, and `UIAdapter.field_wrapper/1` hides the stock one.
- "Never" on a tool takes it off the step: the settings hold no such answer, and a tool that is
  not on the step is never offered.
- The page saves a change in a task, so a test that reads the saved draft renders and waits with
  `render_async/1` first.

## The design pass of 2026-12-22 (#266)

- The library's AI steps are Generate, Extract, Classify, Agent, Coding agent (muted, a family's
  `later/0`, #40) and Compare models. The type ids did not change.
- The Inspector's head of a step (`StepRail.head/1`) and the Library's Tools and Skills tabs show
  with mishka_cms_builder 0.0.6 (#284). With 0.0.5 the head's line stands under the builder's own.
- The Publish window lists the Audit's four `ready_*` checks. The board's fifth, saved test cases,
  waits for the prompt tests (#43).
- An agent's card is in words (`Agent.Review.decision/5`), and an approved card says how its run
  stands when the deck is read: a run that ends while the page is open shows at the next read.
- No migration.
