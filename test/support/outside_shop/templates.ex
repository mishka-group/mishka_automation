# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.Templates.Restock do
  @moduledoc """
  The template (#356): started with a product, its one step calls the shop's own action, which a
  person says yes to first, since a change asks until the site sets it otherwise.
  """

  defmodule Asks do
    @moduledoc "Its questions: who says yes, and how many to order."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"

      field :by, integer(), default: 10, derives: "validate(integer, min_len=1, max_len=1000)"
    end
  end

  use MishkaAutomation.Template,
    key: "outside_shop.restock",
    label: "Restock after one approval",
    summary: "A person says yes, then the product's stock goes up.",
    settings: OutsideShop.Templates.Restock.Asks,
    group: "Shop",
    source: "Outside shop",
    icon: "inbox",
    tint: :green

  alias MishkaAutomation.Template.Questions

  @impl true
  def setup_keys(context) do
    [
      Questions.approver_key(context),
      [name: :by, type: :number, label: "How many come in", required: true]
    ]
  end

  @impl true
  def draft(answers) do
    %{
      "meta" => %{"name" => info().label},
      "triggers" => [%{"type" => "manual"}],
      "inputs" => %{
        "fields" => [
          %{"name" => "product", "type" => "string", "label" => "Product", "required" => true}
        ]
      },
      "groups" => [%{"key" => "main", "name" => "Restock"}],
      "steps" => [
        %{
          "id" => "restock",
          "group" => "main",
          "type" => "cms.tool_call",
          "name" => "Restock",
          "settings" => %{
            "tool" => "shop:product:restock",
            "args" => %{"id" => "{{input.product}}", "by" => answers.by},
            "answered_by" => [answers.approver]
          }
        }
      ]
    }
  end
end

defmodule OutsideShop.Templates.Hook do
  @moduledoc "The hook that adds the shop's template."

  use MishkaInstaller.Event.Hook, event: "automation:templates", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideShop.Templates.Restock]}}
end
