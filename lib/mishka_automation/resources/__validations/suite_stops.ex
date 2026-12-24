# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.SuiteStops do
  @moduledoc """
  A suite whose subject stops everything (`stops: [:everything]` of `MishkaAutomation.Evals.Subject`, as
  "Safety") cannot be turned into one that only warns. No query.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins

  @impl true
  def validate(changeset, _opts, _context) do
    with true <- Ash.Changeset.changing_attribute?(changeset, :stops),
         {:ok, subject} <- Plugins.fetch(:eval_subjects, changeset.data.subject),
         %{stops: [:everything]} <- Plugins.values(subject),
         stops when stops != :everything <- Ash.Changeset.get_attribute(changeset, :stops) do
      {:error, field: :stops, message: gettext("A failure of this suite always stops.")}
    else
      _may -> :ok
    end
  end
end
