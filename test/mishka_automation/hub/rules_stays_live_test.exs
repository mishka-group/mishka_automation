# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules.StaysLiveTest do
  @moduledoc "Whether a live record stays live, read from the call and the action alone."

  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.Rule
  alias MishkaAutomation.Hub.Rules.StaysLive

  defmodule Domain do
    @moduledoc false
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      allow_unregistered? true
    end
  end

  defmodule Article do
    @moduledoc false
    use Ash.Resource, domain: Domain, data_layer: Ash.DataLayer.Ets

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

    @doc false
    @spec other() :: atom()
    def other, do: :archived
  end

  @on %{"status" => ["published", "scheduled"], "shown" => ["true"]}

  defp stays?(action, given, opts \\ []) do
    rule = struct!(%Rule{tool: "*", cap: :ask}, Keyword.get(opts, :rule, on: @on))
    tool = Map.merge(%{resource: Article, action: action}, Map.new(opts[:tool] || []))
    StaysLive.stays?(rule, tool, given, opts[:unknown] || [])
  end

  test "it does while the call gives its fields a live value, or none" do
    for given <- [
          %{},
          %{"title" => "X"},
          %{"status" => "scheduled"},
          %{"status" => :published},
          %{"shown" => true}
        ],
        do: assert(stays?(:edit, given), inspect(given))
  end

  test "it does not with any other value, an emptied field too" do
    for given <- [
          %{"status" => "archived"},
          %{"status" => nil},
          %{"status" => ""},
          %{"status" => ["draft", :draft]},
          %{"status" => %{"a" => 1}},
          %{"shown" => false},
          %{"status" => "published", "shown" => false}
        ],
        do: refute(stays?(:edit, given), inspect(given))
  end

  test "it can't be told when a field gets a value nobody knows yet" do
    refute stays?(:edit, %{}, unknown: ["status"])
    assert stays?(:edit, %{}, unknown: ["title"])
  end

  test "an action that sets such a field itself is read by what it sets" do
    assert stays?(:shout, %{})
    for action <- [:retire, :turn, :flip, :remove], do: refute(stays?(action, %{}), "#{action}")
    refute stays?(:edit, %{}, tool: [master_action: :retire])
  end

  test "a rule with no `on` is read by its `when`" do
    assert stays?(:retire, %{}, rule: [when: %{"title" => ["x"]}])
    refute stays?(:edit, %{"status" => "draft"}, rule: [when: %{"status" => ["published"]}])
  end
end
