# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubOpenSwitched do
  @moduledoc """
  The change of `MishkaAutomation.ToolChange`'s `:closed_sites` and `:open_limits` (#188 stage 7,
  ADR 0024, ADR 0032): a master's switch of the MCPs without sign-in, for every site.

    * `kind: :closed_sites` keeps the `site_ids` argument as the sites closed to them
      (`MishkaAutomation.Hub.Open.closed_key/0`); every other site may have them. A why
      (`reason`) is needed when a site is taken off the list, since that loosens; closing needs
      none. The row keeps how many sites it took off (`from`) and put on (`to`).
    * `kind: :open_limits` keeps each ceiling the `limits` argument names
      (`MishkaAutomation.Hub.OpenLimits.keys/0`, each from 1 to its most; nil or absent: back to
      what it ships with). The row keeps `from` and `to` empty: the reason and the new values are
      in `reason`.

  The settings are saved as the actor (`MishkaAutomation.Settings.Store.put/4`) before the row's
  transaction, as `MishkaAutomation.Resources.Changes.ScriptSitesChanged` saves a script
  language's sites, so the next request already sees them. A refusal adds the error and keeps no
  row. After the commit it tells the open activity logs.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Hub.{Open, OpenLimits}
  alias MishkaAutomation.Settings.Store
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @impl true
  def change(changeset, opts, context) do
    changeset
    |> Changeset.before_transaction(&saved(&1, opts[:kind], context.actor))
    |> Changeset.after_transaction(&told/2)
  end

  defp saved(changeset, :closed_sites, actor) do
    ids = changeset |> Changeset.get_argument(:site_ids) |> List.wrap() |> Enum.uniq()
    before = Open.closed_sites()
    reason = Changeset.get_attribute(changeset, :reason)

    with :ok <- why(before -- ids, reason),
         {:ok, _saved} <- Store.put(actor, nil, Open.closed_key(), ids) do
      Changeset.force_change_attributes(changeset, %{
        from: Integer.to_string(length(before -- ids)),
        to: Integer.to_string(length(ids -- before))
      })
    else
      {:error, :why} ->
        Changeset.add_error(changeset,
          field: :reason,
          message: gettext("Say why these sites may have MCPs anyone can call again.")
        )

      {:error, _refused} ->
        Changeset.add_error(changeset,
          field: :site_ids,
          message: gettext("The settings refused it.")
        )
    end
  end

  defp saved(changeset, :open_limits, actor) do
    limits = Changeset.get_argument(changeset, :limits) || %{}
    most = OpenLimits.most()

    kept =
      Enum.map(OpenLimits.keys(), fn {name, key} ->
        value = Map.get(limits, name, Map.get(limits, Atom.to_string(name)))
        {name, key, ceiling(value, Map.fetch!(most, name))}
      end)

    case Enum.find(kept, &match?({_name, _key, :error}, &1)) do
      {name, _key, :error} ->
        refused(
          changeset,
          gettext("Each ceiling is a whole number from 1 to {$most}.",
            most: Map.fetch!(most, name)
          )
        )

      nil ->
        put_all(changeset, actor, kept)
    end
  end

  defp put_all(changeset, actor, kept) do
    case Enum.all?(kept, fn {_name, key, {:ok, value}} ->
           match?({:ok, _saved}, Store.put(actor, nil, key, value))
         end) do
      true -> changeset
      false -> refused(changeset, gettext("The settings refused it."))
    end
  end

  defp why([], _reason), do: :ok
  defp why(_opened, reason) when is_binary(reason) and reason != "", do: :ok
  defp why(_opened, _reason), do: {:error, :why}

  defp ceiling(nil, _most), do: {:ok, nil}

  defp ceiling(value, most) when is_integer(value) and value >= 1 and value <= most,
    do: {:ok, value}

  defp ceiling(_value, _most), do: :error

  defp refused(changeset, message),
    do: Changeset.add_error(changeset, field: :limits, message: message)

  defp told(_changeset, {:ok, _row} = result) do
    UnionSource.changed(nil)
    result
  end

  defp told(_changeset, result), do: result
end
