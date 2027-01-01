# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.CheckAddresses do
  @moduledoc """
  "Check a list of addresses": started by hand with a list of web addresses, it checks each one
  (a group that runs for each item, its health check reading the address from the item's
  `address`) and gathers the answers in one list. Every question is under "More options": the
  status codes that count as well, how slow is too slow, a text the answer must hold, and whether
  one address that fails stops the rest (`MishkaAutomation.Template.Questions`).
  """

  defmodule Asks do
    @moduledoc "Its questions: how each address is checked, and what one failure does."
    use GuardedStruct

    guardedstruct authorized_fields: true,
                  main_validator: {MishkaAutomation.Template.Questions, :check_statuses} do
      field :expect_status, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=120])"

      field :max_latency_ms, integer(),
        default: 2_000,
        derives: "validate(integer, min_len=10, max_len=60000)"

      field :contains, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=500])"

      field :on_failure, String.t(),
        default: "continue",
        derives: "sanitize(trim) validate(enum=String[continue::stop])"
    end
  end

  use MishkaAutomation.Template,
    key: "check_addresses",
    label: "Check a list of addresses",
    summary:
      "Give it a list of web addresses. It checks each one and keeps which answered well and which did not. An address that comes by a webhook waits for a person's yes before it is asked, unless you trust the webhook on the Triggers tab.",
    settings: Asks,
    group: "Monitoring",
    source: "Core",
    icon: "globe",
    tint: :blue

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Questions

  @impl true
  def sample_input,
    do: %{
      "addresses" => [
        %{"address" => "https://example.com"},
        %{"address" => "https://example.org"}
      ]
    }

  @impl true
  def setup_keys(_context) do
    Questions.check_keys() ++
      [
        [
          name: :on_failure,
          type: :select,
          options: [
            {gettext("Go on with the other addresses"), "continue"},
            {gettext("Stop at the first that fails"), "stop"}
          ],
          label: gettext("When one address fails"),
          more: true
        ]
      ]
  end

  @impl true
  def draft(answers) do
    info = info()

    %{
      "meta" => %{"name" => info.label, "description" => info.summary},
      "triggers" => [%{"type" => "manual"}],
      "inputs" => %{
        "fields" => [
          %{
            "name" => "addresses",
            "type" => "list",
            "label" => gettext("Addresses"),
            "required" => true,
            "fields" => [
              %{
                "name" => "address",
                "type" => "string",
                "label" => gettext("Address"),
                "format" => "url",
                "required" => true
              }
            ]
          }
        ]
      },
      "groups" => [
        %{
          "key" => "each",
          "name" => gettext("Each address"),
          "mode" => "for_each",
          "x" => 0,
          "y" => 0,
          "rules" => %{"items" => "input.addresses", "on_failure" => answers.on_failure}
        }
      ],
      "steps" => [
        %{
          "id" => "check",
          "group" => "each",
          "type" => "health_check",
          "name" => gettext("Check the address"),
          "settings" => Questions.check(answers, %{"url_from" => "item.address"}),
          "sandbox" => %{"mode" => "run"}
        }
      ]
    }
  end
end
