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

  An MCP hub card (`purpose: :hub`, `MishkaAutomation.Hub.Call`) releases a call that runs as the
  person it acts as (`acts_as` in its decision). Besides the rule above, someone other than that
  person answers it only when they reach that person's site (a master; or, for a site user's card,
  a user of the same site) and hold at least that person's permissions
  (`MishkaCmsCore.Accounts.Checks.AccessPermissions.beyond/2` leaves nothing): a master's card is
  answered only by a master, never by a site's admin, so nobody releases a call made with more
  rights than their own. A card with no `acts_as`, or whose person is gone, only a master answers.
  `locked/3` says why someone may not, in a sentence the pages show beside the card.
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

  def validate(%{data: %{purpose: :hub} = wait} = changeset, _opts, %{actor: %{id: _id} = actor}) do
    acting = acting(wait)

    case locked(wait, actor, acting) do
      nil -> allowed(changeset, may?(changeset, actor, :read, acting))
      sentence -> {:error, field: :answer, message: sentence}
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
  (`MishkaAutomation.Decisions.People.may_answer/2`). `acting` is the person a hub card acts as:
  `:read` to read them, or as `acting/1` read them already.
  """
  @spec may?(Ash.Changeset.t(), map() | nil, :read | [map()], :read | map() | nil) :: boolean()
  def may?(changeset, person, members \\ :read, acting \\ :read)

  def may?(%{data: %{decision: %{"sandbox_for" => id}}}, person, _members, _acting)
      when is_binary(id),
      do: match?(%{id: ^id}, person)

  def may?(%{data: %{purpose: :hub} = wait} = changeset, %{id: _id} = person, members, acting),
    do: locked(wait, person, acting) == nil and answers?(changeset, person, members)

  def may?(changeset, person, members, _acting), do: answers?(changeset, person, members)

  @doc """
  The sentence that keeps `person` from answering the MCP hub card `wait`, or nil when nothing
  in its person does (see the moduledoc; the rest of the rule is `may?/4`'s): "Only a master can
  answer this one." when the call acts as a master, or as nobody known, and `person` is no master;
  else a sentence that asks for at least the rights of the person it acts as. Nil for any other
  card. `acting` is `:read`, or the person as `acting/1` read them.
  """
  @spec locked(map(), map() | nil, :read | map() | nil) :: String.t() | nil
  def locked(wait, person, acting \\ :read)

  def locked(%{purpose: :hub, decision: %{"acts_as" => id}}, %{id: id}, _acting), do: nil
  def locked(%{purpose: :hub} = wait, person, :read), do: locked(wait, person, acting(wait))

  def locked(%{purpose: :hub}, person, acting) do
    case reaches?(person, acting) and AccessPermissions.beyond(person, held(acting)) == [] do
      true -> nil
      false -> only(person, acting)
    end
  end

  def locked(_wait, _person, _acting), do: nil

  @doc """
  The person the MCP hub card `wait` acts as (its decision's `acts_as`), with their permissions,
  in one query; nil for any other card, one with no `acts_as`, or a person who is gone.
  """
  @spec acting(map()) :: map() | nil
  def acting(%{purpose: :hub, decision: %{"acts_as" => id}}) when is_binary(id) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read_one(authorize?: false, tenant: nil)
    |> case do
      {:ok, %{} = user} -> user
      _gone -> nil
    end
  end

  def acting(_wait), do: nil

  defp reaches?(person, %{site_id: site_id}) when is_binary(site_id),
    do: AdminSite.master?(person) or match?(%{site_id: ^site_id}, person)

  defp reaches?(person, _master_or_gone), do: AdminSite.master?(person)

  defp held(%{permissions: permissions}) when is_list(permissions),
    do: for(%{name: name} when is_binary(name) <- permissions, do: name)

  defp held(_nobody), do: []

  defp only(person, acting) do
    case AdminSite.master?(person) or match?(%{site_id: site_id} when is_binary(site_id), acting) do
      true ->
        gettext(
          "Only someone with at least the rights of the person it acts as can answer this one."
        )

      false ->
        gettext("Only a master can answer this one.")
    end
  end

  defp answers?(_changeset, %{site_id: nil}, _members), do: true

  defp answers?(%{data: %{purpose: :level}} = changeset, person, :read),
    do: raising(changeset, person) == :ok

  defp answers?(%{data: %{purpose: :level} = wait}, %{id: id} = person, members) do
    level = get_in(wait.decision || %{}, ["to"]) || 4

    MishkaAutomation.Workflow.Trust.raiser?(person) or
      Enum.any?(members, &(&1.user_id == id and is_integer(&1.raise_to) and &1.raise_to >= level))
  end

  defp answers?(changeset, %{id: _id} = person, members) do
    named = get_in(changeset.data.decision || %{}, ["answered_by"]) || []

    AdminSite.master?(person) or AccessPermissions.match?(person, %{}, permissions: @all) or
      Enum.any?(named, &names?(&1, person, changeset, members))
  end

  defp answers?(_changeset, _person, _members), do: false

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
