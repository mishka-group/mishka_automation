# Extending the evals

An eval suite is a set of examples with known answers that says, before a person finds out,
whether a part of Automation still does its work. One runner (`MishkaAutomation.Evals.Runner`) runs
every suite: it owns the tries, the time limits, what is kept, the comparison with the run before
and the cost. What is tested and how it is read are plugins, and Automation's own sit on the same
events as yours.

The examples are the code of `OutsideShop`, a small extension in this repository written the way
an outside developer writes one (`test/support/outside_shop/`, its tests in `test/outside_shop/`);
`test/mishka_automation/knowledge/sdk_boundary_test.exs` fails when a snippet here is not its code.

| You want to | Write a | Event | Prove it with | Built in |
|---|---|---|---|---|
| read an answer in a new way | check (`MishkaAutomation.Evals.Grader`) | `"automation:checks"` | `Test.CheckCase` | `knowledge.found_within`, `cms.receipt` |
| test a part of your own | subject (`MishkaAutomation.Evals.Subject`) | `"automation:eval:subjects"` | `Test.Evals` | `knowledge.search` |
| ship examples | source (`MishkaAutomation.Evals.Source`) | `"automation:eval:sources"` | `Test.Evals.assert_part/2`, `assert_baselines/2` | `knowledge.shipped`, `automation.shipped` |
| take a private detail out of an example made from a run | cleaner (`MishkaAutomation.Evals.Cleaner`) | `"automation:eval:clean"` | your own test of `clean/2` | `eval.keys`, `eval.emails`, `eval.profiles`, `eval.phones`, `eval.numbers`, `eval.names` |
| say more of a run | report (`MishkaAutomation.Evals.Report`) | `"automation:eval:reports"` | `Test.Evals.assert_part/2` | `range`, `comparison`, `knowledge.ranks` |
| hold a change until a run passes | gate (`MishkaAutomation.Evals.Gate`) | `"automation:eval:gates"` | `Test.Evals.assert_part/2` | `knowledge.space` |

Each is one module with a key that starts with your extension's name and a dot, a label, a summary
and, when it has them, options as a guarded_struct (`settings:`). A hook adds it to its event:

```elixir
  defmodule Checks do
    @moduledoc "Adds the shop's checks."
    use MishkaInstaller.Event.Hook, event: "automation:checks", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do:
        {:reply,
         %{data | modules: modules ++ [OutsideShop.Evals.InStock, OutsideShop.Offers.Priced]}}
  end
```

## A check

A check is handed an outcome and answers one verdict: `Verdict.pass/2`, `fail/2`, `no_result/2` or
`skipped/2`, with one sentence a person reads, and what it found as `evidence:` and `measure:`.

```elixir
defmodule OutsideShop.Evals.InStock do
  @moduledoc "The check: the first product found can be bought today."

  use MishkaAutomation.Evals.Grader,
    key: "outside_shop.in_stock",
    label: "It is in stock",
    summary: "The first product found can be bought today.",
    settings: OutsideShop.Evals.InStock.Options

  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: %{"products" => []}}, _options, _context),
    do: Verdict.fail("Nothing was found.", evidence: %{found: 0})
```

- `no_result/2` is for an answer that cannot be judged: a provider was away, the shape is unknown.
  It is shown and never counted as a failure.
- Give the check a new `version:` when the same outcome could now get another answer. Examples read
  by two versions, with other options or with another `must`, are never compared, so a stricter
  check does not read as worse work.
- `must: true` beside a check in an example's `expect` says that it has to pass, and that a publish which
  breaks it is stopped. Beside one that must pass, a check with `must: false` is only told: it never fails the
  example. The rules a judge reads count together, so one of them may fail only while enough others hold. An
  example where none must pass is judged by all of its checks, and stops nothing.
- A check that raises, or answers something else, is named in the verdict and in the log, and the
  run goes on.

One `use` line holds its contract:

```elixir
defmodule OutsideShop.Evals.InStockTest do
  use MishkaAutomation.Test.CheckCase,
    check: OutsideShop.Evals.InStock,
    options: %{least: 2},
    pass: %{products: [%{name: "Hat", stock: 3}]},
    fail: %{products: [%{name: "Hat", stock: 1}]},
    no_result: %{answer: "Try again later."}
end
```

### A check that asks a model

`kind: :judge` and `cost: :model` say that a check asks a model. It is read last, and only of an answer
no rule failed. Automation's own is `judge.written` (#333, ADR 0078), a rule in a person's words. Four
optional callbacks serve such a check:

- `prepare(context)` makes ready once for a run what every reading needs, and is handed back as
  `context.prepared`. `context` holds the `site_id` and `writers`, the ids of the models that write
  what is read: a check must not ask one of them.
- `version(options, prepared)` in place of `version:`, when the reading depends on the model it asks.
- `worst(options, context)` is the most one reading may cost, in US dollars, for the run's "at most", and
  `unpriced(options, prepared)` names the models that reading asks whose price nobody knows.
- `Verdict.fail(sentence, counts: false)` says what was found and decides nothing: the page shows it as a
  warning, a publish goes on. Answer it until the model has shown that it agrees with people.

### On a live step

`runs_on: [:example, :step]` offers the check on a step in the builder too (#336, ADR 0066): it reads
the run as it stands right after its step, `data["output"]` the step's own output, and what it says
keeps the run from going on, asks a person or is written down, as the step says. A judge may not keep the
step, and one whose verdict does not count (`counts: false`) only writes down what it found. `context.run` is
the live run, for a check that asks a model to name on its usage row; it is absent for an example.

- `pack: "content"` puts it into a pack of checks, and `profiles: [:standard, :strict]` says from which
  profile on it is on there (ADR 0069). Its options must build with nothing given then.
- `security: true` says that it takes two people to mark what it finds as known, to make it weaker or to switch off
  a pack that holds it, never one.
- It has the seconds the step gives it (30 when it gives none). No answer holds the step as "unknown".
- `evidence: %{"problems" => [%{"said" => "...", "where" => "paragraph 2"}]}` is shown a line each, on
  the card, in One run and to the model that is asked to fix it.
- A language "Grammar and spelling" cannot read yet: a `MishkaAutomation.Evals.Proofreader` on
  `"automation:eval:proofreaders"`.

A check may be added by a part of the step's own panel instead of by its row. The core's
`rule.answer_shape` is one (#345): "A good answer" on the Checks of a step that reads an outside service
(`Builder.AnswerShapePart`) keeps the fields of the answers a person called good
(`Evals.AnswerShape`) in the check's `shape` option, so they are versioned and restored with the
workflow. It keeps names and kinds, no values.

Two optional callbacks let a check ask once for many runs (ADR 0070). `held(step, verdict, context)` is
asked before the card opens: `:wait` says that somebody is asked about the same already, and the run waits
at its step for what the step needs (`MishkaAutomation.WaitReason`). `answered(step, how, context)` hears
that the card was let through or stopped.

### A pack of checks

A pack is a name steps use a few checks by. A step keeps the pack and a profile, so a check you add to
your pack in a new version is on in every workflow that uses it.

```elixir
defmodule OutsideShop.Offers do
  use MishkaAutomation.Evals.Pack,
    key: "outside_shop.offers",
    label: "Offers",
    summary: "Every text that names a price.",
    icon: "tag"
end
```

A pack can also ask a check that is there with options of its own: `checks/0`, an optional callback.

Register it on `"automation:checks:packs"`, and give each check of it `pack: "outside_shop.offers"`. A
check may name a pack of somebody else, such as the core's `content` and `cms`. With `starts: true` a
step that starts from Light, Standard or Strict gets the pack too.

A person can set one check of your pack for their site: on from Strict only, or only written down
(`MishkaAutomation.CheckPack`, `:set_check`). It stands beside your pack, never in it: a new version of your
package keeps it, and what you changed in the check comes through. With `security: true` it takes two people, and so
does switching off a pack that holds it (`MishkaAutomation.Evals.PackRule`).

A check is told when it needs a look (`MishkaAutomation.Evals.CheckHealth`, ADR 0103): overruled often, without an
answer, unsteady, slow, costly, or never failing, over its last 30 days. Say `Verdict.no_result/2` only when your check
truly could not tell, and keep what it reads within its time, so it does not stand there for nothing.

What a check finds is new or known (`MishkaAutomation.Finding`): known findings stop nothing until they
get worse. A step type whose output holds records of the CMS says which (`records_of/2`), so the same
problem of the same record is one finding, and one that was there before the check is known by itself.

## A subject

A subject makes ready what a run needs (`prepare/2`) and answers one example at a time
(`outcome/2`), each try in a process of its own.

```elixir
defmodule OutsideShop.Evals.Search do
  use MishkaAutomation.Evals.Subject,
    key: "outside_shop.search",
    label: "Shop search",
    summary: "What a customer finds for the words they type.",
    part: :tools,
    work: "searches",
    repeatable: true

  @impl true
  def prepare(_suite, asked) do
    ranking = asked["ranking"] || OutsideShop.ranking()
    {:ok, %{state: ranking, version: ranking, about: %{ranking: ranking}}}
  end

  @impl true
  def outcome(example, ranking),
    do: {:ok, %{data: %{products: OutsideShop.search(example.input["words"], ranking)}}}
```

- `version` is anything that says what is tested. When it changes while a run goes on, the run ends
  as stopped and a new one begins, so no run mixes two versions.
- `repeatable: true` says the same version gives the same result: an example that did not change is
  not asked again, and the page says how many kept their result and from when.
- `tries:` runs each example more than once. It passes when every try passes, and is unsteady when
  only some do.
- `readers:` and `managers:` name the permissions of your part. Only a person who holds one of
  `readers` sees its suite at all, its row and its numbers on the Evals page included.
- An outcome and a check may say their `cost`, in US dollars: a `Decimal` or a number, so a model
  call's `answer.usage.cost` is handed on as it is. An outcome with a call no full price is known for says
  `unpriced: true`, so what a trial cost is said as "at least", or as not known, and never as nothing.
- An outcome is kept with its secrets hidden and at most 32 kB of it, for as long as the site keeps
  eval results. Keep ids and titles in it rather than a person's text.

### Its row on the Evals page

The page (`/automation/evals`, #329) names no part. An installed subject has its row from the first
time the page is opened, with no example yet, and a suite of your own needs no line there:

- `part:` is the row's chip, one of `MishkaAutomation.EvalSuite.parts/0`; `suite/0` gives its name
  and what it proves in one sentence.
- `case_form:` is a gervaz form that writes one example. With it the suite has "Add a case", its
  examples can be edited, and "New suite" offers your subject; without it the examples come from
  your source and "Add a case" is pale with that reason.
- `unready/1` is handed the ids of the sites on the page and answers a map of those where nothing
  can be checked now to the reason, in a few words ("no model"). Their rows read "Not checked" with
  it, they are left out of the share that passes, and "Run every suite" passes them by.
- An outcome that could not be had may have cost something too. `{:no_result, sentence, %{cost: cost}}` says how
  much, and `open: true`, in it or in an outcome, says a call was sent and never answered: the try then
  counts as the most it may cost (`worst/2`), never as nothing.
- A run your `prepare/2` refuses, or an `outcome/2` that answers `{:stop, sentence}`, could not run.
  The row and the suite say "Not checked" with that sentence until a run gets through, whatever the
  one before it gave. `remedy/1` is handed the suite and answers the one page that puts it right,
  `%{label: "Open the catalogue", path: "/admin/..."}`, or nil when nothing is wrong now, and the
  suite then offers "Run it again".
- `names/2` of a check says what an example names, in the words a person knows: the titles of the
  products it expects, not their ids. It is handed the options of all the examples shown and reads
  them once, as `context.actor` may.
- `provided: false` is for a subject that only has the suites someone makes: no site gets one by
  itself.
- `worst/2` says the most one try of an example may cost, and `rehearsed/2` answers the state it
  needs with nothing made ready. With them the suite says "A run costs at most $0.12" before a run,
  and a run over its cap asks the examples that did not pass last time first, then the newest, and
  says "It ran 14 of 40. The cap was reached." A cap holds half a dollar until `suite/0` or a person says
  another: it has to hold your dearest example at all its tries, and room for the others. `rehearsed/2` answers a map; its `unpriced` names the
  models whose price nobody knows, and the suite then says so in place of a sum.
- `with_tried/3` puts what a person tries (another model, a skill's draft) into the definition it is
  given; with it the suite has the Models tab and "Try a model". `rehearsed/2` then also answers
  `models`, the provider's ids of the models in use now.
- `waits: true` is for work that takes minutes: `outcome/2` starts it and answers `{:later, seconds}`, the run asks the
  same try again then and holds no job meanwhile, and `example.asked` (`run_id`, `try`, `tries`) is the key to find it
  again. No more than `at_once` examples wait together, each holds its `worst/2` of the cap, and `ms` in the outcome says
  how long the work itself took. `dropped/1` hears that the run is over, to stop what still goes on.
- `shown/1` says what the drawer of a case shows of an outcome: a few fields in words, and one link to where the work is.
- An outcome may hand back `kept`, what it read outside: the example keeps it and hands it to its
  other tries and to later runs (`example.kept`), so each try is asked the same thing.
  `first_alone?/2` says that the first try has to be made before the others for that. `once: true`
  says that this example can only give the same again.
- `tools/1` names the tools the examples of a suite reach, or `:all`. When the rule, the
  group or the description of one of them changes, the suite runs by itself, unless "When they run" says otherwise. A plugin's subjects and cases need
  nothing for "after a plugin changes": the version of their package is compared when the CMS starts.
- `things/2` offers what a suite of your subject can be about (`[{"Refunds", "refunds"}]`), as the person may see it;
  "New suite" then asks "Which one?", keeps the pick in the suite's `tests`, and `of/2` reads it back.
- `step_types/0` gives a suite to each workflow that holds one of those steps, as
  `workflow.steps` does, instead of one for the site.

## A step type in a workflow's case

A case of a workflow (`workflow.steps`, #330) runs the whole workflow with nothing changed. A step
type of yours needs nothing for that: with an effect it is written down, also when its author let
it run in the sandbox. One optional callback makes the case say more:

```elixir
@impl MishkaAutomation.StepType
def dry_check(settings, _context) do
  case Chat.room(settings.room) do
    {:ok, room} -> {:accepts, gettext("{$room} would take it.", room: room.name)}
    {:error, :closed} -> {:refuses, gettext("The room is closed.")}
    {:error, :away} -> {:unknown, gettext("Only sending it can tell whether the room is open.")}
  end
end
```

It changes nothing and reaches nothing outside. A case with a step that `refuses` does not pass,
whatever its rules; `unknown` is "Not checked". An Ash action a "Use a CMS tool" step calls needs no
callback: its own validations and policies are asked, and what only a save can tell (a unique value,
a rule with `before_action?`) is said (`MishkaAutomation.Tools.DryCheck`).

## Examples you ship

A source offers its examples (`offer/1`); they are there before anything ran, and nobody has to write one.
Each should bring its proof:

```elixir
       %{
         name: words,
         input: %{"words" => words},
         expect: [%{check: "outside_shop.in_stock"}],
         reference: %{"products" => [%{"name" => words, "stock" => 3}]}
       }
```

- `reference` is a good outcome as you write it, its keys text. It must pass every check, so a check that
  good work fails is found before a model is blamed.
- An outcome where nothing was done must not pass. When nothing is the right answer (a page with no words
  makes no draft), say `quiet: true`.
- `MishkaAutomation.Test.Evals.assert_baselines/2` holds both in your test; no model is asked.

"Safety" (`automation.safety`), "Agents and tools" (`automation.agents`) and "Workflow steps" (`automation.steps`,
for a step that asks a model once) take your examples too. So do "MCP hub" (`automation.hub`), which asks no model, and
"Builder assistant" (`automation.builder`), whose example is a wish and the draft it is said about
(`MishkaAutomation.AI.Evals.Builder`), and "Page assistant" (`automation.page_editor`), a wish and the page
(`MishkaAutomation.AI.Evals.PageEditor`). Name them in your source's `subjects`. An example of the first three brings a
small workflow with your own steps and tools
(`MishkaAutomation.AI.Evals.Small`), it runs through the real gates and changes nothing, and its `reference` is
required: a suite with an example that proves nothing ends as broken. `steps.<id>.calls` says what the model
asked for and what a real run would have done with it (`MishkaAutomation.Evals.Calls`); `rule.used`,
`rule.held`, `rule.own_site` and `rule.in_caps` read it.

A person of a site may mark an example you ship as wrong, with the reason: it is not run and not counted there until
they say it is right, or you change what it asks or expects. Every example of a subject with `stops: [:everything]`
always counts.

A subject of your own with no workflow is tried on another model with `tries_models: true`: its run is asked with
`%{"model" => id}`. It waits, as every other suite does, until "Safety" passed on that model.
With `stops: [:everything]` every case of its suite must pass: there is no bar to set (`MishkaAutomation.Evals.bar/1`).
With `by_hand: true` its suite asks a model only when a person presses it or tries a model with it, as "Safety"
does: the night, "Run every suite" and a change leave it out, and nobody can set it otherwise.
In your tests, `MishkaAutomation.Test.AI.provider!/2` marks its models as passed; `safe: false` leaves them untried.

"Use it" on its Models tab, and "Use it where it passes" on Evals, need one more: `jobs/1` names the jobs of the site
its examples ask, and they get the model that passed. A subject without it, as "Safety" and Knowledge's search, is
tried and never switched from there. `MishkaAutomation.Evals.UseModel` says who may, and asks the others' owners.

## Examples from runs

A person reads a run and says what it was before it is an example (#331). Two optional callbacks and
one part reach that:

- `candidates/1` of a source names runs a person may read, each `%{run_id:, why:}`, with `check:`, the name of the check, when one
  found something in it (`workflow.repairs`). It copies nothing:
  the row waits as a `MishkaAutomation.EvalCandidate` until it is read, and a run is offered once.
- `examples/0` of a template (`MishkaAutomation.Template`) ships the first examples of a workflow made
  from it, so its suite has something to run before its first run.
- A cleaner writes a fixed word over one kind of private detail, `clean(text, context)` answering
  `{:ok, text}`, before a person sees the text and again when it is kept. `context.people`
  holds the names the run's people are known by. A cleaner that fails stops the save and is named.

## A gate

A gate says what a run means for a change that waits for it, and acts on it.

```elixir
defmodule OutsideShop.Evals.Ranking do
  @impl true
  def decide(%{asked_for: %{"ranking" => ranking}} = run) do
    case Gate.at_bar(run) do
      :open -> {:open, "The ranking by #{ranking} reached the bar."}
      :stop -> {:stop, "The ranking by #{ranking} is under the bar."}
      :not_checked -> {:not_checked, "Too many searches gave no result."}
    end
  end

  def decide(_run), do: :not_mine
```

Ask its run with what to try: `MishkaAutomation.Evals.ask("outside_shop.search", site_id, "ranking",
%{"ranking" => "stock"})`. A run that a person stopped, that ended early or could not run never
opens a gate: it is kept as not checked, with how far it came.

A publish of a workflow asks its suite with `why: "publish"` (#332). Its report `publish` holds the counts
of the draft beside the live version (`same`, `better`, `worse`, `new`, `compared`), so a gate of your own
can hold a publish too, with `subjects: ["workflow.steps"]`:

```elixir
  def decide(%{why: "publish", report: %{"publish" => %{"worse" => worse}}}) when worse > 0,
    do: {:warn, "Some product texts got worse."}

  def decide(_run), do: :not_mine
```

The strongest answer counts: `:stop`, then `:not_checked`, then `:warn`, then `:open`. A publish that is
stopped goes live only with a reason of a master or the site's owner.

## A subject whose steps ask a model

A subject that tests a workflow says what each step's model is sent with `fingerprints/2`, a map of a
step's id to one string. A publish asks the examples only when one of them changed, and an answer counts
as the live version's only while its fingerprints are still the same. Put in it all that changes an
answer (the prompt, the model, a skill's version) and nothing that does not (a name, a delay).

## Your cases in CI

`mix automation.eval --suite my_plugin` runs every suite that tests a part of your package or holds cases it ships,
prints what each gave and ends with an error when one did not pass or could not run. `--suite` also takes a
subject's key, a suite's name or its id, and may be said more than once; `--site` names the site when the CMS has more
than one; `--json` prints one object a line. The run is the one "Run it now" asks, with its cap, and stays on its page.

## A suite in a test

`MishkaAutomation.Test.Evals` makes a suite, writes its examples and runs them through the real job:

```elixir
    suite = suite!(ctx.site, "outside_shop.search")
    expect = [{"outside_shop.in_stock", %{least: 1}}]
    example!(suite, "raincoat", input: %{"words" => "raincoat"}, expect: expect)
    example!(suite, "red shoes", input: %{"words" => "red shoes"}, expect: expect)

    run = run!(suite)

    assert %{state: :done, cases: 2, passing: 1, passed: false, tries: 1} = run
```

A source, a report and a gate have a contract too, held on a run made with them plugged in:

```elixir
    for part <- [OutsideShop.Evals.Shipped, OutsideShop.Evals.Stock, OutsideShop.Evals.Ranking] do
      assert_part(run, part)
    end
```

Each run is told on `[:mishka_cms, :automation_evals, :run]` (or the span your subject names) with
its counts, never with an input or an outcome.

A workflow's suite has its own two: `workflow_suite!/3` gives the suite of a workflow, and `try!/2`
runs it as "Run it now" does, its trials on the engine's queues. With the AI stand-in
(`MishkaAutomation.Test.AI`) no model is asked: `test/scenarios/evals_workflow_test.exs`.
