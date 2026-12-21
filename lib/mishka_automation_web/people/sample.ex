# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.People.Sample do
  @moduledoc """
  What People (#32) and one person (#62) draw from samples, because it needs bots or coding
  agents, which Automation has not yet: the bots and who answers for them, and a person's own
  agent. Spend is real (`MishkaAutomationWeb.People.Page.spend/2`). Every value is shaped as the real one will be,
  so the pages do not change when it is real. Each function carries the `# TODO:` that says what
  makes it real, and `TODO.md` lists them under "People".

  A person's numbers are made from their id, so a person always shows the same ones.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Trust.Sample, as: TrustSample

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
  def why(:bots), do: gettext("Automation has no bots yet. These are samples.")

  def why(:agent),
    do: gettext("Own agents come with the coding agents plugin. This is a sample.")
end
