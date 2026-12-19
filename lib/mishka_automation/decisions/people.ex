# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.People do
  @moduledoc """
  The people of a card (#30): who may answer it, for "Give it to someone else" ("Only people who
  may answer this kind of card are listed."), and the names its page shows.

  The candidates are the users of the card's site who hold the decision or the workflow area of
  Automation, and the members of the run's project the project's cards reach (`may_answer`; a
  level card has no run, so no members); the database keeps those the card's own rule lets
  answer it (`MishkaAutomation.Decisions.Audience.answering/2`, its MCP hub lock included). Read
  with no actor: who may answer is the card's rule, not the reader's.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query
  import Ash.Expr

  alias MishkaAutomation.Decisions.Audience

  @areas ["admin:dashboard:automation:decision", "admin:dashboard:automation:workflow"]

  @doc """
  The people of the card `wait`'s site who may answer it, but `except` (an id), by email, each
  with their id, address, name and site. One query, however many people the site has: the card
  finds who it waits for person first, and only they are asked whether they are a candidate.
  """
  @spec may_answer(map(), String.t() | nil) :: [map()]
  def may_answer(%{id: wait_id, site_id: site_id}, except \\ nil) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(site_id == ^site_id and ^Audience.answering(wait_id, site_id))
    |> but(except)
    |> Ash.Query.select([:id, :email, :name, :site_id])
    |> Ash.Query.calculate(:candidate, :boolean, expr(^area_holder() or ^reached(wait_id)))
    |> Ash.Query.sort(email: :asc, id: :asc)
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.filter(& &1.calculations[:candidate])
  end

  defp but(query, nil), do: query
  defp but(query, except), do: Ash.Query.filter(query, id != ^except)

  # Who holds the decision or the workflow area, as the CMS's checks match a held name.
  defp area_holder do
    covering =
      @areas
      |> Enum.map(&Audience.covers(expr(name), &1))
      |> Enum.reduce(&expr(^&2 or ^&1))

    expr(exists(permissions, ^covering))
  end

  # The members the project of the card's run sends its cards to; a level card has no run.
  defp reached(wait_id),
    do:
      expr(
        exists(
          MishkaAutomation.Wait,
          id == ^wait_id and
            exists(run.workflow.project.members, user_id == parent(parent(id)) and may_answer)
        )
      )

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
