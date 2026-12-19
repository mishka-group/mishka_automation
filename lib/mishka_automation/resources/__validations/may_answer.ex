# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayAnswer do
  @moduledoc """
  Every answer, give and take back of a decision card is checked against the one rule of who may
  answer it (`MishkaAutomation.Decisions.Audience`, the deck's own): the card is read once more
  with its `waits_for` and `hub_lock` calculations for the actor, and the database answers.

  A refusal says why: an MCP hub card locked for the actor (`:rights`: "Only someone with at
  least the rights of the person it acts as can answer this one."; `:master_only`: "Only a master
  can answer this one."); a level card the actor may not raise that far
  (`MishkaAutomation.Workflow.Trust.may_raise/3`, read only then); else "This decision is not one
  you may answer.". Nobody signed in answers none.

  `lock_sentence/1` words a lock for the pages that show a card the reader may only read.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def validate(changeset, _opts, %{actor: %{id: id} = actor}) when is_binary(id) do
    args = Audience.args(actor)

    changeset.data
    |> Ash.load([waits_for: args, hub_lock: args], tenant: changeset.tenant, authorize?: false)
    |> refusal(actor)
  end

  def validate(_changeset, _opts, _context), do: refuse()

  defp refusal({:ok, %{waits_for: true, hub_lock: :none}}, _actor), do: :ok

  defp refusal({:ok, %{hub_lock: lock}}, _actor) when lock in [:rights, :master_only],
    do: {:error, field: :answer, message: lock_sentence(lock)}

  defp refusal({:ok, %{purpose: :level} = wait}, actor) do
    case raising(%{data: wait}, actor) do
      {:error, message} -> {:error, field: :answer, message: message}
      :ok -> refuse()
    end
  end

  defp refusal(_other, _actor), do: refuse()

  @doc """
  Why `actor` may only read each of the open MCP hub cards among `waits`, as their `hub_lock`
  says it (`lock_sentence/1`): their id to the sentence, those nothing locks left out. One query
  of the hub cards, none when there is none.
  """
  @spec locks([map()], map()) :: %{String.t() => String.t()}
  def locks(waits, actor) do
    case for(%{purpose: :hub, state: :open, id: id} <- waits, do: id) do
      [] ->
        %{}

      ids ->
        MishkaAutomation.Wait
        |> Ash.Query.filter(id in ^ids)
        |> Ash.Query.select([:id])
        |> Ash.Query.load(hub_lock: Audience.args(actor))
        |> Ash.read!(action: :engine_read, authorize?: false, tenant: nil)
        |> Enum.reject(&(&1.hub_lock == :none))
        |> Map.new(&{&1.id, lock_sentence(&1.hub_lock)})
    end
  end

  @doc """
  The sentence an MCP hub card's lock (`MishkaAutomation.Wait`'s `hub_lock`) is shown with:
  nil for `:none`.
  """
  @spec lock_sentence(:none | :rights | :master_only) :: String.t() | nil
  def lock_sentence(:none), do: nil

  def lock_sentence(:rights),
    do:
      gettext(
        "Only someone with at least the rights of the person it acts as can answer this one."
      )

  def lock_sentence(:master_only), do: gettext("Only a master can answer this one.")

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

  defp refuse,
    do: {:error, field: :answer, message: gettext("This decision is not one you may answer.")}
end
