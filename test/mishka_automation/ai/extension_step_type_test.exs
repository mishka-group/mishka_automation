# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.ExtensionStepTypeTest.Meta do
  @moduledoc """
  An AI step type as an extension writes one, on Automation's shared settings, form and engine
  parts only. `docs/testing-plugins.md` ("An AI step type") shows this module.
  """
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
    settings: MishkaAutomation.AI.ExtensionStepTypeTest.Meta.Settings

  alias MishkaAutomation.AI.{Call, Prompt, Step}

  defmodule Settings do
    @moduledoc false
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

defmodule MishkaAutomation.AI.ExtensionStepTypeTest.Steps do
  @moduledoc false
  use MishkaInstaller.Event.Hook, event: "automation:step_types"

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.AI.ExtensionStepTypeTest.Meta]}}
end

defmodule MishkaAutomation.AI.ExtensionStepTypeTest.NoCards do
  @moduledoc false
  use MishkaInstaller.Event.Hook, event: "automation:ai:before_call"

  @impl true
  def call(%{request: request} = data) do
    case Enum.any?(request.messages, &(&1.content =~ ~r/\b\d{4} \d{4} \d{4} \d{4}\b/)) do
      true -> {:reply, :halt, %{data | stop: "A card number is never sent to a model."}}
      false -> {:reply, data}
    end
  end
end

defmodule MishkaAutomation.AI.ExtensionStepTypeContractTest do
  @moduledoc "The extension's AI step type keeps the step type contract."
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase, module: MishkaAutomation.AI.ExtensionStepTypeTest.Meta
end

defmodule MishkaAutomation.AI.ExtensionStepTypeTest do
  @moduledoc """
  An AI step type of an extension, in the real engine against the stand-in provider, as
  `docs/testing-plugins.md` shows it: it asks the model of its job, its call keeps one usage row,
  a provider that asks to slow down and a budget with no room make it wait, the sandbox calls no
  model, and a plugin on `"automation:ai:before_call"` refuses a call before it is sent.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.AI.ExtensionStepTypeTest.{NoCards, Steps}
  alias MishkaAutomation.Test.AI

  setup :automation_site

  setup ctx do
    plug_in(:step_types, Steps)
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

  defp run!(ctx, page, attrs \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Search line"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "line",
          "type" => "my_extension.meta",
          "name" => "Search line",
          "group" => "main",
          "settings" => %{"job" => "fast_cheap", "prompt" => "{{input.page}}"}
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    input = %{workflow_id: workflow.id, input: %{"page" => page}}
    run = start_run!(Map.merge(input, attrs), opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  test "its run asks the model of its job, and the call is in the site's spend", ctx do
    AI.expect_call(
      ctx.stand_in,
      {:text, "Blue mugs, made by hand.", usage: %{in: 1000, out: 200}}
    )

    run = run!(ctx, "We make blue mugs by hand.")

    assert run.state == :succeeded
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

  test "the sandbox writes down its sample and calls no model", ctx do
    run = run!(ctx, "We make blue mugs.", %{sandbox: true})

    assert [%{output: %{"line" => "A sample line.", "would" => would}}] =
             step_runs(run, opts(ctx))

    assert would["prompt"] == "We make blue mugs."
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "a plugin refuses a call before it is sent, and the step says its sentence", ctx do
    plug_in("automation:ai:before_call", NoCards)

    run = run!(ctx, "Pay with 4242 4242 4242 4242.")

    assert [%{error: error} | _tries] = step_runs(run, opts(ctx))
    assert inspect(error) =~ "A card number is never sent to a model."
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "the extension asks the same job one question in one call", ctx do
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
end
