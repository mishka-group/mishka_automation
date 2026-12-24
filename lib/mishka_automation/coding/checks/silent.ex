# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Silent do
  @moduledoc """
  Ends a round nobody answers (`MishkaAutomation.CodingSubmit`'s trigger `:silent`): no server runner took it,
  or the one that did says nothing any more. It has no result, and a person takes over.
  """

  use Ash.Resource.ManualUpdate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Checks.Outcome

  @impl true
  def update(changeset, _opts, _context) do
    submit = Ash.load!(changeset.data, :task, authorize?: false)
    Outcome.over(submit, %{state: :no_result, why: why(submit.state)})
  end

  defp why(:queued),
    do: gettext("The server runner did not take the checks. See whether it runs.")

  defp why(_sent), do: gettext("The server runner stopped answering while it checked.")
end
