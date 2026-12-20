# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.EvalCaseOnSite do
  @moduledoc """
  Holds a case written by a person (`MishkaAutomation.EvalCase`) to its own site: its suite, and
  the memory it asks when it names one, are rows of the site the case is kept for. A suite or a
  memory of another site and one that does not exist are refused with the same words, so the
  answer does not tell which ids exist elsewhere. One read of each id that changed.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{EvalSuite, KnowledgeMemory}

  @impl true
  def validate(changeset, _opts, _context) do
    site_id =
      changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id) ||
        Map.get(changeset.data, :site_id)

    with :ok <- here(changeset, :suite_id, EvalSuite, site_id, gettext("That suite is not here.")) do
      here(changeset, :memory_id, KnowledgeMemory, site_id, gettext("That memory is not here."))
    end
  end

  defp here(changeset, field, resource, site_id, sentence) do
    id = Ash.Changeset.get_attribute(changeset, field)

    cond do
      is_nil(id) or not Ash.Changeset.changing_attribute?(changeset, field) -> :ok
      is_binary(site_id) and found?(resource, id, site_id) -> :ok
      true -> {:error, field: field, message: sentence}
    end
  end

  defp found?(resource, id, site_id) do
    resource
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id])
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end
end
