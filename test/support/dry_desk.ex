# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.DryDesk do
  @moduledoc """
  A small desk of articles for the tests of a dry check (`MishkaAutomation.Tools.DryCheck`): a rule
  that speaks at once, one that waits for the save, a hook with an effect, a slug no two share, and an
  editor. Its rows live in the test's own process.
  """

  defmodule Desk do
    @moduledoc "The domain of the test's articles."
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      allow_unregistered? true
    end
  end

  defmodule Told do
    @moduledoc "A hook that sends a message as the action runs: an effect a dry check never has."
    use Ash.Resource.Change

    @impl true
    def change(changeset, _opts, %{actor: %{test: test}}) do
      send(test, :built)

      Ash.Changeset.before_action(changeset, fn changeset ->
        send(test, :ran)
        changeset
      end)
    end
  end

  defmodule Article do
    @moduledoc "An article with a rule of its own, one that waits for the save, a unique slug and an editor."
    use Ash.Resource,
      domain: MishkaAutomation.Test.DryDesk.Desk,
      data_layer: Ash.DataLayer.Ets,
      authorizers: [Ash.Policy.Authorizer]

    ets do
      private? true
    end

    actions do
      defaults [:read]

      create :write do
        accept [:title]
        validate string_length(:title, max: 20), message: "the title is too long"
        change Told
      end

      create :publish do
        accept [:title, :slug]
        validate present(:title), before_action?: true
      end

      update :rename do
        accept [:title]
        validate string_length(:title, max: 20), message: "the title is too long"
      end

      action :count, :integer do
        argument :of, :string, allow_nil?: false
        run fn _input, _context -> {:ok, 1} end
      end
    end

    policies do
      policy action_type(:read) do
        authorize_if always()
      end

      policy action_type([:create, :action]) do
        authorize_if actor_attribute_equals(:editor, true)
      end

      policy action_type(:update) do
        authorize_if expr(owner == ^actor(:name))
      end
    end

    attributes do
      uuid_primary_key :id
      attribute :title, :string, public?: true
      attribute :slug, :string, public?: true
      attribute :owner, :string, public?: true
    end

    identities do
      identity :one_slug, [:slug], pre_check_with: Desk
    end
  end
end
