# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.KnowledgeMemoryName do
  @moduledoc """
  Refuses a memory name the site already has, in any case ("Release notes" and "release notes"
  are one name): among the site's memories that are not someone's own, and the person's own. A
  notebook of another person never blocks a name, since nobody else sees it. It reads without
  authorization: a memory the person may not read still holds its name.

  One query, only when the name is set or changed.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset

  @impl true
  def validate(changeset, _opts, context) do
    case Changeset.changing_attribute?(changeset, :name) and
           Changeset.get_attribute(changeset, :name) do
      name when is_binary(name) and name != "" -> free(changeset, name, context.actor)
      _unchanged -> :ok
    end
  end

  defp free(changeset, name, actor) do
    lowered = String.downcase(name)
    own_id = actor && Map.get(actor, :id)
    self_id = changeset.data.id

    MishkaAutomation.KnowledgeMemory
    |> Ash.Query.filter(fragment("lower(?)", name) == ^lowered)
    |> taken_by(own_id)
    |> then(&if(self_id, do: Ash.Query.filter(&1, id != ^self_id), else: &1))
    |> Ash.exists?(
      tenant: changeset.tenant || Changeset.get_attribute(changeset, :site_id),
      authorize?: false
    )
    |> taken()
  end

  defp taken_by(query, nil), do: Ash.Query.filter(query, kind != :personal)

  defp taken_by(query, own_id),
    do: Ash.Query.filter(query, kind != :personal or owner_id == ^own_id)

  defp taken(false), do: :ok

  defp taken(true),
    do: {:error, field: :name, message: gettext("A memory with this name exists.")}
end
