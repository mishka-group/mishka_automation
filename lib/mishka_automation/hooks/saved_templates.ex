# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.SavedTemplates do
  @moduledoc """
  The templates people saved from a workflow (`MishkaAutomation.SavedTemplate`), added to the
  gallery as a plugin on `"automation:templates"` (`MishkaAutomation.Template`), so stopping it
  in the installer hides them and another plugin adds its own data templates the same way.

  The event state is `%{modules:, entries:, context: %{site_id:, actor:}}`; `context` may also
  hold `key`, the one template `MishkaAutomation.Template.fetch/2` looks for. With a person in
  `context` it reads the saved templates that person may use on the site in one read (the
  `:usable` action, so the site and the policies stay in Ash) and appends each as an entry
  (`MishkaAutomation.Template.Page.Entry.of_saved/2`): only `saved.<id>` when `key` names one,
  none when `key` names another kind of template. A state without a person, such as
  `MishkaAutomation.Plugins.all/1`'s, goes back as it came.

  A read that fails is logged and adds nothing, so the gallery still shows every other template.
  """

  use MishkaInstaller.Event.Hook, event: "automation:templates", initial: %{priority: 50}

  require Logger

  alias MishkaAutomation.Template.Page.Entry

  @saved_prefix "saved."

  @impl true
  def call(%{entries: entries, context: %{actor: actor} = context} = data)
      when is_list(entries) and not is_nil(actor) do
    case wanted(context) do
      :none ->
        {:reply, data}

      args ->
        new_data = %{data | entries: entries ++ read(args, actor)}
        {:reply, new_data}
    end
  end

  def call(data), do: {:reply, data}

  defp wanted(%{key: @saved_prefix <> id} = context) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> %{site_id: context[:site_id], id: uuid}
      :error -> :none
    end
  end

  defp wanted(%{key: key}) when is_binary(key), do: :none
  defp wanted(context), do: %{site_id: context[:site_id]}

  defp read(args, actor) do
    case MishkaAutomation.usable_templates(args, actor: actor) do
      {:ok, rows} ->
        Enum.map(rows, &Entry.of_saved(&1, actor))

      {:error, error} ->
        Logger.warning("automation saved templates were not read: #{inspect(error)}")
        []
    end
  end
end
