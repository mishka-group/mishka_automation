# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.RunModeTest do
  @moduledoc """
  A workflow's run mode (#142): durable unless it is switched, switched only on a site a master
  turned memory runs on for, written into each version by its publish so a version keeps its
  mode, a memory version refused while a step may not run in memory, and a plan erased once its
  workflow leaves memory runs.
  """
  # The sites list is one global setting.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.{Memory, Version}
  alias MishkaAutomation.Memory.Plan
  alias MishkaCmsCore.Settings

  setup :automation_site

  defp draft(steps) do
    %{
      "meta" => %{"name" => "Mode"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "G"}],
      "steps" => Enum.map(steps, &Map.put(&1, "group", "g"))
    }
  end

  @said %{
    "id" => "said",
    "name" => "Said",
    "type" => "flow.log",
    "settings" => %{"message" => "hi"}
  }

  defp workflow!(ctx, steps \\ [@said]),
    do: create_workflow!(%{project_id: ctx.project.id, draft: draft(steps)}, opts(ctx))

  defp settings(ctx, workflow, attrs),
    do: MishkaAutomation.update_workflow_settings(workflow, attrs, opts(ctx))

  defp version(ctx, id), do: Ash.get!(Version, id, tenant: ctx.site.id, authorize?: false)

  test "a workflow is durable, and is switched to memory only where a master turned it on", ctx do
    workflow = workflow!(ctx)
    assert %{run_mode: :durable, live_mode: :durable} = workflow

    assert {:error, error} = settings(ctx, workflow, %{run_mode: :memory})
    assert Exception.message(error) =~ "Memory runs are off for this site"

    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])

    assert {:ok, %{run_mode: :memory, live_mode: :durable}} =
             settings(ctx, workflow, %{run_mode: :memory})
  end

  test "a memory workflow on a site taken off the memory sites still saves its other settings",
       ctx do
    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
    {:ok, workflow} = settings(ctx, workflow!(ctx), %{run_mode: :memory})
    {:ok, _off} = Settings.put(Memory.sites_key(), [])

    assert {:ok, %{name: "Renamed", run_mode: :memory}} =
             settings(ctx, workflow, %{name: "Renamed", run_mode: :memory})

    assert {:ok, %{run_mode: :durable}} = settings(ctx, workflow, %{run_mode: :durable})
  end

  test "a version keeps the mode it was published with", ctx do
    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
    {:ok, workflow} = settings(ctx, workflow!(ctx), %{run_mode: :memory})

    first = MishkaAutomation.publish_workflow!(workflow, opts(ctx))
    assert %{live_mode: :memory} = first
    assert version(ctx, first.live_version_id).definition["limits"]["run_mode"] == "memory"

    {:ok, durable} = settings(ctx, first, %{run_mode: :durable})
    second = MishkaAutomation.publish_workflow!(durable, opts(ctx))

    assert %{live_mode: :durable} = second
    assert version(ctx, second.live_version_id).definition["limits"]["run_mode"] == "durable"
    assert version(ctx, first.live_version_id).definition["limits"]["run_mode"] == "memory"
  end

  test "a workflow moved back to durable runs has its memory plan erased", ctx do
    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
    {:ok, workflow} = settings(ctx, workflow!(ctx), %{run_mode: :memory})
    first = MishkaAutomation.publish_workflow!(workflow, opts(ctx))
    assert %Plan{} = Plan.cached(first.live_version_id)

    {:ok, durable} = settings(ctx, first, %{run_mode: :durable})
    _second = MishkaAutomation.publish_workflow!(durable, opts(ctx))
    erase_retired()
    assert Plan.cached(first.live_version_id) == nil
  end

  defp erase_retired, do: if(Plan.sweep(-1) == 1, do: erase_retired())

  test "a memory version is refused while a step may not run in memory, or the site turned memory off",
       ctx do
    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])

    ask = %{
      "id" => "ask",
      "name" => "Ask",
      "type" => "approval",
      "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
    }

    {:ok, waits} = settings(ctx, workflow!(ctx, [ask]), %{run_mode: :memory})
    assert {:error, error} = MishkaAutomation.publish_workflow(waits, opts(ctx))

    assert unmarked(Exception.message(error)) =~
             "Step ask: This step waits for a person or a card"

    {:ok, fine} = settings(ctx, workflow!(ctx), %{run_mode: :memory})
    {:ok, _off} = Settings.put(Memory.sites_key(), [])
    assert {:error, off} = MishkaAutomation.publish_workflow(fine, opts(ctx))
    assert unmarked(Exception.message(off)) =~ "Memory runs are off for this site"
  end

  test "a first draft may name the mode; one saved later leaves the workflow's and is kept without it",
       ctx do
    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
    named = &put_in(draft([@said]), ["limits"], %{"run_mode" => &1})
    workflow = ctx |> workflow!() |> then(&settings(ctx, &1, %{run_mode: :memory})) |> elem(1)

    saved = MishkaAutomation.save_draft!(workflow, named.("durable"), opts(ctx))
    assert saved.run_mode == :memory
    refute Map.has_key?(saved.draft["limits"], "run_mode")

    {:ok, durable} = settings(ctx, saved, %{run_mode: :durable})
    assert MishkaAutomation.save_draft!(durable, named.("memory"), opts(ctx)).run_mode == :durable

    made =
      create_workflow!(
        %{name: "Made", project_id: durable.project_id, draft: named.("memory")},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    assert made.run_mode == :memory
    refute Map.has_key?(made.draft["limits"], "run_mode")
  end

  test "the builder offers a publish once the mode is another than the live version's", ctx do
    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
    {:ok, live} = MishkaAutomation.publish_workflow(workflow!(ctx), opts(ctx))
    changed? = fn -> Publishing.read(%{id: live.id, actor: ctx.admin}).changed? end
    refute changed?.()

    {:ok, memory} = settings(ctx, live, %{run_mode: :memory})
    assert changed?.()

    {:ok, _live} = MishkaAutomation.publish_workflow(memory, opts(ctx))
    refute changed?.()
  end
end
