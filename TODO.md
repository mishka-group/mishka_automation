# What is still a placeholder

The admin pages follow the approved design (`develop/mishka_automation_design/site`). Where Automation does not store the data yet, a page shows a placeholder value. Every placeholder has a `# TODO:` in the code, and a line here. Tick the line when the page reads real data, and delete the placeholder and its `# TODO:` in the same commit.

Find them all with:

```bash
grep -rn "# TODO" lib
```

## Workflows list

- [ ] **Cost column:** the cost of a run, priced from the live version's steps. Real once runs record what their models and tools cost. `templates/workflow_parts.ex` `cost/1`
- [ ] **Evals button** ("Evals: x of y pass"): counts sample eval cases. Real once eval suites exist. `workflow/sample.ex` `evals/1`; its link goes to the failing workflows until the suites page exists, `live/admin/dashboard/workflows/index.ex` `evals_path`
- [ ] **Change the budget** (selection bar): opens nothing real yet. Needs a form that sets the budget of many workflows, once budgets are stored. `live/admin/dashboard/workflows/index.ex`

## One workflow

### Overview

- [ ] **Step kinds** "AI step", "Coding agent", "Check": stand-ins read from the step's id. Real once those step types exist; then re-seed. `workflow/sample.ex` (stand-in kinds, `kind_does`)
- [ ] **Prompt of an AI step.** Needs AI steps. `workflow/sample.ex` `prompt`
- [ ] **Cost a run** tile and step costs. Needs runs and step runs that record their spend. `workflow/sample.ex` `run_cost`, `step_cost`, `cost_of`
- [ ] **Budget this month** ("$x of $y"). Needs stored budgets and recorded spend. `workflow/sample.ex` `budget`
- [ ] **What it uses:**
  - [ ] **Tools:** the tool each step calls, linked to its Tool page. `workflow/sample.ex` `tools`
  - [ ] **Skills:** linked to the Settings page until a Skill page exists. `workflow/sample.ex` `skills`
  - [ ] **Models:** from the AI step's settings. `workflow/sample.ex` `models`
  - [ ] **Knowledge:** linked to the Projects page until a Knowledge page exists. `workflow/sample.ex` `knowledge`
- [ ] **Proof** (eval cases, checks on steps). Needs eval suites and recorded checks. `workflow/sample.ex` `suite`, `step_checks`

### Trust and budget tab

- [ ] **Budget rows** and its **Change** button. Needs stored budgets and their form. `workflow/sample.ex` `budget_rows`, `budget_path`
- [ ] **Evidence for the next level** (runs at this level, failed checks in the last 7 days). Needs recorded level changes and checks. `workflow/sample.ex` `evidence`
- [ ] **Ask to go up:** only shows the evidence in a toast. Needs level requests sent to a person who may raise it. `live/admin/dashboard/workflows/show.ex`
- [ ] **Level history** "Approved by … after N clean runs". Needs a raise-the-level action. `workflow/tabs/trust.ex`

### Checks and evals tab

- [ ] **Checks on each step**, what happens when one fails, and the pass rate. Needs recorded checks. `workflow/sample.ex` `step_checks`
- [ ] **Eval suite**, its last result, **Run it now** and **Open the suite**. Needs eval suites and their page. `workflow/sample.ex` `suite`, `suite_path`; `workflow/tabs/checks.ex`

### Versions tab

- [ ] **Evals pill** on each version. Needs eval results kept per version. `workflow/sample.ex` `version_evals`

### Draft checklist

- [ ] **Budget, eval cases and checks** items of a draft with an AI step. Needs budgets, eval suites and checks. Move them into `MishkaAutomation.Workflow.ToDo` then. `workflow/sample.ex` `draft_items`

## Runs list and one run

- [ ] **Cost** of a run and of each step. Needs recorded spend. `workflow/sample.ex` `run_cost`, `step_costs`
- [ ] **Cost tab** of a step: model calls, tokens, tool calls, spend. `workflow/sample.ex` `spent`
- [ ] **Budget for this run** in Facts. Needs a per-run cap and recorded spend. `workflow/sample.ex` `run_budget`
- [ ] **What it read** link: goes to the Projects page until knowledge exists. `live/admin/dashboard/runs/show.ex` `read_link`

## Templates

- [ ] **Usual cost** of a template. Needs recorded run costs of the workflows made from it. `workflow/sample.ex` `usual_cost`
- [ ] **Describe what you want:** opens Start empty until the assistant exists. `hooks/templates_page.ex`

## Decisions

- [ ] Filled in when the Decisions page follows the design.

## Everywhere

- [ ] **Person names** are read from the email address. Real once core's accounts carry a name. `people.ex` `display`
- [ ] **A person's page:** a name links to the People list until Automation has a page for one person. `routes.ex` `person_path`
