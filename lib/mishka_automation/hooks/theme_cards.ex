# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ThemeCards do
  @moduledoc """
  What the decision card of `themes.publish` and `themes.undo` says (`"hub:card"`, #215): every
  change of the import by name (`MishkaAutomation.Theme.card/2`), in place of the id the call
  carries, so a person approves what they read. The one of a publish ends with what no theme brings.
  """
  use MishkaInstaller.Event.Hook, event: "hub:card", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Theme

  @tools %{"themes.publish" => :publish, "themes.undo" => :undo}

  @impl true
  def call(%{tool: tool, args: %{"input" => %{"import_id" => id}}, body: nil} = data)
      when is_map_key(@tools, tool) and is_binary(id) do
    case Theme.fetch(data.site_id, data.user, id) do
      {:ok, brought} -> {:reply, %{data | body: body(brought, @tools[tool])}}
      {:error, _none} -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp body(brought, :publish), do: Theme.card(brought, :publish) <> "\n" <> never_in_it()
  defp body(brought, :undo), do: Theme.card(brought, :undo)

  defp never_in_it,
    do:
      plain(
        "default",
        gettext_noop(
          "Never in a theme: the design settings (colors, icons), builder pages, UI kit components, drafts, and the files of its pictures. Bring those over by hand."
        ),
        []
      )
end
