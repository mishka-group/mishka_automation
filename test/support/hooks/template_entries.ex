# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.TemplateEntries do
  @moduledoc false
  alias MishkaAutomation.SavedTemplate
  alias MishkaAutomation.Template.Page.Entry

  def call(%{entries: entries, context: context} = data) do
    row = %SavedTemplate{
      id: "0193b7c2-0000-7000-8000-000000000001",
      name: "From the marketplace",
      asks: [],
      draft: %{
        "meta" => %{"name" => "From the marketplace"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "call",
            "group" => "main",
            "type" => "http",
            "name" => "Call",
            "settings" => %{"url" => "https://example.com"}
          }
        ]
      }
    }

    entry = %{
      Entry.of_saved(row, context[:actor])
      | key: "test_ext.market",
        group: "Marketplace",
        source: "Marketplace",
        saved?: false
    }

    {:reply, %{data | entries: entries ++ [entry]}}
  end

  def call(data), do: {:reply, data}
end
