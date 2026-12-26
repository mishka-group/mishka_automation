# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.MailRaceTest do
  @moduledoc """
  A bot whose items are taken by several at the same moment (#58), each on its own connection: the
  sandbox is off for this module, so the bot's lock is what decides. An item is one wake, whoever takes
  it, and a day has no more wakes than the bot has. Run with `--repeat-until-failure 100`.
  """
  # Its rows are committed.
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.BotDesk, only: [now: 1]
  import MishkaCmsCore.Test.Factory

  require Ash.Query

  alias MishkaAutomation.{BotItem, Provision, Repo, Run, Scope}
  alias MishkaAutomation.Bots.{Body, Mail, Wakes}
  alias MishkaCmsCore.Install.Extensions

  @n 8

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
    site = create_site!(host: "mail#{u}.example.com", name: "Mail #{u}")
    owner = create_user_with_permissions!(["*"], site_id: site.id, email: "mail#{u}@example.com")
    Provision.install(site.id, owner)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    on_exit(fn ->
      id = Ecto.UUID.dump!(site.id)

      Repo.query!(
        "DELETE FROM user_permissions WHERE user_id IN (SELECT id FROM users WHERE site_id = $1)",
        [id]
      )

      # A bot keeps its account as long as it is there.
      Repo.query!("DELETE FROM mishka_automation_bots WHERE site_id = $1", [id])
      Repo.query!("DELETE FROM users WHERE site_id = $1", [id])
      Repo.query!("DELETE FROM sites WHERE id = $1", [id])
    end)

    %{site: site, owner: owner}
  end

  defp bot!(ctx, params \\ %{}),
    do:
      %{name: "Desk bot", job: "Answers how refunds work.", tools: []}
      |> Map.merge(params)
      |> MishkaAutomation.make_bot!(actor: ctx.owner, tenant: ctx.site.id)

  defp say!(ctx, bot),
    do:
      MishkaAutomation.say_to_bot!(
        %{bot_id: bot.id, text: "How long does a refund take?", kind: :question},
        actor: ctx.owner,
        tenant: ctx.site.id
      )

  defp runs(bot) do
    workflow = Body.of(bot)

    Run
    |> Ash.Query.for_read(:read_any)
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.read!(authorize?: false)
  end

  defp at_once(fun),
    do: 1..@n |> Enum.map(fn n -> Task.async(fn -> fun.(n) end) end) |> Task.await_many(30_000)

  test "#{@n} takers of one item at the same moment: one wakes the bot", ctx do
    bot = bot!(ctx)
    item = say!(ctx, bot)

    taken = at_once(fn _n -> Wakes.begin(item) end)
    assert Enum.all?(taken, &match?({:ok, %{state: :taken}}, &1))
    assert [%{id: run_id}] = runs(bot)
    assert Enum.uniq(for {:ok, %{run_id: id}} <- taken, do: id) == [run_id]
  end

  test "a person who gives an item away while the bot takes it: one of them has it", ctx do
    bot = bot!(ctx)
    item = say!(ctx, bot)

    [_begun, closed] =
      Task.await_many(
        [
          Task.async(fn -> Wakes.begin(item) end),
          Task.async(fn -> Scope.update(item, :close, %{}, ctx.owner) end)
        ],
        30_000
      )

    assert {:ok, %{state: :closed}} = closed
    assert %{state: :closed} = now(item)
    assert Enum.all?(runs(bot), &(&1.state == :cancelled))
  end

  test "#{@n} times the same reason at the same moment is one item", ctx do
    bot = bot!(ctx)
    said = %{bot_id: bot.id, text: "Order 12 is late.", kind: :work, wake_key: "order:12"}

    heard = at_once(fn _n -> Mail.hear(ctx.site.id, said) end)
    assert [id] = Enum.uniq(for {:ok, item} <- heard, do: item.id)
    assert %{times: @n} = Ash.get!(BotItem, id, tenant: ctx.site.id, authorize?: false)
  end

  test "more items than the day has wakes never begin more than it has", ctx do
    bot = bot!(ctx, %{wakes_a_day: 3, at_once: 10})
    items = for _ <- 1..@n, do: say!(ctx, bot)

    at_once(fn n -> items |> Enum.at(n - 1) |> Wakes.begin() end)
    assert length(runs(bot)) == 3
    assert Enum.count(items, &(now(&1).state == :taken)) == 3
  end
end
