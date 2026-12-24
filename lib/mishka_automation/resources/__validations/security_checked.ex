# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.SecurityChecked do
  @moduledoc """
  A yes to the card of a step's checks is refused while a check of security has something new there
  (`MishkaAutomation.Evals.Findings.guarded?/3`): it is marked as known by two people on Checks and
  learning, and the run goes on with that. A no is anybody's who may answer the card. One query, for
  a yes to such a card only.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Evals.Findings

  @impl true
  def validate(%{data: %{decision: %{"review" => "checks"}} = card} = changeset, _opts, _context) do
    with %{"answer" => "approved"} <- Changeset.get_argument(changeset, :answer),
         true <- Findings.guarded?(card.run_id, card.step_id, card.site_id) do
      {:error,
       field: :answer,
       message:
         gettext(
           "A security check found something here, so one person can't let it through. Ask a second one on Checks and learning, or stop the run."
         )}
    else
      _other -> :ok
    end
  end

  def validate(_changeset, _opts, _context), do: :ok
end
