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
  `context` it reads the saved templates that person may use on the site in one read (`:usable`
  with the site as the tenant, or `:master_usable` for a master, which reads every site's when
  no site is picked, so the site and the policies stay in Ash) and appends each as an entry
  (`MishkaAutomation.Template.Page.Entry.of_saved/3`): only `saved.<id>` when `key` names one,
  none when `key` names another kind of template. A state without a person, such as
  `MishkaAutomation.Plugins.all/1`'s, goes back as it came.

  Each entry says whether the person may change it (`manage?`, the policies of `:destroy`, the same
  as `:rename` and `:refresh`) and whether its source workflow is still there for them to read
  (`source_workflow`): one more read of the workflows, only when the person may change a template
  that has one.

  A read refused (a site's person asking for another site, as Blog's dashboard reads) adds
  nothing; one that fails is logged and adds nothing, so the gallery still shows every other
  template.
  """

  use MishkaInstaller.Event.Hook, event: "automation:templates", initial: %{priority: 50}

  require Logger

  require Ash.Query

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Scope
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
    case usable(args, actor) do
      {:ok, rows} ->
        manageable = Enum.filter(rows, &may_change?(actor, &1))
        readable = readable_workflows(manageable, actor)

        Enum.map(rows, fn row ->
          manage? = row in manageable
          Entry.of_saved(row, actor, manage?: manage?, source_workflow: source(row, readable))
        end)

      {:error, %Ash.Error.Forbidden{}} ->
        []

      {:error, error} ->
        Logger.warning("automation saved templates were not read: #{Raised.kinds(error)}")
        []
    end
  end

  defp usable(%{site_id: site_id} = args, actor) do
    args = if Scope.master?(actor), do: args, else: Map.delete(args, :site_id)

    MishkaAutomation.SavedTemplate
    |> Ash.Query.for_read(Scope.action(actor, :usable), args, Scope.opts(actor, site_id))
    |> Ash.read()
  end

  defp may_change?(actor, row) do
    opts = actor |> Scope.opts(row.site_id) |> Keyword.delete(:actor)
    Ash.can?({row, Scope.action(actor, :destroy)}, actor, opts)
  end

  defp source(%{from_workflow_id: nil}, _readable), do: :gone

  defp source(%{from_workflow_id: id}, readable),
    do: if(MapSet.member?(readable, id), do: :ready, else: :hidden)

  defp readable_workflows(rows, actor) do
    case Enum.flat_map(rows, &List.wrap(&1.from_workflow_id)) do
      [] ->
        MapSet.new()

      ids ->
        MishkaAutomation.Workflow
        |> Ash.Query.filter(id in ^ids)
        |> Ash.Query.select([:id])
        |> Ash.read(action: :read_any, actor: actor)
        |> case do
          {:ok, workflows} -> MapSet.new(workflows, & &1.id)
          {:error, _error} -> MapSet.new()
        end
    end
  end
end
