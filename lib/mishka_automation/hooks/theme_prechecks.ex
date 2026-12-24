# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ThemePrechecks do
  @moduledoc """
  The theme tools' answers on the core's `"agent:prechecks"` (`MishkaCmsCore.Agent.Prechecks`,
  #215): nobody is asked to approve the publish of an import that is not there, is not theirs or is
  published already, nor the undo of one that is not published. One read. Whether the site's rows
  are still as they were is asked when it runs.
  """
  use MishkaInstaller.Event.Hook, event: "agent:prechecks", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Theme

  @wanted %{publish: :held, undo: :published}

  @impl true
  def call(%{resource: Theme.Agent, action: action, refused: nil, site_id: site_id} = data)
      when is_map_key(@wanted, action) and is_binary(site_id) do
    case Map.new(data.input, fn {key, value} -> {to_string(key), value} end) do
      %{"import_id" => id} when is_binary(id) ->
        {:reply, %{data | refused: refused(site_id, data.actor, id, @wanted[action])}}

      _none ->
        {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp refused(site_id, actor, id, wanted) do
    case Theme.fetch(site_id, actor, id) do
      {:ok, %{state: ^wanted}} -> nil
      {:ok, _other} when wanted == :held -> gettext("This import is published already.")
      {:ok, _other} -> gettext("This import is not published, so there is nothing to undo.")
      {:error, sentence} -> sentence
    end
  end
end
