# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.PublisherOfTarget do
  @moduledoc """
  Moving a workflow needs the publisher role in the project it goes to as well as in the one it
  leaves (the policy checks that one). A master and a person holding all of Automation hold every
  role. The membership is read as the actor, through `MishkaAutomation.ProjectMember`'s own
  policies.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def validate(changeset, _opts, %{actor: %{site_id: nil}}), do: target(changeset, true)

  def validate(changeset, _opts, %{actor: actor}) do
    everything? = AccessPermissions.match?(actor, %{}, permissions: @all)
    target(changeset, everything? or publisher?(changeset, actor))
  end

  def validate(changeset, _opts, _context), do: target(changeset, false)

  defp publisher?(changeset, actor) do
    project_id = Ash.Changeset.get_argument(changeset, :project_id)

    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(project_id == ^project_id and user_id == ^actor.id and role == :publisher)
    |> Ash.exists?(actor: actor, tenant: changeset.tenant)
  end

  defp target(_changeset, true), do: :ok

  defp target(_changeset, false),
    do: {:error, field: :project_id, message: gettext("You publish nothing in that project.")}
end
