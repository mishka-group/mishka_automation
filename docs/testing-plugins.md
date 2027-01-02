# Testing a plugin for Mishka Automation

Mishka Automation is extended by plugins: a step type, a trigger type, a template, a connection
kind and the other kinds `MishkaAutomation.Plugins` lists. A plugin is a module of its kind's
contract, handed to Automation by a hook on the kind's Mishka Installer event. This page shows how
a project that writes one tests it with Automation's own test kit, the one Automation's suite runs
on. Every snippet below ran as a test before it was written here.

| Piece | What it gives a test |
|---|---|
| `MishkaAutomation.Test.Case` | `use` it: a sandboxed database per test, the rows and the helpers below |
| `MishkaAutomation.Test.StepTypeCase` | one `use` line checks a step type's contract |
| `MishkaAutomation.Test.PluginCase` | one `use` line checks a plugin of any other kind |
| `MishkaAutomation.Test.PlatformCase` | one `use` line checks a chat platform, and its assertions prove how it checks, hears and writes |
| `MishkaAutomation.Test.HubPageCase` | draws a section of the MCP hub's pages for a master and a site admin |
| `MishkaAutomation.Test.Factory` | `create_project!/2`, `create_workflow!/2`, `published_workflow!/2`, `start_run!/2`, `live_workflow/2` |
| `MishkaAutomation.Test.AI` | a model provider on a local port that answers scripted turns (`stand_in!/1`), its rows on a site (`provider!/2`), and waits on a call's telemetry: no key, no network |
| `MishkaAutomation.Test.Spend` | a budget, a call already paid for and what a site spent (`budget!/2`, `usage!/2`, `assert_spent/4`) |
| `MishkaAutomation.Test.Engine` | `drain/1` runs the engine's queued jobs, `step_runs/2` reads what a run did, `crash_after_step/2` kills a run's job once its first step answered (a step run again) |
| helpers of `Test.Case` | `automation_site/1`, `opts/1,2`, `plug_in/2,3`, `stub_net/1`, `watch_telemetry/1`, `settled/1`, `queries/1` |

## Set up the project's suite

The project boots the CMS in `test/test_helper.exs` as Automation's suite does, with Automation's
plugins and the prefix of its own test hooks, so a run killed part-way leaves none registered:

```elixir
:ok =
  MishkaCmsCore.Test.Boot.start!(
    otp_app: :my_extension,
    repo: MyExtension.Repo,
    endpoint: MyExtension.TestEndpoint,
    plugins: MishkaCmsCore.Application.plugins() ++ MishkaAutomation.Application.plugins(),
    sweep: ["Elixir.MyExtension.Test.Hooks."]
  )

ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(MyExtension.Repo, :manual)
```

`config/test.exs` keeps the engine's jobs queued until a test drains them, and sends the step
types' requests to `Req.Test`, so no test reaches the network:

```elixir
config :mishka_automation, Oban, repo: MyExtension.Repo, testing: :manual, queues: false
config :mishka_automation, req_options: [plug: {Req.Test, MishkaAutomation.StepType.Net}]
```

## A step type

The step type, and the hook that hands it to Automation:

```elixir
defmodule MyExtension.StepType.Ping do
  use MishkaAutomation.StepType,
    key: "my_extension.ping",
    label: "Ping",
    summary: "Answers pong.",
    kind: :tool,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"]

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{"pong" => true}}}
end

defmodule MyExtension.AutomationSteps do
  use MishkaInstaller.Event.Hook, event: "automation:step_types"

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MyExtension.StepType.Ping]}}
end
```

`repeat: :harmless` says a second run of it changes nothing, so the engine keeps no Durable record
for it. A step type with an effect (`effect: :undoable`, `:outside` or `:permanent`) must say what a
repeat of it does (`:ours`, `:keyed` or `:unsafe`), or it does not compile; see "When a step runs
twice".

Its contract is one line: its key, label and summary, its settings, the form the One step type
page draws, and the family it names (`family:`), which some plugin must register on
`"automation:step_families"`. A step type that names a family nobody registers fails here, and it
shows on its plugin's page and once in the log as "needs a family".

```elixir
defmodule MyExtension.PingContractTest do
  use MishkaAutomation.Test.StepTypeCase, module: MyExtension.StepType.Ping
end
```

The contract also checks what the engine hands the step's `run/2`: besides `:run_id`, `:step_id`,
`:visit` and `:key`, the run's site (`:site_id`) and the person who started the run (`:actor`,
with their permissions; nil for a run nobody started). A step reads and writes with
`tenant: context.site_id, actor: context.actor`, so it reaches only its own site, with only what
that person may do. A test that calls `run/2` by itself hands it the same context with
`StepTypeCase.context/1`:

```elixir
test "ping reads as the person, on their site", ctx do
  context = MishkaAutomation.Test.StepTypeCase.context(site_id: ctx.site.id, actor: ctx.admin)

  assert {:ok, %{outcome: "ok"}} =
           MyExtension.StepType.Ping.run(%{settings: nil, input: %{}}, context)
end
```

Then a run of it, end to end. `setup :automation_site` gives each test a site, its Automation
admin and a project; `plug_in/2` registers the hook for the length of the test (the event is the
node's, so the module is `async: false`); `published_workflow!/2` makes and publishes a workflow,
`start_run!/2` queues its run, `drain/0` runs it, and `step_runs/2` reads what each step did. The
second test answers the `http` step's request with `stub_net/1` and waits on the request's
telemetry event with `watch_telemetry/1`:

```elixir
defmodule MyExtension.PingRunTest do
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  setup :automation_site
  setup :set_req_test_to_shared

  setup do
    plug_in(:step_types, MyExtension.AutomationSteps)
  end

  defp draft(steps) do
    %{
      "meta" => %{"name" => "Ping"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => Enum.map(steps, &Map.put(&1, "group", "main"))
    }
  end

  test "a run of the ping step succeeds with its output", ctx do
    assert {:ok, MyExtension.StepType.Ping} =
             MishkaAutomation.plugin(:step_types, "my_extension.ping")

    steps = [%{"id" => "ping", "type" => "my_extension.ping", "name" => "Ping"}]
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft(steps)}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    drain()

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
    assert [%{step_id: "ping", state: :succeeded, output: output}] = step_runs(run, opts(ctx))
    assert output["pong"] == true
  end

  test "an http step reaches the stub, and its request is reported", ctx do
    stub_net(&Req.Test.json(&1, %{"stock" => 3}))
    ref = watch_telemetry([[:mishka_cms, :automation_request, :stop]])

    steps = [
      %{
        "id" => "stock",
        "type" => "http",
        "name" => "Stock",
        "settings" => %{"url" => "http://93.184.215.14/stock", "method" => "GET"}
      }
    ]

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft(steps)}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
    assert_received {_event, ^ref, _measurements, %{outcome: :answered, status: 200}}
  end
end
```

### A step that waits for the network

A type whose steps mostly wait for an answer from outside, as an agent does for its model, says `lane: :call` beside its
`effect`. Its steps then run in the queue `automation_calls` and count under the site's "Model calls at once", no more
under its "Steps at once" (`MishkaAutomation.Engine.Lane`). `drain()` runs every queue, so a test of it reads the same.

### In the sandbox

A sandbox run writes down every step with an effect instead of running it
(`MishkaAutomation.Engine.Sandbox`). A step type that talks to another system (a chat, a shop, a
mail service) helps its users try it there with these, each optional (the "In the sandbox" part of
`MishkaAutomation.StepType`'s docs has a Telegram example):

| It gives | So that |
|---|---|
| `preview/2` | the run page shows what it would have sent, with no secret |
| `sample/2` | later steps read an output like a real one (`steps.<id>.output.message_id`) |
| `need/0` | the card and the setup window of every template with a step of it, one a person saved too, say what the site has to set up first ("A model key"), and lead there. When what is missing depends on what the steps are set to, its `check` answers for them with `connected?/2` |
| `sandbox_warnings/2` | the Builder says what to set up before a try ("No test chat is set."), once, with the names of the steps it is about |
| `dry_check/2` | a case of an eval suite says whether the action would take it, with nothing done |
| `sandbox_runs: true` | its author may pick "Run it for real", and its `run/2` sees `sandbox: true` to go to its test place |

### On the card before it

At level 1 a person lets each step run, and at levels 2 and 3 one that sends something out or cannot
be undone (`MishkaAutomation.Trust.Gate`). The gate reads the type's `effect`; a type whose steps
differ, by what each one calls, answers it for one step with `effect_of/2`. A step type that gives `card/2` says on that card what its
step will do, with its values, so the person's yes is for what they saw:

```elixir
@impl MishkaAutomation.StepType
def card(settings, context) do
  data = context[:data] || %{}
  shown = [{"Chat", settings.chat}, {"Text", Helpers.written(settings.text, Lines.received(data))}]

  %{
    body: shown |> Handed.lines("What it sends") |> Enum.join("\n"),
    look: Handed.listed(shown, "What it sends"),
    handed: Handed.seal([settings.chat, Helpers.written(settings.text, data)])
  }
end
```

`Lines.received/1` hides the run's secrets, and `Handed` hides a value under a secret's name.
`handed` is the mark of the real values: after the yes the engine asks `card/2` again, and a step
whose mark changed (a plugin before the step set it otherwise) does nothing and asks on a new card. A
card with no `handed` is held to its words. `run/2` then sees the mark as `context.let`, so a type
that asks by itself asks no second time. With no `card/2`, or a nil from it, the card names the step
only. A type whose step may be unable to run whoever lets it (what it calls is off or gone) says why
with `cannot/2`: the engine then opens no card and the step fails with that sentence.
`test/mishka_automation/trust/level_gate_card_test.exs` has a small type and each order of
events.

A type that asks by itself, as "Use a CMS tool" does for a tool that asks first, may let the yes of an
approval before it count for that ask too (ADR 0061, point 6). It gives `covered/2`: the words and the
mark its own card would have now, who answers that card and the `record` it changes, or nil when it
would not ask or cannot tell. The approval's card says them under "This yes also lets through" to who
could answer that card and may open that record, and names the tool alone to anyone else. After a yes
of somebody who read them, `run/2` sees the mark as `context.yes`: the type compares it with what it
would do now, and asks on its own card when they differ.
`test/mishka_automation/engine/covered_writes_test.exs` has every case.

What a step hands on is `output/0`, and what its settings add to it `outputs_of/1` (the fields an
Extract step names): "+ Value from a step" offers both, and the Audit warns about a path neither
names, so a type names every value, or answers `:unknown`.

Each step's author picks in the Builder's Sandbox chip: write it down (the default), answer with an
outcome and output (`"error"` tries the failure path), or run it for real. A test starts a sandbox
run with `start_run!(%{workflow_id: id, sandbox: true}, opts)`, puts a step's choice in the draft
(`"sandbox" => %{"mode" => "answer", "outcome" => "blocked", "output" => %{}}`), or gives the run
its own answers (`stand_ins: %{"tell" => %{"outcome" => "error", "output" => %{"message" => "Bot kicked"}}}`).
`MishkaAutomation.Engine.Sandbox.Ready.lines/2` says what the Builder will warn about. The
sandbox's telemetry: `[:mishka_cms, :automation_sandbox, :recorded | :stand_in | :real]`.

### A step type that writes the CMS

A step type that changes a CMS record passes its context's origin to every Ash write
(`Ash.update(changeset, MishkaAutomation.Engine.Origin.opts(context, actor: context.actor))`), so
the CMS event its change fires does not start its own workflow again (#147), and says what it
writes, `writes: ["blog:blog_post"]` (or `writes_for/1` when it depends on its settings), so the
Audit warns before the loop exists. A test proves both: `Definition.warnings/1` has a
`trigger_loop` row for a workflow whose CMS event start listens on what the step writes, and a run
of it on such a workflow starts once (`test/mishka_automation/triggers/loop_guard_test.exs` and
its step type `test/support/touch_page.ex` show how).

### A step type that reads a path

A step type whose settings hold a path that is no `{{path}}` text, such as the list it filters,
answers those paths from `reads/1` (its settings as data, string keys). The Audit then warns of one
no step gives (`no_value`), one inside a loop (`inner_read`) and one that has not run by then
(`later_read`), and "Uses from earlier steps" shows it. `test/mishka_automation_web/builder/audit_test.exs`
proves it for Shape data.

A step whose output holds a list of records with fields known from its settings names them in
`lists/1`, so a field no record has is a warning too, as `item` in a loop over the list.

### A step or a start that brings words from outside

A step type that reads what somebody outside the site wrote says `words: :outside`, and a start type the same; one that
knows it only from the answer answers `words_of/2` (`:outside`, `:ours`, `:passes`, or `{:outside, writer}` to name who).
Nothing else is needed: the engine marks the value and keeps the mark ([ADR 0100](adr/0100-words-from-outside-lower-rights.md),
`MishkaAutomation.Guard.Words`). Three things decide how long a mark goes with a value:

- a type with no `reads/1` may have read the whole run, so its answer takes every mark of it. One that reads only the
  `{{path}}` texts of its settings answers `[]`;
- a field that can be only a label of a list, a yes or no, a number or a date is named in `typed/1`
  (`%{"kind" => %{"label" => ["bug", "question"]}}`), and the next step that reads it reads no mark;
- a type that says nothing at all hands on what it read.

Where such words go decides what the step may do by itself. A type whose step only reads and opens an address answers
`reaches/1` with `{:address, text}`, the address as its settings write it (`"{{input.url}}"`): words from outside that
choose the host ask a person first. One that hands values to another server answers `{:sends, paths}` and asks when one of
them is from outside. A type that says nothing is held by its `effect` alone, so prove yours with a start of such words at
level 4 and a card in `MishkaAutomation.Wait`.

`words_of/2` is asked with `nil` for the output before any run, by the Audit: answer there what the step may bring.

What the marks take away needs nothing of you either (`MishkaAutomation.Guard.Floor`): a step whose `effect` is `:outside` or
`:permanent`, or that has a risk class, asks a person once it read a mark, so declare its effect as it is. A step type
that asks a model (`kind: :ai`) is handed what people outside wrote as a reader of it sees it
(`MishkaAutomation.Guard.Clean`), and with a `typed/1` it is a reader (`MishkaAutomation.Guard.Reader`): a person looks at what it
ended `unsure` on, or on one of its `failures`, when no pipe takes that.

`MishkaAutomation.Test.Obedient` is a model that does whatever it read, for `MishkaAutomation.Test.AI.expect_call/2`.

An event of an extension says it in its description (`words: :outside` or `words: :ours` on
`"automation:trigger_events"`). One that hands over no record, names no actor and says nothing counts as from outside, so
describe yours; `test/mishka_automation/guard/words_in_runs_test.exs` lists the CMS's own and fails for one that nobody
described. A signal and a
start of a workflow with `words:` (`MishkaAutomation.API.signal/4`, `start_run/5`), a bridge with `words: :outside`.
`test/mishka_automation/guard/words_in_runs_test.exs` shows how to prove it: start a run with
`words: {:outside, "Nina"}` and read `touched` of its step runs.

### The words a step is asked for by

An agent finds a step with `workflows.step_types` by its key, label and summary. When people ask for
it in other words, say them in `asked_by/0` ("tell me, let me know" for a notification), and prove it
as `test/mishka_automation/builder/step_search_test.exs` does.

### A group mode's words for an agent

An agent reads each mode's `summary` in `workflows.read_graph`. A mode whose group hands a list or a
record on says how a later group reads it in `hands_on/0`, one line; `MishkaAutomation.Test.PluginCase`
checks that it is one.

### A step type that makes something

A step type with an outside effect says what it made in its output, under `"made"`, built with
`MishkaAutomation.StepType.Made.line/3` (a sentence, an optional detail, and a link kept only
when it is a path of the site), so a finished run lists it under "What it produced". A test
asserts the line in the step's output (`run.data["steps"][id]["output"]["made"]`); the Run page
draws it (`[data-testid=run-made-line]`, `[data-testid=run-made-link]`). A step that reaches
outside waits for a person below level 4, so a test of a real run puts its workflow at level 4
with `at_level!/2` after publishing (`test/mishka_automation/step_types/send_email_test.exs`).
A test that calls a Library tool registers a test extension's tools on the core's
`agent:operations` event (`MishkaAutomation.Test.Hooks.Tools`) and sets the site's policy with
`MishkaAutomation.Settings.StandIns.set_tool_policy/4`
(`test/mishka_automation/step_types/tool_call_test.exs`).

### An AI step type

A step type that asks a model is a step type like any other. It takes the settings every AI step
shares (`MishkaAutomation.AI.StepType.CallFields`: the job or model, the effort, the instructions,
the longest answer, the skills; and `MishkaAutomation.AI.StepType.PromptFields`: the prompt), and lets `MishkaAutomation.AI.Step` turn them into a call
and the call's answer into the step's. That is all it needs for the site's provider and keys, the
fallback, the budgets, the usage row, the log line, the card, the wait when a provider says "slow
down" or a budget has no room, and the Prompt and Skills chips in the Builder.

```elixir
defmodule MyExtension.StepType.Meta do
  use MishkaAutomation.StepType,
    key: "my_extension.meta",
    label: "Search line",
    summary: "Writes the line a search engine shows under a page's title.",
    kind: :ai,
    effect: :none,
    repeat: :keyed,
    waits: true,
    family: "ai",
    outcomes: ["ok", "refused"],
    failures: ["refused"],
    settings: MyExtension.StepType.Meta.Settings

  alias MishkaAutomation.AI.{Call, Prompt, Step}

  defmodule Settings do
    use GuardedStruct,
      fragments: [
        MishkaAutomation.AI.StepType.CallFields,
        MishkaAutomation.AI.StepType.PromptFields
      ]

    guardedstruct authorized_fields: true do
    end
  end

  @task "Write one line of at most 150 letters that says what the page is about."

  @impl MishkaAutomation.StepType
  def setup_form, do: MishkaAutomation.AI.Builder.PromptSetup

  @impl MishkaAutomation.StepType
  def inspector, do: MishkaAutomationWeb.AI.StepInspector

  @impl MishkaAutomation.StepType
  def labels, do: Step.labels()

  @impl MishkaAutomation.StepType
  def seed, do: %{"job" => "fast_cheap", "max_tokens" => 200}

  @impl MishkaAutomation.StepType
  def preview(settings, context),
    do: Step.preview(settings, context, Prompt.system(settings, @task))

  @impl MishkaAutomation.StepType
  def sample(_settings, _context), do: %{"line" => "A sample line."}

  @impl MishkaAutomation.StepType
  def sandbox_warnings(_settings, context), do: Step.sandbox_warnings(context)

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with :call <- Step.sandbox(__MODULE__, settings, data, context, "ok") do
      settings
      |> Step.request(data, context, Prompt.system(settings, @task))
      |> Step.ask(&Call.text/1, Step.kept(context), [])
      |> written()
      |> Step.finish(context)
    end
  end

  defp written({:ok, answer}) do
    card = Step.card([answer], [], [], %{"label" => "The line", "text" => answer.text})
    {:done, "ok", %{"line" => answer.text}, [answer], card}
  end

  defp written(other), do: other
end
```

What each line is for:

| Line | Without it |
|---|---|
| `kind: :ai` | a workflow whose budget is spent still starts, and "Run now" does not name the step as one that costs money |
| `repeat: :keyed` | a crash after the model answered asks, and pays, again |
| `waits: true` | the step may not wait for a slow provider or for room in a budget |
| `failures: ["refused"]` | a refusal no line follows ends the run as finished well |
| `Step.sandbox/5` | a sandbox try calls the model and spends |
| `Step.kept/1` handed to `Step.ask/4` | a step woken from a wait asks again for what it paid for |
| `Prompt.system/2` | the task belongs in the system prompt, with nothing of the run in it, so the provider's prompt cache reads it from run to run |

For typed output, give `Step.request/5` a `schema:` and ask with `Step.object/1`, as
`MishkaAutomation.AI.StepType.Classify` does. A text nobody on the site wrote belongs between
`<<<name` and `name>>>` lines of the prompt (`docs/ai.md`, "A text from outside in a prompt").

A step whose prompt is its own leaves `PromptFields` out and builds its message itself: it hands
`Step.request/5` its `messages:`, each text of the run a block of `MishkaAutomation.AI.Fence.blocks/1`.
Answer from notes (`ai.answer`, `MishkaAutomation.AI.StepType.Answer`) does so with the question and the
notes, and its tests (`test/mishka_automation/ai/step_type/answer_test.exs`) assert what the model was
sent. The rule that an answer names only its sources is `MishkaAutomation.Knowledge.Answer`, pure, for
an extension's own answer step too.

Its tests ask no real model. `AI.stand_in!/1` is a provider on a local port, `AI.provider!/2` puts it on
the test's site with a model for a job, and each request takes the next turn of the script
(`MishkaAutomation.Test.AIStandIn` lists the turns: a text, typed output, what a recording says, tool calls, a refusal, an HTTP
status, a broken stream):

```elixir
defmodule MyExtension.MetaTest do
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.Test.AI

  setup :automation_site

  setup ctx do
    plug_in(:step_types, MyExtension.AutomationSteps)
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      job: "fast_cheap",
      fallback: false,
      prices: %{"stand-in-small" => {"1", "5"}}
    )

    %{stand_in: stand_in, follow: AI.follow_calls()}
  end

  # run!/2 publishes a workflow with the step, starts it with the page's text and drains the engine,
  # as in "A step type".

  test "its run asks the model of its job, and the call is in the site's spend", ctx do
    AI.expect_call(ctx.stand_in, {:text, "Blue mugs, made by hand.", usage: %{in: 1000, out: 200}})

    run = run!(ctx, "We make blue mugs by hand.")

    assert [%{state: :succeeded, output: output}] = step_runs(run, opts(ctx))
    assert output["line"] == "Blue mugs, made by hand."
    assert output["model"] == "stand-in-small"

    AI.assert_called(ctx.follow, site_id: ctx.site.id, outcome: :answered)
    %{body: %{"system" => system}} = AI.assert_asked(ctx.stand_in)
    assert inspect(system) =~ "at most 150 letters"
    assert_spent(ctx.site, :site, :month, "0.002")
  end

  test "a provider that asks to slow down makes it wait, and its run with it", ctx do
    AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})
    assert run!(ctx, "We make blue mugs.").state == :waiting
  end

  test "a budget with no room makes it wait, and the provider is never asked", ctx do
    budget!(ctx.site, cap: 1)
    usage!(ctx.site, cost: "0.9999")

    assert run!(ctx, "We make blue mugs.").state == :waiting
    refute_received {:ai_stand_in, _port, _seen}
  end
end
```

`test/mishka_automation/ai/extension_step_type_test.exs` is the whole test, with its `run!/2`, the
sandbox and the plugin below.

## A trigger type

A trigger type and its hook:

```elixir
defmodule MyExtension.TriggerType.Inbox do
  use MishkaAutomation.TriggerType,
    key: "my_extension.inbox",
    label: "A new email",
    summary: "An email reaches the inbox.",
    icon: "chat",
    started_by: :source,
    source: "inbox",
    example: "support@site.test"

  @impl true
  def title(_settings), do: "A new email"

  @impl true
  def code(_settings, _context), do: "support@site.test"

  # What a run of it starts with, as {{input.<name>}}: an agent that builds a workflow reads it.
  @impl true
  def gives, do: [%{name: "subject", doc: "The email's subject."}]
end

defmodule MyExtension.AutomationTriggers do
  use MishkaInstaller.Event.Hook, event: "automation:trigger_types"

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MyExtension.TriggerType.Inbox]}}
end
```

Its contract, then a workflow that gets a trigger of it. `live_workflow/0` makes a site, its admin,
a project and a published workflow started by hand:

```elixir
defmodule MyExtension.InboxContractTest do
  use MishkaAutomation.Test.PluginCase,
    kind: :trigger_types,
    module: MyExtension.TriggerType.Inbox
end

defmodule MyExtension.InboxTriggerTest do
  use MishkaAutomation.Test.Case, async: false

  setup do
    plug_in(:trigger_types, MyExtension.AutomationTriggers)
  end

  test "a workflow gets a trigger of the new type" do
    %{site: site, admin: admin, workflow: workflow} = live_workflow()

    {:ok, inbox} =
      MishkaAutomation.add_trigger(
        %{workflow_id: workflow.id, type: "my_extension.inbox", settings: %{}},
        actor: admin,
        tenant: site.id
      )

    assert inbox.type == "my_extension.inbox"

    assert "my_extension.inbox" in Enum.map(MishkaAutomation.plugin_infos(:trigger_types), & &1.key)
  end
end
```

## The other kinds

Every other kind has its contract in `MishkaAutomation.Test.PluginCase`:

```elixir
use MishkaAutomation.Test.PluginCase, kind: :join_rules, module: MyExtension.JoinRule.Majority
```

`plug_in/2` takes the kind (`:templates`, `:pipe_kinds`, ...) or one of Automation's event names
(`MishkaAutomation.Events`), so a hook on a page, a limit or a step's before and after is tested
the same way. `MishkaAutomation.plugins/1`, `MishkaAutomation.plugin/2` and
`MishkaAutomation.plugin_infos/1` answer what Automation sees of a kind once the hook is in.

## Every plugin point

Each event of `MishkaAutomation.Events` is a plugin point. A probe test installs a hook on it
with `plug_in/2` and checks that Automation uses what the hook answers. Every event has one
(`test/mishka_automation/plugin_points_test.exs` lists where). That file fails when a new event
has no probe or no row here.

Each plugin kind (`MishkaAutomation.Plugins.kinds/0`) is handed `%{modules: core_modules}` and answers the modules to use:
the core's first, then the plugin's own, a core one replaced by key, or one dropped
(`MishkaAutomation.Plugins`). A module that does not use the kind's contract is dropped.

| Event | Handed | Answers | Probe |
|---|---|---|---|
| `"automation:step_types"` | `%{modules: [...]}` | `MishkaAutomation.StepType` modules | `step_types_plugin_test.exs` |
| `"automation:group_modes"` | `%{modules: [...]}` | `MishkaAutomation.GroupMode` modules | `plugins_test.exs` |
| `"automation:join_rules"` | `%{modules: [...]}` | `MishkaAutomation.JoinRule` modules | `plugins_test.exs` |
| `"automation:failure_rules"` | `%{modules: [...]}` | `MishkaAutomation.FailureRule` modules | `plugins_test.exs` |
| `"automation:fallbacks"` | `%{modules: [...]}` | `MishkaAutomation.Fallback` modules | `plugin_points_test.exs` |
| `"automation:step_families"` | `%{modules: [...]}` | `MishkaAutomation.StepFamily` modules | `plugin_points_test.exs` |
| `"automation:card_classes"` | `%{modules: [...]}` | `MishkaAutomation.CardClass` modules | `decisions/card_test.exs` |
| `"automation:connection_kinds"` | `%{modules: [...]}` | `MishkaAutomation.ConnectionKind` modules | `connection_test.exs` |
| `"automation:trigger_types"` | `%{modules: [...]}` | `MishkaAutomation.TriggerType` modules | `plugin_points_test.exs` |
| `"automation:templates"` | `%{modules: [...], entries:, context:}` | `MishkaAutomation.Template` modules and entries | `templates_test.exs` |
| `"automation:ask"` | `%{asks: nil, site_id:}` | `asks:`, a module with `ask/1` and `available?/2` | `ai/ask_test.exs` |
| `"automation:drafter"` | `%{drafter: nil, site_id:}` | `drafter:`, a `MishkaAutomation.Drafter` module | `drafter_test.exs` |
| `"automation:pipe_kinds"` | `%{modules: [...]}` | `MishkaAutomation.PipeKind` modules | `pipe_kinds_test.exs` |
| `"automation:pipe_colours"` | `%{modules: [...]}` | `MishkaAutomation.PipeColour` modules, the palette of a line's colour | `pipe_colour_test.exs` |
| `"automation:risk_classes"` | `%{modules: [...]}` | `MishkaAutomation.RiskClass` modules, asked before the core's | `plugin_points_test.exs` |
| `"automation:wait_reasons"` | `%{modules: [...]}` | `MishkaAutomation.WaitReason` modules, why a workflow's starts and its steps wait: what a step cannot run without, whether the site gives it now, and the words a person reads | `outside_shop/warehouse_test.exs` |
| `"automation:models"` | `%{modules: [...]}` | `MishkaAutomation.AI.Provider` modules, the kinds of model provider a site may add (the core's: Anthropic, OpenAI, Google, a model on your server, another OpenAI- or Anthropic-compatible address); `Test.AIProviderCase` proves a developer's own | `ai/models_test.exs`, `ai/core_providers_test.exs` |
| `"automation:model_jobs"` | `%{modules: [...]}` | `MishkaAutomation.AI.Job` modules, the jobs an AI step names instead of a model; a site sets each one's model, effort and fallback | `ai/models_test.exs` |
| `"automation:skills"` | `%{skills: [...]}` | skills every site reads, each a folder's path on disk, a module whose `skill/0` answers a folder's attributes, or those attributes as a map (`MishkaAutomation.Skills`), its `category` a name the Library then lists (`MishkaAutomation.Skills.Categories`); one that does not fit is left out with a warning | `skills_test.exs` |
| `"automation:bots:templates"` | `%{site_id:, templates: []}` | what a new bot or a new team starts from, each a `MishkaAutomation.Bots.Template` or a map of its fields ([bots.md](bots.md)); one that is no template is left out with a warning, and a tool its maker may not use is taken out of it | `bots/templates_test.exs` |
| `"automation:ai:conformance"` | `%{modules: [...]}` | `MishkaAutomation.AI.Conformance.Check` modules, the checks of the conformance test a model passes before it takes a job; a provider plugin adds its own | `ai/conformance_test.exs` |
| `"automation:limits"` | `%{site_id:, groups:, loops:, ceilings:, engine:, runs:, scripts:}` | the same map, values changed | `workflow/group_rules_test.exs` |
| `"automation:settings:limits"` | `%{site_id:, rows: []}` | rows of the Limits part of Settings | `site_limits_test.exs` |
| `"automation:plugin:settings"` | `%{settings: %{}}` | `%{package => fields}`, the plugin's own settings, shown on its page and read with `PluginSettings.read/2` | `plugin_page_test.exs` |
| `"automation:alert:deliver"` | `%{alert:, target:, message:, delivered: false, targets: []}` | to list: `targets` with its `%{key:, label:}` (when `alert` is nil); to deliver: `delivered: true` for its own `target` | `alert_deliver_test.exs` |
| `"automation:channels"` | `%{channel: nil, channels: [], site_id:}` | `channels` with its platform, `%{key:, label:, icon:, connection_kind:, connection:, summary:, service:}` (`MishkaAutomation.Settings.Channels.Channel`), listed in Settings, Chat channels; with a `site_id`, the site's own channels are added too (`custom: true`) | `settings_channels_test.exs`, `channel/channel_test.exs` |
| `"automation:channel:platforms"` | `%{modules: [...]}` | `MishkaAutomation.Channels.Platform` modules, the chat platforms a site connects an account on ("A chat platform that hears") | `channels_test.exs` |
| `"automation:coding:agents"` | `%{modules: [...]}` | `MishkaAutomation.Coding.Agent` modules, the coding agents a site gives work to ([coding.md](coding.md)); `PluginCase` with `kind: :coding_agents` | `coding/seam_test.exs` |
| `"automation:coding:boxes"` | `%{modules: [...]}` | `MishkaAutomation.Coding.Box` modules, the boxes a runner may put an agent in; `PluginCase` with `kind: :coding_boxes` | `coding/seam_test.exs` |
| `"automation:coding:checks"` | `%{modules: [...]}` | `MishkaAutomation.Coding.Check` modules, what the server runner runs on a hand-in: a command, its time and what it needs ([coding.md](coding.md)) | `coding/seam_test.exs` |
| `"automation:coding:hosts"` | `%{modules: [...]}` | `MishkaAutomation.Coding.Host` modules, where repositories, issues and pull requests are | `coding/seam_test.exs` |
| `"automation:channel:heard"` | `%{heard:, outcome: nil}` | `outcome: %{by:, note:}` when the hook takes what a chat told; one that finds an outcome leaves it (`MishkaAutomation.Channels`) | `channels_test.exs` |
| `"automation:channel:reply"` | `%{room:, writer:, run_id:, text:, decision: nil}` | `decision: {:ask, sentence}` to have an answer in a chat wait for a person, or `{:never, sentence}` to say nothing; it never loosens the room's rule, and one that fails has the answer wait (`MishkaAutomation.Channels.Reply`) | `channels/reply_test.exs` |
| `"automation:channel:forget"` | `%{site_id:, account_id:, external_id:, kept: []}` | delete what you keep of that person of the chat, and add a sentence to `kept` for what you may not: they read it (`MishkaAutomation.Bots.Forget`) | `bots/forget_test.exs` |
| `"automation:trigger_events"` | `%{events: []}` | `%{key:, label:, fields:, id:, instead_of:, answer:, after:, once:, words:}`, a label and field list for an event the code fires, the raw events it stands for in the picker, and for one that waits for a workflow's answer how that goes back (`:changeset`, `{:key, name}` or `{module, function}`, `MishkaAutomation.Triggers.Answer.Shape`), the event that tells the same once it is done and the words of the Audit's button that starts there (`MishkaAutomation.Triggers.Events.told_after/1`) | `plugin_points_test.exs` |
| `"automation:workflow:to_do"` | `%{workflow:, items:}` | items, one per thing still to do; an open one holds the publish and may say why (`detail`), link to where it is done (`action: "go"`, `href`, `verb`) and be pinned on steps in the Audit (`places`) | `workflow_to_do_test.exs` |
| `"knowledge:note:before_save"` | `%{note:, text:, memory:, writer:, through:, site_id:, hold: false, refuse: nil, reason: nil}` | `hold: true` and a `reason` to keep the note waiting for a person, or a sentence in `refuse` to keep nothing; a plugin that raises or cannot run holds it | `knowledge/before_save_test.exs` |
| `"knowledge:parsers"` | `%{modules: [...]}` | `MishkaAutomation.Knowledge.Parser` modules; the first that names an item's media type reads it | `knowledge/index_plugins_test.exs` |
| `"knowledge:cleaners"` | `%{modules: [...]}` | `MishkaAutomation.Knowledge.Cleaner` modules, run in order over a captured text before it is kept, each leaving out blocks with a reason | `knowledge/cleaner_test.exs` |
| `"knowledge:chunkers"` | `%{modules: [...]}` | `MishkaAutomation.Knowledge.Chunker` modules; the index settings' `chunker` key picks one | `knowledge/index_plugins_test.exs` |
| `"knowledge:enrichers"` | `%{modules: [...]}` | `MishkaAutomation.Knowledge.Enricher` modules, run in order after the core's | `knowledge/index_plugins_test.exs` |
| `"knowledge:item:before_index"` | `%{site_id:, item:, title:, language:, blocks:, skip: nil}` | other `blocks` or `title`, or a reason in `skip` to keep the item out of search; a plugin that raises or cannot run fails the item | `knowledge/index_plugins_test.exs` |
| `"knowledge:item:indexed"` | `%{site_id:, item:, pieces:, written:, kept:}` | nothing: it is told once the pieces are kept | `knowledge/index_plugins_test.exs` |
| `"knowledge:sources"` | `%{modules: [...], maps: [...]}` | `MishkaAutomation.Knowledge.Source` modules, or plain maps of the same facts for a package that must not depend on Automation: a linked source, a memory system whose records are searched where they are, as the reader; a map that does not meet the contract is dropped and told | `knowledge/linked_test.exs` |
| `"knowledge:retrievers"` | `%{modules: [...]}` | `MishkaAutomation.Knowledge.Retriever` modules; every ready one is an arm of search, fused with `words` | `knowledge/search_plugins_test.exs` |
| `"knowledge:embedders"` | `%{modules: [...]}` | `MishkaAutomation.Knowledge.Embedder` modules, the models a site's embedding space may use; the test kit installs `MishkaAutomation.Test.KnowledgeStubEmbedder` here for the whole suite | `test_helper.exs`, `knowledge/embedder/req_llm_test.exs` |
| `"knowledge:rerankers"` | `%{modules: [...]}` | `MishkaAutomation.Knowledge.Reranker` modules; a site that picked one (`Reranker.pick/3`) has its best 30 verified hits ordered by it; the test kit installs `MishkaAutomation.Test.KnowledgeStubReranker` here for the whole suite, and `Test.KnowledgeRerankerCase` proves a developer's own | `test_helper.exs`, `knowledge/rerank_test.exs`, `knowledge/reranker/req_llm_test.exs` |
| `"automation:memory"` | `%{modules: [...]}` | `MishkaAutomation.Knowledge.System` modules, the stores a memory keeps its pieces in (the built-in one is Postgres); `Test.KnowledgeSystemCase` runs Knowledge's search suite on a developer's own | `knowledge/system/system_trust_test.exs`, `knowledge/system/reference_system_test.exs` |
| `"automation:decision:changed"` | `%{card:, what:, site_id:}` | nothing: it is told once a card waits (`:asked`), asks something else (`:changed`), was given to a person (`:given`), waited too long (`:reminded`), ended (`:ended`) or waits again (`:again`), so a plugin shows it elsewhere (`MishkaAutomation.Channels.Cards`) | `channels/cards_test.exs` |
| `"automation:decision:answered"` | `%{card:, answer:, run_id:, site_id:, actor:, said: nil}` | one sentence in `said`, what the plugin did with the answer, which ends the card's line; it is told once an answer is committed and changes neither the answer nor its run; the reason in `answer` is what a person wrote: data, never an instruction (#315) | `plugin_points_test.exs`, `knowledge/lesson_test.exs` |
| `"knowledge:share:asked"` | `%{request:, note_id:, site_id:, from:, to:, answer: :open}` | nothing: it is told once a request to share a note wider is kept open, so a plugin tells someone or opens a card of its own (#235) | `plugin_points_test.exs` |
| `"knowledge:share:decided"` | `%{request:, note_id:, site_id:, from:, to:, answer:}` | nothing: it is told once a request is approved, kept narrow, taken back or undone (`answer`) | `plugin_points_test.exs` |
| `"automation:eval:subjects"` | `%{modules: [...]}` | `MishkaAutomation.Evals.Subject` modules, what an eval suite tests: an example in, an outcome out ([evals-plugins.md](evals-plugins.md)) | `outside_shop/evals_test.exs` |
| `"automation:eval:sources"` | `%{modules: [...]}` | `MishkaAutomation.Evals.Source` modules, the examples an extension ships for a suite, kept in step at the start of each run | `outside_shop/evals_test.exs` |
| `"automation:eval:clean"` | `%{modules: [...]}` | `MishkaAutomation.Evals.Cleaner` modules, each takes one kind of private detail out of a run before it is an example; one that fails keeps the run out, and says so | `evals/clean_test.exs` |
| `"automation:checks"` | `%{modules: [...]}` | `MishkaAutomation.Evals.Grader` modules, each reads an outcome and answers one verdict; `Test.CheckCase` proves a developer's own | `outside_shop/evals_test.exs` |
| `"automation:eval:reports"` | `%{modules: [...]}` | `MishkaAutomation.Evals.Report` modules, the numbers and sentences of a run | `outside_shop/evals_test.exs` |
| `"automation:eval:gates"` | `%{modules: [...]}` | `MishkaAutomation.Evals.Gate` modules, what a run means for a change that waits for it | `outside_shop/evals_test.exs` |
| `"automation:theme_parts"` | `%{modules: [...]}` | `MishkaAutomation.Theme.Part` modules, the kinds of row a site's theme is made of: each names its resource, the fields that travel and its links, and the export, comparison, publish and undo of a theme carry its rows ([ADR 0054](adr/0054-a-theme-copied-between-sites.md)) | `outside_shop/theme_test.exs` |
| `"knowledge:eval:cases"` | `%{site_id:, suite:, cases: []}` | `cases`, each a map with a `name`, a `question` and the notes it expects; kept in step with the suite, held back, never edited (#242) | `knowledge/eval_plugin_test.exs` |
| `"knowledge:space:before_swap"` | `%{site_id:, space:, live:, hold: nil}` | a sentence in `hold` to keep a whole new space waiting; a plugin that raises or cannot run holds it too | `knowledge/embedding_hold_test.exs` |
| `"knowledge:sections"` | `%{page:, context:, sections:}` | the Knowledge page's sections, some hidden or reordered, as `"hub:sections"` does the hub's | `mishka_automation_web/knowledge_page_plugin_test.exs` |
| `"checks:sections"` | `%{page:, context:, sections:, tabs:}` | the sections of Checks and learning and its tabs, some hidden or reordered, as `"hub:sections"` does the hub's; a section's `area` names its tab (`"checks"`, `"findings"`, `"lessons"`, `"prompts"`), `"top"` stands above them, and any other has a tab of its own; what a section of it is given, hears and asks is in `MishkaAutomationWeb.Checks.Section` | `mishka_automation_web/checks_page_test.exs` |
| `"knowledge:search:before"` | `%{question:, reader:, options:, refuse: nil}` | another `question`, a lower `options.limit`, or a sentence in `refuse`; a plugin that fails or cannot run refuses the search, and one that exports `optional?/0` is left out and said | `knowledge/search_plugins_test.exs` |
| `"knowledge:search:after"` | `%{hits:, reader:, question:}` | fewer or annotated `hits`; a hit it adds is read again as the reader, by its `cite.piece_id`, and dropped when the reader may not read it; a plugin that fails or cannot run refuses the search, and one that exports `optional?/0` is left out and said | `knowledge/search_plugins_test.exs` |
| `"automation:export:columns"` | `%{groups: []}` | column groups of a runs export | `run_export_test.exs` |
| `"automation:runs:filters"` | `%{query:, values:}` | the query, filtered | `runs_parts_test.exs` |
| `"automation:run:before_start"` | `%{workflow:, site_id:, actor:, sandbox:, started_by_kind:, input:, refuse: nil}` | a sentence in `refuse` to stop the start | `engine/before_start_test.exs` |
| `"automation:step:before_run"` | `%{run:, step:, step_run:, item:, input:, context:, log: [], stop: nil}` | a sentence in `stop`; new step settings, for this call only; lines for the step's log in `log` (`%{level:, message:}`). `input` is the run's data and `context` the step's own, its `actor` the run's person. The core's "Add notes and lessons" (`Hooks.AddNotesAndLessons`) is one | `engine/step_hooks_test.exs`, `knowledge/step_notes_test.exs` |
| `"automation:step:after_run"` | `%{run:, step:, step_run:, item:, outcome:, output:, input:, context:, log: [], effects: []}` | the output, maybe changed; lines in `log`; effects in `effects` (`%{kind: step_type, payload:}`), written with the step and delivered once by that step type. The core's "Write memory" (`Hooks.WriteMemory`) is one. A plugin on either that a memory run may miss answers `false` to `missed_in_memory?/0`, and the Audit says nothing of it | `engine/step_hooks_test.exs`, `knowledge/step_notes_test.exs` |
| `"automation:step:on_error"` | `%{run:, step:, step_run:, item:, error:}` | the data as handed (it only reads) | `engine/step_hooks_test.exs` |
| `"automation:step:confidence"` | `%{step:, facts:, level:, site_id:, run_id:, workflow_id:, sure: false}` | `sure: true` when the step a level-3 gate holds (outside or permanent) is sure, so it runs alone; nothing plugged in, it waits for a person | `trust/level_gate_test.exs` |
| `"automation:tool_risks"` | `%{risks: %{tool_name => key}}` | the map, a class named for its own tools | `trust/risk_class_test.exs` |
| `"automation:script_api"` | `%{site_id:, modules: []}` | `Lua.API` modules a script may call | `script_test.exs` |
| `"automation:checks:packs"` | `%{modules: [...]}` | `MishkaAutomation.Evals.Pack` modules, a name for checks a step uses together | `../outside_shop/packs_test.exs` |
| `"automation:eval:proofreaders"` | `%{modules: [...]}` | `MishkaAutomation.Evals.Proofreader` modules, who read a text of one language for mistakes | `evals/content_checks_test.exs` |
| `"automation:script_languages"` | `%{modules: [...]}` | `MishkaAutomation.ScriptLanguage` modules, a language a workflow's code is written in | `script_languages_test.exs` |
| `"mishka_automation:receipt:finished"` | `%{id:, operation:, status:, source:, subject_id:, stopped_at:}`, ids and names, never evidence | nothing: it is told once a saved receipt has its answer (`MishkaAutomation.Receipts.Finished`), in a task of its own; a workflow starts on it as on any CMS event | `scenarios/receipt_reaches_person_test.exs` |
| `"automation:receipt:links"` | `%{site_id:, operation:, resource:, action:, subject_id:, link: nil}` | `link: %{label:, path:}`, the page of the record, a path on the site | `receipts/links_test.exs` |
| `"automation:event:write"` | `%{sources: []}` | sources of the Control room's log, each `%{key: :shop, label: "Shop"}` (with `word:` and `icon:` if wanted): the chip of the journal lines whose kind starts with `shop.` | `run/log_sources_test.exs` |
| `"automation:people:tiles"` | `%{site_id:, numbers:, tiles: []}` | tiles for the top of People, each `%{key:, label:, value:}` (with `note:`, `icon:`, `tone:` if wanted), computed once a change for every reader | `people/tiles_test.exs` |
| `"automation:spend:recorded"` | `%{usage:, site_id:}` | nothing: it is told each usage row once it is kept (`MishkaAutomation.Spend.record/1`), for a bill or an alert; it runs in the caller's process, so slow work goes to its own | `spend/record_test.exs` |
| `"automation:ai:before_call"` | `%{kind:, request:, site_id:, job:, provider:, model:, fallback:, fall_back: nil, stop: nil, call_stopped_by: nil}` | the data, its `request` maybe changed (a redaction, a policy), `fall_back: %{why: atom, said: sentence}` to send the call to the job's fallback (the budget gate at a warning line), or `stop: sentence` to refuse the call before it is sent (`MishkaAutomation.AI.Call`). Knowledge's calls pass here too: `kind` is `:embed` or `:rerank`, each text a message; a plugin that changes how many there are holds the call | `ai/call_test.exs`, `ai/budget_gate_test.exs`, `knowledge/spend_test.exs` |
| `"automation:ai:after_call"` | `%{request:, answer:, site_id:}` | nothing: it reads each answered call (`MishkaAutomation.AI.Call.Answer`, its usage and `fell_back`); it runs in the caller's process | `ai/call_test.exs` |
| `"automation:budget:held"` | `%{budget:, site_id:, spent:, share:}` | nothing: it hears the first call a budget stopped in its period, once for all nodes (`MishkaAutomation.AI.Hooks.BudgetGate`), for an alert; it runs in the caller's process | `ai/budget_gate_test.exs` |
| `"automation:budget:near"` | `%{budget:, site_id:, spent:, share:}` | nothing: it hears the first call that reached a budget's warning line in its period, once for all nodes | `ai/budget_gate_test.exs` |
| `"automation:models:test"` | `%{provider:, actor_id:, tested?: false}` | `tested?: true` once it ran the conformance test of the provider row (the AI folder's own runs it, `MishkaAutomation.AI.Hooks.ProviderTest`); nothing answering, "Test it" ends with "No plugin tests model providers now." It runs in the job of the `:conform` trigger | `ai/conformance_test.exs` |
| `"automation:models:key_check"` | `%{kind:, wire:, base_url:, headers:, key:, checked: nil}` | `checked: :ok` (with `listed?: false` when the address gives no list of its models), `{:refused, sentence}` or `{:error, sentence}` before a typed key or address is saved, `key` nil for an address that has none (the AI folder's own makes one listing call, `MishkaAutomation.AI.Hooks.KeyCheck`); a refusal or an error keeps the Provider page's key window from saving anything, and nothing answering seals the key unchecked. It runs in the page's process; never keep or log `key` | `ai/key_check_test.exs` |
| `"automation:ai:tool:before_call"` | `%{tool:, arguments:, site_id:, run_id:, step_id:, turn:, actor:, decision: :go}` | the data with `decision: {:refuse, sentence}` to refuse an agent step's tool call (the model is told the sentence) or `decision: :ask` to open a Tool review card first (`MishkaAutomation.AI.StepType.Agent.Tools`); it runs in the step's process | `scenarios/ai_agent_workflow_test.exs` |
| `"automation:lessons:pick"` | `%{site_id:, place:, lessons:, limit:}`: the approved lessons of one `place` (`project_id`, `workflow_id`, `step_id`, `repository`), each `%{note_id:, version:, reach:, title:, text:, from:}`, in order, before the limit | the data with `lessons` dropped or reordered; one it adds or rewrites is ignored, and a plugin that raises changes nothing (`MishkaAutomation.Learning.LessonReach`); it runs in the caller's process | `learning/lesson_reach_test.exs` |
| `"automation:lessons:evidence"` | `%{site_id:, repairs:}`: the repaired checks of one piece of work, each a `MishkaAutomation.Learning.Repair` | the data with some of `repairs` dropped or the plugin's own added, of the same site and project; anything else it adds is left out, ten are read at most, and a plugin that raises changes nothing (`MishkaAutomation.Learning.Repairs`); it runs in a job of its own. `MishkaAutomation.Test.Lessons` makes one for a test | `learning/writer_test.exs` |
| `"automation:guard:reader"` | `%{schema:, system:, messages:, site_id:, run_id:, step_id:, answer: nil}` | the data with `answer: map`, in the shape of `schema`, to answer in the model's place for a Classify or Extract step that reads words from outside (`MishkaAutomation.Guard.Reader`); it is checked as the model's is, and the model is asked when nothing answers or one raises; it runs in the step's process | `ai/outside_reader_test.exs` |
| `"automation:ai:agent:before_end"` | `%{text:, turns:, times:, site_id:, run_id:, step_id:, actor:, more: nil}` | the data with `more: sentence` to have an agent step's model read the sentence and go on before the step ends (`MishkaAutomation.AI.StepType.Agent.Turn`), inside the step's caps; `times` counts how often that was so, so end it yourself; one that raises holds nothing; it runs in the step's process | `scenarios/ai_agent_workflow_test.exs` |

The module doc of the code that fires each event says more (`MishkaAutomation.Events` names
it). Four probes, each as `plugin_points_test.exs` runs it:

```elixir
# A fallback: what a group runs once its tries are used up ("retry" => %{"then" => key}).
defmodule MyExtension.Fallback.PageOnCall do
  use MishkaAutomation.Fallback,
    key: "my_extension.page_on_call",
    label: "Page the person on call",
    summary: "Pages the person on call when the group's tries are used up."

  @impl true
  def compile(group, _context) do
    page = MishkaAutomation.Workflow.Parts.made_step(group, "page", "caught", "Page on call")
    %{steps: [page], edges: [], entry: page.id}
  end
end

plug_in(:fallbacks, MyExtension.Test.Fallbacks)
assert {:ok, compiled} = MishkaAutomation.Workflow.Draft.compile(draft_with_that_rule)

# A step family: the builder's library puts the step types it claims under its own name.
plug_in(:step_families, MyExtension.Test.Families)
assert %{section: "my_extension.waits"} =
         Enum.find(MishkaAutomationWeb.Builder.Library.steps(%{}), &(&1.type == "delay"))

# The core's six families are triggers, ai, logic, actions, messages and people. The shelves are
# shown in that order and asked in reverse, so a family added at the end claims first, and
# messages (Send an email, Notify people) claims its :tool steps before actions takes the rest.
# A plugin that replaces messages answers its own module of the key "messages" in its place; one
# that drops it leaves its steps to Actions, never to Engine
# (test/support/hooks/step_families.ex has both hooks).
plug_in(:step_families, MyExtension.Test.DropMessages)
assert %{section: "actions"} =
         Enum.find(MishkaAutomationWeb.Builder.Library.steps(%{}), &(&1.type == "cms.notify"))

# A step type names its own family with `family: "my_extension.seo"`. The named family wins over
# member?/1; a step type no family claims shows under "Other steps", in the Library and the
# builder. The family's own contract checks it holds the step types it is for:
defmodule MyExtension.SeoFamilyTest do
  use MishkaAutomation.Test.PluginCase,
    kind: :step_families,
    module: MyExtension.StepFamily.Seo,
    steps: [MyExtension.StepType.Outline]
end

# A risk class: it names the tools it claims.
plug_in(:risk_classes, MyExtension.Test.RiskClasses)
assert MishkaAutomation.RiskClass.classify(%{tool: %{name: "my_extension:wallet:send"}}) ==
         "my_extension.wallet"

# An event of the event trigger: any event the extension fires is a choice in "Which event"
# with no plugin; this one only gives it a label and its fields.
plug_in(MishkaAutomation.Events.trigger_events(), MyExtension.Test.TriggerEvents)
assert {:ok, %{label: "Shop: an order is paid"}} =
         MishkaAutomation.Triggers.Events.fetch("shop:order:after_paid")
```

### Where an alert goes

An alert of the Control room goes to its people's bell or to a decision card by itself. A plugin
adds another target, a chat or a pager, on `"automation:alert:deliver"`: one hook lists the
target for the alert's form (run with no alert) and sends the alert for its own target, answering
`delivered: true`. A target in an alert that no installed plugin delivers is named "Needs a
plugin" in the form and the Control room, and is skipped with one log line.

```elixir
defmodule MyExtension.AlertTarget do
  use MishkaInstaller.Event.Hook, event: "automation:alert:deliver"

  @impl true
  def call(%{alert: nil, targets: targets} = state),
    do: {:reply, %{state | targets: [%{key: "my_chat", label: "My chat"} | targets]}}

  def call(%{target: "my_chat", message: %{title: title, body: body, link: link}} = state) do
    MyExtension.Chat.post(title, body, link)
    {:reply, %{state | delivered: true}}
  end

  def call(state), do: {:reply, state}
end

plug_in(MishkaAutomation.Alert.Deliver.event(), MyExtension.AlertTarget)
ref = watch_telemetry([MishkaAutomation.Alert.Deliver.delivered_event()])
# an alert with deliver: ["my_chat"], over its line, then its check:
AshOban.Test.schedule_and_run_triggers({MishkaAutomation.Alert, :check}, with_recursion: true)
assert_received {_event, ^ref, _, %{target: "my_chat", outcome: :delivered}}
```

`alert_deliver_test.exs` is the whole test.

### What is heard in a chat

`MishkaAutomation.Test.Chat` connects an account on the practice chat through its real steps, and
plays the people: a test of a bot, a workflow or a hook on `"automation:channel:heard"` needs no platform
of its own. The site is the one its host names, so the test takes `serve_localhost!/1` and is
`async: false`:

```elixir
import MishkaAutomation.Test.Chat

chat = connect_chat!(ctx)
200 = say(chat, "/order 12")
200 = say(chat, "@Shop helper when do you open?", in: group())
drain()
assert [_hello, %{kind: :command, state: :told}, %{kind: :mention}] = events(chat)
```

`MishkaAutomation.Channels.Practice.World` presses buttons (`press/5`), repeats an event or signs it
wrong (`deliver/3`), and decides how the next sends end (`answer_with/2`): a 429 with a time, down, no
answer, no such room. `door_test.exs` uses all of it.

### A decision card that waits, or ended

A hook on `"automation:decision:changed"` is told after the commit, so the test makes a card and
waits for its own message:

```elixir
:ok = plug_in(Events.decision_changed(), TellsTheTest)
```

`what` is `:asked`, `:ended` or `:again` (its answer was taken back). The card is shown elsewhere here
and answered through its own `:answer`, as the person who answers it.

### A chat platform

Automation brings no channel of this kind of its own: one is a plugin on
`"automation:channels"`. Run with `channel: nil`, its hook adds its platform to `channels`; the
Settings page's Chat channels part lists it, opens the plugin's page (its package is the key
before the dot), says "Connected" once the site has the connection named in `connection`, and the
connections table calls that connection a chat channel (`service: :oauth_app`, an OAuth app).
With no such plugin the part says none is installed and names no platform.

```elixir
defmodule MyChat.AutomationChannel do
  use MishkaInstaller.Event.Hook, event: "automation:channels"

  @impl true
  def call(%{channel: nil, channels: channels} = state) do
    channel = %{
      key: "my_chat.room",
      label: "My chat",
      icon: "chat",
      connection_kind: "bearer",
      connection: "My chat bot",
      summary: "Mentions and direct messages"
    }

    {:reply, %{state | channels: channels ++ [channel]}}
  end

  def call(state), do: {:reply, state}
end

plug_in(MishkaAutomation.Settings.Channels.event(), MyChat.AutomationChannel, %{extension: :my_chat})
assert [%{key: "my_chat.room", plugin: "my_chat"}] = MishkaAutomation.Settings.Channels.all()
```

`settings_channels_test.exs` is the whole test.

**What a site admin does without a plugin.** A channel that is a plain web API needs no code: on
Settings, Chat channels, "Add a channel" saves a connection of the site, a path under its address
and a JSON body with `{{text}}`, `{{to}}` and `{{subject}}` (`MishkaAutomation.Channel`), and the
Send a message step (`cms.send_message`, Messages) sends through it with the HTTP step's guards.
"Test it" in the channel's window sends one message for real, kept as a call on its connection
(`MishkaAutomation.Channel.Trial`), and "New workflow from this channel" makes a draft whose webhook
trigger names the channel: the trigger makes and checks its own secret, and the window lists the
address its service calls (`MishkaAutomation.Channel.Listening`). A channel that names the header its
service reads a key in (`key_header`) sends the step's key there, and only then is a failed send tried
again (`docs/when-a-step-runs-twice.md`).
`Channels.all(site_id)` lists those with the plugins' platforms (`custom: true`, key
`custom.<slug>`, so a plugin's key never meets one). What needs a plugin: a kept connection (a
gateway or a websocket), the platform's own sign-in (an OAuth app), signatures beyond a shared
secret, rooms, teams, linking a chat account to a person, rich cards, files and buttons, and its
own step types.

An event the extension fires (`MishkaInstaller.Event.Hook.call("shop:order:paid", ...)`) starts
workflows with no listener: Automation taps it while an active trigger names it
(`MishkaAutomation.Triggers.Taps`). `taps_test.exs` shows the test: a module in `test/support`
that fires its events (`MishkaAutomation.Test.ProbeShop`), a workflow listening on one, and the
tap's telemetry (`Taps.heard_event/0`) waited on before the jobs are drained.

### A chat platform that hears

A platform a site connects its own account on (`MishkaAutomation.Channels.Platform`,
[channels.md](channels.md)) is proven with one `use` line and a few requests as the platform sends
them, with no database and no network:

```elixir
defmodule MyExtension.ChatTest do
  use MishkaAutomation.Test.PlatformCase, async: true, module: MyExtension.Chat

  setup do: %{account: account("my_extension.chat", secrets: %{signing: "right"})}

  test "only the platform's own request is believed", ctx do
    assert_proven(MyExtension.Chat, request(@body, signed(@body, "right")), ctx.account)
  end

  test "a direct message is heard", ctx do
    request = request(@body, signed(@body, "right"))
    assert [%{kind: :direct, text: "Hi"}] = assert_heard(MyExtension.Chat, request, ctx.account)
  end
end
```

`assert_proven/4` also tries what anybody else could send: no headers, another secret, an account
with none, one more byte in the body. `assert_rendered/3` writes a message as payloads. How a send
ends is asserted against the platform's recorded answers with `Req.Test`.
A platform with a way that keeps a connection open answers `listen/2` with a process that owns its socket
([channels.md](channels.md), "A kept connection"); the `use` line checks that both are there and opens nothing.
A platform whose events carry ids alone also answers `named/2`, and one that brings a step of its own
writes it with `use MishkaAutomation.Channels.PostStep`.
`test/mishka_automation/channels/platform_test.exs` holds a whole one
(`MishkaAutomation.Test.ChatPlatform`).

### A model provider and a job

A model provider is one module on `"automation:models"` (`MishkaAutomation.AI.Provider`): the
wire its address speaks, what a site's row of it needs (a key, an address, or both), its models,
a ReqLLM model for each id and what each can do. A site adds a row of it on Settings, Models and
providers; the row's key is a connection of the site. No model is called while a test runs it.

```elixir
defmodule MyExtension.AI.Gateway do
  use MishkaAutomation.AI.Provider,
    key: "my_extension.gateway",
    label: "Our gateway",
    summary: "Every model our gateway serves, with one key.",
    wire: :openai_chat,
    needs: :key,
    base_url: "https://gateway.example.com/v1"

  @impl true
  def models(_provider), do: [%{id: "small", name: "Small", price_in: 0.1, price_out: 0.4}]

  @impl true
  def spec(_provider, id), do: MishkaAutomation.AI.Provider.chat_spec(id)

  @impl true
  def abilities(_id), do: %{tools: true, typed_output: true}
end

defmodule MyExtension.GatewayTest do
  use MishkaAutomation.Test.AIProviderCase,
    module: MyExtension.AI.Gateway,
    provider: %{base_url: "https://gateway.example.com/v1"}
end
```

A job is one module on `"automation:model_jobs"` (`MishkaAutomation.AI.Job`): its effort, the job
whose model it may never use (`differs_from`), how the page draws it, and `picks/1`, the model it
starts with. A site's `MishkaAutomation.ModelJob` row says which model does it;
`MishkaAutomation.AI.Models.for_job/3` reads that row with its fallback.

```elixir
defmodule MyExtension.AI.Translate do
  use MishkaAutomation.AI.Job,
    key: "my_extension.translate",
    label: "Translating",
    summary: "turns a post into another language",
    effort: :low

  @impl true
  def picks(models), do: MishkaAutomation.AI.Job.by_price(models, :low)
end

plug_in("automation:model_jobs", MyExtension.Test.Jobs)
{:ok, _row} = MishkaAutomation.set_model_job(%{job: "my_extension.translate", model_id: model.id}, opts)
assert {:ok, %{model: %{model_id: "small"}}} = MishkaAutomation.AI.Models.for_job(site.id, "my_extension.translate")
```

A model can take a job only once its conformance test passed; a test marks one with
`MishkaAutomation.Dev.Generator.conformed/1` (`MishkaAutomation.Test.AI.provider!/2` does it for
its models, unless `conformed: false`). `ai/models_test.exs` is the whole test.

#### The conformance test of a provider

A provider's own suite runs the conformance test (`docs/ai.md` "Conformance") on the stand-in
with `MishkaAutomation.Test.AIProviderCase.conformance!/2`: it adds a row of the kind pointed at
the stand-in, answers each check that applies with the turns the check names, and asserts every
one passed or is not offered.

```elixir
test "our gateway passes the conformance test", ctx do
  plug_in(:models, MyExtension.Test.Gateways)
  stand_in = MishkaAutomation.Test.AI.stand_in!([])

  MishkaAutomation.Test.AIProviderCase.conformance!(stand_in,
    actor: ctx.admin,
    tenant: ctx.site.id,
    kind: "my_extension.gateway",
    models: ["small"]
  )
end
```

A check of the plugin's own is one module on `"automation:ai:conformance"`
(`MishkaAutomation.AI.Conformance.Check`): `applies?/1` for which models, `run/1` with
`Conformance.ask/4` or `stream/3` and `judged/2`, and `stand_in/1` with the turns the stand-in
answers. `MishkaAutomation.Test.AI.conformance_turns/2` gives every check's turns in order, so a
test changes one to see a check fail:

```elixir
turns =
  provider
  |> MishkaAutomation.Test.AI.conformance_turns("small")
  |> Enum.map(fn
    {:object, _place} -> {:object, %{"city" => "Paris", "country" => ""}}
    turn -> turn
  end)
```

`ai/conformance_test.exs` is the whole test, and `ai/conformance_recorded_test.exs` replays real
answers.

### A plugin on every model call

A plugin on `"automation:ai:before_call"` sees each model call before it is sent, whoever makes it: an
AI step, an agent's turn, `MishkaAutomation.ask/1`, Knowledge. It answers the data with another
`request` (a redaction), a `fall_back` (the job's other model) or a sentence in `stop`:

```elixir
defmodule MyExtension.NoCardNumbers do
  use MishkaInstaller.Event.Hook, event: "automation:ai:before_call"

  @impl true
  def call(%{request: request} = data) do
    case Enum.any?(request.messages, &(&1.content =~ ~r/\b\d{4} \d{4} \d{4} \d{4}\b/)) do
      true -> {:reply, :halt, %{data | stop: "A card number is never sent to a model."}}
      false -> {:reply, data}
    end
  end
end

test "a card number is never sent", ctx do
  plug_in("automation:ai:before_call", MyExtension.NoCardNumbers)

  run = run!(ctx, "Pay with 4242 4242 4242 4242.")

  assert [%{error: error} | _tries] = step_runs(run, opts(ctx))
  assert inspect(error) =~ "A card number is never sent to a model."
  refute_received {:ai_stand_in, _port, _seen}
end
```

An agent's turns carry their conversation in `request.context` (ReqLLM's messages) and leave
`request.messages` empty, so a rule for every text reads both. A plugin that raises refuses the call,
and the step says which plugin it was: a gate never lets a call through on its own failure.
`"automation:ai:after_call"` hears each answer with its usage and changes nothing, and
`"automation:ai:tool:before_call"` is the same gate for each tool an agent wants to use
(`decision: {:refuse, sentence}` or `:ask`; `test/scenarios/ai_agent_workflow_test.exs`).

### A question from your extension

`MishkaAutomation.ask/1` (`docs/ai.md`, "Ask a model in one call") waits for the engine, so a test asks
in a task and drains the engine once the question's run is there:

```elixir
test "the button gets a title", ctx do
  AI.expect_call(ctx.stand_in, {:text, "Blue mugs are back"})
  %{asked: asked} = MishkaAutomation.AI.Ask.events()
  watch_telemetry([asked])

  task =
    Task.async(fn ->
      MishkaAutomation.ask(%{
        site_id: ctx.site.id,
        actor: ctx.admin,
        job: "fast_cheap",
        prompt: "Give this text a title.\n\n<<<text\n{{input.text}}\ntext>>>",
        values: %{text: "The blue mugs are in the shop again."}
      })
    end)

  assert_receive {^asked, _ref, _count, %{run_id: _run_id}}
  drain()
  assert {:ok, %{answer: "Blue mugs are back"}} = Task.await(task)
end
```

### A person asked by your extension

`MishkaAutomation.API.ask_person/1` opens a card, and answering it calls your hook in the same
process, so a test needs no wait:

```elixir
test "the refund is sent once a person approves it", ctx do
  :ok = plug_in("automation:decision:answered", MyShop.RefundAnswered, %{extension: :my_shop})

  {:ok, card} = MyShop.Automation.ask_refund(ctx.site.id, order)
  MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))

  assert MyShop.refunded?(order)
end
```

`test/mishka_automation/api_test.exs` does it with the extension of `usage-rules.md`, and with a site
that switched Automation off: every call of `MishkaAutomation.API` then answers
`{:error, :not_available}`.

## Knowledge's rows

A plugin of Knowledge, or a test that reads what it keeps, starts from
`MishkaAutomation.Test.Knowledge`: a memory, a note and a person who reads them, each made
through its resource's own action, so the scope's ids, the policies and the
`"knowledge:note:before_save"` plugins run.

```elixir
defmodule MyExtension.NoPricesTest do
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  setup :automation_site

  test "a price note waits for a person", ctx do
    :ok = plug_in("knowledge:note:before_save", MyExtension.Knowledge.NoPrices)
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)

    note = note!(memory, title: "Prices", text: "Ten off.", tags: ["price"], actor: ctx.admin)
    assert note.state == :needs_approval
    assert note.held_reason == "A price note waits for the shop's owner."
  end
end
```

`reader(site, project: project, role: :editor)` is a person who reads Knowledge, with a role in
the project; `note!(nil, actor: person)` keeps a personal note in their notebook.

A saved note waits for its index job; `index!(site)` runs the waiting jobs now, and
`pieces(note)` and `item(note)` read what they kept. A parser, a cleaner or a chunker is proved with one
line each, which reads a spread of inputs and checks every answer against its contract:

```elixir
defmodule MyExtension.OrgParserTest do
  use MishkaAutomation.Test.KnowledgeParserCase,
    module: MyExtension.Knowledge.OrgParser,
    samples: [{"* Refunds\nWithin 14 days.", [:heading, :paragraph]}]
end

defmodule MyExtension.ByPageTest do
  use MishkaAutomation.Test.KnowledgeChunkerCase, module: MyExtension.Knowledge.ByPage
end

defmodule MyExtension.OrgIndexTest do
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  setup :automation_site

  test "an Org note is cut at its headings", ctx do
    :ok = plug_in(:knowledge_parsers, MyExtension.Knowledge.OrgParsers)
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)

    note = note!(memory, title: "Refunds", text: "Within 14 days.", actor: ctx.admin)
    index!(ctx.site)

    assert [%{text: "Within 14 days."}] = pieces(note)
  end
end
```

A search arm keeps the retriever contract with one line,
`MishkaAutomation.Test.KnowledgeRetrieverCase`: it writes the same words into notes of two sites
and two scopes and checks the arm answers only the pieces its reader may read. Searches in a
test go through `search/3`, with `assert_found/3`, `refute_found/3` and `refute_leaks/2`
(every hit is a note the reader reads through `MishkaAutomation.KnowledgeNote` itself):

```elixir
defmodule MyExtension.TitlesTest do
  use MishkaAutomation.Test.KnowledgeRetrieverCase, module: MyExtension.Knowledge.Titles
end

defmodule MyExtension.TitlesSearchTest do
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  setup :automation_site

  test "a title search finds the note", ctx do
    :ok = plug_in(:knowledge_retrievers, MyExtension.Knowledge.TitlesToo)
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)
    note = note!(memory, title: "Refunds", text: "Within 14 days.", actor: ctx.admin)
    index!(ctx.site)

    ctx.admin |> search("Refunds") |> assert_found(note, within: 1) |> refute_leaks(ctx.admin)
  end
end
```

### A plugin around a search

A hook on `"knowledge:search:before"` or `"knowledge:search:after"` that fails refuses the search,
and one that exports `optional?/0` is left out and named in `said` (`docs/knowledge-plugins.md`, "A
plugin around a search"). An optional plugin that does what only a gate may is left out the same
way, so asserting that `said` is nil proves it is used:

```elixir
defmodule MyExtension.AroundASearchTest do
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  setup :automation_site

  setup ctx do
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)
    note = note!(memory, title: "Sizes", text: "Each t-shirt has three sizes.", actor: ctx.admin)
    prices = note!(memory, title: "Supplier prices", text: "A t-shirt is 4.", actor: ctx.admin)
    index!(ctx.site)
    %{note: note, prices: prices}
  end

  test "a synonym finds the note, and nothing was left out", ctx do
    :ok = plug_in("knowledge:search:before", MyExtension.Knowledge.Synonyms)
    found = ctx.admin |> search("tee") |> assert_found(ctx.note)
    assert found.said == nil
  end

  test "a supplier's prices are hidden from who is no buyer", ctx do
    :ok = plug_in("knowledge:search:after", MyExtension.Knowledge.HidePrices)
    ctx.admin |> search("t-shirt") |> assert_found(ctx.note) |> refute_found(ctx.prices)
  end
end
```

### The whole Knowledge kit

Every Knowledge plugin kind has its case (`docs/knowledge-plugins.md` shows each with the code
that passes it). `OutsideNotes` (`test/support/outside_notes/`, its tests in `test/outside_notes/`)
is an extension written only against these and the published modules, one plugin of each kind
but a store; `test/mishka_automation/knowledge/sdk_boundary_test.exs` keeps it that way.

| Kit | What it asserts | What it does not prove |
|---|---|---|
| `Test.Knowledge` | rows through their own actions (`memory!/2`, `linked_memory!/3`, `note!/2`, `reader/2`), the jobs run now (`index!/1`, `sweep!/1`, `embed!/2`, `capture!/4`, `run_source!/2`), a site on an embedder (`space!/3`, `stub_embedder/3`) or a reranker (`reranker!/3`, `stub_reranker/2`), its model for voice notes (`voice_model!/3`, with `media_file!/3` and `recording/1` for a file of silence), search as a reader (`search/3`, `assert_found/3`, `refute_found/3`, `refute_leaks/2`) | the pages; a real provider's answers |
| `Test.KnowledgeSourceCase` | a linked source builds against its resource, reads published records as the system and each as its reader (`assert_indexed/3`, `assert_readable/4`, `assert_reach/3`); a capturing one has `fetch/2`, its `check/1` refuses empty input, `assert_captured/3` | that its reach tags are as narrow as its policy: the read as the reader has the last word |
| `Test.KnowledgeParserCase` | blocks of known shapes or a sentence for any input (empty, long, Arabic, Hebrew, broken bytes), no query, your `samples:` | that blocks follow the file's real structure beyond your samples |
| `Test.KnowledgeCleanerCase` | each block left out has a reason, no word is lost without one, code and tables stay as they are, twice is once; your `goes` go and your `stays` stay; no query | whether your rule is right for real pages: give it some in `goes` and `stays` |
| `Test.KnowledgeChunkerCase` | no piece empty, over `max`, dropped or missing a word, on headings, tables, code and Arabic, at two sizes; no query | how well its pieces rank |
| `Test.KnowledgeEmbedderCase` | it names itself and its models; three texts give three vectors of one size, as a piece and as a question, told on the span; no database | that close texts are close: that is the model's |
| `Test.KnowledgeRetrieverCase` | every piece it answers is readable by its reader, across two sites and two scopes, at most `limit` | its ranking |
| `Test.KnowledgeRerankerCase` | it names itself and its model; places are among the documents and none twice; Knowledge answers each place once | that its order is better |
| `Test.KnowledgeSystemCase` | Knowledge's whole search suite on your store: sites, projects, scopes, archived, not fresh, picked memories, the filter before the limit, an edit | how it ranks words or vectors |
| `Test.Evals` | a suite of any subject, its examples, a run and each result (`suite!/3`, `example!/3`, `run!/2`, `full_run!/2`, `verdict/1`, `assert_example/3`), and the contract of a source, a report or a gate (`assert_part/2`) | |
| `Test.CheckCase` | one `use` line holds a check to its contract: its key and options, a pass, a fail, no result, and that it answers the same twice | the judge of #332 |
| `Test.KnowledgeEval` | the same for Knowledge's questions (`suite!/3`, `case!/3`, `run!/2`, `assert_case/3`) | |
| `Test.KnowledgePageCase` | a part of the Knowledge page drawn for a master and a site admin | the rest of the page |

The asserts match on shapes and meaning (`%{outcome: :ok}`, a hit within a place), never on
whole strings, and the cases that need no database run `async: true`.

## A section of the MCP hub's pages

The MCP hub (`automation.hub`), one client of it (`automation.hub.client`), one outside server
(`automation.hub.server`) and one tool of the
Library (`automation.tool`) are built of parts on the core's `"dashboard:page_parts"` event, the
hub's own included (`MishkaAutomation.Hooks.HubPage`). An extension adds a `:panel` section, a
client `:tab` or a `:header_action` with a hook, and checks it with `MishkaAutomation.Test.HubPageCase`:

```elixir
defmodule MyExtension.HubSectionTest do
  use MishkaAutomation.Test.HubPageCase,
    endpoint: MyExtension.TestEndpoint,
    plugin: MyExtension.HubSection

  test "my section is on the hub for both", ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_hub(conn)
      assert has_element?(view, "[data-testid=my-orders]")
    end
  end

  test "my tab is on one client", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "orders")
    assert has_element?(view, "[data-testid=my-orders-tab]")
  end
end
```

The setup serves the CMS on `localhost`, marks Automation installed, registers the plugin, and
hands the test the `site`, a `master` (`master_conn`, the site picked) and a `site_admin`
(`site_admin_conn`, the hub's areas), and an access key of the site, `key`, made through
`:issue` (`MishkaAutomation.Dev.Generator.hub_key/1`; `hub_key!/2` makes more). `open_hub/1..4`
waits for the page's reads and the gervaz tables inside them, so the test sees what a person
sees. A page test serves `localhost`, which the node caches: the module runs on its own
(`async: false`). The hub's own tests use it: `test/mishka_automation_web/hub_page_plugin_test.exs`.

## An outside server

A test of a server kind, a sign-in or anything that reaches an outside MCP server
(`MishkaAutomation.HubServer`, #183) starts a real one with `MishkaAutomation.Test.OutsideServer`:
a small MCP server on `127.0.0.1` that speaks Streamable HTTP over TCP, so the call passes the real
client (`AshAi.Mcp.Client`) and its address check, with no mock of the protocol.

```elixir
setup do
  outside =
    OutsideServer.start!(
      tools: [OutsideServer.tool("list_orders", read: true), OutsideServer.tool("refund")],
      answer: fn "list_orders", _args, _headers -> {:ok, "3 orders"} end
    )

  %{outside: outside}
end

test "its tools join the hub", %{outside: outside} = ctx do
  HubServer
  |> Ash.Changeset.for_create(:add, %{name: "Shop", url: outside.url, auth: "none", prefix: "shop"},
    actor: ctx.admin,
    tenant: ctx.site.id
  )
  |> Ash.create!()

  :ok = MishkaAutomation.Test.Engine.drain()
  assert_received {:outside_server, _port, %{method: "tools/list"}}
end
```

Its address names `localhost`, which the suite allows with
`config :mishka_automation, MishkaAutomation.Hub.Servers, private_hosts: ["localhost"]`; every
other address inside the network stays refused, as in production. `bearer:` makes it ask for a
token, `status:` makes every request fail, `answer` returning `:hang` never answers, and `set!/3`
changes any of them while the test runs. Each request it reads is sent to the test, so it waits on
what the server got. A tool with `read: true` only says that it reads, so it is a change until
`OutsideServer.confirm!("outside:shop:list_orders", admin, site.id)` confirms it as a person would
(ADR 0046). `open_hub(conn, :server, server)` of `MishkaAutomation.Test.HubPageCase` opens
One server. The hub's own tests use it: `test/mishka_automation/hub/servers_test.exs`.

`oauth: true` also makes the port the server's authorization server, so a person's OAuth sign-in
(`MishkaAutomation.Hub.Servers.OAuthSignIn`) runs end to end: its metadata, the client's own
registration, an `/authorize` that approves at once and a `/token` that checks the PKCE verifier.
`OutsideServer.approve!/1` opens the address `OAuthSignIn.start/3` gave, as the person's browser
would, and answers what goes back to `OAuthSignIn.finish/2`:

```elixir
outside = OutsideServer.start!(oauth: true, tools: [OutsideServer.tool("list_orders", read: true)])
{:ok, url} = OAuthSignIn.start(server, person, "http://localhost/back")
{:ok, _server} = url |> OutsideServer.approve!() |> OAuthSignIn.finish(person)
```

### An API with an OpenAPI file

`MishkaAutomation.Test.OutsideApi` stands in for a service of the kind `openapi`. It answers behind the
`Req.Test` stub of `MishkaAutomation.StepType.Net`, so no request leaves the machine while the address check,
the redirects and the sign-in run as they do for real:

```elixir
test "a read lands where its operation says", ctx do
  api = OutsideApi.start!(answer: fn %{path: "/v2/orders/7"} -> {200, %{"id" => 7}} end)

  HubServer
  |> Ash.Changeset.for_create(:add, OutsideApi.attrs(api), actor: ctx.admin, tenant: ctx.site.id)
  |> Ash.create!()

  :ok = MishkaAutomation.Test.Engine.drain()
  assert_received {:outside_api, %{host: "docs.shop.example"}}

  caller = HubLua.caller(ctx.admin, ctx.site.id, read_only: false)
  assert {:ok, _answer} = Call.run(caller, "outside:shop:readorder", %{"id" => "7"}, asked: true)
  assert_received {:outside_api, %{method: "GET", path: "/v2/orders/7"}}
end
```

`description:` gives it another description (`OutsideApi.description/2` with your own `paths`,
`OutsideApi.many/1` for a long one), `described:` answers for the description itself (a redirect, a 404),
and `set!/3` changes any of them while the test runs. Each request arrives as it was sent, its path still
encoded, so a test asserts what was not sent too: the key at another host, a second request after a
redirect. A page or a run in another process reaches it after `Req.Test.set_req_test_to_shared(ctx)`, in a
module with `async: false`.

## Rules the kit keeps

- No sleeps, retries or longer timeouts: a test waits on a message, a telemetry event
  (`watch_telemetry/1`) or a sync call (`drain/0` runs the jobs in the test's process).
- A page is never waited for by a count of renders: match the event you wait for, or call `settled(view)`,
  which answers the page once no message waits in it and none of its reads runs.
- A rule that must not touch the database proves it with `queries/1`, which answers the queries the
  test's own process made.
- A row made with an actor is made as that person makes it, their permissions checked; the call
  options are `opts(ctx)` (the admin) or `opts(ctx, user)`.
