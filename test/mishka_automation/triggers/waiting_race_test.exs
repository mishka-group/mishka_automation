# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Triggers.WaitingRaceTest do
  @moduledoc """
  Two servers hold a workflow's starts a minute and the starts that may wait together (#343). The
  sandbox is off, so each fire and each release has a transaction on a connection of its own, as
  two servers have, and the site's start lock is the real one.
  """
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.Factory
  import MishkaCmsCore.Test.Factory

  require Ash.Query

  alias MishkaAutomation.{Repo, Run, StartCount}
  alias MishkaAutomation.Resources.Actions.ReleaseHeld
  alias MishkaAutomation.Triggers.{TurnedAway, Waiting}
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCore.Settings

  @engine %{private: %{ash_oban?: true}}

  setup_all do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)

    on_exit(fn ->
      Repo.query!("DELETE FROM oban_jobs WHERE queue LIKE 'automation%'")
      Repo.query!("DELETE FROM user_permissions")
      Repo.query!("DELETE FROM permissions")
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)

    :ok
  end

  setup do
    u = "#{System.os_time(:microsecond)}#{System.unique_integer([:positive])}"
    site = create_site!(host: "flood#{u}.example.com", name: "Flood #{u}")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "flood#{u}@example.com"
      )

    on_exit(fn ->
      id = Ecto.UUID.dump!(site.id)
      :ets.delete_all_objects(TurnedAway)

      Repo.query!(
        "DELETE FROM user_permissions WHERE user_id IN (SELECT id FROM users WHERE site_id = $1)",
        [id]
      )

      Repo.query!("DELETE FROM users WHERE site_id = $1", [id])
      Repo.query!("DELETE FROM sites WHERE id = $1", [id])
    end)

    Settings.put("automation.triggers.per_minute", 10, site_id: site.id)
    Settings.put("automation.triggers.starts_wait_most", 100, site_id: site.id)

    ctx = live_workflow(%{"type" => "manual"}, site: site, admin: admin)
    Ash.Seed.update!(ctx.workflow, %{max_parallel_runs: 100})
    opts = [actor: admin, tenant: site.id]

    row =
      MishkaAutomation.add_trigger!(
        %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
        opts
      )

    Map.merge(ctx, %{row: row, opts: opts})
  end

  # `fun` on each of the servers at the same moment.
  defp together(servers, fun),
    do: servers |> Enum.map(&Task.async(fn -> fun.(&1) end)) |> Task.await_many(:infinity)

  defp states(ctx),
    do: Run |> Ash.read!(ctx.opts) |> Enum.frequencies_by(& &1.state)

  test "no more begin a minute and no more wait than one server would allow", ctx do
    outcomes =
      1..8
      |> together(fn _server ->
        for _event <- 1..15 do
          {:ok, signal} =
            MishkaAutomation.fire_trigger(ctx.row, %{}, tenant: ctx.site.id, context: @engine)

          signal.outcome
        end
      end)
      |> List.flatten()
      |> Enum.frequencies()

    assert outcomes == %{started: 10, queued: 100, turned_away: 10}
    assert states(ctx) == %{queued: 10, held: 100}

    # Two servers write their counts at once: they add up, and one of them tells.
    together(1..2, fn _server ->
      TurnedAway.count(ctx.row, :turned_away)
      TurnedAway.flush()
      Waiting.turning_away(ctx.workflow.id, ctx.site.id)
    end)

    assert Ash.sum!(StartCount, :turned_away, authorize?: false, tenant: ctx.site.id) == 12

    assert [_one] =
             Notification
             |> Ash.Query.filter(type == "automation:starts:turned_away")
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    Repo.query!(
      "UPDATE mishka_automation_runs SET started_at = started_at - interval '61 seconds' WHERE site_id = $1",
      [Ecto.UUID.dump!(ctx.site.id)]
    )

    assert [:ok, :ok, :ok] =
             together(1..3, fn _server -> ReleaseHeld.release(ctx.site.id, net?: true) end)

    assert states(ctx) == %{queued: 20, held: 90}

    # The ten that began are the ten that came first.
    waited = Run |> Ash.read!(ctx.opts) |> Enum.sort_by(& &1.id) |> Enum.drop(10)
    {began, waits} = Enum.split(waited, 10)
    assert Enum.all?(began, &(&1.state == :queued))
    assert Enum.all?(waits, &(&1.state == :held))
  end
end
