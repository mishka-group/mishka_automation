# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AskedCardRaceTest do
  @moduledoc """
  People answer the cards of an outside server's tools at the moment the server is removed
  (`MishkaAutomation.Hub.AskedCard.server_removed/1`), each on its own connection: the sandbox is
  off for this module, so the database's locks are what decide. A card has one end, the answer or
  the removal, and whoever comes second is told. Run with `--repeat-until-failure 100`.
  """
  # Its rows are committed.
  use ExUnit.Case, async: false

  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.Hub.{Call, Caller}
  alias MishkaAutomation.{HubCall, HubServer, Repo, Scope, Wait}
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaCmsCore.Install.Extensions

  @n 8
  @write "outside:docs:write"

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
    # Committed rows outlive the run, so names must not repeat across runs.
    u = "#{System.os_time(:microsecond)}#{System.unique_integer([:positive])}"
    site = create_site!(host: "race#{u}.example.com", name: "Race #{u}")
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "race#{u}@example.com"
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

    test = self()

    outside =
      OutsideServer.start!(
        tools: [OutsideServer.tool("write")],
        answer: fn name, _args, _headers ->
          send(test, {:called, name})
          {:ok, "written"}
        end
      )

    server =
      HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Docs", url: outside.url, auth: "none", prefix: "docs", group: "dev"},
        actor: admin,
        tenant: site.id
      )
      |> Ash.create!()

    :ok = MishkaAutomation.Test.Engine.drain()

    {:ok, caller} =
      Caller.builder(%{user: admin, site_id: site.id, group: "dev", read_only: false})

    %{site: site, admin: admin, server: server, caller: caller}
  end

  test "#{@n} cards are answered as their server is removed: each ends once, by the one that came first",
       ctx do
    asked =
      for n <- 1..@n do
        {:asked, %{call: call, card: card}} = Call.run(ctx.caller, @write, %{"text" => "#{n}"})
        {call, Ash.get!(Wait, card, tenant: ctx.site.id, authorize?: false)}
      end

    {before, later} = Enum.split(asked, div(@n, 2))
    answers = Enum.map(before, &answering(&1, ctx))
    removal = Task.async(fn -> remove(ctx) end)
    answers = answers ++ Enum.map(later, &answering(&1, ctx))

    assert {:ok, %{removed_at: %DateTime{}}} = Task.await(removal)

    for {call, card_id, answered} <- Task.await_many(answers) do
      card = Ash.get!(Wait, card_id, tenant: ctx.site.id, authorize?: false)
      row = Ash.get!(HubCall, call, tenant: ctx.site.id, authorize?: false)

      case answered do
        {:ok, _answered} ->
          assert {card.state, card.decision["gone"]} == {:answered, nil}
          assert row.outcome == :asked

        {:error, _too_late} ->
          assert {card.state, card.decision["gone"]} == {:cancelled, %{"server" => "Docs"}}
          assert {row.outcome, row.reason} == {:refused, "server_removed"}
          assert card.answer == nil
      end

      # Whatever came first, the call never runs: its server is gone.
      assert {:refused, _why} = Call.status(ctx.caller, call)
    end

    refute_received {:called, _name}
  end

  defp answering({call, card}, ctx) do
    Task.async(fn ->
      {call, card.id,
       Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)}
    end)
  end

  defp remove(ctx) do
    ctx.server
    |> Ash.Changeset.for_update(:remove, %{why: "Not used"},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.update()
  end
end
