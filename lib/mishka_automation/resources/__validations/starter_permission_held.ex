# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.StarterPermissionHeld do
  @moduledoc """
  A person changes "Who starts it also needs" only between permissions they hold themselves
  (`MishkaAutomation.Workflow.StarterPermission`): the one they ask for, and the one the workflow
  asks for now. So a publisher without it cannot take it off and start the workflow, and nobody
  asks for what they could not start themselves. A permission the CMS does not have is refused too.

  It asks only when the setting changes: one read of the permission, and the person's own
  permissions when they are not loaded.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.Permission

  @field :starter_permission

  @impl true
  def validate(changeset, _opts, context) do
    case Ash.Changeset.changing_attribute?(changeset, @field) do
      true ->
        now = changeset.data.starter_permission
        asked = Ash.Changeset.get_attribute(changeset, @field)

        with :ok <- known(asked), do: held(now, asked, context.actor)

      false ->
        :ok
    end
  end

  defp known(nil), do: :ok

  defp known(name) do
    Permission
    |> Ash.Query.filter(name == ^name)
    |> Ash.exists?(authorize?: false, tenant: nil)
    |> case do
      true -> :ok
      false -> refused(gettext("The CMS has no such permission."))
    end
  end

  # Code with no person changes it freely; the action's policy lets no request in without one.
  defp held(_now, _asked, nil), do: :ok

  defp held(now, asked, actor) do
    case AccessPermissions.beyond(actor, Enum.reject([now, asked], &is_nil/1)) do
      [] ->
        :ok

      [name | _more] ->
        refused(
          plain(
            "default",
            gettext_noop("Only a person who holds {$permission} may change this."),
            permission: name
          )
        )
    end
  end

  defp refused(message), do: {:error, field: @field, message: message}
end
