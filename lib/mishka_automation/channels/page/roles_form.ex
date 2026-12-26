# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Page.RolesForm do
  @moduledoc """
  "Pick the roles" on the page of a chat platform (#50, #60): the roles of the server a rule "A role there" goes by
  (`MishkaAutomation.Channels.Rules`), picked from a search over the ones the platform tells now
  (`c:MishkaAutomation.Channels.Platform.roles/1`).

  One gervaz form over a resource with no table. The page hands it `defaults`: `account_id`, `roles` (the ids picked
  so far) and `offered` (`%{id: id, name: name}` of every role there, and of a picked one that is gone, so it can be
  taken off). A save asks the platform for the names once more, so nothing is kept that it does not know, and is
  `MishkaAutomation.ChannelAccount`'s `:rule` as the person. The row it answers holds the roles from before
  (`before`), for its Undo.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :chat_roles
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :account_id, :hidden

        field :roles, :relation do
          mode :search_multi
          page_size 15
          options &MishkaAutomation.Channels.Page.RolesForm.options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Roles that let somebody in") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the roles there") end
            empty_text fn -> dgettext("mishka_gervaz", "This server has no role yet") end
            no_match_text fn -> dgettext("mishka_gervaz", "No role matches.") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One of them is enough. With none picked nobody is let in."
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
      description "Picks the roles of a chat's server its rules go by (the page of a chat platform)."
      accept [:account_id, :roles]
      manual MishkaAutomation.Channels.Page.RolesForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id
    attribute :account_id, :uuid, public?: true, allow_nil?: false

    attribute :roles, {:array, :string} do
      public? true
      default []
      constraints max_length: 50, items: [max_length: 64]
    end

    attribute :before, {:array, :map}, description: "The roles that were picked until now."
  end

  @doc "The roles the page handed in `defaults` (`offered`), by name."
  @spec options(map()) :: [{String.t(), String.t()}]
  def options(state),
    do: for(role <- (Map.get(state, :defaults) || %{})[:offered] || [], do: {role.name, role.id})
end

defmodule MishkaAutomation.Channels.Page.RolesForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Channels.Page.RolesForm`: `:rule` of its account, as the person, on the site of the form
  (`MishkaAutomation.Helpers.FormSite`).
  """

  use Ash.Resource.ManualCreate

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{ChannelAccount, Scope}
  alias MishkaAutomation.Channels.{Accounts, Rules}
  alias MishkaAutomation.Helpers.FormSite

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    id = Ash.Changeset.get_attribute(changeset, :account_id)
    picked = List.wrap(Ash.Changeset.get_attribute(changeset, :roles))

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, account} <- Ash.get(ChannelAccount, id, actor: actor, tenant: site_id),
         before = Rules.kept(Rules.of(account))["roles"],
         {:ok, roles} <- named(picked, before, account),
         {:ok, _ruled} <- Scope.update(account, :rule, %{roles: roles}, actor) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUIDv7.generate(),
         account_id: id,
         roles: picked,
         before: before
       })}
    else
      {:error, sentence} when is_binary(sentence) -> {:error, under(sentence)}
      {:error, %Ash.Error.Invalid{errors: [error | _more]}} -> {:error, under(error.message)}
      _refused -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  # Only taking roles off asks nobody, so it goes on while the platform is down.
  defp named(picked, before, account) do
    case picked -- Enum.map(before, & &1["id"]) do
      [] ->
        {:ok, Enum.filter(before, &(&1["id"] in picked))}

      _new ->
        with {:ok, there} <- Accounts.roles(account) do
          there = Enum.map(there, &%{"id" => &1.id, "name" => &1.name})

          {:ok,
           Enum.uniq_by(for(role <- there ++ before, role["id"] in picked, do: role), & &1["id"])}
        end
    end
  end

  defp under(sentence), do: InvalidAttribute.exception(field: :roles, message: sentence)
end
