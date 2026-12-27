# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.TakeOffForm do
  @moduledoc """
  "Take off" of a person on an MCP's list, on the MCP's page and on theirs (#188): whether their live
  keys and sign-ins on it are revoked too. It runs `MishkaAutomation.HubMcpPerson :remove` as the person
  on the page, so its policies decide and both happen or neither.

  Without the tick their key stops on its next call and works again once they are back on the list. With
  it the key is gone for good. The tick is there only when they have one.

  Saved, it answers `back`, what puts them on the list again
  (`MishkaAutomationWeb.Hub.Actions.person_back/2`), and `revoked`, how many keys ended.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :hub_take_off
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :off do
          fields [:listed_id, :keys, :revoke]
        end
      end

      fields do
        field :listed_id, :hidden
        field :keys, :hidden

        field :revoke, :toggle do
          default false
          visible fn state -> Map.get(state.defaults, :keys, 0) > 0 end

          ui do
            label fn -> dgettext("mishka_gervaz", "Revoke their keys on it too") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It can't be undone: back on the list, they need a new key."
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
      accept [:listed_id, :keys, :revoke]
      manual MishkaAutomation.Hub.Page.TakeOffForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :listed_id, :uuid, allow_nil?: false, public?: true
    attribute :keys, :integer, default: 0, public?: true
    attribute :revoke, :boolean, allow_nil?: false, default: false, public?: true
    attribute :back, :map
    attribute :revoked, :integer, default: 0
  end
end

defmodule MishkaAutomation.Hub.Page.TakeOffForm.Save do
  @moduledoc "Saves `MishkaAutomation.Hub.Page.TakeOffForm` as the person on the page."

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.HubMcpPerson
  alias MishkaAutomationWeb.Hub.Actions

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    {:ok, form} = Ash.Changeset.apply_attributes(changeset)

    with {:ok, listed} <- Actions.read_listed(actor, form.listed_id),
         {:ok, %HubMcpPerson{} = gone} <- remove(listed, form.revoke, actor) do
      back = Map.take(gone, [:site_id, :mcp_id, :user_id])
      {:ok, %{form | back: back, revoked: length(gone.__metadata__[:revoked_clients] || [])}}
    else
      _not_here_or_refused ->
        {:error,
         Ash.Error.Changes.InvalidAttribute.exception(
           field: :revoke,
           message: gettext("They could not be taken off the list.")
         )}
    end
  end

  defp remove(listed, revoke?, actor) do
    listed
    |> Ash.Changeset.for_destroy(:remove, %{revoke_keys: revoke?},
      actor: actor,
      tenant: listed.site_id
    )
    |> Ash.destroy(return_destroyed?: true)
  end
end
