# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepContextTest.Peek do
  @moduledoc false
  use MishkaAutomation.StepType,
    key: "test.peek",
    label: "Peek",
    summary: "Reads the workflows its context names.",
    kind: :tool,
    effect: :none,
    outcomes: ["ok"]

  @impl Jido.Action
  def run(%{input: input}, context) do
    other = get_in(input, ["input", "other_site"])

    {:ok,
     %{
       outcome: "ok",
       output: %{
         "site_id" => context.site_id,
         "actor_id" => context.actor && context.actor.id,
         "own" => names(context.site_id, context.actor),
         "other" => names(other, context.actor)
       }
     }}
  end

  defp names(nil, _actor), do: []

  defp names(site_id, actor) do
    case Ash.read(MishkaAutomation.Workflow, tenant: site_id, actor: actor) do
      {:ok, workflows} -> Enum.map(workflows, & &1.name)
      {:error, _refused} -> []
    end
  end
end

defmodule MishkaAutomation.Test.Hooks.PeekSteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Engine.StepContextTest.Peek]}}
end

defmodule MishkaAutomation.Engine.StepContextTest do
  @moduledoc """
  Every step type's `run/2` is handed its run's site (`:site_id`) and the person who started the
  run (`:actor`, nil for a run nobody started), in a run's own lane and in a for-each's chunk
  lane: a step of one site reads that site's rows as that person, and never another site's
  through what it is handed. The actor never enters the Durable record.
  """

  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.Step

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.PeekSteps)
  end

  setup :automation_site

  defp peek(group),
    do: %{"id" => "peek", "type" => "test.peek", "name" => "Peek", "group" => group}

  defp draft(name, groups, steps),
    do: %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps
    }

  defp run!(ctx, draft, input, start_opts) do
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id, input: input}, start_opts)
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  describe "a step of a run" do
    test "is handed its site and the person who started the run, and reads only that site",
         ctx do
      other = automation_site(%{})

      theirs = draft("Theirs", [%{"key" => "g", "name" => "g"}], [peek("g")])
      create_workflow!(%{project_id: other.project.id, draft: theirs}, opts(other))

      assert ["Theirs"] =
               MishkaAutomation.Workflow |> Ash.read!(opts(other)) |> Enum.map(& &1.name)

      run =
        run!(
          ctx,
          draft("Ours", [%{"key" => "g", "name" => "g"}], [peek("g")]),
          %{"other_site" => other.site.id},
          opts(ctx)
        )

      assert run.state == :succeeded
      output = run.data["steps"]["peek"]["output"]

      assert output["site_id"] == ctx.site.id
      assert output["actor_id"] == ctx.admin.id
      assert "Ours" in output["own"]
      refute "Theirs" in output["own"]
      assert output["other"] == []
    end

    test "in a for-each's chunk lane, every item is handed the same site and person", ctx do
      group = %{
        "key" => "each",
        "name" => "Each",
        "mode" => "for_each",
        "rules" => %{"items" => "input.items"}
      }

      step = Map.put(peek("each"), "retry", %{"max_attempts" => 1})
      run = run!(ctx, draft("Each", [group], [step]), %{"items" => [1, 2, 3]}, opts(ctx))

      assert run.state == :succeeded

      outputs =
        run.data["steps"]["each__join"]["output"]["$branches"]
        |> MishkaAutomation.Engine.Data.merged(opts(ctx))
        |> Enum.map(& &1["output"])

      assert length(outputs) == 3

      assert Enum.all?(
               outputs,
               &(&1["site_id"] == ctx.site.id and &1["actor_id"] == ctx.admin.id)
             )
    end
  end

  describe "finding the person" do
    defp people_reads(ctx, steps) do
      test = self()
      handler = "step-context-people-#{inspect(test)}"
      repo = Application.fetch_env!(:mishka_cms_core, :repo)

      :ok =
        :telemetry.attach(
          handler,
          repo.config()[:telemetry_prefix] ++ [:query],
          fn _event, _measures, %{source: source}, _config ->
            if source in ["users", "permissions", "user_permissions"],
              do: send(test, {:people_read, source})
          end,
          nil
        )

      on_exit(fn -> :telemetry.detach(handler) end)
      ids = Enum.map(1..steps, &"peek#{&1}")

      draft =
        draft("Many", [%{"key" => "g", "name" => "g"}], Enum.map(ids, &%{peek("g") | "id" => &1}))

      run = run!(ctx, draft, %{}, opts(ctx))
      :telemetry.detach(handler)
      assert run.state == :succeeded
      count_reads(0)
    end

    defp count_reads(count) do
      receive do
        {:people_read, _source} -> count_reads(count + 1)
      after
        0 -> count
      end
    end

    test "is read once for the job, however many steps the job runs", ctx do
      assert people_reads(ctx, 1) == people_reads(ctx, 4)
    end
  end

  test "a test calls a step type's run/2 with the context the engine hands it", ctx do
    context = MishkaAutomation.Test.StepTypeCase.context(site_id: ctx.site.id, actor: ctx.admin)

    assert {:ok, %{outcome: "ok", output: output}} =
             MishkaAutomation.Engine.StepContextTest.Peek.run(
               %{settings: nil, input: %{}},
               context
             )

    assert output["site_id"] == ctx.site.id
    assert output["actor_id"] == ctx.admin.id
  end

  test "a step of a run nobody started is handed its site and no actor", ctx do
    context = %{run_id: Ecto.UUID.generate(), step_id: "peek", site_id: ctx.site.id}

    assert {:ok, %{output: %{"site_id" => site_id, "actor_id" => nil}}} =
             Step.run(%{type: "test.peek", data: %{}, context: context}, %{})

    assert site_id == ctx.site.id
  end

  test "a step whose run names a person the engine did not hand on fails, and is not tried again",
       ctx do
    context = %{run_id: Ecto.UUID.generate(), step_id: "peek", site_id: ctx.site.id}

    assert {:error, %{message: message, retryable: false}} =
             Step.run(
               %{
                 type: "test.peek",
                 data: %{},
                 context: Map.put(context, :actor_id, ctx.admin.id)
               },
               %{}
             )

    assert message =~ "started this run"
  end
end
