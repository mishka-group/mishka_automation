# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.LevelTest do
  @moduledoc """
  The live numbers the dashboard draws (#142): each busy site's runs in flight and each of its
  workflows' numbers go out on the site's own topic, and a site that went quiet gets one level of
  zeros.
  """
  # The runs in flight and the counts are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.Level
  alias MishkaCmsCore.Settings

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    %{site: site} = made = automation_site(%{})
    {:ok, _on} = Settings.put(Memory.sites_key(), [site.id])
    gate_heard()
    workflow = create_workflow!(%{project_id: made.project.id}, opts(made))

    plan =
      plan!([%{"id" => "t", "type" => "test.memory_tries"}], [],
        site_id: site.id,
        workflow_id: workflow.id
      )

    Map.merge(made, %{workflow: workflow, plan: plan})
  end

  test "a busy site's numbers go on its own topic, a quiet one gets zeros once", ctx do
    site_id = ctx.site.id
    workflow_id = ctx.workflow.id
    quiet = Ecto.UUID.generate()
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Level.topic(site_id))
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Level.topic(quiet))

    {:ok, %{pid: pid}} = Memory.start(ctx.plan, %{"answer" => "hold", "pid" => self()})
    assert_receive {:tried, "t", 1, _key}

    busy = Level.publish(MapSet.new([quiet]))
    assert MapSet.member?(busy, site_id)
    refute MapSet.member?(busy, quiet)

    assert_receive {:automation_memory_level,
                    %{
                      site_id: ^site_id,
                      in_flight: 1,
                      workflows: %{^workflow_id => %{in_flight: 1}}
                    }}

    assert_receive {:automation_memory_level,
                    %{site_id: ^quiet, in_flight: 0, per_second: 0, workflows: workflows}}

    assert workflows == %{}
    send(pid, :go)
  end
end
