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
  answer it (`MishkaAutomation.Decisions.Audience.answering/1`, its MCP hub lock included). Read
  with no actor: who may answer is the card's rule, not the reader's.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query
  import Ash.Expr

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Knowledge.OwnCall
  alias MishkaAutomation.PlainWords
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.UserPermission

  @areas ["admin:dashboard:automation:decision", "admin:dashboard:automation:workflow"]

  @doc """
  The people of the card `wait`'s site who may answer it, but `except` (an id), by email, each
  with their id, address, name and site. One query, however many people the site has: the card
  finds who it waits for person first, and only they are asked whether they are a candidate.
  """
  @spec may_answer(map(), String.t() | nil) :: [map()]
  def may_answer(wait, except \\ nil), do: read(wait, except, [])

  @doc """
  The people the card's page shows under "Who may answer": those the card names (`user:<id>`)
  first, a master among them too, then the others of `may_answer/2`. One query.
  """
  @spec shown(map()) :: [map()]
  def shown(%{asked: asked} = wait) do
    named = ids(asked)
    wait |> read(nil, named) |> Enum.sort_by(&(&1.id not in named))
  end

  @doc "The ids of the people the card `wait` names one by one (`user:<id>`)."
  @spec named_ids(map()) :: [String.t()]
  def named_ids(%{asked: asked}), do: ids(asked)

  defp ids(asked),
    do: for("user:" <> id <- asked || [], {:ok, id} <- [Ecto.UUID.cast(id)], do: id)

  defp read(%{id: wait_id, site_id: site_id} = wait, except, named) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter((site_id == ^site_id or id in ^named) and ^Audience.answering(wait))
    |> but(except)
    |> Ash.Query.select([:id, :email, :name, :site_id])
    |> Ash.Query.calculate(
      :candidate,
      :boolean,
      expr(id in ^named or ^opens_decisions() or ^reached(wait_id))
    )
    |> Ash.Query.sort(email: :asc, id: :asc)
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.filter(& &1.calculations[:candidate])
  end

  defp but(query, nil), do: query
  defp but(query, except), do: Ash.Query.filter(query, id != ^except)

  @doc """
  Whether the account of a row of `MishkaCmsCore.Accounts.User` holds the decision or the workflow area
  of Automation, a master's too, as the CMS's checks match a held name: who may open the page Decisions and
  so answer a card that names them, as the policies of `MishkaAutomation.Wait`'s `:answer` ask first. It
  reads the grants themselves, as `MishkaAutomation.Decisions.Audience.holds/2` does: the account's own
  `permissions` leave out a master's when the reader acts in a site.
  """
  @spec opens_decisions() :: Ash.Expr.t()
  def opens_decisions do
    covering =
      @areas
      |> Enum.map(&AccessPermissions.covers_expr(expr(permission.name), &1))
      |> Enum.reduce(&expr(^&2 or ^&1))

    expr(exists(UserPermission, user_id == parent(id) and ^covering))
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

  @doc """
  `card` with the names of the people it asks, for `who/1`: `people` as
  `MishkaAutomation.People.by_id/2` read them for the page's reader, who may not see a master's.
  """
  @spec put_named(struct(), %{String.t() => %{name: String.t()}}) :: struct()
  def put_named(card, people),
    do:
      Ash.Resource.put_metadata(
        card,
        :named,
        Map.take(people, [acts_as(card) | named_ids(card)])
      )

  defp acts_as(card), do: (card.decision || %{})["acts_as"]

  # An agent's call about something only the person it acts as may read, now or when it asked.
  defp own?(%{purpose: :hub} = card),
    do: Map.get(card, :hub_lock) == :own or OwnCall.own_card?(card.decision)

  defp own?(_card), do: false

  @doc """
  The sentence of who may answer a card, from what it names. A person it names one by one goes by
  their name when the page read it (`put_named/2`), else "One named person". A call about something only
  the person it acts as may read (`MishkaAutomation.Knowledge.OwnCall`) is answered by them alone,
  whomever it asks.
  """
  @spec who(map()) :: String.t()
  def who(%{asked: asked} = card) do
    named = Ash.Resource.get_metadata(card, :named) || %{}

    case own?(card) do
      true -> own_person(card, named)
      false -> who(asked, named)
    end
  end

  # The one person who may say yes to a call about something of their own.
  defp own_person(card, named) do
    case named[acts_as(card)] do
      %{name: name} -> name
      _not_read -> (card.decision || %{})["own_of"] || gettext("The person this agent acts as")
    end
  end

  @doc """
  The same sentence from `asked` alone, a card's or a step's `answered_by`, with the people `named`
  by id (`MishkaAutomation.People.by_id/2`).
  """
  @spec who([String.t()], %{String.t() => %{name: String.t()}}) :: String.t()
  def who(asked, named) do
    asked
    |> Enum.map(&name(&1, named))
    |> Enum.reject(&is_nil/1)
    |> Enum.join("; ")
  end

  @doc """
  Who may answer a card its `asked` leaves out, or nil: people with full Automation answer every
  card of their site (`MishkaAutomation.Decisions.Audience.reads_all/1`), but a hub card, which
  asks for the rights of the person it acts as (of one that is theirs alone, that others can end it), and a sandbox try's, its starter's alone.
  """
  @spec others(map()) :: String.t() | nil
  def others(%{purpose: :hub} = card) do
    case own?(card) do
      true -> gettext("Others who answer such cards can only end it.")
      false -> nil
    end
  end

  def others(%{decision: %{"sandbox_for" => id}}) when is_binary(id), do: nil
  def others(%{asked: []}), do: nil
  def others(_card), do: gettext("People with full Automation may answer too.")

  defp name("user:" <> id, named) do
    case named do
      %{^id => %{name: name}} -> name
      _not_read -> gettext("One named person")
    end
  end

  defp name(asked, _named), do: name(asked)

  defp name("role:" <> role),
    do:
      plain("default", gettext_noop("Anyone in the project who is at least {$role}"), role: role)

  defp name("permission:admin:dashboard:automation:agents:write"),
    do: gettext("Anyone who may change the coding agents")

  defp name("permission:admin:dashboard:automation:decision"),
    do: gettext("Anyone who may answer decisions")

  defp name("permission:admin:dashboard:automation:workflow"),
    do: gettext("Anyone who may change workflows")

  defp name("permission:admin:dashboard:automation:knowledge:share"),
    do: gettext("Anyone who may share knowledge")

  defp name("permission:" <> permission),
    do:
      plain("default", gettext_noop("Anyone who holds \"{$permission}\""),
        permission: PlainWords.permission(permission)
      )

  defp name(_other), do: nil
end
