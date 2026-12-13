# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.People.Sample do
  @moduledoc """
  What People (#32) and one person (#62) draw from samples, because it needs AI steps, bots or
  coding agents, none of which Automation has yet: each person's spend and budget, the bots and
  who answers for them, and a person's own agent. Every value is shaped as the real one will be,
  so the pages do not change when it is real. Each function carries the `# TODO:` that says what
  makes it real, and `TODO.md` lists them under "People".

  A person's numbers are made from their id, so a person always shows the same ones.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Trust.Sample, as: TrustSample

  @doc """
  What `person` spent this month and their limit, in dollars: `%{spent:, cap:, pct:, warn?:}`.
  `warn?` once three quarters are used, as the design colours the bar.
  """
  # TODO: read the person's spend from the AI steps plugin's usage rows and their limit from the stored budgets
  @spec spend(map()) :: %{spent: float(), cap: number(), pct: non_neg_integer(), warn?: boolean()}
  def spend(%{id: id} = person) do
    seed = :erlang.phash2(id, 1000)
    cap = Enum.at([20, 40, 60, 80, 120], rem(seed, 5))
    runs = Map.get(person, :runs, 0)
    spent = Float.round(min(cap * 0.97, runs * 0.31 + rem(seed, 70) / 10), 2)
    pct = min(100, round(spent / cap * 100))

    %{spent: spent, cap: cap, pct: pct, warn?: pct >= 75}
  end

  @doc ~s("$12.40 of $40": the spend cell of the table.)
  @spec spend_text(map()) :: String.t()
  def spend_text(%{spent: spent, cap: cap}),
    do: gettext("{$spent} of {$cap}", spent: money(spent), cap: TrustSample.money(cap, 0))

  @doc "A sum in dollars, with cents."
  @spec money(number()) :: String.t()
  def money(value), do: TrustSample.money(value, 2)

  @doc "How many bots the site has, for the top number."
  # TODO: count the site's bots once Automation has bots
  @spec bot_count() :: non_neg_integer()
  def bot_count, do: 12

  @doc """
  "Bots act as accounts": four bots, each `%{key:, name:, initials:, tone:, did:, spend:, owner:}`,
  the owner one of `people` (the table's people), in turn.
  """
  # TODO: list the site's bots with their owners, wakes and spend once Automation has bots
  @spec bots([map()]) :: [map()]
  def bots(people) do
    owners = Enum.reject(people, &is_nil(&1.site_id))

    [
      {"editor", gettext("Editor bot"), "EB", :l,
       gettext("14 wakes today · asked a person 2 times"), 3.4},
      {"triage", gettext("Triage bot"), "TB", :b,
       gettext("31 wakes today · asked a person 1 time"), 1.95},
      {"watcher", gettext("Watcher"), "WA", :g, gettext("paused"), 0.4},
      {"translator", gettext("Translator"), "TR", :a,
       gettext("held with its team · the budget is reached"), 6.1}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{key, name, initials, tone, did, spend}, index} ->
      %{
        key: key,
        name: name,
        initials: initials,
        tone: tone,
        did: did,
        spend: money(spend),
        owner: if(owners == [], do: nil, else: Enum.at(owners, rem(index, length(owners))))
      }
    end)
  end

  @doc """
  "Bots they answer for": the bots of `bots/1` whose owner is `person`, each with its team.
  """
  # TODO: list the bots the person owns once Automation has bots
  @spec bots_of(map(), [map()]) :: [map()]
  def bots_of(person, people) do
    people
    |> bots()
    |> Enum.filter(&(&1.owner && &1.owner.id == person.id))
    |> Enum.map(&Map.put(&1, :team, gettext("Writer of Content team")))
  end

  @doc """
  "Usage this month" of one person: the three tiles and the bars of the last 14 days, from
  `spend/1`, their real runs (`runs`) and cards answered (`answered`).
  """
  # TODO: draw the person's daily spend and the steps on their own agent from the AI steps plugin's usage rows
  @spec usage(map()) :: map()
  def usage(person) do
    spend = spend(person)
    runs = Map.get(person, :runs, 0)
    agent? = agent(person) != nil

    %{
      spend: spend,
      limit: gettext("When it is reached: their runs wait and the owner is asked."),
      tiles: [
        %{value: Integer.to_string(runs), label: gettext("runs started")},
        %{
          value: Integer.to_string(if(agent?, do: round(runs * 0.3), else: 0)),
          label: gettext("steps on their own agent")
        },
        %{
          value: Integer.to_string(Map.get(person, :answered, 0)),
          label: gettext("cards answered")
        }
      ],
      days:
        Enum.map(
          [4, 6, 3, 7, 9, 5, 2, 3, 8, 10, 6, 7, 11, 8],
          &if(runs > 0, do: round(&1 * 4.2), else: 2)
        )
    }
  end

  @doc ~s("Own agent": the name of the person's paired machine, or nil.)
  # TODO: read the person's paired machine once the coding agents plugin pairs machines
  @spec agent(map()) :: String.t() | nil
  def agent(%{id: id}) do
    case rem(:erlang.phash2(id, 100), 3) do
      0 -> gettext("MacBook Pro · Claude Code")
      _other -> nil
    end
  end

  @doc "The words of the sample chip on a block, by what makes it real."
  @spec why(atom()) :: String.t()
  def why(:spend),
    do: gettext("Spend and budgets come with the AI steps plugin. These numbers are samples.")

  def why(:bots), do: gettext("Automation has no bots yet. These are samples.")

  def why(:agent),
    do: gettext("Own agents come with the coding agents plugin. This is a sample.")
end
