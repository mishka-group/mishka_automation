# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CallKeyRaceTest do
  @moduledoc """
  Many callers send one keyed hub call at the same moment (#273), each on its own connection: the
  sandbox is off for this module, so the claim's unique index is what decides. Run with
  `--repeat-until-failure 100`.
  """
  # The test's tools are plugins on global events, and its rows are committed.
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.HubLua, only: [caller: 3]
  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.Hub.Call
  alias MishkaAutomation.{HubClaim, Project, Repo}
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaCmsCore.Agent.Operation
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
    :ok = MishkaAutomation.Test.Case.plug_in(Operation.event(), HubOperations)
    # Committed rows outlive the run, so names must not repeat across runs.
    u = "#{System.os_time(:microsecond)}#{System.unique_integer([:positive])}"
    site = create_site!(host: "claim#{u}.example.com", name: "Claim #{u}")
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "claim#{u}@example.com"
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

  test "#{@n} callers claim one key at once: one runs, and no other one makes a second record",
       ctx do
    caller = caller(ctx.admin, ctx.site.id, read_only: false)
    args = %{"input" => %{"name" => "Launch"}}

    answers =
      1..@n
      |> Enum.map(fn _n ->
        Task.async(fn ->
          Call.run(caller, "hub_test:project:create", args, asked: true, key: "one")
        end)
      end)
      |> Task.await_many()

    assert [%{id: id}] = Ash.read!(Project, tenant: ctx.site.id, authorize?: false)
    assert [%{state: :done}] = Ash.read!(HubClaim, tenant: ctx.site.id, authorize?: false)

    # The rest came while it ran, or after it ended.
    {made, refused} = Enum.split_with(answers, &match?({:ok, _made}, &1))
    assert made != []
    assert Enum.all?(made, &match?({:ok, %{"id" => ^id}}, &1))
    assert Enum.all?(refused, &match?({:refused, {:uncertain, _sentence}}, &1))
  end
end
