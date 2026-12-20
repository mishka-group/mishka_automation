# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideNotes do
  @moduledoc """
  A small extension written the way a developer outside Automation writes one (#244): its own
  articles, and the Knowledge plugins that make them searchable (`OutsideNotes.Knowledge`). It
  calls only Automation's published modules, the ExDoc groups of `mix.exs` other than
  "Internal", and its tests use only the test kit; `MishkaAutomation.Knowledge.SdkBoundaryTest`
  reads its files and fails on any other module of Automation. `docs/knowledge-plugins.md` shows
  its code.

  An article is published or a draft, and open to everyone or private to its author.
  """

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource OutsideNotes.Article
  end

  @doc "The words of `text`, in lower case: letters and digits of any script."
  @spec words(String.t()) :: [String.t()]
  def words(text) do
    text
    |> String.downcase()
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
  end
end

defmodule OutsideNotes.Article do
  @moduledoc """
  One article of `OutsideNotes`, of one site. `:published` reads what a reader may open: a
  published article, and a private one only for its author.
  """

  use Ash.Resource,
    domain: OutsideNotes,
    otp_app: :mishka_automation,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  actions do
    defaults [:read]

    read :published do
      filter expr(published == true)
    end

    create :write do
      accept [:site_id, :author_id, :title, :slug, :body, :published, :private]
    end
  end

  policies do
    policy action([:read, :write]) do
      authorize_if always()
    end

    policy action(:published) do
      authorize_if expr(private == false)
      authorize_if expr(author_id == ^actor(:id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    attribute :author_id, :uuid, public?: true
    attribute :title, :string, allow_nil?: false, public?: true
    attribute :slug, :string, allow_nil?: false, public?: true
    attribute :body, :string, public?: true
    attribute :published, :boolean, default: true, public?: true
    attribute :private, :boolean, default: false, public?: true
    update_timestamp :updated_at, public?: true
  end
end
