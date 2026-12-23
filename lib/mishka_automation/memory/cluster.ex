# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Cluster do
  @moduledoc """
  How one cap of memory runs holds for every node together (#159, ADR 0049): each node owns a part
  of it, and one whose part is full borrows a free place of another node's.

  `share/2` gives this node's part of a cap. The parts of all the members add up to the cap, so the
  members together never pass it, and a node alone owns all of it. The places that do not divide
  go to other nodes for each key, so a cap of 1 of many workflows is not always the same node's.

  A start takes a place of its own node's part with one table write, as on one node. Only when
  that part is full does `borrow/3` ask the others, one after the other, for a place in theirs
  (`MishkaAutomation.Memory.Admission.lend/5`, run in a process of its own on that node: no
  process stands between the starts). A place lent counts on the lender until the run ends.
  When no node has one, the key is known as full for 25 ms, so a flood of refused starts does
  not become a flood of questions.

  The members are the nodes whose `MishkaAutomation.Memory.Keeper` was heard
  (`MishkaAutomation.Memory.Nodes`) and that are connected, this one always among them. The
  Keeper calls `refresh/0` when it hears a new one, when one goes and each second; the term is
  put only when they changed.

  What it does not promise: while nodes join, the runs already going stay, so for as long as those
  run there may be more than the cap, at most by what the older nodes hold over their new parts.
  Nodes that cannot see each other each hold the whole cap.

  ## Telemetry

    * `[:mishka_cms, :automation_memory, :cluster, :members]` when the members changed, with the
      measurement `:count` and the metadata `:members`.
    * `[:mishka_cms, :automation_memory, :cluster, :lent]` and `[…, :returned]` on the node that
      lends a place, with the measurement `:count` (1) and the metadata `:key` and `:borrower`.
  """

  alias MishkaAutomation.Memory.{Admission, Nodes}

  @term {__MODULE__, :members}
  @event [:mishka_cms, :automation_memory, :cluster]
  @full_ms 25
  @ask_ms 250

  @typedoc "What a cap is counted under, as `MishkaAutomation.Memory.Admission` keeps it."
  @type key :: tuple()

  @doc "The nodes the caps are shared among, by name."
  @spec members() :: [node()]
  def members, do: elem(term(), 2)

  @doc "Reads the members again, and keeps them when they changed."
  @spec refresh() :: :ok
  def refresh do
    connected = [node() | Node.list()]
    members = Enum.filter(connected, &(&1 == node() or Nodes.known?(&1))) |> Enum.sort()

    if members != members(), do: keep(members, length(members))
    :ok
  end

  defp keep(members, count) do
    :persistent_term.put(@term, {count, Enum.find_index(members, &(&1 == node())), members})
    :telemetry.execute(@event ++ [:members], %{count: count}, %{members: members})
  end

  @doc "The telemetry event `name` of this module, see the moduledoc."
  @spec event(:members | :lent | :returned) :: [atom()]
  def event(name), do: @event ++ [name]

  defp term, do: :persistent_term.get(@term, {1, 0, [node()]})

  @doc "This node's part of `cap` for `key`."
  @spec share(pos_integer(), key()) :: non_neg_integer()
  def share(cap, key) do
    {count, index, _members} = term()
    part(cap, key, count, index)
  end

  @doc """
  The part of `cap` for `key` that the node `index` of `count` nodes owns.

      iex> parts = for index <- 0..2, do: MishkaAutomation.Memory.Cluster.part(10, {:site, "a"}, 3, index)
      iex> Enum.sum(parts)
      10
      iex> MishkaAutomation.Memory.Cluster.part(10, {:site, "a"}, 1, 0)
      10
  """
  @spec part(pos_integer(), key(), pos_integer(), non_neg_integer()) :: non_neg_integer()
  def part(cap, _key, 1, 0), do: cap

  def part(cap, key, count, index) do
    extra = if rem(index + :erlang.phash2(key, count), count) < rem(cap, count), do: 1, else: 0
    div(cap, count) + extra
  end

  @doc """
  Asks the other members for a place of `key` in their part of `cap`: `{:ok, {node, ref}}` from
  the first that has one, else `:full`. `site_id` is the key's site.
  """
  @spec borrow(key(), pos_integer(), String.t()) :: {:ok, {node(), reference()}} | :full
  def borrow(key, cap, site_id) do
    case term() do
      {1, _index, _members} ->
        :full

      {count, index, members} ->
        case Admission.known_full?(key) do
          true -> :full
          false -> members |> owners(key, cap, count, index) |> ask(key, cap, site_id)
        end
    end
  end

  # The others that own a part, in no fixed order, so they are asked as often as each other.
  defp owners(members, key, cap, count, own) do
    for({member, index} <- Enum.with_index(members), index != own, do: {member, index})
    |> Enum.filter(fn {_member, index} -> part(cap, key, count, index) > 0 end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.shuffle()
  end

  defp ask(members, key, cap, site_id) do
    ref = make_ref()
    asked = [key, cap, site_id, node(), ref]

    case Enum.find(members, &(:rpc.call(&1, Admission, :lend, asked, @ask_ms) == true)) do
      nil ->
        Admission.full(key, @full_ms)
        :full

      lender ->
        {:ok, {lender, ref}}
    end
  end

  @doc "Gives the place `ref` back to the node that lent it. Waits for nothing."
  @spec give_back({node(), reference()}) :: true
  def give_back({lender, ref}), do: :rpc.cast(lender, Admission, :returned, [ref])
end
