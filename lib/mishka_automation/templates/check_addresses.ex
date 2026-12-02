# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Templates.CheckAddresses do
  @moduledoc """
  "Check a list of addresses": started by hand with a list of web addresses, it checks each one
  (a group that runs for each item, its health check reading the address from the item's
  `address`) and
  gathers the answers in one list. Plain automation with fixed steps: it asks no question.
  """

  @behaviour MishkaAutomation.Template

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "check_addresses"
  @impl true
  def label, do: gettext("Check a list of addresses")

  @impl true
  def summary,
    do:
      gettext(
        "Give it a list of web addresses. It checks each one and keeps which answered well and which did not."
      )

  @impl true
  def settings, do: nil
  @impl true
  def group, do: gettext("Monitoring")
  @impl true
  def source, do: gettext("Core")
  @impl true
  def icon, do: "globe"
  @impl true
  def tint, do: :blue
  @impl true
  def needs, do: []

  @impl true
  def sample_input,
    do: %{
      "addresses" => [
        %{"address" => "https://example.com"},
        %{"address" => "https://example.org"}
      ]
    }

  @impl true
  def draft(_answers) do
    %{
      "meta" => %{"name" => label(), "description" => summary()},
      "trigger" => %{"type" => "manual"},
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
          "rules" => %{"items" => "input.addresses", "on_failure" => "continue"}
        }
      ],
      "steps" => [
        %{
          "id" => "check",
          "group" => "each",
          "type" => "health_check",
          "name" => gettext("Check the address"),
          "settings" => %{"url_from" => "item.address"}
        }
      ]
    }
  end
end
