# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ScriptSitesChanged do
  @moduledoc """
  The change of `MishkaAutomation.ScriptSitesChange`'s `:record`: a language it does not know, or
  one that is on by default (whose sites list means nothing), is refused. Otherwise the list is
  saved for every site as the actor (`MishkaAutomation.Settings.Store.put/4`) before the row's
  transaction, as `MishkaAutomation.Resources.Changes.MemoryGlobalControlled` saves the memory
  sites list, and the row keeps how many sites it named before and after and the sites put on and
  taken off. A settings refusal adds the error and keeps no row. After the commit it tells the
  open activity logs (`MishkaCmsCore.Activity.Behaviours.UnionSource.changed/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{Plugins, ScriptLanguages}
  alias MishkaAutomation.Settings.Store
  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Settings

  @impl true
  def change(changeset, _opts, context) do
    case listed(Changeset.get_attribute(changeset, :language)) do
      {:ok, language} ->
        changeset
        |> Changeset.before_transaction(
          &saved(&1, ScriptLanguages.sites_key(language), context.actor)
        )
        |> Changeset.after_transaction(&told/2)

      :error ->
        Changeset.add_error(changeset,
          field: :language,
          message: gettext("This script language has no sites list.")
        )
    end
  end

  defp listed(key) when is_binary(key) do
    with {:ok, language} <- ScriptLanguages.fetch(key),
         false <- Plugins.values(language).on_by_default do
      {:ok, language}
    else
      _none -> :error
    end
  end

  defp listed(_key), do: :error

  defp saved(changeset, key, actor) do
    ids = changeset |> Changeset.get_argument(:site_ids) |> List.wrap() |> Enum.uniq()
    before = List.wrap(Settings.get(key, []))

    case Store.put(actor, nil, key, ids) do
      {:ok, _saved} ->
        Changeset.force_change_attributes(changeset, %{
          from: length(before),
          to: length(ids),
          added: ids -- before,
          removed: before -- ids
        })

      {:error, _refused} ->
        Changeset.add_error(changeset,
          field: :language,
          message: gettext("The settings refused it.")
        )
    end
  end

  defp told(_changeset, {:ok, _row} = result) do
    UnionSource.changed(nil)
    result
  end

  defp told(_changeset, result), do: result
end
