# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Budgets.Cells do
  @moduledoc """
  What one budget row of Trust and budgets (#267) shows, worked out from the row the table read
  (`MishkaAutomation.Budget :rows`, with its `spent` and `name`): its name and kind, its icon and
  tile, "$38.20 / $60", the share spent and the warning mark, the state (On track, Near limit or
  Held, `MishkaAutomation.Spend.State`, with the runs that wait for room in it: "Held · 2 runs wait")
  with its colours, and the page it opens. Pure: no query.

  The template that draws it is `MishkaAutomationWeb.Templates.TrustBudgetRows`; the chips that
  keep the list to one kind are the table's hidden `scope` filter (`of_scope/3`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Spend
  alias MishkaAutomation.Spend.Page, as: Money
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.{PersonLink, Routes}

  @kinds ~w(workflow team project person)

  @states %{
    on_track: %{pill: "bg-[#edf7f1] text-[#177a53]", bar: "bg-[#5b57d6]"},
    near_limit: %{pill: "bg-[#fdf3dc] text-[#8a5a00]", bar: "bg-[#e0a23a]"},
    held: %{pill: "bg-[#fbeef1] text-[#a23a52]", bar: "bg-[#c8546d]"}
  }

  @tiles %{
    workflow: {"flow", "bg-[#eeedfb] text-[#4f4bcc]"},
    project: {"folder", "bg-[#eef1fb] text-[#3d55b8]"},
    team: {"bot", "bg-[#e9f6ef] text-[#177a53]"},
    person: {"user", "bg-[#fbf0e3] text-[#8a5a00]"},
    site: {"coin", "bg-[#eeedfb] text-[#4f4bcc]"}
  }

  @doc "The kinds a chip keeps the list to: `workflow`, `team`, `project`, `person`."
  @spec kinds() :: [String.t()]
  def kinds, do: @kinds

  @doc "The hidden `scope` filter of the budgets table: the rows of one kind, or all of them."
  @spec of_scope(Ash.Query.t(), term(), map()) :: Ash.Query.t()
  def of_scope(query, value, _assigns) when value in @kinds do
    scope = String.to_existing_atom(value)
    Ash.Query.filter(query, scope == ^scope)
  end

  def of_scope(query, _value, _assigns), do: query

  @doc "The column's own cell, for a table drawn without the template: the budget's name."
  @spec name(map()) :: Phoenix.LiveView.Rendered.t()
  def name(assigns) do
    assigns = assign(assigns, :name, name_of(assigns.record))

    ~H"""
    <span>{@name}</span>
    """
  end

  @doc """
  What a budget row shows: `:name`, `:kind` (its scope), `:period` ("a month", "a day"), `:icon` and `:tile`, `:spent` and `:cap`
  (dollars), `:text` ("$38.20 / $60", "no price / $60" when no price is known for what it called),
  `:uncounted` (`uncounted/1`), `:pct` (0 to 100), `:warn_at`, `:state` with its `:word`,
  `:pill` and `:bar` classes, and `:link` (`%{href:, tip:}`, nil for the site and for a person whose
  page `viewer` may not open).
  """
  @spec row(map(), map() | nil) :: map()
  def row(budget, viewer) do
    spent = spent(budget)
    state = Spend.state(budget, spent)
    {icon, tile} = Map.fetch!(@tiles, budget.scope)

    %{
      name: name_of(budget),
      kind: budget.scope,
      period: period_word(budget.period),
      icon: icon,
      tile: tile,
      spent: spent,
      cap: budget.cap,
      text: gettext("{$spent} / {$cap}", spent: spent_text(budget), cap: cap(budget.cap)),
      uncounted: uncounted(unpriced(budget)),
      pct: Money.pct(spent, budget.cap),
      warn_at: budget.warn_at,
      state: state,
      word: state |> state_word() |> waiting(waiting_runs(budget)),
      pill: @states[state].pill,
      bar: @states[state].bar,
      link: goes_to(budget, viewer)
    }
  end

  defp period_word(:day), do: gettext("a day")
  defp period_word(_month), do: gettext("a month")

  defp waiting_runs(%{waiting_runs: count}) when is_integer(count), do: count
  defp waiting_runs(_budget), do: 0

  defp waiting(word, 0), do: word

  defp waiting(word, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$state} · {$count} run waits}}\n* {{{$state} · {$count} runs wait}}",
        state: word,
        count: count
      )

  @doc "What a budget spent in its period, as the row read it: 0 when it was not loaded."
  @spec spent(map()) :: Decimal.t()
  def spent(%{spent: %Decimal{} = spent}), do: spent
  def spent(_budget), do: Decimal.new(0)

  @doc "What a budget spent as its rows and its form write it (`MishkaAutomation.Spend.Words`)."
  @spec spent_text(map()) :: String.t()
  def spent_text(budget), do: budget |> spent() |> Words.cost(unpriced(budget))

  @doc """
  What `budget` spent in its period, in sentences: "It has spent $25.00 so far this month.", and
  that calls with no known price do not count, when it has any.
  """
  @spec spent_sentence(map()) :: String.t()
  def spent_sentence(budget) do
    case {Words.unknown?(spent(budget), unpriced(budget)), unpriced(budget)} do
      {true, _calls} -> nothing_counted(budget.period) <> " " <> Words.not_counted()
      {false, 0} -> so_far(budget.period, spent_text(budget))
      {false, _calls} -> so_far(budget.period, spent_text(budget)) <> " " <> Words.not_counted()
    end
  end

  defp nothing_counted(:day),
    do: gettext("It has counted nothing so far today: the price of its calls is not known.")

  defp nothing_counted(_month),
    do: gettext("It has counted nothing so far this month: the price of its calls is not known.")

  defp so_far(:day, spent), do: gettext("It has spent {$spent} so far today.", spent: spent)

  defp so_far(_month, spent),
    do: gettext("It has spent {$spent} so far this month.", spent: spent)

  @doc "Whether some calls of `budget`'s period have no known price, so it cannot count them."
  @spec unpriced?(map()) :: boolean()
  def unpriced?(budget), do: unpriced(budget) > 0

  defp unpriced(%{unpriced_calls: calls}) when is_integer(calls), do: calls
  defp unpriced(_budget), do: 0

  @doc """
  What a budget says of its `calls` whose cost is not all known (`MishkaAutomation.Spend.Words`), which its cap cannot count;
  nil when there is none.
  """
  @spec uncounted(non_neg_integer()) :: String.t() | nil
  def uncounted(0), do: nil

  def uncounted(calls),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} call has no full cost (its model has no known price, or it was cut), so a budget cannot count it all.}}\n* {{{$count} calls have no full cost (their model has no known price, or they were cut), so a budget cannot count them all.}}",
        count: calls
      )

  @doc "What happens when a budget is reached (`at_limit`), in a few words."
  @spec at_limit(atom()) :: String.t()
  def at_limit(:cheaper), do: gettext("Cheaper model first, then stop")
  def at_limit(:hold), do: gettext("Stop and tell the owner")
  def at_limit(:ask), do: gettext("Ask with a card")

  @doc ~s(A cap as the rows write it: whole dollars without cents, "$60", else "$12.50".)
  @spec cap(Decimal.t()) :: String.t()
  def cap(%Decimal{} = cap) do
    case Decimal.equal?(Decimal.round(cap, 0), cap) do
      true -> Money.money(cap, 0)
      false -> Money.money(cap)
    end
  end

  @doc "The word of a state: On track, Near limit or Held."
  @spec state_word(Spend.State.t()) :: String.t()
  def state_word(:on_track), do: gettext("On track")
  def state_word(:near_limit), do: gettext("Near limit")
  def state_word(:held), do: gettext("Held")

  @doc ~s|The name of what a budget is for, with its kind: "Fix an issue", "Engineering, a project".|
  @spec name_of(map()) :: String.t()
  def name_of(%{scope: :site}), do: gettext("The site")
  def name_of(%{scope: :workflow} = budget), do: plain(budget) || gettext("A workflow")

  def name_of(%{scope: :project} = budget),
    do: gettext("{$name}, a project", name: plain(budget) || gettext("A project"))

  def name_of(%{scope: :person} = budget) do
    name =
      case plain(budget) do
        nil -> gettext("Someone")
        email -> MishkaAutomation.People.display(email)
      end

    gettext("{$name}, a person", name: name)
  end

  def name_of(%{scope: :team} = budget),
    do: gettext("{$name}, a team", name: plain(budget) || gettext("A team of bots"))

  @doc ~s|What a budget is for, without its kind: "Engineering", "Lena Fischer", "the site".|
  @spec short_name(map()) :: String.t()
  def short_name(%{scope: :site}), do: gettext("the site")

  def short_name(%{scope: :person} = budget) do
    case plain(budget) do
      nil -> gettext("this person")
      email -> MishkaAutomation.People.display(email)
    end
  end

  def short_name(budget), do: plain(budget) || gettext("this budget")

  defp plain(%{name: name}) when is_binary(name) and name != "", do: name
  defp plain(_budget), do: nil

  defp goes_to(%{scope: :workflow, scope_id: id}, _viewer),
    do: %{href: Routes.workflow_path(id, "trust"), tip: gettext("Open the workflow")}

  defp goes_to(%{scope: :team, scope_id: id}, _viewer),
    do: %{href: Routes.team_path(id), tip: gettext("Open the team")}

  defp goes_to(%{scope: :person, scope_id: id} = budget, viewer) do
    case PersonLink.path(id, plain(budget), viewer) do
      nil -> nil
      path -> %{href: path, tip: gettext("Open the person")}
    end
  end

  defp goes_to(%{scope: :project, scope_id: id}, _viewer),
    do: %{href: Routes.workflows_path(project: id), tip: gettext("Show its workflows")}

  defp goes_to(_budget, _viewer), do: nil
end
