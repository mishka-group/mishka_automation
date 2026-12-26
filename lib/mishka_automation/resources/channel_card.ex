# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelCard do
  @moduledoc """
  A decision card that was put in a room of a chat (#22, #48): which card (`MishkaAutomation.Wait`),
  which room, and the hash of the code its buttons carry. The message itself is the delivery with
  the key `delivery_key/1` (`MishkaAutomation.ChannelDelivery`).

  A press names the code. It counts only for the message the code was sent in
  (`MishkaAutomation.Channels.CardPress`). One card is in one room once, and its row goes with the card.

  `person` is whom it was sent to in their own chat, and only they answer it there; nobody for a card in a
  room that shows them all. `version` is the card as it was shown (`MishkaAutomationWeb.Decisions.Press.version/1`):
  one that changed since is shown again before it is answered.

  Only the engine writes and reads it.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant

  @engine [:engine_read, :put, :shown]

  postgres do
    table "mishka_automation_channel_cards"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :wait, on_delete: :delete
      reference :room, on_delete: :delete
      reference :person, on_delete: :delete
    end

    custom_indexes do
      index [:room_id], all_tenants?: true
      index [:wait_id], all_tenants?: true
      index [:person_id], where: "person_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :engine_read do
      description "The cards that were put in a room."
      primary? true
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :put do
      description "The engine: this card is put in this room."
      accept [:wait_id, :room_id, :code_hash, :person_id, :version]
      change SiteFromTenant
    end

    update :shown do
      description "The engine: the card is shown there as it is now, with new buttons."
      accept [:version, :code_hash]
    end
  end

  policies do
    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy always() do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :code_hash, :string do
      allow_nil? false
      sensitive? true
      constraints max_length: 64
      description "The hash of the code its buttons carry."
    end

    attribute :version, :integer do
      allow_nil? false
      default 0

      description "The card as it is shown there, as one number; 0 is no card's, so it is shown anew first."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :wait, MishkaAutomation.Wait, allow_nil?: false, public?: true
    belongs_to :room, MishkaAutomation.ChannelRoom, allow_nil?: false, public?: true

    belongs_to :person, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "Whom it was sent to in their own chat; nobody in a room that shows every card."
    end
  end

  identities do
    identity :one_code, [:code_hash]
    identity :once_in_a_room, [:wait_id, :room_id]
  end

  @doc "The key of the message the card `card` was put in the room with."
  @spec delivery_key(t()) :: String.t()
  def delivery_key(%__MODULE__{id: id}), do: "card:" <> id
end
