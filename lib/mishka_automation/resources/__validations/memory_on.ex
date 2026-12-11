# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MemoryOn do
  @moduledoc """
  A workflow is switched to memory runs (`run_mode: :memory`, ADR 0015) only on a site a master
  turned them on for (`MishkaAutomation.Memory.on?/1`): a memory run keeps no journal and is lost
  when the server stops, so a site admin may not choose it alone. Switching back to durable is
  always allowed. Read from the settings cache, no query.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def validate(changeset, _opts, _context) do
    case Ash.Changeset.get_attribute(changeset, :run_mode) do
      :memory -> on(MishkaAutomation.Memory.on?(changeset.tenant || changeset.data.site_id))
      _durable -> :ok
    end
  end

  defp on(true), do: :ok

  defp on(false),
    do:
      {:error,
       field: :run_mode,
       message:
         gettext(
           "Memory runs are off for this site: a master turns them on in the Global settings."
         )}
end
