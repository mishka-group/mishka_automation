# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Titles do
  @moduledoc """
  A workflow of one AI step that writes a title, with an eval suite of its own whose examples want a title
  of at most twenty letters, for the scenarios of Evals. The stand-in writes "Mugs", or a long title when
  the test says so by what it was asked.
  """

  import MishkaAutomation.Test.{Evals, Factory}

  alias MishkaAutomation.Evals.OnModel
  alias MishkaAutomation.Test.{AI, Engine, UrlToDraft}

  @doc "`ctx` (`:site`, `:admin`) with a stand-in, a project, and `small`, the model of the job `default`, and `large` by id."
  @spec ready!(map()) :: map()
  def ready!(ctx) do
    prices = Map.new(~w(stand-in-small stand-in-large), &{&1, {"1", "5"}})
    ctx = Map.merge(ctx, UrlToDraft.models!(ctx.site, ctx.admin, prices))
    models = Map.new(OnModel.models(ctx.site.id))

    Map.merge(ctx, %{
      project: create_project!(opts(ctx)),
      small: models["stand-in-small"],
      large: models["stand-in-large"]
    })
  end

  @doc "A published workflow `name` with `count` examples in its suite: `{workflow, suite}`. `more` settings of its step."
  @spec titles!(map(), String.t(), pos_integer(), map()) :: {struct(), struct()}
  def titles!(ctx, name, count, more \\ %{}) do
    given = [name: name, project_id: ctx.project.id, draft: draft(name, more)]
    workflow = published_workflow!(given, opts(ctx))
    suite = workflow_suite!(workflow, ctx.admin, tries: 1, bar: 90)

    for n <- 1..count//1 do
      example!(suite, "Post #{n}",
        input: %{"start" => %{"about" => "mug #{n}"}},
        expect: [
          {"rule.length", %{path: "steps.write.output.text", unit: "letters", most: 20},
           must: true}
        ]
      )
    end

    {workflow, suite}
  end

  @doc "Runs `workflow` once in the sandbox, as the builder asks before its first publish there."
  @spec sandboxed!(map(), struct()) :: :ok
  def sandboxed!(ctx, workflow) do
    answers!(ctx, 1)

    start_run!(
      %{workflow_id: workflow.id, input: %{"about" => "a mug"}, sandbox: true},
      opts(ctx)
    )

    Engine.drain()
    :ok
  end

  @doc "The draft of such a workflow."
  @spec draft(String.t(), map()) :: map()
  def draft(name, more \\ %{}) do
    settings = %{"job" => "default", "prompt" => "A title about {{input.about}}"}

    %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "main",
          "type" => "ai.generate",
          "name" => "Write a title",
          "settings" => Map.merge(settings, more)
        }
      ]
    }
  end

  @doc "The next `count` answers of the model, a long title when `long?` says so of the request as JSON."
  @spec answers!(map(), non_neg_integer(), (String.t() -> boolean())) :: :ok
  def answers!(ctx, count, long? \\ fn _asked -> false end) do
    for _call <- 1..count//1 do
      AI.expect_call(
        ctx.stand_in,
        {:by,
         fn body ->
           text = if(long?.(JSON.encode!(body)), do: String.duplicate("Mugs ", 8), else: "Mugs")
           {:text, text, usage: %{in: 100, out: 20}}
         end}
      )
    end

    :ok
  end

  @doc "Whether `asked` is of the large model and names one of the mugs `numbers`."
  @spec large?(String.t(), Enumerable.t()) :: boolean()
  def large?(asked, numbers),
    do: asked =~ "stand-in-large" and Enum.any?(numbers, &(asked =~ ~r/mug #{&1}\b/))

  defp opts(%{admin: admin, site: site}), do: [actor: admin, tenant: site.id]
end
