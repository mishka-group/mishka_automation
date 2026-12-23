# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.APIRaceTest do
  @moduledoc """
  Many processes ask a person about one thing at the same moment (`MishkaAutomation.API.ask_person/1`,
  #45), each on its own connection: the sandbox is off for this module, so the database's lock is
  what decides. Run with `--repeat-until-failure 100`.
  """
  # Its rows are committed.
  use ExUnit.Case, async: false

  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.{API, Repo, Wait}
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
    site = create_site!(host: "ask#{u}.example.com", name: "Ask #{u}")
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "ask#{u}@example.com"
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

  test "#{@n} processes ask one key at once: they get one card; once it is closed the key asks anew",
       ctx do
    first = ask_at_once(ctx, "refund:1")
    assert [%{id: id}] = cards(ctx)
    assert Enum.uniq(first) == [id]

    :ok = API.withdraw(ctx.site.id, "my_shop", "refund:1")
    assert [again] = ctx |> ask_at_once("refund:1") |> Enum.uniq()
    assert again != id
    assert [%{state: :cancelled}, %{state: :open}] = Enum.sort_by(cards(ctx), & &1.state)
  end

  defp ask_at_once(ctx, key) do
    1..@n
    |> Enum.map(fn _n ->
      Task.async(fn ->
        {:ok, card} =
          API.ask_person(%{
            site_id: ctx.site.id,
            extension: "my_shop",
            key: key,
            title: "Refund it?",
            question: "The buyer asks for $40 back.",
            asks: ["user:" <> ctx.admin.id]
          })

        card.id
      end)
    end)
    |> Task.await_many()
  end

  defp cards(ctx), do: Ash.read!(Wait, tenant: ctx.site.id, authorize?: false)
end
