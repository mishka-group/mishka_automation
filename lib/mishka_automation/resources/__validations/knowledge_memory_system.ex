# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.KnowledgeMemorySystem do
  @moduledoc """
  Refuses a memory system no installed plugin answers (`MishkaAutomation.Knowledge.Systems`):
  read when the action runs, so a linked source an extension added after Automation compiled is
  a system a memory may take. No query; only when `system` is set or changed.

  A memory that already keeps something keeps its system: its pieces live in that store, so a
  change would leave them where search no longer looks (one count, only when an update changes
  `system`).
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.Systems

  require Ash.Query

  @impl true
  def validate(changeset, _opts, _context) do
    case Changeset.changing_attribute?(changeset, :system) and
           Changeset.get_attribute(changeset, :system) do
      false -> :ok
      key -> with :ok <- known(key in Systems.keys()), do: empty(changeset)
    end
  end

  defp empty(%Changeset{action_type: :update, data: memory}) do
    MishkaAutomation.KnowledgeItem
    |> Ash.Query.filter(memory_id == ^memory.id)
    |> Ash.exists?(tenant: memory.site_id, authorize?: false)
    |> case do
      false ->
        :ok

      true ->
        {:error,
         field: :system,
         message: gettext("This memory already keeps notes, so it stays where they are kept.")}
    end
  end

  defp empty(_changeset), do: :ok

  defp known(true), do: :ok

  defp known(false),
    do: {:error, field: :system, message: gettext("No installed plugin keeps memories this way.")}
end
