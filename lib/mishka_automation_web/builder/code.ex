# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Code do
  @moduledoc """
  The workflow builder's code (#33): the draft as JSON, written by hand and read back.

  `code/2` is the draft exactly as `MishkaAutomationWeb.Builder.Document.save/2` writes it
  (`MishkaAutomationWeb.Builder.Document.to_draft/1`), `metadata` included, pretty-printed with a
  fixed key order, so pasting it back gives the same workflow. `from_code/3` reads it back:

    1. `Jason.decode/1`; text that is not JSON is one finding on the line where reading stopped;
    2. `MishkaAutomation.Workflow.Draft.builder/1`, the guarded shape the workflow keeps, whose
       errors name their group, step or pipe;
    3. the rules the canvas itself never breaks: every step type is installed, a step's settings
       the text changed build with the step type's own settings, and every loop has a cap. A ring
       of pipes none of which has `max_visits` is named on the pipe the text added that closes it,
       else on the pipe that goes back in the flow's order (groups in their order, pipes in
       theirs); the cap's range is `MishkaAutomation.Settings.Defaults.loop_ceiling/0`. A step the text
       adds (or whose type it changes) must be one the person's library offers
       (`MishkaCmsBuilderWeb.Live.KindParts.palette/2` with the editor's ctx), as a paste or a
       duplicate must, so a step type switched off for the site, or one another extension keeps
       from them, is not typed in;
    4. `MishkaAutomationWeb.Builder.Document.to_graph/1`, each group keeping its place; a group
       the text gives no place goes to the right of the groups that have one, each a column
       further, at the height of the highest. A group keyed as one of its steps opens under
       another key, which the builder page says in a toast
       (`MishkaAutomationWeb.Builder.Document.renamed_words/1`).

  What the text says and the canvas does not take over is never dropped in silence. The Code
  view's text is applied and the builder page says in a toast each such key with its reason
  (`left_out/2`): the workflow's level (`limits.level`), which is raised and lowered on its Trust
  tab and stays as the canvas holds it, a key of a step or a group its own place writes, such as a
  step's `level`, and what a step says of itself (`MishkaAutomation.Workflow.OwnWords`) where the text
  leaves it out or says less: a text only makes a step stricter. The code of one part is refused
  instead, on the key's line, as another
  `id` is.

  Every finding is a sentence with the line it is on (the line of its step's key, else of the step's `"id"`, its group's
  `"key"` or its pipe's `"from"` after `"pipes"`, found in the text) and the part of the canvas
  it names. A part is named by its id or key, or by its place from 1. Each line of the text is
  read with one fixed pattern, so no pattern is ever made from the text. The
  sentence never repeats the line: the builder's row says "Line 14" beside it. What
  the draft would not publish with (a step not set up yet, a group with no way in) is not a
  finding here: the canvas allows it while it is drawn, and the Checks tab lists it after Apply.

  `part_code/3` and `from_part_code/4` do the same for one chosen part, for the code drawer under
  the canvas: a step, a group, a pipe or a trigger as JSON, read back into the smallest ops
  (`rename`, `set_data`, `set_edge`, `place`) that make it so. A trigger node is its own start's
  entry in the draft's `triggers` (its node id is the start's key), whose `key` and `group` stay.

  `settings_code/1` and `from_settings_code/2` do it for one step's settings alone, for the run
  panel's Settings tab (`MishkaAutomationWeb.Builder.RunLog.Panel`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  alias MishkaAutomation.Plugins

  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepType.Page.Fields
  alias MishkaAutomation.Workflow.{Answerers, Draft, OwnWords, Readable, Trigger}
  alias MishkaAutomationWeb.Builder.{Document, TriggerPart, WorkflowKind}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Op
  alias MishkaCmsBuilderWeb.Live.KindParts

  @first ~w(id key name type group from to on label tone meta trigger inputs limits groups steps pipes)
  @air 330

  # Where a part hangs, which `left_out/2` leaves to the sentence of a group's new key.
  @hung ~w(group parent)

  @doc "The draft of `document` as pretty JSON, keys in a fixed order."
  @spec code(map(), map()) :: String.t()
  def code(document, _ctx), do: document |> Document.saved_draft() |> json()

  @doc """
  The document the Code view's `text` stands for, or every finding that stops it. `document` is
  the one on the canvas, so a step's settings the text left as they were are not checked again.
  """
  @spec from_code(String.t(), map(), map()) ::
          {:ok, map()} | {:error, [MishkaCmsCore.Builder.Kind.Document.finding()]}
  def from_code(text, document, ctx) when is_binary(text) do
    with {:ok, data} <- decode(text),
         {:ok, _built} <- shaped(data, text),
         current = Document.to_draft(document),
         :ok <- installed(data, text, current),
         :ok <- offered(data, text, current, ctx),
         :ok <- capped(data, text, current),
         {:ok, read} <- graph(data |> own_level(current) |> own_words(current), text) do
      say_renamed(data)
      data |> left_out(Document.to_draft(read)) |> say_left_out()
      {:ok, read}
    end
  end

  # The draft the canvas gets keeps the level it has: a save never changes it either
  # (`MishkaAutomation.Resources.Changes.SaveDraft`).
  defp own_level(%{"limits" => %{} = limits} = data, current) do
    case current["limits"]["level"] do
      nil -> data
      level -> Map.put(data, "limits", Map.put(limits, "level", level))
    end
  end

  defp own_level(data, _current), do: data

  defp own_words(%{"steps" => steps} = data, current) when is_list(steps) do
    held = Map.new(items(current, "steps"), &{&1["id"], &1})

    %{
      data
      | "steps" =>
          Enum.map(steps, &if(is_map(&1), do: OwnWords.held(&1, held[&1["id"]]), else: &1))
    }
  end

  defp own_words(data, _current), do: data

  @doc """
  What the draft `data` says that `drawn`, the draft the canvas holds after it, does not: one
  sentence a key, with why. Where a part hangs (its group, a pipe's ends) is not looked at: a group
  that got another key moves them, which is said on its own.
  """
  @spec left_out(map(), map()) :: [String.t()]
  def left_out(data, drawn) do
    own = unlike(data["limits"], drawn["limits"], ["level", "run_mode", "max_run_seconds"])

    Enum.map(own, &left_text(&1, drawn["limits"], :workflow, nil)) ++
      of_items(data, drawn, "steps", "id", :step) ++
      of_items(data, drawn, "groups", "key", :group)
  end

  defp of_items(data, drawn, list, id, part) do
    held = Map.new(items(drawn, list), &{&1[id], &1})

    for %{} = item <- items(data, list),
        now = held[item[id]],
        key <- unlike(item, now, Map.keys(item) -- [id | @hung]) ++ held(part, item, now),
        do: left_text(key, now, part, item["name"] || item[id])
  end

  # What a step says of itself and the text leaves out.
  defp held(:step, item, now),
    do: Enum.filter(OwnWords.keys(), &(item[&1] in [nil, ""] and now[&1] not in [nil, ""]))

  defp held(_part, _item, _now), do: []

  # The keys of `keys` the text gives a value the canvas does not have.
  defp unlike(%{} = said, %{} = now, keys) do
    Enum.filter(keys, fn key ->
      said[key] not in [nil, "", %{}, []] and ordered(said[key]) != ordered(now[key])
    end)
  end

  defp unlike(_said, _now, _keys), do: []

  defp left_text("level", now, :workflow, _name) do
    gettext(
      ~s("limits.level" stays {$level}: a level is raised and lowered on the workflow's Trust tab, never in the code.),
      level: now["level"]
    )
  end

  defp left_text("run_mode", _now, :workflow, _name) do
    gettext(
      ~s("limits.run_mode" is not taken over: how a workflow runs is set on its Settings tab.)
    )
  end

  defp left_text("max_run_seconds", _now, :workflow, _name) do
    gettext(
      ~s("limits.max_run_seconds" is not taken over: a person sets how long a run may take, beside the trigger or on the Settings tab.)
    )
  end

  defp left_text(key, %{} = now, :step, name) when key in ~w(effect publishes risk_class) do
    gettext(~s("{$key}" of "{$name}" stays {$value}: the code only ever makes a step stricter.),
      key: key,
      name: name,
      value: to_string(now[key])
    )
  end

  defp left_text(key, _now, part, name) do
    gettext(~s("{$key}" of "{$name}" is not taken over: {$why}),
      key: key,
      name: name,
      why: why_left(part, key)
    )
  end

  defp why_left(:step, "level"), do: gettext("a step has the level of its group.")

  defp why_left(:step, key) when key in ~w(pipe keep_rounds),
    do: gettext("publishing writes it, from the pipes.")

  defp why_left(:step, "position"), do: gettext("its place is its order in its group.")

  defp why_left(:pipe, "kind"), do: gettext("a pipe's kind is picked on its Pipe tab.")

  defp why_left(:group, "level"), do: gettext("a group's level is set on its Group tab.")

  defp why_left(:group, "place"),
    do: gettext("only a group inside another group has a place in it.")

  defp why_left(_part, _key), do: gettext("it is set in its own place on the canvas.")

  @said_at_once 3

  defp say_left_out([]), do: :ok

  defp say_left_out(sentences) do
    {said, more} = Enum.split(sentences, @said_at_once)

    more
    |> more_left_out()
    |> then(&(said ++ &1))
    |> Enum.join(" ")
    |> then(&MishkaCmsBuilderWeb.Live.KindHost.flash(:info, &1))
  end

  defp more_left_out([]), do: []

  defp more_left_out(more) do
    [
      gettext(
        ".input {$count :number}\n.match $count\none {{And 1 more key like these.}}\n* {{And {$count} more keys like these.}}",
        count: length(more)
      )
    ]
  end

  # A group the text keys as one of its steps opens under another key (`Document.to_graph/1`):
  # the builder page says which and why, so the rename is never silent.
  defp say_renamed(data) do
    case data |> Document.renamed_groups() |> Document.renamed_words() do
      nil -> :ok
      words -> MishkaCmsBuilderWeb.Live.KindHost.flash(:info, words)
    end
  end

  defp decode(text) do
    case Jason.decode(text) do
      {:ok, %{} = data} -> {:ok, data}
      {:ok, _other} -> {:error, [finding(gettext("The code is one JSON object, in \\{ \\}."), 1)]}
      {:error, %Jason.DecodeError{} = error} -> {:error, [not_json(text, error)]}
    end
  end

  defp not_json(text, %Jason.DecodeError{position: position, token: token}) do
    line = line_at(text, position)

    message =
      case {token, position >= byte_size(text)} do
        {nil, true} ->
          gettext("The code ends before it is closed. A closing bracket or quote is missing.")

        {nil, false} ->
          gettext("This is not JSON from here on. A word needs quotes, or a value is missing.")

        {token, _inside} ->
          gettext("A comma or a closing bracket is missing before {$token}.", token: token)
      end

    finding(message, line)
  end

  defp line_at(text, position) do
    text
    |> binary_part(0, min(position, byte_size(text)))
    |> String.split("\n")
    |> length()
  end

  defp shaped(data, text) do
    case Draft.builder(data) do
      {:ok, built} ->
        {:ok, built}

      {:error, errors} ->
        found =
          errors
          |> List.wrap()
          |> DraftChange.listed()
          |> Enum.map(&located(&1, data, text))
          |> Enum.uniq()

        {:error, found}
    end
  end

  defp located(%{"step" => step} = problem, data, text) do
    item = part_of(data, "steps", step, "id")
    id = item["id"] || to_string(step)
    name = item["name"] || id
    message = DraftChange.said(problem["message"], "steps", Map.put(item, "name", name), step)
    finding(message, key_line(text, line_of(text, "id", id), problem["field"]), {:node, id})
  end

  defp located(%{"pipe" => n, "group" => key} = problem, _data, text) when is_integer(n),
    do: finding(problem["message"], line_of(text, "key", key), {:container, key})

  defp located(%{"group" => group} = problem, data, text) do
    item = part_of(data, "groups", group, "key")
    key = item["key"] || to_string(group)
    name = item["name"] || key
    message = DraftChange.said(problem["message"], "groups", Map.put(item, "name", name), group)
    finding(message, line_of(text, "key", key), {:container, key})
  end

  defp located(%{"pipe" => n} = problem, data, text) when is_integer(n) do
    message = DraftChange.said(problem["message"], "pipes", nil, n)
    finding(message, pipe_line(text, n), {:edge, pipe_id(data, n)})
  end

  defp located(%{"trigger" => n} = problem, data, text) when is_integer(n) do
    message = DraftChange.said(problem["message"], "triggers", nil, n)
    key = data |> part_of("triggers", n, "key") |> Trigger.key(n)
    finding(message, line_of(text, "triggers", nil), key && {:node, key})
  end

  defp located(problem, _data, text) do
    [block | keys] = problem["field"] |> to_string() |> String.split(".")
    finding(problem["message"], line_in(text, block, List.last(keys)), nil)
  end

  # The line of `key` in the workflow's own `block`, or the block's own line.
  defp line_in(text, block, nil), do: line_of(text, block, nil)

  defp line_in(text, block, key) do
    with at when is_integer(at) <- line_of(text, block, nil) do
      rest = text |> String.split("\n") |> Enum.drop(at - 1) |> Enum.join("\n")
      at + (line_of(rest, key, nil) || 1) - 1
    end
  end

  defp part_of(data, list, n, _key) when is_integer(n),
    do: data |> items(list) |> Enum.at(n - 1) |> plain_map()

  defp part_of(data, list, id, key),
    do: data |> items(list) |> Enum.find(&(plain_map(&1)[key] == id)) |> plain_map()

  defp items(data, list) do
    case data[list] do
      items when is_list(items) -> items
      _none -> []
    end
  end

  defp plain_map(%{} = map), do: map
  defp plain_map(_other), do: %{}

  defp pipe_id(data, n) do
    case get_in(data, ["metadata", "pipe_ids"]) do
      ids when is_list(ids) -> Enum.at(ids, n - 1) || "p#{n}"
      _none -> "p#{n}"
    end
  end

  defp installed(data, text, current) do
    before = Map.new(current["steps"] || [], &{&1["id"], &1["settings"] || %{}})
    people = Answerers.of(data)

    steps =
      for %{} = step <- items(data, "steps"),
          message = step_problem(step, before, people),
          do: finding(message, line_of(text, "id", step["id"]), {:node, step["id"]})

    case steps ++ start_problems(data, text, current) do
      [] -> :ok
      found -> {:error, found}
    end
  end

  # As a step's: settings the text left as they were, or none yet, are asked on publishing.
  defp start_problems(data, text, current) do
    before = Enum.map(items(current, "triggers"), & &1["settings"])

    for {%{"settings" => %{} = settings} = trigger, n} <-
          Enum.with_index(items(data, "triggers"), 1),
        settings != %{} and settings not in before,
        {:error, errors} <- [Trigger.build(trigger)],
        problem <- errors |> List.wrap() |> DraftChange.listed(),
        do: located(Map.put(problem, "trigger", n), data, text)
  end

  defp offered(data, text, current, ctx) do
    kept = current |> items("steps") |> MapSet.new(&{&1["id"], &1["type"]})
    types = palette_types(ctx)

    found =
      for %{"type" => type} = step <- items(data, "steps"),
          not MapSet.member?(kept, {step["id"], type}),
          not MapSet.member?(types, to_string(type)),
          do:
            finding(
              gettext("Step \"{$name}\": a {$type} step cannot be added here.",
                name: step["name"] || step["id"],
                type: type
              ),
              line_of(text, "id", step["id"]),
              {:node, step["id"]}
            )

    case found do
      [] -> :ok
      found -> {:error, found}
    end
  end

  defp palette_types(%{actor: _actor} = ctx) do
    for {_tab, _label, entries} <- KindParts.palette(WorkflowKind, ctx),
        entry <- entries,
        type = entry.config[:type],
        into: MapSet.new(),
        do: to_string(type)
  end

  defp palette_types(_ctx), do: MapSet.new()

  defp step_problem(%{"type" => type} = step, before, people) do
    name = step["name"] || step["id"]
    settings = step["settings"] || %{}

    case Plugins.fetch(:step_types, type) do
      :error ->
        gettext(~s(Step "{$name}": the step type "{$type}" is not installed.),
          name: name,
          type: type
        )

      {:ok, _module} when settings == %{} ->
        nil

      {:ok, module} ->
        case Map.get(before, step["id"]) == settings do
          true -> nil
          false -> settings_problem(module, Answerers.fill(step, people)["settings"], name)
        end
    end
  end

  defp step_problem(_step, _before, _people), do: nil

  defp settings_problem(module, settings, name) do
    case Plugins.values(module).settings do
      nil ->
        gettext("Step \"{$name}\": this step type takes no settings.", name: name)

      settings_module ->
        case settings_module.builder(settings) do
          {:ok, _built} ->
            nil

          {:error, errors} ->
            settings_module
            |> Fields.refused(errors)
            |> Enum.map_join(" ", &refused_sentence(&1, labels(module)))
            |> then(&gettext("Step \"{$name}\": {$message}", name: name, message: &1))
        end
    end
  end

  defp labels(module),
    do: if(function_exported?(module, :labels, 0), do: module.labels(), else: %{})

  defp refused_sentence(%{field: nil, message: message}, _labels), do: message

  defp refused_sentence(%{field: field, message: message}, labels),
    do: Fields.sentence(Map.get(labels, field) || MishkaGervaz.Helpers.humanize(field), message)

  defp capped(data, text, current) do
    uncapped =
      data
      |> items("pipes")
      |> Enum.with_index(1)
      |> Enum.filter(fn {pipe, _n} -> uncapped?(pipe) end)

    next = Enum.group_by(uncapped, fn {pipe, _n} -> pipe["from"] end)
    leads = Map.new(next, fn {from, pipes} -> {from, Enum.map(pipes, &elem(&1, 0)["to"])} end)
    kept = current |> items("pipes") |> MapSet.new(&{&1["from"], &1["to"]})

    added =
      Enum.find(uncapped, fn {pipe, _n} ->
        not MapSet.member?(kept, {pipe["from"], pipe["to"]}) and
          Document.leads_to?(leads, pipe["to"], pipe["from"])
      end)

    roots = Enum.map(items(data, "groups"), &plain_map(&1)["key"]) ++ Map.keys(next)

    case added || back_pipe(next, roots) do
      nil ->
        :ok

      {pipe, n} ->
        message =
          gettext(
            ~s(Pipe {$n}: it goes back to "{$to}" and makes a loop with no cap. Give it "max_visits" from 2 to {$max}: the runs of its group, the first one counted.),
            n: n,
            to: pipe["to"],
            max: Defaults.loop_ceiling()
          )

        {:error, [finding(message, pipe_line(text, n), {:edge, pipe_id(data, n)})]}
    end
  end

  defp uncapped?(%{"from" => from, "to" => to} = pipe) when from != to,
    do: is_nil(pipe["max_visits"])

  defp uncapped?(_pipe), do: false

  defp back_pipe(next, roots) do
    roots
    |> Enum.reduce_while(%{}, fn root, done ->
      case walk(next, root, %{}, done) do
        {:ring, pipe} -> {:halt, {:ring, pipe}}
        {:done, done} -> {:cont, done}
      end
    end)
    |> case do
      {:ring, pipe} -> pipe
      _done -> nil
    end
  end

  defp walk(next, key, path, done) do
    case Map.has_key?(done, key) do
      true -> {:done, done}
      false -> walked(next, key, Map.put(path, key, true), done)
    end
  end

  defp walked(next, key, path, done) do
    next
    |> Map.get(key, [])
    |> Enum.reduce_while({:done, done}, fn {pipe, _n} = found, {:done, done} ->
      case Map.has_key?(path, pipe["to"]) do
        true -> {:halt, {:ring, found}}
        false -> went(walk(next, pipe["to"], path, done))
      end
    end)
    |> case do
      {:done, done} -> {:done, Map.put(done, key, true)}
      ring -> ring
    end
  end

  defp went({:ring, _pipe} = ring), do: {:halt, ring}
  defp went({:done, _done} = done), do: {:cont, done}

  defp graph(data, text) do
    attrs = data |> placed() |> Document.to_graph()

    case Graph.builder(attrs) do
      {:ok, graph} ->
        {:ok, Graph.dump(graph)}

      {:error, errors} ->
        found =
          errors
          |> List.wrap()
          |> Enum.map(fn error ->
            id = error[:id] || error[:value]

            finding(
              gettext(
                "Two parts of the workflow have the same id. Give every step, group and pipe its own."
              ),
              line_of(text, "id", id) || line_of(text, "key", id),
              nil
            )
          end)
          |> Enum.uniq()

        {:error, found}
    end
  end

  defp placed(data) do
    groups = items(data, "groups")

    case Enum.split_with(groups, &placed?/1) do
      {_set, []} ->
        data

      {set, _unset} ->
        right = set |> Enum.map(& &1["x"]) |> Enum.max(fn -> 40 - @air end)
        top = set |> Enum.map(& &1["y"]) |> Enum.min(fn -> 40 end)
        {groups, _x} = Enum.map_reduce(groups, right, &place(&1, &2, top))

        data
        |> Map.put("groups", groups)
        |> Map.update("metadata", %{"placed" => true}, &Map.put(plain_map(&1), "placed", true))
    end
  end

  defp placed?(%{"x" => x, "y" => y}) when is_integer(x) and is_integer(y), do: true
  defp placed?(_group), do: false

  defp place(%{} = group, x, top) do
    case placed?(group) do
      true -> {group, x}
      false -> {Map.merge(group, %{"x" => x + @air, "y" => group["y"] || top}), x + @air}
    end
  end

  defp place(group, x, _top), do: {group, x}

  @doc """
  The code of one part for the code drawer: a step, a group, a pipe or a trigger (its own entry
  in `triggers`), as the draft keeps it. `:none` when the part is not on the canvas.
  """
  @spec part_code(MishkaCmsCore.Builder.Kind.Document.target(), map(), map()) ::
          {:ok, String.t()} | :none
  def part_code(target, document, _ctx) do
    case marked_part(target, document) do
      nil -> :none
      item -> {:ok, item |> Readable.whole_part() |> json()}
    end
  end

  # The part with the stored values of the wrong kind it holds, under `"unread"`.
  defp marked_part(target, document) do
    draft = Document.marked_draft(document)
    part(aimed(target, draft), draft)
  end

  defp part({:trigger, id}, draft), do: start_trigger(draft, id)

  defp part({:node, id}, draft),
    do: draft["steps"] |> Enum.find(&(&1["id"] == id)) |> drop("group")

  defp part({:container, key}, draft), do: Enum.find(draft["groups"], &(&1["key"] == key))

  defp part({:edge, id}, draft) do
    draft
    |> get_in(["metadata", "pipe_ids"])
    |> Enum.find_index(&(&1 == id))
    |> then(&(&1 && Enum.at(draft["pipes"], &1)))
  end

  defp part(_target, _draft), do: nil

  # A node that is a trigger is its start's entry in the draft's `triggers`, by its key.
  defp aimed({:node, id} = target, draft) do
    case start_trigger(draft, id) do
      nil -> target
      _trigger -> {:trigger, id}
    end
  end

  defp aimed(target, _draft), do: target

  defp start_trigger(draft, id) do
    (draft["triggers"] || [])
    |> Enum.with_index(1)
    |> Enum.find_value(fn {trigger, n} -> Trigger.key(trigger, n) == id && trigger end)
  end

  defp drop(nil, _key), do: nil
  defp drop(map, key), do: Map.delete(map, key)

  @doc """
  The ops that make the chosen part as `text` says, checked with the part's own guarded shape. A
  part's id and a step's type stay: other steps read a step by its id, and another type is
  another step.
  """
  @spec from_part_code(MishkaCmsCore.Builder.Kind.Document.target(), String.t(), map(), map()) ::
          {:ok, [map()]} | {:error, [MishkaCmsCore.Builder.Kind.Document.finding()]}
  def from_part_code(target, text, document, _ctx) do
    draft = Document.to_draft(document)
    target = aimed(target, draft)
    current = part(target, draft)

    with {:ok, data} <- decode(text),
         :ok <- present(current),
         {:ok, _built} <- part_shape(target, data, current, text),
         {:ok, ops} <- ops(target, data, current),
         :ok <- all_taken(target, data, drawn(document, ops), text) do
      {:ok, ops ++ mended(target, marked_part(target, document))}
    end
  end

  # The text was read without a fault, so what the part held of the wrong kind is gone from it.
  defp mended({kind, id}, %{"unread" => _kept}) when kind != :trigger,
    do: [%{"kind" => "set_data", "id" => id, "path" => ["unread"], "value" => nil}]

  defp mended(_target, _part), do: []

  # The draft once `ops` are made on the canvas.
  defp drawn(document, ops) do
    {:ok, graph} = Graph.builder(document)

    ops
    |> Enum.reduce(graph, fn params, graph ->
      with {:ok, op} <- Op.build(params),
           {:ok, next} <- Op.apply_to(op, graph) do
        next
      else
        # The editor refuses it with its own sentence.
        _refused -> graph
      end
    end)
    |> Graph.dump()
    |> Document.to_draft()
  end

  # A key the ops do not write is refused with why, on its line; a trigger is written whole.
  defp all_taken({:trigger, _id}, _data, _drawn, _text), do: :ok

  defp all_taken(target, data, drawn, text) do
    now = part(target, drawn) || %{}

    case unlike(data, now, Map.keys(data) -- ["tone"]) ++ held(part_word(target), data, now) do
      [] ->
        :ok

      keys ->
        {:error,
         for(
           key <- keys,
           do:
             finding(
               left_text(key, now, part_word(target), data["name"] || part_name(target)),
               line_of(text, key, nil) || 1
             )
         )}
    end
  end

  defp part_word({:node, _id}), do: :step
  defp part_word({:container, _key}), do: :group
  defp part_word({:edge, _id}), do: :pipe

  defp part_name({_kind, id}), do: id

  @doc """
  The settings of the step `node` as JSON, for the run panel's Settings tab: a step's own
  `settings`, a trigger's its start's.
  """
  @spec settings_code(Graph.Node.t()) :: String.t()
  def settings_code(node), do: node |> settings_of() |> json()

  @doc """
  The ops that make the step `node`'s settings what `text` says, for the run panel's Settings
  tab, or the findings that stop them. The text is one JSON object, built with the step type's
  own settings (a trigger's with its start's), as the code drawer and the Setup form's step type
  check them. The op is the Setup form's (`MishkaAutomation.Builder.Typed.ops/4`): `set_data` of
  `["settings"]`, of `["trigger", "settings"]` for a trigger; none when nothing changed.
  """
  @spec from_settings_code(Graph.Node.t(), String.t()) ::
          {:ok, [map()]} | {:error, [MishkaCmsCore.Builder.Kind.Document.finding()]}
  def from_settings_code(node, text) when is_binary(text) do
    with {:ok, data} <- decode(text),
         :ok <- settings_shape(node, data, text) do
      case ordered(data) == ordered(settings_of(node)) do
        true -> {:ok, []}
        false -> {:ok, [settings_op(node, data)]}
      end
    end
  end

  defp settings_of(node) do
    case TriggerPart.trigger?(node) do
      true -> TriggerPart.of_node(node)["settings"] || %{}
      false -> (node.data || %{}) |> stringified_keys() |> Map.get("settings") || %{}
    end
  end

  defp stringified_keys(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp settings_op(node, data) do
    path = if TriggerPart.trigger?(node), do: ["trigger", "settings"], else: ["settings"]
    %{"kind" => "set_data", "id" => node.id, "path" => path, "value" => data}
  end

  defp settings_shape(node, data, text) do
    case settings_module(node) do
      {:ok, nil} when data == %{} ->
        :ok

      {:ok, nil} ->
        {:error, [finding(gettext("This step takes no settings."), 1)]}

      {:ok, module} ->
        case module.builder(data) do
          {:ok, _built} -> :ok
          {:error, errors} -> {:error, settings_findings(errors, text)}
        end

      :error ->
        message =
          gettext("The step type \"{$type}\" is not installed.", type: node.type)

        {:error, [finding(message, 1)]}
    end
  end

  defp settings_module(node) do
    case TriggerPart.trigger?(node) do
      true ->
        {:ok, node |> TriggerPart.of_node() |> TriggerPart.settings_module()}

      false ->
        with {:ok, module} <- Plugins.fetch(:step_types, node.type),
             do: {:ok, Plugins.values(module).settings}
    end
  end

  defp settings_findings(errors, text) do
    errors
    |> List.wrap()
    |> DraftChange.listed()
    |> Enum.map(fn problem ->
      key = problem["field"] |> to_string() |> String.split(".") |> List.first()
      finding(problem["message"], line_of(text, key, nil) || 1)
    end)
    |> Enum.uniq()
  end

  defp present(nil),
    do: {:error, [finding(gettext("This part is no longer on the canvas."), nil)]}

  defp present(_current), do: :ok

  defp part_shape({:trigger, _id}, data, current, text) do
    with :ok <- kept(data, current, "key", current["key"], text),
         :ok <- kept(data, current, "group", current["group"], text),
         do: trigger_shape(data)
  end

  defp part_shape({:node, id}, data, current, text) do
    with :ok <- kept(data, current, "id", id, text),
         :ok <- kept(data, current, "type", current["type"], text),
         {:ok, built} <-
           built(
             MishkaAutomation.Workflow.Step.builder(Map.put(data, "group", current["group"])),
             1
           ),
         :ok <- installed(%{"steps" => [data]}, text, %{"steps" => [current]}) do
      {:ok, built}
    end
  end

  defp part_shape({:container, key}, data, current, text) do
    with :ok <- kept(data, current, "key", key, text),
         do: built(Draft.Group.builder(data), 1)
  end

  defp part_shape({:edge, _id}, data, current, text) do
    with :ok <- kept(data, current, "from", current["from"], text),
         :ok <- kept(data, current, "to", current["to"], text),
         do: built(Draft.Pipe.builder(data), 1)
  end

  defp trigger_shape(data) do
    case TriggerPart.settings_module(data) do
      nil ->
        trigger_type(data)

      module ->
        with {:ok, _type} <- trigger_type(data),
             do: built(module.builder(data["settings"] || %{}), 1)
    end
  end

  defp trigger_type(%{"type" => type}) when is_binary(type) do
    case type in MishkaAutomation.Workflow.Trigger.types() do
      true ->
        {:ok, type}

      false ->
        {:error,
         [finding(gettext("There is no way to start called \"{$type}\".", type: type), 1)]}
    end
  end

  defp trigger_type(_data), do: {:error, [finding(gettext(~s(The trigger needs its "type".)), 1)]}

  defp kept(data, current, key, value, text) do
    case Map.get(data, key, value) == value do
      true ->
        :ok

      false ->
        message =
          gettext(~s("{$key}" stays "{$value}" here. Other parts name it by it.),
            key: key,
            value: current[key] || value
          )

        {:error, [finding(message, line_of(text, key, nil) || 1)]}
    end
  end

  defp built({:ok, built}, _line), do: {:ok, built}

  defp built({:error, errors}, line) do
    found =
      errors
      |> List.wrap()
      |> DraftChange.listed()
      |> Enum.map(&finding(&1["message"], line))

    {:error, found}
  end

  defp ops({:trigger, id}, data, _current),
    do: {:ok, [%{"kind" => "set_data", "id" => id, "path" => ["trigger"], "value" => data}]}

  defp ops({:node, id}, data, current) do
    data = OwnWords.held(data, current)

    data_ops =
      for key <-
            ~w(settings timeout_seconds retry note sandbox fallback review) ++ OwnWords.keys(),
          Map.get(data, key) != Map.get(current, key),
          do: %{"kind" => "set_data", "id" => id, "path" => [key], "value" => Map.get(data, key)}

    {:ok, rename(id, data["name"], current["name"]) ++ data_ops}
  end

  defp ops({:container, key}, data, current) do
    data_ops =
      for field <- ~w(mode rules note),
          Map.get(data, field) != Map.get(current, field),
          do: %{
            "kind" => "set_data",
            "id" => key,
            "path" => [field],
            "value" => Map.get(data, field)
          }

    place =
      case {data["x"], data["y"]} do
        {x, y} when is_integer(x) and is_integer(y) ->
          moved(key, {x, y}, {current["x"], current["y"]})

        _unplaced ->
          []
      end

    {:ok, rename(key, data["name"], current["name"]) ++ data_ops ++ place}
  end

  defp ops({:edge, id}, data, current) do
    edge =
      for field <- ~w(on tone max_visits),
          Map.get(data, field) != Map.get(current, field),
          into: %{},
          do: {field, Map.get(data, field)}

    edge =
      case data["label"] != current["label"] or Map.has_key?(edge, "max_visits") do
        true -> Map.put(edge, "label", Document.pipe_label(data))
        false -> edge
      end

    edge_ops = if edge == %{}, do: [], else: [%{"kind" => "set_edge", "id" => id, "item" => edge}]

    data_ops =
      for {field, key} <- [
            {"label", "name"},
            {"condition", "condition"},
            {"script", "script"},
            {"language", "language"},
            {"at_cap", "at_cap"},
            {"keep_rounds", "keep_rounds"},
            {"route", "route"}
          ],
          Map.get(data, field) != Map.get(current, field),
          do: %{
            "kind" => "set_data",
            "id" => id,
            "path" => [key],
            "value" => Map.get(data, field)
          }

    {:ok, edge_ops ++ data_ops}
  end

  defp moved(_key, same, same), do: []
  defp moved(key, {x, y}, _was), do: [%{"kind" => "place", "id" => key, "x" => x, "y" => y}]

  defp rename(_id, same, same), do: []

  defp rename(id, name, _current) when is_binary(name),
    do: [%{"kind" => "rename", "id" => id, "label" => name}]

  defp rename(_id, _name, _current), do: []

  defp finding(message, line, target \\ nil), do: %{message: message, line: line, target: target}

  defp line_of(_text, _key, ""), do: nil

  defp line_of(text, key, value) do
    wanted = value && String.downcase(to_string(value))

    text
    |> String.split("\n")
    |> Enum.find_index(&pair?(&1, key, wanted))
    |> then(&(&1 && &1 + 1))
  end

  # The line of the key `field` ("steps.sandbox.mode") names in the step whose `"id"` is on
  # `id_line`: the lines about it that stand as deep are the step's own keys.
  defp key_line(_text, nil, _field), do: nil

  defp key_line(text, id_line, field) do
    keys = field |> to_string() |> String.split(".")
    {above, [own | below]} = text |> String.split("\n") |> Enum.split(id_line - 1)
    deep = depth(own)
    inside? = &(depth(&1) >= deep)

    before =
      above |> Enum.reverse() |> Enum.take_while(inside?) |> Enum.with_index(&{&1, -&2 - 1})

    later = below |> Enum.take_while(inside?) |> Enum.with_index(&{&1, &2 + 1})

    Enum.find_value(later ++ before, id_line, fn {line, away} ->
      depth(line) == deep and Enum.any?(keys, &pair?(line, &1, nil)) and id_line + away
    end)
  end

  defp depth(line), do: byte_size(line) - byte_size(String.trim_leading(line))

  defp pair?(line, key, wanted) do
    case Regex.run(~r/"([^"]+)"\s*:\s*(?:"((?:[^"\\]|\\.)*)")?/, line) do
      [_all, ^key | _rest] when is_nil(wanted) -> true
      [_all, ^key, found] -> String.downcase(found) == wanted
      _other -> false
    end
  end

  defp pipe_line(text, n) do
    with [{start, _length}] <- Regex.run(~r/"pipes"\s*:/, text, return: :index),
         rest = binary_part(text, start, byte_size(text) - start),
         [{at, _length}] <- rest |> scan(~r/"from"\s*:/) |> Enum.at(n - 1) do
      line_at(text, start + at)
    else
      _none -> nil
    end
  end

  defp scan(text, pattern), do: Regex.scan(pattern, text, return: :index)

  defp json(value), do: value |> ordered() |> Jason.encode!(pretty: true)

  defp ordered(%{} = map) when not is_struct(map) do
    pairs =
      map
      |> Enum.map(fn {key, value} -> {to_string(key), ordered(value)} end)
      |> Enum.sort_by(fn {key, _value} -> {rank(key), key} end)

    Jason.OrderedObject.new(pairs)
  end

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(value), do: value

  defp rank(key), do: Enum.find_index(@first, &(&1 == key)) || length(@first)
end
