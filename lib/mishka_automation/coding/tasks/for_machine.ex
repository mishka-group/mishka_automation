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
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Tasks
  alias MishkaAutomation.CodingMachine

  @impl true
  def validate(changeset, opts, _context) do
    case changeset |> Changeset.get_attribute(:machine_id) |> fits(changeset, opts) do
      {:error, why} -> {:error, field: :machine_id, message: why}
      _fits -> :ok
    end
  end

  # With a yes to keep, work from outside needs the machine the yes is for.
  defp fits(nil, changeset, opts) do
    if opts[:vouches] && Changeset.get_attribute(changeset, :outside),
      do: {:error, gettext("Its work comes from outside, so name the machine that may take it.")}
  end

  defp fits(id, changeset, opts),
    do: changeset |> machine(id) |> Tasks.fits(wanted(changeset, opts))

  defp machine(changeset, id) do
    Ash.get!(CodingMachine, id,
      tenant: Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant,
      authorize?: false,
      not_found_error?: false
    )
  end

  defp wanted(changeset, opts) do
    [:agent, :runs_on, :project_id, :outside]
    |> Map.new(&{&1, Changeset.get_attribute(changeset, &1)})
    |> Map.update!(:outside, &(&1 and opts[:vouches] != true))
  end
end
