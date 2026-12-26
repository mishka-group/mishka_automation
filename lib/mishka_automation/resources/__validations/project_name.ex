# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ProjectName do
  @moduledoc """
  Refuses a project a name its site already has, in any case ("Shop" and "shop" are one name), since a
  person picks a project by its name. Another site may have the same one, and two of one name from
  before keep theirs until one is renamed. It reads without authorization: a project the person may not
  read still holds its name.

  One query, only when the name is set or changed, and only as the action runs (`before_action?`): not at
  each letter of a form, nor when the MCP hub holds a call to its input before it looks whether this very
  call ran already.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Project

  @impl true
  def validate(changeset, _opts, _context) do
    with true <- Changeset.changing_attribute?(changeset, :name),
         name when is_binary(name) <- Changeset.get_attribute(changeset, :name),
         squished = name |> String.split() |> Enum.join(" "),
         true <- taken?(squished, changeset) do
      {:error, field: :name, message: said(squished)}
    else
      _free_or_unchanged -> :ok
    end
  end

  defp taken?(name, %{data: %{id: id}} = changeset) do
    Project
    |> Ash.Query.filter(fragment("lower(?) = lower(?)", name, ^name))
    |> other_than(id)
    |> Ash.exists?(
      tenant: changeset.tenant || Changeset.get_attribute(changeset, :site_id),
      authorize?: false
    )
  end

  defp other_than(query, nil), do: query
  defp other_than(query, id), do: Ash.Query.filter(query, id != ^id)

  defp said(name),
    do:
      plain(
        "default",
        gettext_noop("This site has a project \"{$name}\" already. Give this one another name."),
        name: name
      )
end
