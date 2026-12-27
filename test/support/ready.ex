# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Ready do
  @moduledoc """
  A template of the gallery (#34) used as a site uses it, for the scenario tests: a site with an
  admin, a project and its models on the stand-in provider (`site!/1`), the template made with its
  answers and published (`made!/4`), and runs of it (`run!/3`). What the run asks of a person or of
  the model is read and answered with `MishkaAutomation.Test.UrlToDraft`'s helpers.
  """

  import ExUnit.Assertions, only: [assert: 2]
  import MishkaAutomation.Test.{Case, Engine, Factory}
  import MishkaCmsCore.Test.Factory, only: [create_site!: 0, create_user_with_permissions!: 2]
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{AI, GoGateway, UrlToDraft}

  @fixtures "test/fixtures/ai/opencode_go/openai_chat"
  @model "deepseek-v4.1-flash"

  @doc "The model whose recorded answers `site!/2` replays."
  @spec recorded_model() :: String.t()
  def recorded_model, do: @model

  @doc """
  A site, its admin with `permissions` beside Automation's, a project and its models: the
  stand-in's own (`answers!/2`), or, with `recorded`, the names of real answers of
  `recorded_model/0` in the order they are asked for. A recording run
  (`mix mishka_automation.ai.record`) asks the model and writes them; `{:replayed, name}` is never
  asked for again.
  """
  @spec site!([String.t()], [String.t() | {:replayed, String.t()}] | nil) :: map()
  def site!(permissions \\ [], recorded \\ nil) do
    site = create_site!()
    may = ["admin:dashboard:automation:*" | permissions]
    admin = create_user_with_permissions!(may, site_id: site.id)

    models =
      if recorded, do: recorded!(site, admin, recorded), else: UrlToDraft.models!(site, admin)

    %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}
    |> Map.merge(models)
  end

  defp recorded!(site, admin, names) do
    plug_in("automation:models", GoGateway.Models)
    base = [actor: admin, tenant: site.id]
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"
    stand_in = names |> Enum.map(&turn/1) |> AI.stand_in!()

    %{models: models} =
      AI.provider!(
        stand_in,
        [
          kind: "test.opencode_go",
          wire: :openai_chat,
          keys: [key],
          models: [@model],
          prices: %{@model => {"0.20", "0.80"}},
          session_header: "x-opencode-session",
          fallback: false,
          effort: :low
        ] ++ base
      )

    [job: "fast_cheap", model_id: models[@model].id, effort: :low]
    |> Kernel.++(base)
    |> Generator.model_job()
    |> Generator.generate()

    %{stand_in: stand_in}
  end

  defp turn({:replayed, name}), do: {:recorded, fixture(name)}

  defp turn(name),
    do: AI.recorded("OPENCODE_OPENAI_BASE_URL", "OPENCODE_API_KEY", fixture(name))

  defp fixture(name), do: Path.join(@fixtures, name <> ".json")

  @doc """
  The template `key` made with `answers`, the admin the one who answers its cards, published at
  `level`: at 3 what a person asked for runs alone and an outside action still asks. `:as_made` leaves
  it at the level its template starts at.
  """
  @spec made!(map(), String.t(), map(), 1..4 | :as_made) :: struct()
  def made!(ctx, key, answers \\ %{}, level \\ 3) do
    workflow =
      MishkaAutomation.create_from_template!(
        key,
        %{answers: answers(ctx, key, answers)},
        opts(ctx)
      )

    assert workflow.draft_problems == [], inspect(workflow.draft_problems)
    {:ok, published} = MishkaAutomation.publish_workflow(workflow, %{}, opts(ctx))
    if level == :as_made, do: published, else: at_level!(published, level)
  end

  defp answers(ctx, key, answers) do
    {:ok, entry} = MishkaAutomation.Template.fetch(key, %{site_id: ctx.site.id, actor: ctx.admin})
    {:ok, defaults} = entry.questions.builder(%{})

    case defaults do
      %{approver: _editors} -> Map.put_new(answers, "approver", "user:" <> ctx.admin.id)
      _asks_nobody -> answers
    end
  end

  @doc "A run of `workflow` started with `input`, once the engine did what it can."
  @spec run!(map(), struct(), map()) :: struct()
  def run!(ctx, workflow, input \\ %{}) do
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    UrlToDraft.reload(ctx, run)
  end

  @doc "The model's next answer: `answer`, a text or the fields of an object."
  @spec answers!(map(), String.t() | map()) :: :ok
  def answers!(ctx, answer) do
    text = if is_binary(answer), do: answer, else: JSON.encode!(answer)
    AI.expect_call(ctx.stand_in, {:text, text, usage: %{in: 100, out: 50}})
  end

  @doc "The model refuses its next call, and so does its fallback."
  @spec refuses!(map()) :: :ok
  def refuses!(ctx) do
    for _model <- 1..2, do: AI.expect_call(ctx.stand_in, :refusal)
    :ok
  end

  @doc "The line the log step `id` of `run` wrote, its placeholders' marks left out."
  @spec line(struct(), String.t()) :: String.t() | nil
  def line(run, id), do: unmarked(run.data["steps"][id]["output"]["message"] || "")

  @doc "What the step `id` of `run` handed on."
  @spec output(struct(), String.t()) :: map() | nil
  def output(run, id), do: run.data["steps"][id]["output"]

  @doc "A connection of the site named `name`, at a public address the net's stub answers for."
  @spec connection!(map(), String.t()) :: struct()
  def connection!(ctx, name) do
    MishkaAutomation.create_connection!(
      %{
        name: name,
        kind: "bearer",
        base_url: "https://93.184.215.14",
        secret: "a-made-up-secret-value"
      },
      opts(ctx)
    )
  end
end
