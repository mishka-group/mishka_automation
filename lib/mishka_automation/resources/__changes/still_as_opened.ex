# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StillAsOpened do
  @moduledoc """
  Holds a person's edit of a record to the values they saw: each of `fields` they change is changed
  only while the database still has the value the record was read with, in the edit's own `UPDATE`, so
  no query is added and no column kept. Of two people who change one field of a record both have open,
  the database takes the first; the second is refused on a field they changed, in a sentence
  (`MishkaAutomation.Meanwhile.stale/2`), which `MishkaAutomationWeb.Meanwhile` turns into the
  other's value in the form.

  A field somebody else changed and this person did not is no matter: only what changed is written,
  and the record the edit answers has the other's value, read again by its key in the same transaction,
  so a page says the name the record has now.

  `keys` holds a key that is only ever given anew to the one the person saw, by its field in the form
  and the attribute it is sealed in:

      change {StillAsOpened, fields: [:name, :description], keys: [secret: :sealed_secret]}
  """

  use Ash.Resource.Change

  import Ash.Expr

  alias Ash.Error.Changes.StaleRecord
  alias MishkaAutomation.Meanwhile

  @impl true
  def init(opts) do
    case opts[:fields] do
      [_one | _more] -> {:ok, opts}
      _none -> {:error, "`fields` names the attributes a person edits"}
    end
  end

  @impl true
  def change(%{data: data, attributes: changed} = changeset, opts, _context) do
    {typed, untouched} = Enum.split_with(opts[:fields], &is_map_key(changed, &1))
    keys = for {_field, kept} = key <- opts[:keys] || [], is_map_key(changed, kept), do: key

    case typed ++ Keyword.keys(keys) do
      [] ->
        changeset

      [first | _more] ->
        changeset
        |> held(data, typed ++ Keyword.values(keys))
        |> as_it_is(untouched)
        |> said(Meanwhile.stale(first, keys))
    end
  end

  # An update answers the values the record was read with where it wrote none.
  defp as_it_is(changeset, []), do: changeset

  defp as_it_is(changeset, untouched) do
    Ash.Changeset.after_action(changeset, fn _changeset, saved ->
      Ash.load(saved, untouched, tenant: saved.site_id, authorize?: false)
    end)
  end

  defp said(changeset, stale) do
    Ash.Changeset.after_transaction(changeset, fn
      _changeset, {:error, error} -> {:error, refused(error, stale)}
      _changeset, saved -> saved
    end)
  end

  defp refused(%StaleRecord{}, stale), do: stale

  defp refused(%{errors: errors} = error, stale) do
    case Enum.any?(errors, &is_struct(&1, StaleRecord)) do
      true -> stale
      false -> error
    end
  end

  defp refused(error, _stale), do: error

  defp held(changeset, data, fields) do
    Enum.reduce(fields, changeset, fn field, changeset ->
      case Map.fetch!(data, field) do
        %Ash.NotLoaded{} -> changeset
        nil -> Ash.Changeset.filter(changeset, expr(is_nil(^ref(field))))
        value -> Ash.Changeset.filter(changeset, expr(^ref(field) == ^value))
      end
    end)
  end
end
