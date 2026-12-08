# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayAnswer do
  @moduledoc """
  Who may answer a decision: a person named in its `answered_by` as `user:<id>`, a member of the
  run's project holding at least `role:<role>` whose membership lets the project's cards reach
  them (`MishkaAutomation.ProjectMember`'s `may_answer`), or a holder of `permission:<name>`. A
  master and a person holding all of Automation may answer any. A level card (a request to raise a workflow's
  level) only a person who may raise the workflow that far answers
  (`MishkaAutomation.Workflow.Trust.may_raise/3`: the owner, a master, or a publisher of its
  project whose ceiling reaches the level asked for), whoever it names, and the refusal says why. The membership is read as the actor, through
  `MishkaAutomation.ProjectMember`'s own policies.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def validate(%{data: %{purpose: :level}} = changeset, _opts, context) do
    case raising(changeset, Map.get(context, :actor)) do
      :ok -> :ok
      {:error, message} -> {:error, field: :answer, message: message}
    end
  end

  def validate(changeset, _opts, %{actor: actor}), do: allowed(changeset, may?(changeset, actor))
  def validate(changeset, _opts, _context), do: allowed(changeset, false)

  @doc """
  Whether `person` may answer the decision `changeset` is about, as the validation decides: the
  Decisions page asks it of the person a card is given to (`Validations.GivenMayAnswer`).
  """
  @spec may?(Ash.Changeset.t(), map() | nil) :: boolean()
  def may?(_changeset, %{site_id: nil}), do: true

  def may?(%{data: %{purpose: :level}} = changeset, person),
    do: raising(changeset, person) == :ok

  def may?(changeset, %{id: _id} = person) do
    named = get_in(changeset.data.decision || %{}, ["answered_by"]) || []

    AccessPermissions.match?(person, %{}, permissions: @all) or
      Enum.any?(named, &names?(&1, person, changeset))
  end

  def may?(_changeset, _person), do: false

  defp raising(_changeset, nil),
    do: {:error, gettext("This decision is not one you may answer.")}

  defp raising(%{data: wait}, person) do
    level = get_in(wait.decision || %{}, ["to"]) || 4
    MishkaAutomation.Workflow.Trust.may_raise(person, wait, level)
  end

  defp names?("user:" <> id, %{id: id}, _changeset), do: true

  defp names?("permission:" <> name, actor, _changeset),
    do: AccessPermissions.match?(actor, %{}, permissions: [name])

  defp names?("role:" <> role, actor, changeset) do
    roles = role |> known_role() |> ProjectRole.answering(changeset.tenant)
    run_id = changeset.data.run_id

    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(
      user_id == ^actor.id and role in ^roles and may_answer == true and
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
