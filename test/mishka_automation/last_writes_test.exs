# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LastWritesTest do
  @moduledoc """
  What a server that stops still held in memory is in the database once it is gone. The server is
  a real one, with its own VM and a host that stops before Automation
  (`MishkaAutomation.Test.HostNode`).
  """
  use MishkaAutomation.Test.RealQueues, async: false

  import ExUnit.CaptureLog

  alias MishkaAutomation.Dev.Generator

  alias MishkaAutomation.{
    Connection,
    GuardCount,
    LastWrites,
    Memory,
    MemoryStat,
    Receipt,
    Repo,
    Run,
    StartCount,
    Trigger
  }

  alias MishkaAutomation.Test.{HostNode, Receipts}
  alias MishkaCmsCore.Runtime.States.SettingsState

  @moduletag :capture_log
  @event "cms_core:page:any_update"

  defp workflow!(ctx, name, trigger, limits) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [trigger],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => name,
          "group" => "main",
          "type" => "http",
          "name" => name,
          "settings" => %{"url" => "http://93.184.215.14/#{name}", "method" => "GET"}
        }
      ],
      "limits" => limits
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(ctx.opts) |> at_level!(4)
  end

  defp rows(resource, ctx),
    do: Ash.read!(resource, tenant: ctx.site.id, authorize?: false)

  test "a deploy writes what its server held in memory, and lets what is at work end", ctx do
    restart_server!(queues: [])
    :ok = Receipts.setting!(nil, Memory.sites_key(), [ctx.site.id])
    queued = workflow!(ctx, "queued", %{"type" => "manual"}, %{})
    run = start_run!(%{workflow_id: queued.id}, ctx.opts)

    listens =
      workflow!(ctx, "listens", %{"type" => "event", "settings" => %{"event" => @event}}, %{})

    memory =
      workflow!(
        ctx,
        "memory",
        %{"type" => "webhook", "settings" => %{"verify" => "none"}},
        %{"run_mode" => "memory", "memory" => %{"sample_every" => 1}}
      )

    [trigger] = for %{workflow_id: id} = row <- rows(Trigger, ctx), id == listens.id, do: row
    connection = Generator.generate(Generator.connection(ctx.opts))
    receipt = Receipts.public(ctx.site.id)

    HostNode.work_and_stop!(HostNode.start!(), %{
      site_id: ctx.site.id,
      version_id: memory.live_version_id,
      trigger: Map.take(trigger, [:id, :workflow_id, :site_id]),
      event: @event,
      connection: Map.take(connection, [:id, :site_id]),
      receipt: receipt
    })

    assert %{
             turned_away: [3],
             counted: %{"all" => 1},
             deep_stops: 1,
             used?: true,
             receipts: [_receipt],
             memory_counts: [%{started: 1, ok: 1}],
             memory_runs: [:succeeded],
             queued: :succeeded
           } = %{
             turned_away: for(row <- rows(StartCount, ctx), do: row.turned_away),
             counted:
               for(
                 %{door: door, count: count, name: name} when count > 0 <- rows(GuardCount, ctx),
                 door == trigger.id,
                 into: %{},
                 do: {name, count}
               ),
             deep_stops: Ash.reload!(trigger, tenant: ctx.site.id, authorize?: false).deep_stops,
             used?:
               not is_nil(
                 Ash.get!(Connection, connection.id, tenant: ctx.site.id, authorize?: false).last_used_at
               ),
             receipts: for(row <- rows(Receipt, ctx), do: row.receipt_id),
             memory_counts: for(row <- rows(MemoryStat, ctx), do: Map.take(row, [:started, :ok])),
             memory_runs: for(%{mode: :memory} = row <- rows(Run, ctx), do: row.state),
             queued: MishkaAutomation.get_run!(run.id, ctx.opts).state
           }
  end

  test "a CMS that starts Oban before its caches is told so as it boots, and no other" do
    assert told([:caches, :oban]) == ""

    assert told([:oban, :caches]) =~
             "put MishkaCmsCore.Supervision.children(:caches) before Oban"
  end

  # What is said of a CMS that starts its children in `order`.
  defp told(order) do
    name = __MODULE__.Oban

    children = %{
      caches: %{id: SettingsState, start: {Agent, :start_link, [fn -> :settings end]}},
      oban: {Oban, name: name, repo: Repo, queues: [host: 1], plugins: [], testing: :disabled}
    }

    {:ok, host} =
      order |> Enum.map(&children[&1]) |> Supervisor.start_link(strategy: :one_for_one)

    started = %{pid: Oban.whereis(name), conf: Oban.config(name)}
    log = capture_log(fn -> LastWrites.handle([:oban, :supervisor, :init], %{}, started, nil) end)
    :ok = Supervisor.stop(host)
    log
  end
end
