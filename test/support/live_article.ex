# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.LiveArticles do
  @moduledoc "The domain of `MishkaAutomation.Test.LiveArticle`."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.LiveArticle
  end
end

defmodule MishkaAutomation.Test.LiveArticle do
  @moduledoc """
  An article that visitors see by its `status` and `shown`, with an action for each way one is taken off
  the site or stays on it: by what the call gives (`:edit`), by a value the action sets (`:retire`,
  `:shout`), by one that is known only when it runs (`:turn`, `:flip`) and by its removal. Only read from
  the compiled resource (`MishkaAutomation.Hub.Rules.StaysLive`): nothing of it is stored.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.LiveArticles,
    data_layer: Ash.DataLayer.Ets

  actions do
    update :edit do
      accept [:title, :status, :shown]
    end

    update :retire do
      change set_attribute(:status, :archived)
    end

    update :shout do
      require_atomic? false
      change set_attribute(:status, :published)
      change set_attribute(:title, &DateTime.utc_now/0)
    end

    update :turn do
      require_atomic? false
      change set_attribute(:status, &__MODULE__.other/0)
    end

    update :flip do
      change atomic_update(:shown, expr(not shown))
    end

    destroy :remove
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :title, :string, public?: true
    attribute :status, :atom, public?: true
    attribute :shown, :boolean, public?: true
  end

  @doc "The status `:turn` gives, known only when it runs."
  @spec other() :: atom()
  def other, do: :archived
end
