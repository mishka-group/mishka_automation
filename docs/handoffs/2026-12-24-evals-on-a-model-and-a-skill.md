# Handoff: a model and a skill are tried on the examples first (#334, 2026-12-24)

Stage 7 of the plan on #25, after [the examples before a publish](2026-12-24-evals-before-a-publish.md).
Every trial is a run of `Evals.Runner` that ends `:apart`: it is never its suite's own result.
`Evals.Why` lists the reasons.

## What is built

- **A model**: `Evals.OnModel`. "Try a model" on Evals, "Try it now" on a suite's Models tab, "Try it
  first" on a job of the settings. `AI.Evals.Tried.put/3` puts the model on the draft's steps, and "Use
  it" saves that very draft, so its publish finds the answers. Under the bar for sure: it cannot be used;
  under it and not proven: it asks first.
- **The fallback**: after a night that asked and after a model's trial, the same examples run on the
  models the jobs fall back to (`why` "fallback"), with what is left of that run's cap and at most once
  a week while nothing changed. Its line is under the Models tab's rows.
- **A skill's new version**: `Evals.OnSkill`. `Skill :go_live` looks at the published workflows whose steps
  name the skill; `unchecked` and `anyway` took the place of `confirm`. The page's drawer shows both
  answers. With no example it goes live and says so. `:go_back` waits for nothing.
- **A night**: `Runner.still?/4` keeps every answer when nothing it depends on changed, for seven days
  (`Evals.Night.stale_days/0`). `Evals.NightNotice` tells the person "When evals run" names, and only
  when something got worse, went under its bar or could not run.
- **Money**: `Evals.Month` holds each run to what the site's month has left ("Evals may spend at most a
  month", 5 US dollars). A used month asks nothing, and a draft is then "Not checked".
- **What is kept**: the nightly purge takes results and removed cases by their two limits. A removed case
  is `removed_at`; Undo is `EvalCase :bring_back`.

## Known limits

- Runs that go on at the same moment may together pass the month's limit by less than their caps.
- A global skill tried by a master asks the sites' own workflows, twenty at most.
- A bot has no skill yet, so a skill is tried in workflows only.

## A host that updates

One `mix ash.codegen` and `mix ash.migrate`: `evals` on the skills' versions, `removed_at` on the eval
cases with its index, and their unique name only among the cases that are there.
