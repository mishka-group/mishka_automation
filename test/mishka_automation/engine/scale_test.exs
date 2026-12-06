# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ScaleTest do
  @moduledoc """
  The 1000-item benchmark through the real engine: a for-each of `get` then `save` (a step type
  with no network), every step a Durable piece, branch jobs run by Oban's own queues with the
  sandbox off. Excluded by default; run it alone:

      AUTOMATION_SCALE=1 AUTOMATION_POOL=40 mix test test/mishka_automation/engine/scale_test.exs --include scale

  `AUTOMATION_SCALE_LANE=item` keeps one branch per item instead of the chunk lane. It prints
  the wall time, the queries per item and the Durable rows left, before and after the
  run's `:forget_pieces` job, and asserts a query budget per item.
  """
  use ExUnit.Case, async: false

  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.{Repo, Run}
  alias MishkaAutomation.Test.Work

  @moduletag :scale
  @moduletag timeout: :infinity
  @items String.to_integer(System.get_env("AUTOMATION_SCALE_ITEMS", "1000"))
  # `auto` takes the chunk lane for this body; `item` keeps one branch per item
  @lane System.get_env("AUTOMATION_SCALE_LANE", "auto")

  setup_all do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)

    on_exit(fn ->
      Repo.query!("DELETE FROM oban_jobs WHERE queue LIKE 'automation%'")
      # the permission the factory made is global; the sandboxed tests make their own
      Repo.query!("DELETE FROM user_permissions")
      Repo.query!("DELETE FROM permissions")
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)
  end

  setup do
    :ok =
      MishkaCmsCore.Test.Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    u = "#{System.os_time(:microsecond)}#{System.unique_integer([:positive])}"
    site = create_site!(host: "scale#{u}.example.com", name: "Scale #{u}")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "scale#{u}@example.com"
      )

    on_exit(fn ->
      id = Ecto.UUID.dump!(site.id)

      Repo.query!(
        "DELETE FROM user_permissions WHERE user_id IN (SELECT id FROM users WHERE site_id = $1)",
        [id]
      )

      Repo.query!("DELETE FROM users WHERE site_id = $1", [id])
      Repo.query!("DELETE FROM sites WHERE id = $1", [id])
    end)

    %{site: site, admin: admin}
  end

  defp records do
    %{rows: [[count]]} =
      Repo.query!("SELECT count(*) FROM mishka_automation_durable_records", [], log: false)

    count
  end

  defp step(id),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => id,
      "group" => "each",
      "retry" => %{"max_attempts" => 1}
    }

  test "#{@items} items, get then save, every step a Durable piece", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    project = MishkaAutomation.create_project!(%{name: "Scale"}, opts)

    draft = %{
      "meta" => %{"name" => "Scale"},
      "trigger" => %{"type" => "manual"},
      "limits" => %{"max_steps" => 100_000, "max_items" => 10_000},
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.items", "lane" => @lane}
        }
      ],
      "steps" => [step("get"), step("save")]
    }

    workflow =
      %{project_id: project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts)
      |> MishkaAutomation.publish_workflow!(opts)

    test = self()
    queries = :counters.new(1, [:write_concurrency])

    :telemetry.attach(
      "scale-queries",
      [:mishka_automation, :repo, :query],
      fn _, _, _, _ -> :counters.add(queries, 1, 1) end,
      nil
    )

    :telemetry.attach(
      "scale-done",
      [:mishka_cms, :automation_advance, :stop],
      fn _, _, %{run_id: id, state: state}, _ -> send(test, {:advanced, id, state}) end,
      nil
    )

    on_exit(fn ->
      :telemetry.detach("scale-queries")
      :telemetry.detach("scale-done")
    end)

    :ok = MishkaAutomation.Engine.ensure_started()
    rows_before = records()
    started = System.monotonic_time(:millisecond)

    run =
      MishkaAutomation.start_run!(
        %{workflow_id: workflow.id, input: %{"items" => Enum.to_list(1..@items)}},
        opts
      )

    run_id = run.id
    # the run's last job ends it; the benchmark waits for that message, however long it takes
    receive do
      {:advanced, ^run_id, :succeeded} -> :ok
    end

    wall = System.monotonic_time(:millisecond) - started
    used = :counters.get(queries, 1)
    rows_left = records() - rows_before

    IO.puts("scale run done: wall=#{wall}ms queries=#{used} durable_rows_left=#{rows_left}")

    Run
    |> Ash.get!(run_id, tenant: ctx.site.id, authorize?: false)
    |> Ash.Changeset.for_update(:forget_pieces, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.update!()

    rows_after = records() - rows_before

    IO.puts(
      "scale #{@items} items get+save durable, lane #{@lane}: wall=#{wall}ms queries=#{used} (#{Float.round(used / @items, 1)}/item) " <>
        "durable_rows_left=#{rows_left} after_forget=#{rows_after} calls=#{Work.effects() |> Map.values() |> Enum.sum()}"
    )

    assert Enum.all?(Work.effects(), fn {_key, calls} -> calls == 1 end)
    assert rows_after == 0
    assert used / @items < 400
  end
end
