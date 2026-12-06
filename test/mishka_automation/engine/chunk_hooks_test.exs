# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ChunkHooksTest do
  @moduledoc """
  The chunk lane (`MishkaAutomation.Engine.Chunks`) asks the step plugins
  (`MishkaAutomation.Engine.Hooks`) for every item, as the walker does for every step: a plugin
  before the step stops one item with its sentence (the step never runs for it), one after the
  step reads each item's answer, and one on error hears each failed item. Each call carries the
  item.
  """

  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Test.Installer

  defmodule StopTwo do
    @moduledoc false
    def call(%{item: %{index: index, value: value}, step: step} = data) do
      send(:chunk_hooks_test, {:before, step["id"], index})

      case value do
        2 -> {:reply, :halt, %{data | stop: "Not this one."}}
        _other -> {:reply, data}
      end
    end
  end

  defmodule After do
    @moduledoc false
    def call(%{item: %{index: index}, outcome: outcome} = data) do
      send(:chunk_hooks_test, {:after, index, outcome})
      {:reply, data}
    end
  end

  defmodule Told do
    @moduledoc false
    def call(%{item: %{index: index}, error: error} = data) do
      send(:chunk_hooks_test, {:on_error, index, error})
      {:reply, data}
    end
  end

  setup do
    Process.register(self(), :chunk_hooks_test)

    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    :ok = Installer.register!(StopTwo, "automation:step:before_run")
    :ok = Installer.register!(After, "automation:step:after_run")
    :ok = Installer.register!(Told, "automation:step:on_error")

    Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Hooks"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  test "every item of a chunk meets the step's plugins, and a stopped item never runs", ctx do
    draft = %{
      "meta" => %{"name" => "Hooks"},
      "trigger" => %{"type" => "manual"},
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.items", "on_failure" => "continue"}
        }
      ],
      "steps" => [
        %{
          "id" => "get",
          "type" => "test.work",
          "name" => "get",
          "group" => "each",
          "retry" => %{"max_attempts" => 1}
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run =
      MishkaAutomation.start_run!(
        %{workflow_id: workflow.id, input: %{"items" => [1, 2, 3]}},
        opts(ctx)
      )

    drain()
    run = MishkaAutomation.get_run!(run.id, opts(ctx))

    assert run.state == :succeeded

    assert [true] =
             ctx
             |> opts()
             |> MishkaAutomation.list_branches!()
             |> Enum.filter(&(&1.run_id == run.id))
             |> Enum.map(& &1.chunk)

    for index <- 0..2, do: assert_received({:before, "get", ^index})
    assert_received {:after, 0, "ok"}
    assert_received {:after, 2, "ok"}
    refute_received {:after, 1, _outcome}
    assert_received {:on_error, 1, "Not this one."}

    refute Map.has_key?(Work.effects(), "#{run.id}:g1:c0:1:get:1")
    assert Work.effects()["#{run.id}:g1:c0:0:get:1"] == 1

    entries = Data.merged(run.data["steps"]["each__join"]["output"]["$branches"], opts(ctx))
    assert Enum.map(entries, & &1["status"]) == ["ok", "failed", "ok"]
    assert Enum.at(entries, 1)["error"] =~ "Not this one."
  end
end
