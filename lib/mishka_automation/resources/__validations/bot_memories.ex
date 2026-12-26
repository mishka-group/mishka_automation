# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.BotMemories do
  @moduledoc """
  Whether a `MishkaAutomation.Bot` may be kept to its `memories`: each is a memory of its site that is shared with the
  whole site. A bot answers people who may not read a project's notes, so a project's memory is never one of them, nor a
  person's own notebook. One query, none when they did not change; one that is gone since stays where it was.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.KnowledgeMemory

  require Ash.Query

  @impl true
  def validate(changeset, _opts, _context) do
    had = List.wrap(changeset.data.memories)

    case Changeset.get_attribute(changeset, :memories) -- had do
      [] -> :ok
      new -> shared(new, Changeset.get_attribute(changeset, :site_id) || changeset.tenant)
    end
  end

  defp shared(ids, site_id) do
    found =
      KnowledgeMemory
      |> Ash.Query.filter(id in ^ids and kind == :shared)
      |> Ash.count!(tenant: site_id, authorize?: false)

    if found == length(Enum.uniq(ids)),
      do: :ok,
      else:
        {:error,
         field: :memories,
         message: gettext("A bot reads only memories shared with the whole site.")}
  end
end
