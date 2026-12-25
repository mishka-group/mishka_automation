# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.ForMachine do
  @moduledoc """
  A coding task that names its machine names one of its own site that may take it
  (`MishkaAutomation.Coding.Tasks.fits/2`): otherwise it would wait for ever. One query, none when no
  machine is named.

  With `vouches: true` the person who names the machine answers for work from outside
  (`MishkaAutomation.Coding.Tasks.Vouch`), so it needs no strict sandbox.
  """

  use Ash.Resource.Validation

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Tasks
  alias MishkaAutomation.CodingMachine

  @impl true
  def validate(changeset, opts, _context) do
    with id when is_binary(id) <- Changeset.get_attribute(changeset, :machine_id),
         {:error, why} <- changeset |> machine(id) |> Tasks.fits(wanted(changeset, opts)) do
      {:error, field: :machine_id, message: why}
    else
      _none_or_fits -> :ok
    end
  end

  defp machine(changeset, id) do
    Ash.get!(CodingMachine, id,
      tenant: Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant,
      authorize?: false,
      not_found_error?: false
    )
  end

  defp wanted(changeset, opts) do
    [:agent, :project_id, :outside]
    |> Map.new(&{&1, Changeset.get_attribute(changeset, &1)})
    |> Map.update!(:outside, &(&1 and opts[:vouches] != true))
  end
end
