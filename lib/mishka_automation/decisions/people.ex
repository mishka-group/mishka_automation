# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.People do
  @moduledoc """
  The people of a card (#30): who may answer it, for "Give it to someone else" ("Only people who
  may answer this kind of card are listed."), and the names its page shows.

  The candidates are the users of the card's site who hold the decision or the workflow area of
  Automation, and the members of the run's project the project's cards reach (`may_answer`; a
  level card has no run, so no members); each is asked the card's own rule
  (`MishkaAutomation.Resources.Validations.MayAnswer.may?/3`, with the project's roles read once). Read with no actor: who may answer
  is the card's rule, not the reader's.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query
  import Ash.Expr

  alias MishkaAutomation.Resources.Validations.MayAnswer
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @areas ["admin:dashboard:automation:decision", "admin:dashboard:automation:workflow"]

  @doc """
  The people of the card `wait`'s site who may answer it, but `except` (an id), by email. Three
  queries, however many people the site has: its users, the roles of the card's project, and
  their permissions; an MCP hub card reads the person it acts as once more
  (`MishkaAutomation.Resources.Validations.MayAnswer.acting/1`) unless `acting` hands them in.
  """
  @spec may_answer(map(), String.t() | nil, :read | map() | nil) :: [map()]
  def may_answer(wait, except \\ nil, acting \\ :read) do
    changeset = Ash.Changeset.new(wait) |> Ash.Changeset.set_tenant(wait.site_id)
    roles = roles(wait)
    reached = candidates(wait, roles)
    acting = acting(wait, acting)

    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(site_id == ^wait.site_id)
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.filter(fn user ->
      user.id != except and
        (user.id in reached or AccessPermissions.match?(user, %{}, permissions: @areas)) and
        MayAnswer.may?(changeset, user, roles, acting)
    end)
    |> Enum.sort_by(&to_string(&1.email))
  end

  defp acting(wait, :read), do: MayAnswer.acting(wait)
  defp acting(_wait, acting), do: acting

  # The members a card's project sends its cards to; a level card has no run, so none.
  defp candidates(%{run_id: nil}, _roles), do: []
  defp candidates(_wait, roles), do: for(%{may_answer: true} = role <- roles, do: role.user_id)

  # Every role in the project of the card's run, or of its workflow for a level card.
  defp roles(%{run_id: run_id} = wait) when is_binary(run_id),
    do: roles_where(wait, expr(exists(project.workflows, exists(runs, id == ^run_id))))

  defp roles(%{workflow_id: workflow_id} = wait) when is_binary(workflow_id),
    do: roles_where(wait, expr(exists(project.workflows, id == ^workflow_id)))

  defp roles(_wait), do: []

  defp roles_where(wait, filter) do
    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(^filter)
    |> Ash.Query.select([:user_id, :role, :may_answer, :raise_to])
    |> Ash.read!(tenant: wait.site_id, authorize?: false)
  end

  @doc "The sentence of who may answer a card, from what it names."
  @spec who(map()) :: String.t()
  def who(%{asked: asked}) do
    asked
    |> Enum.map(&name/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.join("; ")
  end

  defp name("role:" <> role),
    do:
      plain("default", gettext_noop("Anyone in the project who is at least {$role}"), role: role)

  defp name("permission:" <> permission),
    do: plain("default", gettext_noop("Anyone with {$permission}"), permission: permission)

  defp name("user:" <> _id), do: gettext("One named person")
  defp name(_other), do: nil
end
