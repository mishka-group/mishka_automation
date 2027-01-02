# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Splits do
  @moduledoc """
  The groups a run leaves several ways at the same time (ADR 0109), read from a draft's pipes:
  `MishkaAutomation.Workflow.Draft` checks them (`errors/3`) and compiles them (`wired/2`).

  ```text
  Read ──at the same time──> Write ──> Check ──┐
    └────at the same time──> Translate ────────┴──> Publish
  ```

  Each pipe of a kind that splits (`MishkaAutomation.PipeKind.splits?/1`) out of a group is one **way**:
  the group it enters and every group that one leads to, up to the group where two or more ways come
  together, where they **meet**. A way that leads to no such group ends by itself.

  ## What a split may look like

  | `rule` | Refused |
  |---|---|
  | `ways_alone` | one such pipe alone |
  | `ways_beside` | another pipe onwards out of the same group; its failure paths and loops stay |
  | `ways_twice` | two ways that enter the same group |
  | `ways_meet` | a second group where ways meet |
  | `ways_entered` | a pipe into a way from outside it |
  | `ways_left` | a pipe out of a way to anything but where the ways meet |
  | `ways_inside` | a split in a way |

  ## How it compiles

  The group is followed by a made `fan_out` step, one branch for each way, and a made `join` step the
  ways end at, both in a group of their own (`MishkaAutomation.Workflow.Parts.ways_key/1`), since the
  split group may have such a pair already. The pipes that enter the meeting group from a way lead to
  the join, and the join leads to that group. When a way failed the group, the join takes the failure
  path of the split group.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{PipeKind, Plugins}
  alias MishkaAutomation.Workflow.{Definition, Draft, Parts}

  @failing ["error", PipeKind.any_failure()]

  @typedoc "One way: the place of its pipe (from 1), the group it enters and every group only it runs."
  @type way :: %{pipe: pos_integer(), first: String.t(), groups: MapSet.t(String.t())}

  @typedoc "The split out of `group`: its ways in the pipes' order, and where they meet, nil for nowhere."
  @type split :: %{group: String.t(), ways: [way()], meets: String.t() | nil}

  @doc """
  The splits of a draft with `pipes`, whose starts begin in the groups `starts`. One whose drawing is
  refused (`errors/3`) is read as far as it goes.
  """
  @spec all([Draft.Pipe.t()], [String.t()]) :: [split()]
  def all(pipes, starts) do
    pipes |> read(starts) |> Enum.map(&Map.take(&1, [:group, :ways, :meets]))
  end

  @doc """
  What is wrong with the splits of `pipes`: the place of the pipe it is said on, its `rule` (see the
  moduledoc) and a sentence. `names` holds each group's name by its key; a pipe of a group that is not
  there has its own error and is left out.
  """
  @spec errors([Draft.Pipe.t()], [String.t()], %{String.t() => String.t()}) :: [
          %{pipe: pos_integer(), rule: String.t(), message: String.t()}
        ]
  def errors(pipes, starts, names) do
    splits = read(pipes, starts, &(is_map_key(names, &1.from) and is_map_key(names, &1.to)))
    inside = for %{ways: ways} <- splits, way <- ways, group <- way.groups, do: group

    Enum.flat_map(splits, fn split ->
      alone(split, names) ++
        beside(split, names) ++
        if(split.group in inside, do: nested(split, names), else: drawn(split, names))
    end)
  end

  defp alone(%{group: group, ways: [%{pipe: n}]}, names) do
    [
      said(
        n,
        "ways_alone",
        plain(
          "default",
          gettext_noop(
            "Only one arrow out of {$group} says \"At the same time\". Draw a second one, or make this an ordinary arrow."
          ),
          group: names[group]
        )
      )
    ]
  end

  defp alone(_several, _names), do: []

  defp beside(%{group: group, pipes: pipes}, names) do
    for %{pipe: %{from: ^group} = pipe, n: n, is: :onwards} <- pipes do
      message =
        case pipe.condition do
          nil ->
            gettext_noop(
              "Out of {$group} the run already goes several ways at the same time. Make this arrow \"At the same time\" too, or take it away."
            )

          _condition ->
            gettext_noop(
              "Out of {$group} the run goes either all ways at the same time, or one way by a condition. For both, put a group with a \"Choose a path\" step first."
            )
        end

      said(n, "ways_beside", plain("default", message, group: names[group]))
    end
  end

  defp nested(%{group: group, ways: [%{pipe: n} | _more]}, names) do
    [
      said(
        n,
        "ways_inside",
        plain(
          "default",
          gettext_noop(
            "{$group} already stands in a way that runs at the same time as others, and a way cannot split again yet. Put the steps of both arrows in one group and set it to Together."
          ),
          group: names[group]
        )
      )
    ]
  end

  # The first thing wrong with where the ways go: what is said of the rest would only follow from it.
  defp drawn(split, names) do
    Enum.find_value(
      [&left/2, &twice/2, &second_meeting/2, &entered/2],
      [],
      fn rule ->
        case rule.(split, names) do
          [] -> nil
          errors -> errors
        end
      end
    )
  end

  defp left(%{ways: ways, before: before, pipes: pipes}, _names) do
    gone_back = for %{first: first, pipe: n} <- ways, MapSet.member?(before, first), do: n

    gone =
      for %{pipe: pipe, n: n} = at <- pipes,
          way = way_of(ways, pipe.from),
          leaves?(at, way, before),
          do: n

    for n <- gone_back ++ gone do
      said(
        n,
        "ways_left",
        gettext(
          "This arrow leaves its way. A way goes on only to its own groups, or to the group where the ways meet."
        )
      )
    end
  end

  # A pipe onwards never leads into another way (that is where the two meet), so only one that goes
  # back before the split leaves. A loop stays among its own groups, and another trigger's line is
  # joined after the ways met.
  defp leaves?(%{is: is, pipe: %{to: to}}, way, _before) when is in [:loop, :meet],
    do: not MapSet.member?(way.groups, to)

  defp leaves?(%{pipe: %{to: to}}, _way, before), do: MapSet.member?(before, to)

  defp twice(%{group: group, ways: ways}, names) do
    for {%{first: first, pipe: n}, at} <- Enum.with_index(ways),
        ways |> Enum.take(at) |> Enum.any?(&(&1.first == first)) do
      said(
        n,
        "ways_twice",
        plain(
          "default",
          gettext_noop(
            "Two ways out of {$group} lead straight to {$to}. Take one of them away, or put a group with a step of its own on each way."
          ),
          group: names[group],
          to: names[first]
        )
      )
    end
  end

  defp second_meeting(%{meetings: [meets | others], group: group} = split, names) do
    for other <- others, into = into_from_way(split, other) do
      said(
        into,
        "ways_meet",
        plain(
          "default",
          gettext_noop(
            "The ways out of {$group} already meet at {$meets}. Lead this arrow there too, or let the way end before it."
          ),
          group: names[group],
          meets: names[meets]
        )
      )
    end
  end

  defp second_meeting(_one_or_none, _names), do: []

  defp entered(%{ways: ways, pipes: pipes}, names) do
    splits = MapSet.new(ways, & &1.pipe)

    for %{pipe: pipe, n: n} <- pipes,
        n not in splits,
        way = Enum.find(ways, &(&1.first == pipe.to)) || way_of(ways, pipe.to),
        not MapSet.member?(way.groups, pipe.from) do
      said(
        n,
        "ways_entered",
        plain(
          "default",
          gettext_noop(
            "{$to} stands in a way that runs at the same time as others. Only arrows of that same way may lead into it."
          ),
          to: names[pipe.to]
        )
      )
    end
  end

  defp said(n, rule, message), do: %{pipe: n, rule: rule, message: message}

  defp way_of(ways, group), do: Enum.find(ways, &MapSet.member?(&1.groups, group))

  # The first pipe that leads into the group `to` from a group only one way runs.
  defp into_from_way(%{pipes: pipes, ways: ways}, to) do
    Enum.find_value(pipes, fn %{pipe: pipe, n: n, is: is} ->
      (pipe.to == to and is in [:onwards, :failure] and way_of(ways, pipe.from) != nil) && n
    end)
  end

  @typedoc """
  A draft's pipes with each split wired in: the `pipes` a run walks, each with its place; `onwards`, those without the
  ends of the ways that lead nowhere, which a group's own fallbacks are made from; and the `splits`.
  """
  @type wired :: %{
          pipes: [{Draft.Pipe.t(), pos_integer()}],
          onwards: [Draft.Pipe.t()],
          splits: [split()]
        }

  @doc """
  The pipes of a draft as its splits compile them. Without a split they are as they were.

    * the pipes of a split become one plain pipe into the split's own part (`Parts.ways_key/1`);
    * a pipe from a way into where the ways meet leads to the split's join (`Parts.meeting_key/1`), and
      one plain pipe leads from that join to the meeting group;
    * a way's group with no pipe onwards leads to the join too, so each way ends there.
  """
  @spec wired([Draft.Pipe.t()], [String.t()]) :: wired()
  def wired(pipes, starts) do
    splits = all(pipes, starts)
    numbered = Enum.with_index(pipes, 1)
    wires = Enum.map(splits, &wires(&1, numbered))

    onwards =
      Enum.flat_map(wires, & &1.made) ++
        Enum.flat_map(numbered, fn {pipe, n} ->
          Enum.find_value(wires, [{pipe, n}], & &1.moved[n])
        end)

    %{
      pipes: onwards ++ Enum.flat_map(wires, & &1.ends),
      onwards: Enum.map(onwards, &elem(&1, 0)),
      splits: splits
    }
  end

  defp wires(%{group: group, ways: [%{pipe: first} | _more] = ways, meets: meets}, numbered) do
    joins = Parts.meeting_key(group)
    out = for %{pipe: n} <- ways, into: %{}, do: {n, []}

    met =
      for {%{to: to} = pipe, n} <- numbered,
          to == meets,
          way_of(ways, pipe.from) != nil,
          into: %{},
          do: {n, [{%{pipe | to: joins}, n}]}

    on = for {pipe, _n} <- numbered, kind_of(pipe) in [:onwards, :split], do: pipe.from

    ends =
      for %{pipe: n, groups: groups} <- ways,
          last <- Enum.sort(groups),
          last not in on,
          do: {plain_pipe(last, joins), n}

    after_it = if meets, do: [{plain_pipe(Parts.ways_key(group), meets), first}], else: []

    %{
      moved: Map.merge(out, met),
      made: [{plain_pipe(group, Parts.ways_key(group)), first} | after_it],
      ends: ends
    }
  end

  defp plain_pipe(from, to), do: struct(Draft.Pipe, from: from, to: to, kind: "always")

  # Each split with what its checks read beside its ways: every pipe with its place and what it `is`,
  # the groups a run may pass `before` it, and every group where ways meet, the one they keep first.
  defp read(pipes, starts, known? \\ fn _pipe -> true end) do
    numbered =
      for {pipe, n} <- Enum.with_index(pipes, 1),
          known?.(pipe),
          do: %{pipe: pipe, n: n, is: kind_of(pipe)}

    numbered
    |> Enum.filter(&(&1.is == :split))
    |> Enum.uniq_by(& &1.pipe.from)
    |> Enum.map(&split(&1.pipe.from, numbered, starts))
  end

  defp split(group, numbered, starts) do
    forward =
      for %{pipe: pipe, is: is} <- numbered,
          is in [:onwards, :split, :failure],
          do: {pipe.from, pipe.to}

    before = before(group, forward, starts)
    after_it = Enum.reject(forward, fn {_from, to} -> MapSet.member?(before, to) end)

    reached =
      for %{pipe: %{from: ^group, to: first}, n: n, is: :split} <- numbered,
          do: %{pipe: n, first: first, groups: Definition.reach(after_it, [first])}

    shared = shared(reached)
    ways = Enum.map(reached, &%{&1 | groups: MapSet.difference(&1.groups, shared)})
    meetings = meetings(ways, shared, numbered, after_it)

    %{
      group: group,
      ways: ways,
      meets: List.first(meetings),
      meetings: meetings,
      before: before,
      pipes: numbered
    }
  end

  # The groups a run from a start may pass before it comes to `group`, itself among them.
  defp before(group, forward, starts) do
    passed =
      forward
      |> Enum.reject(&(elem(&1, 0) == group))
      |> Definition.reach(List.delete(starts, nil))

    leading = forward |> Enum.map(fn {from, to} -> {to, from} end) |> Definition.reach([group])
    passed |> MapSet.intersection(leading) |> MapSet.put(group)
  end

  defp shared(ways) do
    ways
    |> Enum.flat_map(&MapSet.to_list(&1.groups))
    |> Enum.frequencies()
    |> Map.filter(fn {_group, count} -> count > 1 end)
    |> Map.keys()
    |> MapSet.new()
  end

  # The groups several ways reach that a way itself leads into. The one the others come after is where
  # the ways meet; of two that no way puts in an order, the one drawn first.
  defp meetings(ways, shared, numbered, pairs) do
    entries =
      for %{pipe: pipe, is: is} <- numbered,
          is in [:onwards, :failure],
          MapSet.member?(shared, pipe.to),
          way_of(ways, pipe.from) != nil,
          uniq: true,
          do: pipe.to

    Enum.sort_by(entries, fn entry ->
      Enum.count(entries, &(&1 != entry and entry in Definition.reach(pairs, [&1])))
    end)
  end

  defp kind_of(pipe) do
    case Plugins.fetch(:pipe_kinds, pipe.kind || "always") do
      {:ok, kind} -> kind_of(pipe, kind)
      :error -> :onwards
    end
  end

  defp kind_of(pipe, kind) do
    cond do
      PipeKind.splits?(kind) -> :split
      PipeKind.back?(kind) or is_integer(pipe.max_visits) -> :loop
      PipeKind.meets?(kind) -> :meet
      pipe.on in @failing or kind.info().tone == "no" -> :failure
      true -> :onwards
    end
  end
end
