# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepHooksTest do
  @moduledoc """
  Plugins act before a step, after it and when it fails (`MishkaAutomation.Engine.Hooks`): one
  stops a step with its sentence, they run in priority order, and one that raises fails the step
  with a plain sentence while the run's job goes on. `MishkaAutomation.Engine.Hooks` lists the
  engine's own acts and the plugins for a page.
  """

  # `register!/3` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Test.Installer

  defmodule Stop do
    @moduledoc false
    def call(%{step: %{"id" => "b"}} = data),
      do: {:reply, :halt, %{data | stop: "No calls on a holiday."}}

    def call(data), do: {:reply, data}
  end

  defmodule First do
    @moduledoc false
    def call(%{step: step} = data) do
      send(:step_hooks_test, {:hook, :first, step["id"]})
      {:reply, data}
    end
  end

  defmodule Second do
    @moduledoc false
    def call(%{step: step} = data) do
      send(:step_hooks_test, {:hook, :second, step["id"]})
      {:reply, data}
    end
  end

  defmodule Raises do
    @moduledoc false
    def call(_data), do: raise("boom")
  end

  defmodule Told do
    @moduledoc false
    def call(%{step: step, error: error} = data) do
      send(:step_hooks_test, {:on_error, step["id"], error})
      {:reply, data}
    end
  end

  setup do
    Process.register(self(), :step_hooks_test)

    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Hooks"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp run!(ctx, ids) do
    steps =
      Enum.map(
        ids,
        &%{
          "id" => &1,
          "type" => "test.work",
          "name" => &1,
          "group" => &1,
          "retry" => %{"max_attempts" => 1}
        }
      )

    draft = %{
      "meta" => %{"name" => "Hooks"},
      "trigger" => %{"type" => "manual"},
      "groups" => Enum.map(ids, &%{"key" => &1, "name" => &1}),
      "steps" => steps,
      "pipes" =>
        ids
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.map(fn [a, b] -> %{"from" => a, "to" => b} end)
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp called?(run, step),
    do:
      Enum.any?(Work.effects(), fn {key, _n} -> String.starts_with?(key, "#{run.id}:#{step}:") end)

  test "a plugin stops a step with its sentence, and the step never runs", ctx do
    :ok = Installer.register!(Stop, "automation:step:before_run")
    :ok = Installer.register!(Told, "automation:step:on_error")

    run = run!(ctx, ["a", "b", "c"])

    assert run.state == :failed
    assert run.error =~ "No calls on a holiday."
    assert called?(run, "a")
    refute called?(run, "b") or called?(run, "c")
    assert_received {:on_error, "b", "No calls on a holiday."}
  end

  test "plugins before a step run in priority order", ctx do
    :ok = Installer.register!(Second, "automation:step:before_run", %{priority: 60})
    :ok = Installer.register!(First, "automation:step:before_run", %{priority: 10})

    run = run!(ctx, ["a"])

    assert run.state == :succeeded
    assert_received {:hook, :first, "a"}
    assert_received {:hook, :second, "a"}

    {:messages, messages} = Process.info(self(), :messages)
    refute Enum.any?(messages, &match?({:hook, _, _}, &1))
  end

  test "a plugin that raises fails the step with a plain sentence, not the run's job", ctx do
    :ok = Installer.register!(Raises, "automation:step:after_run")

    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:mishka_cms, :automation_step_hook, :stopped]
      ])

    run = run!(ctx, ["a"])

    assert run.state == :failed
    assert run.error =~ "A plugin of this step failed"
    assert_received {[:mishka_cms, :automation_step_hook, :stopped], ^ref, _, %{why: :raised}}
  end

  test "the page's list shows the engine's own acts, then the plugins by priority", _ctx do
    :ok = Installer.register!(Second, "automation:step:before_run", %{priority: 60})
    :ok = Installer.register!(First, "automation:step:before_run", %{priority: 10})

    keys = "automation:step:before_run" |> Hooks.of_event() |> Enum.map(&{&1.key, &1.own?})

    assert [{"automation.act_as", true}, {"automation.sandbox", true} | plugins] = keys
    assert plugins == [{inspect(First), false}, {inspect(Second), false}]
    assert Hooks.all() |> MapSet.new(& &1.event) |> MapSet.size() == 3
  end
end
