# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Parts do
  @moduledoc """
  The pieces a group mode (`MishkaAutomation.GroupMode`) compiles a group from, public so an
  extension's mode is a few lines over them: a chain of steps, a together part (a made `fan_out`
  step, every member, a made `join`), a for-each part (a made `for_each` step, the chain, a made
  `join`), and the made steps and edges themselves.

  A step made here has an id holding two underscores (`write__join`), which a person's step may
  not have, so `MishkaAutomation.Workflow.Draft.of/1` can tell it apart. Every step and edge carries
  the key of its group, so an error the Definition finds on it is shown on the group.

  A made step's name is what the run page, the log and the Control room trace show, so it says
  what the step is in the builder's words, after its group's name: "Check twice: start the
  branches at the same time", "Check twice: all branches finished" (or "Check twice: Done when
  (An expression)" for a group with its own Done when), "Pages: one run for each item" and
  "Pages: all items finished".
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]
  alias MishkaAutomation.{Plugins, StepType}

  @made "__"
  @ways "ways"
  @meeting "meeting"

  @doc "What a made step's id holds between its group's key and its own name."
  @spec made() :: String.t()
  def made, do: @made

  @doc """
  The group the made steps of the ways out of the group `key` stand in (`ways/3`). It is no group a
  person made: the split group may hold a `fan_out` and a `join` step of its own, and each fan-out
  finds its join by their group.
  """
  @spec ways_key(String.t()) :: String.t()
  def ways_key(key), do: key <> @made <> @ways

  @doc "What a pipe names to enter the join of the ways out of the group `key`."
  @spec meeting_key(String.t()) :: String.t()
  def meeting_key(key), do: key <> @made <> @meeting

  @doc """
  The group a person made that `key` stands for: the group its ways leave for a `ways_key/1`, `key`
  itself for any other.

      iex> MishkaAutomation.Workflow.Parts.group_of("read__ways")
      "read"
      iex> MishkaAutomation.Workflow.Parts.group_of("read")
      "read"
  """
  @spec group_of(String.t() | nil) :: String.t() | nil
  def group_of(key) when is_binary(key), do: String.replace_suffix(key, @made <> @ways, "")
  def group_of(nil), do: nil

  @doc "Whether the group `key` holds the made steps of a split (`ways_key/1`)."
  @spec ways?(String.t() | nil) :: boolean()
  def ways?(key), do: group_of(key) != key

  @doc "The part of a group with no members: nothing to enter or leave."
  @spec empty(map()) :: MishkaAutomation.GroupMode.part()
  def empty(group), do: %{key: group.key, steps: [], edges: [], entry: nil, exit: nil, on: "ok"}

  @doc """
  A member as a link of a part: a step is entered and left at itself, on the outcomes that go on
  (`goes_on/1`); a group sitting inside this one (its compiled part) is entered at its entry and left
  at its exit.
  """
  @spec link(map()) :: map()
  def link(%{entry: _entry, exit: _exit, steps: _steps} = part), do: part

  def link(step) do
    %{
      entry: step.id,
      exit: step.id,
      on: first_outcome(step),
      ons: goes_on(step),
      steps: [step],
      edges: []
    }
  end

  @doc """
  The edges from the link or part `from` to the step `to`, one for each outcome it goes on with
  (`ons/1`), in the group `key`.
  """
  @spec onwards(map(), String.t(), String.t()) :: [map()]
  def onwards(%{exit: exit} = from, to, key),
    do: Enum.map(ons(from), &edge(exit, to, &1, group: key))

  @doc "The outcomes a link or a part goes on with: its `ons`, or its `on` alone when it gives none."
  @spec ons(map()) :: [String.t()]
  def ons(%{ons: [_on | _more] = ons}), do: ons
  def ons(%{on: on}), do: [on]

  @doc "The members one after the other, each going on as `goes_on/1` says."
  @spec in_order(map(), [map()]) :: MishkaAutomation.GroupMode.part()
  def in_order(group, members) do
    links = Enum.map(members, &link/1)
    last = List.last(links)

    %{
      key: group.key,
      steps: Enum.flat_map(links, & &1.steps),
      edges: Enum.flat_map(links, & &1.edges) ++ link_chain(links, group.key),
      entry: hd(links).entry,
      exit: last.exit,
      on: last.on,
      ons: ons(last)
    }
  end

  @doc """
  Every member at once, after a made `fan_out` step, gathered by a made `join` step, named after
  its join rule unless it waits for every branch.
  """
  @spec together(map(), [map()], map()) :: MishkaAutomation.GroupMode.part()
  def together(group, members, join_settings \\ %{}) do
    links = Enum.map(members, &link/1)

    fan =
      made_step(
        group,
        "together",
        "fan_out",
        plain("default", gettext_noop("{$group}: start the branches at the same time"),
          group: group.name
        )
      )

    join =
      group
      |> made_step("join", "join", join_name(group, join_settings, :together))
      |> settings(join_settings)

    edges =
      Enum.flat_map(links, fn member ->
        [
          edge(fan.id, member.entry, "ok", group: group.key)
          | onwards(member, join.id, group.key)
        ]
      end)

    %{
      key: group.key,
      steps: [fan | Enum.flat_map(links, & &1.steps)] ++ [join],
      edges: Enum.flat_map(links, & &1.edges) ++ edges,
      entry: fan.id,
      exit: join.id,
      on: "ok"
    }
  end

  @doc """
  The ways out of `group`: a made `fan_out` step that starts each way at the same time, at the steps
  `entries` (each with the place of its pipe), and a made `join` step the ways end at, with the rules
  `join_settings`. Both stand in a group of their own (`ways_key/1`), and nothing leads from the one
  to the other here: a way is made of the draft's groups and pipes
  (`MishkaAutomation.Workflow.Splits`).
  """
  @spec ways(map(), [{String.t(), pos_integer()}], map()) :: MishkaAutomation.GroupMode.part()
  def ways(group, entries, join_settings) do
    own = %{key: ways_key(group.key), name: group.name}

    fan =
      made_step(
        own,
        "split",
        "fan_out",
        plain("default", gettext_noop("{$group}: start the ways at the same time"),
          group: group.name
        )
      )

    join =
      own
      |> made_step("join", "join", join_name(own, join_settings, :ways))
      |> settings(join_settings)

    %{
      key: own.key,
      steps: [fan, join],
      edges: for({entry, n} <- entries, do: edge(fan.id, entry, "ok", pipe: n)),
      entry: fan.id,
      exit: join.id,
      on: "ok"
    }
  end

  @doc """
  The members as a chain once for each item of the list at `items` (its path), or of the made
  step's settings `source` (`%{"items" => path}` or `%{"times" => count}`), gathered by a made
  `join` step.
  """
  @spec for_each(map(), [map()], String.t() | map() | nil, map()) ::
          MishkaAutomation.GroupMode.part()
  def for_each(group, members, source, join_settings \\ %{}) do
    each =
      group
      |> made_step(
        "each",
        "for_each",
        plain("default", gettext_noop("{$group}: one run for each item"), group: group.name)
      )
      |> Map.put(:settings, each_settings(source))

    join =
      group
      |> made_step("join", "join", join_name(group, join_settings, :for_each))
      |> settings(join_settings)

    links = Enum.map([each | members] ++ [join], &link/1)

    %{
      key: group.key,
      steps: Enum.flat_map(links, & &1.steps),
      edges: Enum.flat_map(links, & &1.edges) ++ link_chain(links, group.key),
      entry: each.id,
      exit: join.id,
      on: "ok"
    }
  end

  defp each_settings(%{} = source), do: source
  defp each_settings(items), do: %{"items" => items}

  defp link_chain(links, key) do
    links
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.flat_map(fn [from, to] -> onwards(from, to.entry, key) end)
  end

  # A join that waits for every branch says so; one with another join rule is named after the
  # group's Done when, so the journal's line of the join names the rule that decided
  # ("Teams: Done when (Enough approvals)").
  defp join_name(group, settings, mode) do
    case Plugins.fetch(:join_rules, Map.get(settings, "join") || "all") do
      {:ok, module} when module != MishkaAutomation.JoinRule.All ->
        plain("default", gettext_noop("{$group}: Done when ({$rule})"),
          group: group.name,
          rule: module.info().label
        )

      _all ->
        every(group, mode)
    end
  end

  defp every(group, :together),
    do: plain("default", gettext_noop("{$group}: all branches finished"), group: group.name)

  defp every(group, :ways),
    do: plain("default", gettext_noop("{$group}: all ways finished"), group: group.name)

  defp every(group, :for_each),
    do: plain("default", gettext_noop("{$group}: all items finished"), group: group.name)

  defp settings(step, settings) when settings == %{}, do: step
  defp settings(step, settings), do: Map.put(step, :settings, settings)

  @doc "A step the compiler makes for `group`: its id is the group's key, two underscores and `suffix`."
  @spec made_step(map(), String.t(), String.t(), String.t()) :: map()
  def made_step(group, suffix, type, name),
    do: %{id: group.key <> @made <> suffix, type: type, name: name, group: group.key}

  @doc """
  A made step that fails the run with the group's sentence: where a fallback with nowhere else to
  go leads.
  """
  @spec stop(map(), map()) :: %{steps: [map()], edges: [map()], entry: String.t()}
  def stop(group, _context) do
    step =
      group
      |> made_step(
        "stop",
        "caught",
        plain("default", gettext_noop("{$group}: stop"), group: group.name)
      )
      |> Map.merge(%{
        settings: %{"group" => group.name, "fail" => true},
        retry: %{"max_attempts" => 1}
      })

    %{steps: [step], edges: [], entry: step.id}
  end

  @doc "Edges joining `steps` one after the other, each going on as `goes_on/1` says."
  @spec chain([map()], String.t()) :: [map()]
  def chain(steps, key) do
    steps
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.flat_map(fn [from, to] -> from |> link() |> onwards(to.id, key) end)
  end

  @doc "An edge, with where it came from (`group:` or `pipe:`, `max_visits:`)."
  @spec edge(String.t(), String.t(), String.t(), keyword()) :: map()
  def edge(from, to, on, origin) do
    origin
    |> Map.new()
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.merge(%{from: from, to: to, on: on})
  end

  @doc """
  The outcomes of `step` the next step of its group runs after: for a type whose outcomes come from
  the step's own settings (`c:MishkaAutomation.StepType.outcomes_of/1`), every good one, so a Classify
  step goes on whichever label it picks; for any other, its type's first (a refusal, a false or
  "nothing found" goes on only by a pipe of its own). `ok` for a type that is not registered.
  """
  @spec goes_on(map()) :: [String.t()]
  def goes_on(step), do: step |> outcomes() |> elem(1)

  @doc """
  The outcome of `step` that stands for them all: its type's first when the step may end with it,
  else the first it goes on with (`goes_on/1`).
  """
  @spec first_outcome(map()) :: String.t()
  def first_outcome(step), do: step |> outcomes() |> elem(0)

  defp outcomes(%{type: type} = step) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         [first | _more] <- Plugins.values(module).outcomes do
      going(first, StepType.own_outcomes(module, Map.get(step, :settings)))
    else
      _unknown -> {"ok", ["ok"]}
    end
  end

  defp going(first, []), do: {first, [first]}
  defp going(first, own), do: {if(first in own, do: first, else: hd(own)), own}
end
