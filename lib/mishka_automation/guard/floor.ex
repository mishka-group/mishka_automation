# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Floor do
  @moduledoc """
  What a run may still do by itself once a step read words from outside (#390, ADR 0100): the marks of
  `MishkaAutomation.Guard.Words` take rights away, whatever the words say, and only a person gives them back.

  | What read them | What holds |
  |---|---|
  | a model step with no tools | it runs |
  | an agent step with tools | it runs, and reads what whoever asked may read (`MishkaAutomation.Guard.Visitor`); each tool that changes something or reaches outside the site asks a person, at every level |
  | a step that changes the site and can be taken back | its level decides |
  | a step that reaches outside the site, cannot be taken back or has a risk class | it asks a person, at every level |
  | a step that reads typed answers alone | its level decides: they have no mark |

  It is asked by the engine before a step (`way/4`), by an agent step before each call of a tool, and by the
  MCP hub's door for every call a run makes (`rules/1`, the source `:outside` of `MishkaAutomation.Hub.Rules`). It is
  only ever stricter: a tool a rule lets run alone asks, and one that is Never stays so.

  ## What lifts it

    * **An approval on the way that showed the very values** the step takes from outside (`shown?/3`), or
      whose card listed the write itself (`MishkaAutomation.Engine.CoveredWrites`).
    * **"I read it, go on"** on the card of such a step or tool (`vouched/2`): the person read those words, so the rest
      of this run goes by its level. It holds for the marks the card named, in this run alone; words the step
      that brought them fetches again are new ones. The marks stay, so a run this one starts asks again.

  Nothing here asks a query, and a run without marks is not looked at.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Hub.Rule
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.Trust.Gate

  @doc """
  The marks of `marks` nobody vouched for. So many marks that some may be left out (`MishkaAutomation.Guard.Words.full?/1`)
  are never vouched for.

      iex> MishkaAutomation.Guard.Floor.unread([%{"door" => "webhook"}], nil)
      [%{"door" => "webhook"}]
  """
  @spec unread([Words.mark()], [Words.mark()] | nil) :: [Words.mark()]
  def unread(marks, vouched),
    do: if(Words.full?(marks), do: marks, else: marks -- (vouched || []))

  @doc "The marks nobody vouched for of the step a write or a call comes from, by its `origin`."
  @spec of_origin(map() | nil) :: [Words.mark()]
  def of_origin(%{touched: marks} = origin), do: unread(marks, origin[:vouched])
  def of_origin(_no_marks), do: []

  @doc "Whether a step of `facts` (`MishkaAutomation.Trust.Gate.of/2`) asks a person once it read words from outside."
  @spec holds?(Gate.facts()) :: boolean()
  def holds?(%{risk_class: class}) when is_binary(class), do: true
  def holds?(facts), do: Gate.kind(facts) in ["outside", "permanent"]

  @doc """
  What the gate does with a step of `facts` that read `marks` nobody vouched for, where its level alone says
  `way`: it asks unless a person saw the very values (`shown?`, called only then).
  """
  @spec way(way, Gate.facts(), [Words.mark()], (-> boolean())) :: way | :ask | :covered
        when way: nil | :alone | :covered | :ask
  def way(way, _facts, [], _shown?), do: way

  def way(way, facts, _marks, shown?) when way in [:alone, :covered] do
    case {holds?(facts), way} do
      {false, way} -> way
      {true, _way} -> if(shown?.(), do: :covered, else: :ask)
    end
  end

  def way(way, _facts, _marks, _shown?), do: way

  @doc """
  Whether the card of the approval step `human` showed every one of `paths` (`MishkaAutomation.Guard.Words.marked/2`) as
  it is now: it reads them itself, and none is the answer of a step that runs after the yes (`later`).
  """
  @spec shown?(map(), [String.t()], [String.t()] | :all) :: boolean()
  def shown?(_human, _later, :all), do: false

  def shown?(human, later, paths) do
    shown = Helpers.paths(human["settings"])
    Enum.all?(paths, &(&1 in shown and step_of(&1) not in later))
  end

  defp step_of(path) do
    case String.split(path, ".") do
      ["steps", id | _rest] -> id
      _of_the_run -> nil
    end
  end

  @doc """
  The vouched marks of a run's `data` with those a person just vouched for: `answer` is what the card answered,
  `"vouched"` the marks it named (`MishkaAutomation.Resources.Changes.EmitWaitEnded`).
  """
  @spec vouched(map(), map() | nil) :: map()
  def vouched(data, %{"answer" => "approved", "vouched" => [_one | _more] = marks}),
    do: Map.put(data, "vouched", Words.union(data["vouched"] || [], Words.from(marks)))

  def vouched(data, _no_vouch), do: data

  @doc "`data` once a step brought words anew, of the marks `brought`: they are not the ones a person read."
  @spec brought(map(), [Words.mark()] | nil) :: map()
  def brought(%{"vouched" => vouched} = data, [_one | _more] = brought),
    do: %{data | "vouched" => vouched -- brought}

  def brought(data, _nothing_new), do: data

  @doc """
  The marks vouched for where a cursor with `data` stands: its own, and in a branch those of its run's `data`
  (`runs`) too, but for what a step of the branch brought.
  """
  @spec vouched_at(map(), map() | nil) :: [Words.mark()]
  def vouched_at(data, nil), do: data["vouched"] || []

  def vouched_at(data, runs) do
    of_run = Enum.reject(runs["vouched"] || [], &is_map_key(data["steps"] || %{}, &1["step"]))
    Words.union(data["vouched"] || [], of_run)
  end

  @doc "The rules of a call of a run that read words from outside, by its `origin`: see \"What holds\"."
  @spec rules(map() | nil) :: [Rule.t()]
  def rules(origin) do
    case of_origin(origin) do
      [] ->
        []

      _marks ->
        [
          %Rule{
            tool: "*",
            cap: :ask,
            risks: [:outside, :permanent],
            source: :outside,
            line: gettext_noop("The run read words from outside the site.")
          }
        ]
    end
  end

  @doc """
  What a card adds when the floor is why it asks: the sentence that says so (`:why`) and that its person may
  say "I read it, go on" (`:may_vouch`). Empty for no marks. `of` is `:step` or `:agent`, whose next calls ask.
  """
  @spec card([Words.mark()], :step | :agent) :: map()
  def card(marks, of \\ :step)
  def card([], _of), do: %{}
  def card(_marks, of), do: %{why: why(of), may_vouch: true}

  defp why(:step),
    do:
      gettext(
        "It uses words that came from outside the site, and it reaches outside the site or cannot be taken back. So a person looks at it first, at every level."
      )

  defp why(:agent),
    do:
      gettext(
        "The agent read words that came from outside the site. So a person looks at each tool that changes something or reaches outside the site, at every level."
      )

  @doc "Why a run in memory ends at `step`: nobody can be asked there."
  @spec refused(String.t()) :: String.t()
  def refused(step) do
    plain(
      "default",
      gettext_noop(
        "\"{$step}\" would send on words that came from outside the site. A person looks at that first, and a memory run cannot wait for one. Make this workflow durable."
      ),
      step: step
    )
  end
end
