# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MemoryOn do
  @moduledoc """
  A workflow is switched to memory runs (`run_mode: :memory`, ADR 0017) only on a site a master
  turned them on for (`MishkaAutomation.Memory.on?/1`): a memory run keeps no journal and is lost
  when the server stops, so a site admin may not choose it alone. Only a switch to memory is held:
  a workflow that already runs in memory saves any other change while its site is off, and its
  starts run durable until a master turns memory runs on again (`MishkaAutomation.Memory.spills?/2`).
  Switching back to durable is always allowed. Read from the settings cache, no query.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def validate(changeset, _opts, _context) do
    case {Ash.Changeset.get_attribute(changeset, :run_mode), was(changeset)} do
      {:memory, :memory} -> :ok
      {:memory, _durable} -> on(MishkaAutomation.Memory.on?(site_id(changeset)))
      _durable -> :ok
    end
  end

  defp was(%{action_type: :create}), do: nil
  defp was(%{data: data}), do: Map.get(data, :run_mode)

  defp site_id(changeset), do: changeset.tenant || Map.get(changeset.data, :site_id)

  defp on(true), do: :ok

  defp on(false),
    do:
      {:error,
       field: :run_mode,
       message:
         gettext(
           "Memory runs are off for this site: a master turns them on in Automation's Settings, Memory runs."
         )}
end
