# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.SuiteStops do
  @moduledoc """
  A suite whose subject stops everything (`stops: [:everything]` of `MishkaAutomation.Evals.Subject`, as
  "Safety") cannot be turned into one that only warns, nor pass while a case of it does not, and one that runs only by hand (`by_hand`) cannot be
  set to run by itself. No query.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins

  @impl true
  def validate(changeset, _opts, _context) do
    case Plugins.fetch(:eval_subjects, changeset.data.subject) do
      {:ok, subject} -> checked(Plugins.values(subject), changeset)
      :error -> :ok
    end
  end

  defp checked(values, changeset) do
    cond do
      values.stops == [:everything] and other?(changeset, :stops, :everything) ->
        {:error, field: :stops, message: gettext("A failure of this suite always stops.")}

      values.stops == [:everything] and other?(changeset, :bar, 100) ->
        {:error, field: :bar, message: gettext("Every case of this suite must pass.")}

      values.by_hand and other?(changeset, :runs_on, :hand) ->
        {:error,
         field: :runs_on, message: gettext("This suite runs only when a person presses it.")}

      true ->
        :ok
    end
  end

  defp other?(changeset, field, only),
    do:
      Ash.Changeset.changing_attribute?(changeset, field) and
        Ash.Changeset.get_attribute(changeset, field) != only
end
