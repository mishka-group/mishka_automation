# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RotateRaceTest do
  @moduledoc """
  Two people rotate one access key at the same moment, each on their own connection: the sandbox is
  off for this module, so the row's own lock is what decides. One key signs in after, whoever was
  last, and it is the one the client's row names. Run with `--repeat-until-failure 100`.
  """
  # Its rows are committed.
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.Hub, only: [hub_key!: 1, hub_key_client: 1]
  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.{HubClient, Repo}
  alias MishkaCmsCore.Install.Extensions

  @n 6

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
    site = create_site!(host: "rotate#{u}.example.com", name: "Rotate #{u}")
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "rotate#{u}@example.com"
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

  test "#{@n} rotates of one key at once leave one that signs in", ctx do
    key = hub_key!(group: "all", actor: ctx.admin, tenant: ctx.site.id)

    tokens =
      1..@n
      |> Enum.map(fn _n ->
        Task.async(fn ->
          key
          |> Ash.Changeset.for_update(:rotate, %{overlap_minutes: 0},
            actor: ctx.admin,
            tenant: ctx.site.id
          )
          |> Ash.update!()
          |> then(& &1.__metadata__.token)
        end)
      end)
      |> Task.await_many(30_000)

    assert [token] = Enum.filter([key.__metadata__.token | tokens], &hub_key_client/1)

    kept = Ash.get!(HubClient, key.id, tenant: ctx.site.id, authorize?: false)
    assert String.starts_with?(token, kept.prefix)
  end
end
