# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.PutCode do
  @moduledoc """
  Gives a machine a new pairing code (`MishkaAutomation.Coding.Machines.Code`): its hash and its
  end on the row, the code itself once in the answer's metadata as `code`, the only place it is.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Machines.Code

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, fn changeset ->
      code = Code.new()
      site_id = Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

      changeset
      |> Changeset.force_change_attributes(%{
        code_hash: Code.hash(code, site_id),
        code_ends_at: DateTime.add(DateTime.utc_now(), Code.minutes(), :minute)
      })
      |> Changeset.after_action(fn _changeset, machine ->
        {:ok, Ash.Resource.put_metadata(machine, :code, code)}
      end)
    end)
  end
end
