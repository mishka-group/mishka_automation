# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayAnswer do
  @moduledoc """
  Who may answer a decision: a person named in its `answered_by` as `user:<id>`, a member of the
  run's project holding at least `role:<role>`, or a holder of `permission:<name>`. A master and a
  person holding all of Automation may answer any. The membership is read as the actor, through
  `MishkaAutomation.ProjectMember`'s own policies.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def validate(changeset, _opts, %{actor: %{site_id: nil}}), do: allowed(changeset, true)

  def validate(changeset, _opts, %{actor: actor}) do
    named = get_in(changeset.data.decision || %{}, ["answered_by"]) || []

    allowed(
      changeset,
      AccessPermissions.match?(actor, %{}, permissions: @all) or
        Enum.any?(named, &names?(&1, actor, changeset))
    )
  end

  def validate(changeset, _opts, _context), do: allowed(changeset, false)

  defp names?("user:" <> id, %{id: id}, _changeset), do: true

  defp names?("permission:" <> name, actor, _changeset),
    do: AccessPermissions.match?(actor, %{}, permissions: [name])

  defp names?("role:" <> role, actor, changeset) do
    roles = role |> known_role() |> ProjectRole.at_least()
    run_id = changeset.data.run_id

    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(
      user_id == ^actor.id and role in ^roles and
        exists(project.workflows, exists(runs, id == ^run_id))
    )
    |> Ash.exists?(actor: actor, tenant: changeset.tenant)
  end

  defp names?(_name, _actor, _changeset), do: false

  defp known_role(role) when role in ["viewer", "runner", "editor", "publisher"],
    do: String.to_existing_atom(role)

  defp known_role(_role), do: :publisher

  defp allowed(_changeset, true), do: :ok

  defp allowed(_changeset, false),
    do: {:error, field: :answer, message: gettext("This decision is not one you may answer.")}
end
