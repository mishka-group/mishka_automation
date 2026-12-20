# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.KnowledgeMemorySystem do
  @moduledoc """
  Refuses a memory system no installed plugin answers (`MishkaAutomation.Knowledge.Systems`):
  read when the action runs, so a linked source an extension added after Automation compiled is
  a system a memory may take. No query; only when `system` is set or changed.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.Systems

  @impl true
  def validate(changeset, _opts, _context) do
    case Changeset.changing_attribute?(changeset, :system) and
           Changeset.get_attribute(changeset, :system) do
      false -> :ok
      key -> known(key in Systems.keys())
    end
  end

  defp known(true), do: :ok

  defp known(false),
    do: {:error, field: :system, message: gettext("No installed plugin keeps memories this way.")}
end
