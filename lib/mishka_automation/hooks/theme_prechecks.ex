# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ThemePrechecks do
  @moduledoc """
  The theme tools' answers on the core's `"agent:prechecks"` (`MishkaCmsCore.Agent.Prechecks`,
  #215): nobody is asked to approve what would be refused (`MishkaAutomation.Theme.doable/4`): the
  publish of an import that is not there, is not theirs, is published already, was undone, or whose
  rows changed on the site since it was imported, nor the undo of one that is not published. It is
  asked before the card opens and again at a person's yes (`MishkaAutomation.Hub.Call.look_again/2`).
  One read for an undo, one comparison of the theme with the site for a publish.
  """
  use MishkaInstaller.Event.Hook, event: "agent:prechecks", initial: %{priority: 50}

  alias MishkaAutomation.Theme

  @asked [:publish, :undo]

  @impl true
  def call(%{resource: Theme.Agent, action: action, refused: nil, site_id: site_id} = data)
      when action in @asked and is_binary(site_id) do
    case Map.new(data.input, fn {key, value} -> {to_string(key), value} end) do
      %{"import_id" => id} when is_binary(id) ->
        {:reply, %{data | refused: refused(site_id, data.actor, id, action)}}

      _none ->
        {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp refused(site_id, actor, id, action) do
    case Theme.doable(site_id, actor, id, action) do
      :ok -> nil
      {:error, sentence} -> sentence
    end
  end
end
