# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubKeyTest do
  @moduledoc """
  An access key's secret row (ADR 0034): the strategy's shape with a checksum, only a hash kept,
  no actor reaches a row, a master included, and the rows go with their client.
  """
  use MishkaAutomation.Test.Case, async: true

  require Ash.Query

  alias MishkaAutomation.{HubClient, HubKey}
  alias MishkaCmsCore.Install.Extensions

  @shape ~r/\Amhub_[0-9A-Za-z]{60,70}_[0-9A-Za-z]{1,6}\z/

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    maker =
      create_user_with_permissions!(["admin:dashboard:automation:hub:keys"], site_id: site.id)

    client =
      HubClient
      |> Ash.Changeset.for_create(:issue, %{name: "ci", group: "read"},
        actor: maker,
        tenant: site.id
      )
      |> Ash.create!()

    %{site: site, client: client, token: client.__metadata__.token, master: create_admin!()}
  end

  defp create_admin!,
    do:
      MishkaCmsCore.Test.Admin.create_admin(
        "hub-key-#{System.unique_integer([:positive])}@example.com"
      )

  defp rows(client_id),
    do:
      HubKey
      |> Ash.Query.filter(client_id == ^client_id)
      |> Ash.read!(authorize?: false)

  test "a key has the strategy's shape, a checksum, and its row keeps 32 bytes that are not it",
       ctx do
    assert ctx.token =~ @shape
    assert [%HubKey{api_key_hash: hash, retires_at: nil}] = rows(ctx.client.id)
    assert byte_size(hash) == 32
    refute hash == ctx.token
    refute ctx.token =~ Base.encode16(hash, case: :lower)
  end

  test "no actor reads, makes, retires or destroys a key row, a master included", ctx do
    [row] = rows(ctx.client.id)

    for actor <- [ctx.master, nil] do
      assert {:error, %Ash.Error.Forbidden{}} = Ash.read(HubKey, actor: actor)

      assert {:error, %Ash.Error.Forbidden{}} =
               HubKey
               |> Ash.Changeset.for_create(:issue, %{client_id: ctx.client.id}, actor: actor)
               |> Ash.create()

      assert {:error, %Ash.Error.Forbidden{}} =
               row
               |> Ash.Changeset.for_update(:retire, %{retires_at: DateTime.utc_now()},
                 actor: actor
               )
               |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(row, actor: actor)
    end

    assert [%HubKey{}] = rows(ctx.client.id)
  end

  test "deleting the client deletes its keys, in the database", ctx do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)

    repo.query!("DELETE FROM mishka_automation_hub_clients WHERE id = $1", [
      Ecto.UUID.dump!(ctx.client.id)
    ])

    assert rows(ctx.client.id) == []
  end
end
