# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ArrivalsNodesTest do
  @moduledoc """
  The day's limits across connections (`MishkaAutomation.Arrivals`), as several nodes count: each count
  runs in a process with a real connection of its own, outside the suite's sandbox, so the lock and the
  commits are PostgreSQL's. However many come at once, none passes a limit and one card opens.
  """
  # Its rows are committed, so it runs alone and deletes its site at the end.
  use ExUnit.Case, async: false

  import MishkaCmsCore.Test.Factory, only: [create_site!: 0]

  alias Ecto.Adapters.SQL.Sandbox
  alias MishkaAutomation.{Arrivals, Project, Repo, Run, Workflow}

  setup do
    site = Sandbox.unboxed_run(Repo, &create_site!/0)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        Repo.query!("DELETE FROM sites WHERE id = $1", [Ecto.UUID.dump!(site.id)])
      end)
    end)

    workflow =
      Sandbox.unboxed_run(Repo, fn ->
        project = Ash.Seed.seed!(Project, %{site_id: site.id, name: "Door", slug: "door"})
        Ash.Seed.seed!(Workflow, %{site_id: site.id, project_id: project.id, name: "Door"})
      end)

    %{at: %{site_id: site.id, workflow_id: workflow.id, run_id: nil, step_id: "look"}}
  end

  defp run!(at, n) do
    Ash.Seed.seed!(Run, %{
      site_id: at.site_id,
      workflow_id: at.workflow_id,
      number: n,
      started_by_kind: :signal,
      state: :succeeded
    })
  end

  defp count(at, {writer, n}, limits) do
    at = %{at | run_id: Sandbox.unboxed_run(Repo, fn -> run!(at, n).id end)}

    receive do
      :go ->
        Sandbox.unboxed_run(Repo, fn ->
          thing = %{door: "chat", place: "shop", writer: writer, thing: "#{n}"}
          {:ok, {row, _waiting}} = Arrivals.count(at, thing, limits)
          {row.state, row.held_for, row.opens_card}
        end)
    end
  end

  defp at_once(at, things, limits) do
    tasks = Enum.map(things, &Task.async(fn -> count(at, &1, limits) end))
    Enum.each(tasks, &send(&1.pid, :go))
    tasks |> Task.await_many(60_000) |> Enum.frequencies()
  end

  test "one writer's at once: as many as the limit are checked, and one card opens", %{at: at} do
    assert at_once(at, for(n <- 1..20, do: {"ann", n}), %{writer: 3, place: 100}) == %{
             {:checked, nil, false} => 3,
             {:held, :writer, true} => 1,
             {:held, :writer, false} => 16
           }
  end

  test "many writers at once: the place's limit holds, with its one card", %{at: at} do
    assert at_once(at, for(n <- 1..20, do: {"writer #{n}", n}), %{writer: 3, place: 4}) == %{
             {:checked, nil, false} => 4,
             {:held, :place, true} => 1,
             {:held, :place, false} => 15
           }
  end
end
