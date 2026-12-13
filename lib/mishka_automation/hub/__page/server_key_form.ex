# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.ServerKeyForm do
  @moduledoc """
  One outside server's "Rotate the key" (#66): the server's new shared key, saved through
  `MishkaAutomation.HubServer`'s `:rotate_key` as the person on the page, so its policies decide
  (the hub's manage area). The old key stops when it is saved; the new one is sealed and never
  shown again.

  The page opens it with the server's `server_id` in its `defaults`; the answer is the server
  after the change, its `server`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :hub_server_key
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :key do
          fields [:key]
        end
      end

      fields do
        field :key, :password do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "The new key") end
            placeholder fn -> dgettext("mishka_gervaz", "paste it here") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Sealed when saved. The old key stops at once; nobody can read the new one again."
              )
            end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:server_id, :key]
      manual MishkaAutomation.Hub.Page.ServerKeyForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :server_id, :uuid, allow_nil?: false, public?: true

    attribute :key, :string,
      allow_nil?: false,
      public?: true,
      sensitive?: true,
      constraints: [min_length: 1, max_length: 4000]

    attribute :server, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.HubServer]
  end
end

defmodule MishkaAutomation.Hub.Page.ServerKeyForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Hub.Page.ServerKeyForm`: reads the server as the person on the page (in
  its site, or on All sites for a master) and runs `:rotate_key` on it with them as the actor.
  """

  use Ash.Resource.ManualCreate

  alias MishkaAutomation.HubServer

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Ash.Changeset.get_attribute(changeset, :server_id)
    key = Ash.Changeset.get_attribute(changeset, :key)

    with {:ok, server} <- server(id, actor),
         {:ok, changed} <-
           server
           |> Ash.Changeset.for_update(:rotate_key, %{key: key},
             actor: actor,
             tenant: server.site_id
           )
           |> Ash.update() do
      {:ok,
       struct(changeset.resource, %{id: Ash.UUID.generate(), server_id: id, server: changed})}
    end
  end

  defp server(id, %{site_id: nil} = actor),
    do: Ash.get(HubServer, id, action: :master_get, actor: actor)

  defp server(id, actor), do: Ash.get(HubServer, id, actor: actor, tenant: actor.site_id)
end
