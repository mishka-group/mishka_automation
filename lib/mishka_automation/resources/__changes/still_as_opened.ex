# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StillAsOpened do
  @moduledoc """
  Holds a person's edit of a record to the values they saw: each of `fields` they change is changed
  only while the database still has the value the record was read with, in the edit's own `UPDATE`, so
  no query is added and no column kept. Of two people who change one field of a record both have open,
  the database takes the first; the second is refused on a field they changed, in a sentence
  (`MishkaAutomation.Meanwhile.stale/1`), which `MishkaAutomationWeb.Meanwhile` turns into the
  other's value in the form.

  A field somebody else changed and this person did not is no matter: only what changed is written.

      change {StillAsOpened, fields: [:name, :description]}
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
    case Enum.filter(opts[:fields], &is_map_key(changed, &1)) do
      [] -> changeset
      [first | _more] = fields -> changeset |> held(data, fields) |> said(first)
    end
  end

  defp said(changeset, field) do
    Ash.Changeset.after_transaction(changeset, fn
      _changeset, {:error, error} -> {:error, refused(error, field)}
      _changeset, saved -> saved
    end)
  end

  defp refused(%StaleRecord{}, field), do: Meanwhile.stale(field)

  defp refused(%{errors: errors} = error, field) do
    case Enum.any?(errors, &is_struct(&1, StaleRecord)) do
      true -> Meanwhile.stale(field)
      false -> error
    end
  end

  defp refused(error, _field), do: error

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
