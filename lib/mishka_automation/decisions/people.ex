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
  (`MishkaAutomation.Resources.Validations.MayAnswer.may?/2`). Read with no actor: who may answer
  is the card's rule, not the reader's.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Validations.MayAnswer
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @areas ["admin:dashboard:automation:decision", "admin:dashboard:automation:workflow"]

  @doc "The people of the card `wait`'s site who may answer it, but `except` (an id), by email."
  @spec may_answer(map(), String.t() | nil) :: [map()]
  def may_answer(wait, except \\ nil) do
    changeset = Ash.Changeset.new(wait) |> Ash.Changeset.set_tenant(wait.site_id)
    members = members(wait)

    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(site_id == ^wait.site_id)
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.filter(fn user ->
      user.id != except and
        (user.id in members or AccessPermissions.match?(user, %{}, permissions: @areas)) and
        MayAnswer.may?(changeset, user)
    end)
    |> Enum.sort_by(&to_string(&1.email))
  end

  defp members(%{run_id: nil}), do: []

  defp members(wait) do
    run_id = wait.run_id

    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(
      may_answer == true and exists(project.workflows, exists(runs, id == ^run_id))
    )
    |> Ash.Query.select([:user_id])
    |> Ash.read!(tenant: wait.site_id, authorize?: false)
    |> Enum.map(& &1.user_id)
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
    do: gettext("Anyone in the project who is at least %{role}", role: role)

  defp name("permission:" <> permission),
    do: gettext("Anyone with %{permission}", permission: permission)

  defp name("user:" <> _id), do: gettext("One named person")
  defp name(_other), do: nil
end
