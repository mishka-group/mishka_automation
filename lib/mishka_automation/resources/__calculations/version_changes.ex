# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.VersionChanges do
  @moduledoc """
  What a `MishkaAutomation.Version` changed against the one before it, as the chips of a version
  card say (#56): steps added, removed and changed (by their id: a new name, type, settings or
  group), the triggers, and the pipes. The first version has every step added. The versions before
  are read in one query for every version being loaded, one more when a version that was never live
  (`MishkaAutomation.VersionShare`) stands between two that were, and a draft is compared the same way
  with `diff/2`.
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias MishkaAutomation.{PipeKind, Plugins, StepType}
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.{Answerers, Definition, Draft, OwnWords, Parts, RunsOn}

  # The parts `named/2` says under a kind of their own, and the edges, which follow from the pipes.
  @told ~w(steps groups triggers pipes edges meta)
  @by_name [:steps_added, :steps_removed, :steps_changed, :groups_changed, :ways_changed]
  # What a draft keeps of how it was made and drawn, which no run reads: where the canvas draws
  # things, how the workflow was started, the template it is from with the budgets and the sample
  # that came with it, and what a build marks of a step it filled itself.
  @drawn ["placed", "pipe_ids", "started", "template", "template_name", "budgets", "sample"] ++
           ["step_type_try", Draft.tried_mark(), RunsOn.mark(), Answerers.mark()]

  @impl true
  def load(_query, _opts, _context), do: [:workflow_id, :number, :definition]

  @impl true
  def calculate(versions, _opts, context) do
    first = versions |> Enum.map(&{&1.workflow_id, &1.number - 1}) |> read_at(context)
    before = first |> skipped(versions, context) |> read_at(context) |> Map.merge(first)

    Enum.map(versions, fn version ->
      between(at(before, version.workflow_id, version.number - 1), version.definition)
    end)
  end

  # The newest definition up to `number`.
  defp at(_before, _workflow_id, 0), do: nil

  defp at(before, workflow_id, number) do
    case before do
      %{{^workflow_id, ^number} => definition} -> definition
      _never_live -> at(before, workflow_id, number - 1)
    end
  end

  # Where the version before was never live, the numbers of those that were.
  defp skipped(first, versions, context) do
    gaps =
      for %{workflow_id: id, number: number} <- versions,
          number > 1,
          not is_map_key(first, {id, number - 1}),
          do: {id, number}

    case gaps do
      [] ->
        []

      gaps ->
        lived = lived(gaps, context)

        for {id, number} <- gaps,
            before = Enum.find(lived[id] || [], &(&1 < number)),
            uniq: true,
            do: {id, before}
    end
  end

  defp lived(gaps, context) do
    ids = gaps |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    MishkaAutomation.Version
    |> Ash.Query.filter(workflow_id in ^ids and not candidate)
    |> Ash.Query.select([:workflow_id, :number])
    |> Ash.Query.sort(number: :desc)
    |> Ash.read!(authorize?: false, tenant: context.tenant)
    |> Enum.group_by(& &1.workflow_id, & &1.number)
  end

  defp read_at([], _context), do: %{}

  defp read_at(pairs, context) do
    workflow_ids = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    numbers = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    MishkaAutomation.Version
    |> Ash.Query.filter(workflow_id in ^workflow_ids and number in ^numbers and not candidate)
    |> Ash.Query.select([:workflow_id, :number, :definition])
    |> Ash.read!(authorize?: false, tenant: context.tenant)
    |> Map.new(&{{&1.workflow_id, &1.number}, &1.definition})
  end

  @doc """
  `diff/2` of two versions as they are kept, each in the shape of today
  (`MishkaAutomation.Workflow.Definition.today/1`): a field that came with an update between them is
  no change.
  """
  @spec between(map() | nil, map()) :: [map()]
  def between(nil, now), do: diff(nil, now)
  def between(before, now), do: diff(Definition.today(before), Definition.today(now))

  @doc """
  What `now` changed against `before` (two definitions or drafts, `before` nil for the first): a
  list of `%{kind: kind, count: n}`, the kinds in a fixed order, a kind with nothing left out. A step
  a pipe's condition makes (`MishkaAutomation.Workflow.Draft.made?/1`) is the pipe's and is no step here.
  """
  @spec diff(map() | nil, map() | nil) :: [map()]
  def diff(before, now) do
    before = read(before)
    now = read(now)
    old = steps(before)
    new = steps(now)

    [
      steps_added: length(Map.keys(new) -- Map.keys(old)),
      steps_removed: length(Map.keys(old) -- Map.keys(new)),
      steps_changed: Enum.count(new, fn {id, step} -> old[id] && old[id] != step end),
      trigger_changed: count(before, now, ~w(triggers)),
      pipes_changed: count(before, now, ~w(pipes)),
      settings_changed: count(before, now, ~w(limits inputs metadata)),
      about_changed: count(before, now, ~w(meta))
    ]
    |> Enum.reject(fn {_kind, count} -> count == 0 end)
    |> Enum.map(fn {kind, count} -> %{kind: kind, count: count} end)
  end

  @doc """
  What `now` changed against `before` (two definitions, `before` nil for the first), by name: a
  list of `%{kind: kind, names: names}` in a fixed order, a kind with nothing left out. The steps
  are a person's own, by id (the steps `MishkaAutomation.Workflow.Draft.compile/2` makes are left
  out), and a step changed when it runs after another one of its group, or when anything but its place
  on the canvas did; the groups by key, their place left out; the pipes as a whole, the way they are
  drawn left out; the ways on of a step with outcomes of its own (a Classify step's labels) where one led
  nowhere before and now leads to a step both have, or to a group with a step both have, though no step
  and no pipe says so (`ways_changed`); the triggers; the limits, the inputs, the knowledge and
  whatever else it keeps (`settings_changed`); the name and description (`about_changed`). Steps and groups carry their
  names; the other kinds an empty list. `ways_changed` has its `ways` too, one entry a step and
  place: the outcomes (`on`) that lead there now (`to`, a name), or nowhere any more (`to` nil).
  `steps_changed` has its `looser` when there are any: the steps held less strictly than before,
  since they say less of themselves (`MishkaAutomation.Workflow.OwnWords.looser/2`) and their type
  does not say it; and its `stricter`, the steps that say more. So two that differ in anything a run or a reader of the canvas
  meets have a kind here, and `mark/1` is one number for "nothing differs". The Publish window and
  Compare read it.

  What a save writes in other words and means the same is no change: a field left out and an empty
  one, the group a trigger starts in when it is the first anyway, the step `compile/2` enters it by. Nor
  is the level, which is the workflow's own and changes without a publish.
  """
  @spec named(map() | nil, map() | nil) :: [
          %{
            required(:kind) => atom(),
            required(:names) => [String.t()],
            optional(:looser) => [String.t()],
            optional(:stricter) => [String.t()],
            optional(:ways) => [%{step: String.t(), on: [String.t()], to: String.t() | nil}]
          }
        ]
  def named(before, now) do
    for %{kind: kind, items: items} <- apart(before, now) do
      named = %{
        kind: kind,
        names: if(kind in @by_name, do: Enum.map(items, &named_as/1), else: [])
      }

      Map.merge(named, more(kind, items))
    end
  end

  defp more(:ways_changed, items), do: %{ways: Enum.flat_map(items, &ways/1)}

  defp more(:steps_changed, items) do
    looser = for {was, now} = item <- items, milder?(was, now), do: named_as(item)
    stricter = for {was, now} = item <- items, milder?(now, was), do: named_as(item)
    Map.reject(%{looser: looser, stricter: stricter}, fn {_which, names} -> names == [] end)
  end

  defp more(_kind, _items), do: %{}

  # What its type says anyway is no less for not being said by the step.
  defp milder?(was, now),
    do: OwnWords.looser(was, now) != [] and strictness(was) != strictness(now)

  defp strictness(step) do
    info =
      case Plugins.fetch(:step_types, step["type"]) do
        {:ok, module} -> Plugins.values(module)
        :error -> nil
      end

    step |> Gate.facts(info) |> Map.take([:effect, :publishes, :risk_class])
  end

  defp ways({old, new} = item) do
    come = for {on, to} <- new["ways"] || %{}, do: {to, on}
    gone = for {on, _to} <- old["ways"] || %{}, do: {nil, on}

    for {to, ons} <- Enum.group_by(come ++ gone, &elem(&1, 0), &elem(&1, 1)),
        do: %{step: named_as(item), on: Enum.sort(ons), to: to}
  end

  defp named_as({old, new}),
    do: with(item <- new || old, do: item["name"] || item["id"] || item["key"])

  @typedoc "One part before and now, nil where it was not there."
  @type item :: {map() | nil, map() | nil}

  @doc """
  What `named/2` names, each with the part itself before and now, in the one way of saying a thing the
  two are compared in: a step that runs after another one than before says so in its `"after"`, and a
  group a part stands in, or a pipe leads from or to, is said by its name. A step whose ways on changed
  (`:ways_changed`) has them in its `"ways"`, from each outcome to the name of the step it leads to. A
  kind with no item is a new order of the same parts.
  """
  @spec apart(map() | nil, map() | nil) :: [%{kind: atom(), items: [item()]}]
  def apart(before, now) do
    {before, now} = {read(before), read(now)}
    old = own_steps(before)
    new = own_steps(now)

    [
      steps_added: items(new, Map.keys(new) -- Map.keys(old), &{nil, &1}),
      steps_removed: items(old, Map.keys(old) -- Map.keys(new), &{&1, nil}),
      steps_changed: changed_steps(old, new),
      groups_changed: groups_changed(before, keyed(before, "groups"), keyed(now, "groups")),
      trigger_changed: listed_changed(before, now, "triggers", & &1["key"]),
      pipes_changed: listed_changed(before, now, "pipes", &{&1["from"], &1["to"]}),
      ways_changed: ways_changed({before, old}, {now, new}),
      settings_changed: map_changed(before, now, &Map.drop(&1, @told)),
      about_changed: map_changed(before, now, &(&1["meta"] || %{}))
    ]
    |> Enum.reject(fn {_kind, items} -> items == :same or items == [] end)
    |> Enum.map(fn
      {kind, :order} -> %{kind: kind, items: []}
      {kind, items} -> %{kind: kind, items: in_groups(items, group_names(before, now))}
    end)
  end

  defp group_names(before, now),
    do:
      for(
        %{"key" => key, "name" => name} <- list(before, "groups") ++ list(now, "groups"),
        into: %{},
        do: {key, name}
      )

  defp in_groups(items, names) do
    for {was, is} <- items, do: {in_group(was, names), in_group(is, names)}
  end

  defp in_group(nil, _names), do: nil

  defp in_group(item, names) do
    Enum.reduce(~w(group from to parent), item, fn field, item ->
      case item do
        %{^field => key} when is_map_key(names, key) -> %{item | field => names[key]}
        _none -> item
      end
    end)
  end

  @doc "One number for a definition: two that `named/2` finds no change between have the same one."
  @spec mark(map()) :: non_neg_integer()
  def mark(definition) do
    definition = read(definition)
    steps = own_steps(definition)

    :erlang.phash2({
      Map.new(steps, fn {id, step} -> {id, data(step)} end),
      after_which(steps, Map.keys(steps)),
      ways_on(definition, steps),
      definition |> keyed("groups") |> Map.new(fn {key, group} -> {key, data(group)} end),
      Map.drop(definition, ~w(steps groups edges))
    })
  end

  ## One way to say a thing

  defp read(nil), do: nil

  defp read(definition) do
    definition = definition |> filled() |> built(definition)
    first = Draft.start_group(definition["groups"] || [])

    definition
    |> each("triggers", &trigger(&1, first))
    |> each("groups", &Map.drop(&1, ~w(x y)))
    |> each("steps", &Map.delete(&1, "position"))
    |> each("pipes", &pipe/1)
    |> without("limits", ~w(level))
    |> without("metadata", @drawn)
  end

  # Only a draft that builds has edges, also where no step leads to another one.
  defp built(filled, %{"edges" => []}), do: Map.put(filled, "edges", [])
  defp built(filled, _definition), do: filled

  # What is empty says nothing: the builder writes it, a template leaves it out.
  defp filled(value) when is_map(value) and not is_struct(value) do
    value
    |> Enum.map(fn {key, value} -> {to_string(key), filled(value)} end)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp filled(value) when is_list(value), do: Enum.map(value, &filled/1)
  defp filled(value), do: value

  defp each(definition, key, fun) do
    case definition do
      %{^key => items} when is_list(items) -> Map.put(definition, key, Enum.map(items, fun))
      _none -> definition
    end
  end

  defp without(definition, key, dropped) do
    case Map.drop(definition[key] || %{}, dropped) do
      left when left == %{} -> Map.delete(definition, key)
      left -> Map.put(definition, key, left)
    end
  end

  # The main one has its key only once it is built.
  defp trigger(%{"key" => "trigger"} = trigger, first),
    do: trigger |> Map.delete("key") |> trigger(first)

  defp trigger(trigger, first),
    do: trigger |> Map.delete("entry") |> Map.put_new("group", first)

  defp pipe(%{"condition" => %{"value" => _asked}} = pipe),
    do: pipe |> Map.drop(~w(route tone)) |> pipe_kind()

  defp pipe(pipe), do: pipe |> Map.drop(~w(route tone condition)) |> pipe_kind()

  # A pipe written in code names no kind, which builds to the default; the builder writes the one it
  # reads from what the pipe holds. With an outcome to follow, that outcome says it all.
  defp pipe_kind(%{"kind" => kind} = pipe) when kind in ~w(always success failure) do
    case PipeKind.read_kind(Map.delete(pipe, "kind"), []) do
      read when read in ~w(success failure) -> Map.delete(pipe, "kind")
      "always" -> pipe
      read when kind == "always" -> %{pipe | "kind" => read}
      _other -> pipe
    end
  end

  defp pipe_kind(pipe), do: pipe

  ## The differences

  defp own_steps(definition) do
    definition
    |> list("steps")
    |> Enum.reject(&Draft.made?/1)
    |> indexed("id")
  end

  defp keyed(definition, list), do: definition |> list(list) |> indexed("key")

  defp indexed(items, key) do
    items
    |> Enum.with_index()
    |> Map.new(fn {item, at} -> {item[key], {at, item}} end)
  end

  defp changed_steps(old, new) do
    both = Enum.filter(Map.keys(new), &is_map_key(old, &1))
    was = after_which(old, both)
    is = after_which(new, both)

    new
    |> in_order(Enum.filter(both, &(data(old[&1]) != data(new[&1]) or was[&1] != is[&1])))
    |> Enum.map(fn {id, step} ->
      case was[id] == is[id] do
        true -> {data(old[id]), step}
        false -> {run_after(data(old[id]), was[id], old), run_after(step, is[id], new)}
      end
    end)
  end

  defp run_after(step, id, steps),
    do: Map.put(step, "after", (data(steps[id]) || %{})["name"] || id)

  # The step each of `ids` runs after in its group, those left out that only one side has.
  defp after_which(steps, ids) do
    ids
    |> Enum.sort_by(&elem(steps[&1], 0))
    |> Enum.group_by(&data(steps[&1])["group"])
    |> Enum.flat_map(fn {_group, ids} -> Enum.zip(ids, [nil | ids]) end)
    |> Map.new()
  end

  defp items(by_id, ids, pair), do: for({_id, item} <- in_order(by_id, ids), do: pair.(item))

  defp in_order(by_id, ids),
    do:
      ids
      |> Enum.sort_by(&elem(by_id[&1], 0))
      |> Enum.map(&{&1, data(by_id[&1])})

  defp groups_changed(nil, _old, _new), do: []

  defp groups_changed(_before, old, new) do
    keys = Enum.uniq(Map.keys(new) ++ Map.keys(old))
    changed = Enum.filter(keys, &(data(old[&1]) != data(new[&1])))

    for {key, _group} <- old |> Map.merge(new) |> in_order(changed),
        do: {data(old[key]), data(new[key])}
  end

  defp data(nil), do: nil
  defp data({_at, item}), do: item

  # The outcomes of the steps both have that led nowhere on one side and lead somewhere on the other,
  # though the place they lead to and the pipe they take are on both: only how a draft is built says so.
  # A step taken out or put in, and the way that ends or begins by it, is told as that step alone.
  defp ways_changed({%{"edges" => _} = before, old}, {%{"edges" => _} = now, new}) do
    {was, is} = {ways_on(before, old), ways_on(now, new)}
    kept = MapSet.intersection(MapSet.new(list(before, "pipes")), MapSet.new(list(now, "pipes")))
    {places, new_places} = {places(before, old), places(now, new)}
    stays = stays({before, old}, {now, new})

    both = for {id, ways} <- is, was[id] not in [nil, ways], do: id

    for {id, step} <- in_order(new, both),
        then = data(old[id]),
        gone = only(was[id], is[id], outcomes(step), {stays, kept}),
        come = only(is[id], was[id], outcomes(then), {stays, kept}),
        gone != [] or come != [],
        do: {with_ways(then, gone, places), with_ways(step, come, new_places)}
  end

  defp ways_changed(_none, _built), do: []

  # The ways of one side the other has not, though it has the outcome, the place and the pipe.
  defp only(ways, others, outcomes, {stays, pipes}) do
    for {on, {to, pipe}} <- ways,
        on in outcomes,
        not is_map_key(others, on),
        MapSet.member?(stays, to),
        pipe == nil or pipe in pipes,
        do: {on, to}
  end

  # The steps both have, and the groups that hold one of them on both sides, at any depth.
  defp stays({before, old}, {now, new}) do
    both = Enum.filter(Map.keys(new), &is_map_key(old, &1))

    before
    |> holding(old, both)
    |> MapSet.intersection(holding(now, new, both))
    |> MapSet.union(MapSet.new(both))
  end

  defp holding(definition, steps, ids) do
    groups = definition |> keyed("groups") |> Map.new(fn {key, group} -> {key, data(group)} end)

    for id <- ids,
        key <-
          data(steps[id])["group"]
          |> Stream.iterate(&(groups[&1] || %{})["parent"])
          |> Enum.take(map_size(groups)),
        key != nil,
        into: MapSet.new(),
        do: {:group, key}
  end

  defp with_ways(step, [], _places), do: step

  defp with_ways(step, ways, places),
    do: Map.put(step, "ways", Map.new(ways, fn {on, to} -> {on, places[to]} end))

  # The names of the steps and the groups, by what an edge or a pipe calls them.
  defp places(definition, steps) do
    steps = for {id, {_at, step}} <- steps, into: %{}, do: {id, step["name"] || id}

    for %{"key" => key} = group <- list(definition, "groups"),
        into: steps,
        do: {{:group, key}, group["name"] || key}
  end

  # Each step with outcomes of its own, and where each of them that leads somewhere leads: to a step
  # of a person or, where a step was made there, to its group; and by which pipe.
  defp ways_on(definition, steps) do
    pipes = list(definition, "pipes")
    from = definition |> list("edges") |> Enum.group_by(& &1["from"])

    for {id, {_at, step}} <- steps, own = outcomes(step), own != [], into: %{} do
      {id,
       for %{"on" => on} = edge <- from[id] || [], on in own, into: %{} do
         pipe = edge["pipe"] && Enum.at(pipes, edge["pipe"] - 1)
         {on, {place(edge["to"], pipe, steps), pipe}}
       end}
    end
  end

  defp place(to, _pipe, steps) when is_map_key(steps, to), do: to
  defp place(_made, %{"to" => group}, _steps), do: {:group, group}
  defp place(made, nil, _steps), do: {:group, made |> String.split(Parts.made()) |> hd()}

  defp outcomes(%{"type" => type} = step) when is_binary(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> StepType.own_outcomes(module, step["settings"])
      :error -> []
    end
  end

  defp outcomes(_step), do: []

  # The parts of a list by what tells one from another; two that say the same go in their order.
  defp listed_changed(nil, _now, _list, _key), do: :same

  defp listed_changed(before, now, list, key) do
    old = before |> list(list) |> Enum.group_by(key)
    new = now |> list(list) |> Enum.group_by(key)
    keys = Enum.uniq(Enum.map(list(now, list) ++ list(before, list), key))

    case {before[list] == now[list], Enum.flat_map(keys, &paired(old[&1] || [], new[&1] || []))} do
      {true, _none} -> :same
      {false, []} -> :order
      {false, items} -> items
    end
  end

  defp paired(old, new) do
    0..(max(length(old), length(new)) - 1)//1
    |> Enum.map(&{Enum.at(old, &1), Enum.at(new, &1)})
    |> Enum.reject(fn {was, is} -> was == is end)
  end

  defp map_changed(nil, _now, _part), do: :same

  defp map_changed(before, now, part) do
    case {part.(before), part.(now)} do
      {same, same} -> :same
      changed -> [changed]
    end
  end

  defp count(before, now, keys), do: if(flag(before, now, keys) == [], do: 0, else: 1)

  defp flag(nil, _now, _keys), do: []

  defp flag(before, now, keys),
    do: if(Enum.any?(keys, &(before[&1] != now[&1])), do: :changed, else: [])

  # The steps a person placed, as the version's own `step_count` counts them.
  defp steps(definition) do
    definition
    |> list("steps")
    |> Enum.reject(&Draft.made?/1)
    |> Map.new(&{&1["id"], Map.take(&1, ~w(name type settings group))})
  end

  defp list(%{} = map, key), do: Map.get(map, key, [])
  defp list(nil, _key), do: []
end
