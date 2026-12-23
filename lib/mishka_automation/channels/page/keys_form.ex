# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Page.KeysForm do
  @moduledoc """
  The values a person pastes to connect a chat account (#61): one gervaz form over a resource with no
  table, whose fields are the ones its platform's guide asks for
  (`MishkaAutomation.Channels.Platform.Guide`). The page hands them in `defaults` as `keys`, drawn by
  `MishkaAutomationWeb.FieldTypes.SecretFields`, and the account in `account_id`.

  "Check it" runs `MishkaAutomation.ChannelAccount`'s `:check` as the person: the platform is asked
  who the values belong to, and only then they are sealed. A refused one has the platform's sentence
  under it, and nothing is saved. The row the form answers holds the account's id and nothing that
  was typed.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :chat_keys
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

        field :values, MishkaAutomationWeb.FieldTypes.SecretFields do
          options fn state -> state.defaults[:keys] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "What the platform gave you") end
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
      description "Checks the typed secrets of a chat account with its platform and seals them (the Connect page)."
      accept [:account_id, :values]
      manual MishkaAutomation.Channels.Page.KeysForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id
    attribute :account_id, :uuid, public?: true, allow_nil?: false
    attribute :values, :map, public?: true, sensitive?: true
  end
end

defmodule MishkaAutomation.Channels.Page.KeysForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Channels.Page.KeysForm`: `:check` of its account, as the person, on the site
  of the form (`MishkaAutomation.Helpers.FormSite`).
  """

  use Ash.Resource.ManualCreate

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{ChannelAccount, Scope}
  alias MishkaAutomation.Helpers.FormSite

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    values = Ash.Changeset.get_attribute(changeset, :values) || %{}
    id = Ash.Changeset.get_attribute(changeset, :account_id)

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, account} <- Ash.get(ChannelAccount, id, actor: actor, tenant: site_id),
         {:ok, _checked} <- Scope.update(account, :check, %{values: values}, actor) do
      {:ok, struct(changeset.resource, %{id: Ash.UUIDv7.generate(), account_id: id})}
    else
      {:error, %Ash.Error.Invalid{errors: errors}} ->
        {:error, Ash.Error.Invalid.exception(errors: Enum.map(errors, &under/1))}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  # An error of one value stays under it; any other is said over them.
  defp under(%{field: field, path: [:values], message: message}),
    do: InvalidAttribute.exception(field: field, path: [:values], message: message)

  defp under(error),
    do: InvalidAttribute.exception(field: :values, message: Exception.message(error))
end
