# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayAnswer do
  @moduledoc """
  Who may answer a decision: a person named in its `answered_by` as `user:<id>`, a member of the
  run's project holding at least `role:<role>` whose membership lets the project's cards reach
  them (`MishkaAutomation.ProjectMember`'s `may_answer`), or a holder of `permission:<name>`. A
  master (on All sites, or in a site they picked, `MishkaCmsCore.Accounts.AdminSite.master?/1`)
  and a person holding all of Automation may answer any; a site's full admin in the CMS
  (`*`, `admin:*` or `admin:dashboard:*`, `MishkaCmsCore.Accounts.Helper.full_admin?/2`) holds it
  through the wildcard, so they answer any card of their own site. A level card (a request to raise a workflow's
  level) only a person who may raise the workflow that far answers
  (`MishkaAutomation.Workflow.Trust.may_raise/3`: the owner, a master, or a publisher of its
  project whose ceiling reaches the level asked for), whoever it names, and the refusal says why. A
  role is the actor's own membership row in the card's project, on the card's site, read whatever
  else they may read: a member who holds only the Decisions page answers the cards their role is
  asked, as the deck (`MishkaAutomation.Resources.Preparations.MayAnswer`) and the people who may
  answer a card (`MishkaAutomation.Decisions.People.may_answer/2`) already count them. A card a
  sandbox try opened for its starter (`sandbox_for`, `MishkaAutomation.Decisions.Card`) only that
  person answers, a master included.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.AdminSite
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

  `members` is how a role is found: `:read`, one query of the person's role in the card's project
  when the card asks for one; or the roles of that project read already, each a map with
  `user_id`, `role`, `may_answer` and `raise_to` (the project of the card's run, or of its
  workflow for a level card), so a page asking it of many people reads them once
  (`MishkaAutomation.Decisions.People.may_answer/2`).
  """
  @spec may?(Ash.Changeset.t(), map() | nil, :read | [map()]) :: boolean()
  def may?(changeset, person, members \\ :read)

  def may?(%{data: %{decision: %{"sandbox_for" => id}}}, person, _members) when is_binary(id),
    do: match?(%{id: ^id}, person)

  def may?(_changeset, %{site_id: nil}, _members), do: true

  def may?(%{data: %{purpose: :level}} = changeset, person, :read),
    do: raising(changeset, person) == :ok

  def may?(%{data: %{purpose: :level} = wait}, %{id: id} = person, members) do
    level = get_in(wait.decision || %{}, ["to"]) || 4

    MishkaAutomation.Workflow.Trust.raiser?(person) or
      Enum.any?(members, &(&1.user_id == id and is_integer(&1.raise_to) and &1.raise_to >= level))
  end

  def may?(changeset, %{id: _id} = person, members) do
    named = get_in(changeset.data.decision || %{}, ["answered_by"]) || []

    AdminSite.master?(person) or AccessPermissions.match?(person, %{}, permissions: @all) or
      Enum.any?(named, &names?(&1, person, changeset, members))
  end

  def may?(_changeset, _person, _members), do: false

  defp raising(_changeset, nil),
    do: {:error, gettext("This decision is not one you may answer.")}

  defp raising(%{data: wait}, person) do
    level = get_in(wait.decision || %{}, ["to"]) || 4
    MishkaAutomation.Workflow.Trust.may_raise(person, wait, level)
  end

  defp names?("user:" <> id, %{id: id}, _changeset, _members), do: true

  defp names?("permission:" <> name, actor, _changeset, _members),
    do: AccessPermissions.match?(actor, %{}, permissions: [name])

  defp names?("role:" <> role, %{id: id}, changeset, members) when is_list(members) do
    roles = role |> Value.known_role() |> ProjectRole.answering(changeset.tenant)
    Enum.any?(members, &(&1.user_id == id and &1.role in roles and &1.may_answer))
  end

  defp names?("role:" <> role, actor, changeset, :read) do
    roles = role |> Value.known_role() |> ProjectRole.answering(changeset.tenant)
    run_id = changeset.data.run_id

    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(
      user_id == ^actor.id and role in ^roles and may_answer == true and
        exists(project.workflows, exists(runs, id == ^run_id))
    )
    |> Ash.exists?(tenant: changeset.tenant, authorize?: false)
  end

  defp names?(_name, _actor, _changeset, _members), do: false

  defp allowed(_changeset, true), do: :ok

  defp allowed(_changeset, false),
    do: {:error, field: :answer, message: gettext("This decision is not one you may answer.")}
end
