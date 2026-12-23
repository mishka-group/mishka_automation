# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.EvalAskedFor do
  @moduledoc """
  What a run of a `MishkaAutomation.EvalSuite` was asked to try, `asked_for`, moved with the ask in
  the same atomic update: `:set` keeps the `for` argument when one was given and lets go of the one
  example an ask before it named (`:asked`), since the whole suite covers it, `:take`
  empties it when the run that begins takes the ask made at `at` (`:begun`), so what an ask made
  since names stays. A map has no atomic cast of its own in Ash, so its expression is handed over
  as it is.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, opts, _context) do
    Enum.reduce(asked_for(changeset, opts[:do]), changeset, fn {field, value}, changeset ->
      Ash.Changeset.atomic_update(changeset, field, value)
    end)
  end

  @impl true
  def atomic(changeset, opts, _context), do: {:atomic, asked_for(changeset, opts[:do])}

  defp asked_for(changeset, :set) do
    case Ash.Changeset.get_argument(changeset, :for) do
      nil -> %{asked_for: {:atomic, expr(if asked_why == "case", do: nil, else: asked_for)}}
      map -> %{asked_for: {:atomic, expr(type(^map, :map))}}
    end
  end

  defp asked_for(changeset, :take) do
    case Ash.Changeset.get_argument(changeset, :at) do
      nil -> %{}
      at -> %{asked_for: {:atomic, expr(if asked_at == ^at, do: nil, else: asked_for)}}
    end
  end
end
