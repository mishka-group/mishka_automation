# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.WhatChanged do
  @moduledoc """
  What differs between two definitions of a workflow, part by part and field by field, in the words a
  person reads: "Write the draft", its "Prompt", the text before and the text now.

  `told/2` takes `MishkaAutomation.Resources.Calculations.VersionChanges.apart/2` and who looks. An id is
  said by the name of what it points at, or that it is gone (`MishkaAutomation.Builder.NamedIds`),
  with one query a kind of thing, none when no id differs. A setting has the
  label its step type gives it (`c:MishkaAutomation.StepType.labels/0`). A value that is no text is said in
  words, a choice in the words its own form gives it, a long text is cut around the place where the two begin to differ, and a value under a name
  that reads like a secret is never shown (`MishkaAutomation.Engine.Lines.received/1`): the field is
  named, and `hidden?` is true.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{GroupSetup, NamedIds, StepGuard, WorkflowInputs}
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.{PipeKind, Plugins}
  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Triggers.TriggerForm
  alias MishkaAutomation.Workflow.OwnWords
  alias MishkaAutomation.Workflow.Page.MemoryLimitsForm
  alias MishkaAutomation.Workflow.Trigger.{Event, Webhook}

  @hidden "[hidden]"
  @most 240
  @lead 60

  @typedoc "One field: its label, its value before and now, nil where it had none."
  @type field :: %{
          label: String.t(),
          before: String.t() | nil,
          now: String.t() | nil,
          hidden?: boolean()
        }

  @typedoc """
  One part that differs: of which kind, how, its name when it has one, and its fields when it was changed.
  A start has its `starts` too: what starts the workflow before and now (`start_words/1`), nil where it was
  not there, and whether both are of one type.
  """
  @type change :: %{
          required(:kind) => atom(),
          required(:how) => :added | :removed | :changed | :order,
          required(:name) => String.t() | nil,
          required(:fields) => [field()],
          optional(:starts) => %{
            before: String.t() | nil,
            now: String.t() | nil,
            one_type?: boolean()
          }
        }

  @doc "The parts that differ, in the order of `VersionChanges.named/2`."
  @spec told([%{kind: atom(), items: [VersionChanges.item()]}], NamedIds.reader()) :: [change()]
  def told(apart, reader) do
    names = apart |> pointed_at() |> NamedIds.read(reader)

    for %{kind: kind, items: items} <- apart,
        change <- of_kind(kind, items, names),
        do: change
  end

  @doc """
  What `change` is, as a heading: "Step changed: Write the draft", "Its settings".

      iex> MishkaAutomation.Builder.WhatChanged.title(%{kind: :settings_changed, how: :changed, name: nil, fields: []})
      "Its settings"
  """
  @spec title(change()) :: String.t()
  def title(%{kind: :settings_changed}), do: gettext("Its settings")
  def title(%{kind: :about_changed}), do: gettext("Its name and description")

  def title(%{kind: :ways_changed, name: name}),
    do: gettext("Where the run goes after {$step}", step: name)

  def title(%{how: :order, kind: :pipes_changed}),
    do: gettext("The order its pipes are tried in")

  def title(%{how: :order}), do: gettext("The order of its starts")

  def title(%{how: :added, kind: kind, name: name}),
    do: gettext("{$part} added: {$name}", part: part_word(kind), name: name)

  def title(%{how: :removed, kind: kind, name: name}),
    do: gettext("{$part} removed: {$name}", part: part_word(kind), name: name)

  def title(%{how: :changed, kind: kind, name: name}),
    do: gettext("{$part} changed: {$name}", part: part_word(kind), name: name)

  defp part_word(:groups_changed), do: gettext("Group")
  defp part_word(:trigger_changed), do: gettext("Start")
  defp part_word(:pipes_changed), do: gettext("Pipe")
  defp part_word(_steps), do: gettext("Step")

  # The values that differ and may be an id, each with what its field points at.
  defp pointed_at(apart) do
    for %{kind: kind, items: items} <- apart,
        kind != :ways_changed,
        {%{} = before, %{} = now} <- items,
        path <- differing(before, now),
        of = pointed(path),
        side <- [before, now],
        value <- side |> at(path) |> List.wrap(),
        do: {of, value}
  end

  # A list of ids stands at its field, one of its rows at a place in it.
  defp pointed(path), do: path |> Enum.reverse() |> Enum.find(&is_binary/1) |> NamedIds.kind()

  defp of_kind(kind, [], _names), do: [%{kind: kind, how: :order, name: nil, fields: []}]

  defp of_kind(:trigger_changed = kind, items, names) do
    for {before, now} = item <- items do
      starts = %{
        before: before && start_words(before),
        now: now && start_words(now),
        one_type?: before["type"] == now["type"]
      }

      kind |> change(item, names) |> Map.put(:starts, starts)
    end
  end

  defp of_kind(kind, items, names), do: Enum.map(items, &change(kind, &1, names))

  defp change(kind, {nil, item}, _names),
    do: %{kind: kind, how: :added, name: name(kind, item), fields: []}

  defp change(kind, {item, nil}, _names),
    do: %{kind: kind, how: :removed, name: name(kind, item), fields: []}

  # A label that led nowhere ended the run there.
  defp change(:ways_changed, {before, now}, _names) do
    {was, is} = {before["ways"] || %{}, now["ways"] || %{}}

    fields =
      for on <- was |> Map.merge(is) |> Map.keys() |> Enum.sort() do
        %{
          label: gettext("When it ends with \"{$outcome}\"", outcome: PipeKind.name(on)),
          before: goes_on(was[on]),
          now: goes_on(is[on]),
          hidden?: false
        }
      end

    %{kind: :ways_changed, how: :changed, name: name(:ways_changed, now), fields: fields}
  end

  defp change(kind, {before, now}, names) do
    words = {plugins(kind), labels(kind, now), names}

    %{
      kind: kind,
      how: :changed,
      name: name(kind, now),
      fields: before |> differing(now) |> Enum.map(&field(&1, before, now, words))
    }
  end

  defp name(:trigger_changed, trigger), do: start(trigger)

  defp name(:pipes_changed, %{"from" => from, "to" => to}),
    do: gettext("{$from} to {$to}", from: from, to: to)

  defp name(kind, _all) when kind in [:settings_changed, :about_changed], do: nil
  defp name(_step_or_group, item), do: item["name"] || item["id"] || item["key"]

  @doc "What starts a workflow, in the words of its trigger type: \"Every day at 09:00\"."
  @spec start(map()) :: String.t() | nil
  def start(trigger) do
    with type when is_binary(type) <- trigger["type"],
         {:ok, module} <- Plugins.fetch(:trigger_types, type) do
      module.title(trigger["settings"] || %{})
    else
      _unknown -> trigger["type"]
    end
  end

  @doc """
  As `start/1`, in words alone: where the title of the type has to show a cron line, or the key of an event
  this server does not know, it is the title without it, "On a schedule". The name of a signal stays.
  """
  @spec start_words(map()) :: String.t() | nil
  def start_words(trigger) do
    {title, settings} = {start(trigger), trigger["settings"] || %{}}
    raw = for {key, "" <> value} <- settings, key != "name", shows?(title, value), do: key

    case raw do
      [] -> title
      keys -> start(Map.put(trigger, "settings", Map.drop(settings, keys)))
    end
  end

  defp shows?(title, value), do: code?(value) and String.contains?(title || "", value)

  @code [
    # The five fields of a cron line.
    ~r/\A[\d*\/,-]+(\s+[\da-z*\/,-]+){4}\z/i,
    # An id, wherever it stands.
    ~r/[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}/i,
    # A key, such as blog:post:published or not_empty, and one value of a run, {{input.title}}.
    ~r/\A[a-z]\w*(:\w+)+\z/,
    ~r/\A\w+_\w+\z/,
    ~r/\A\{\{[^{}]*\}\}\z/,
    ~r/\A(?=\S*\d)[\w-]{20,}\z/,
    # A list or a map, as it is stored.
    ~r/\A(\{"|\[["{\[])/
  ]

  @doc """
  Whether `value` is written for the machine and says nothing in a sentence: a cron line, an id, a key, a
  place in the run's data.

      iex> Enum.filter(["0 2 * * *", "blog:post:published", "Write 3 lines", "12:30"], &MishkaAutomation.Builder.WhatChanged.code?/1)
      ["0 2 * * *", "blog:post:published"]
  """
  @spec code?(String.t() | nil) :: boolean()
  def code?(nil), do: false
  def code?(value), do: Enum.any?(@code, &Regex.match?(&1, value))

  defp goes_on(nil), do: gettext("The run ends")
  defp goes_on(to), do: gettext("Goes on to {$step}", step: to)

  ## The fields

  # The paths to the values that differ, a map's by its names and a list of maps by its places.
  defp differing(before, now), do: before |> paths(now, []) |> Enum.map(&Enum.reverse/1)

  defp paths(same, same, _path), do: []

  defp paths(before, now, path) do
    case {keyed(before), keyed(now)} do
      {%{} = was, %{} = is} when was != %{} or is != %{} ->
        (Map.keys(is) ++ Map.keys(was))
        |> Enum.uniq()
        |> Enum.sort()
        |> Enum.flat_map(&paths(was[&1], is[&1], [&1 | path]))

      _a_value ->
        [path]
    end
  end

  # One side alone is shown whole, but for a map, whose fields each have a name.
  defp keyed(nil), do: %{}
  defp keyed(%{} = map) when not is_struct(map), do: map

  defp keyed([%{} | _more] = list),
    do: list |> Enum.with_index(1) |> Map.new(fn {item, at} -> {at, item} end)

  defp keyed(_value), do: nil

  # What a step says of itself, where nothing said means what its type says.
  defp field([key], before, now, _words) when key in ~w(effect publishes risk_class) do
    %{label: word(key), before: own(key, before[key]), now: own(key, now[key]), hidden?: false}
  end

  defp field(["type"], before, now, {plugins, _labels, _names}) when plugins != nil do
    {before, now} = {type(plugins, before["type"]), type(plugins, now["type"])}
    %{label: word("type"), before: before, now: now, hidden?: false}
  end

  defp field(path, before, now, {_plugins, labels, names}) do
    {was, is} = {before |> Lines.received() |> at(path), now |> Lines.received() |> at(path)}
    {before, now} = {said(path, was, names), said(path, is, names)}
    # Two texts that differ and are shown alike differ in a secret in the middle of them.
    hidden? =
      @hidden in [was, is] or
        (before == now and is_binary(now) and String.contains?(now, @hidden))

    {before, now} = if(hidden?, do: {nil, nil}, else: cut(before, now))
    %{label: label(path, labels), before: before, now: now, hidden?: hidden?}
  end

  defp type(_plugins, nil), do: nil

  defp type(plugins, key) do
    case Plugins.fetch(plugins, key) do
      {:ok, module} -> module.info().label
      :error -> key
    end
  end

  # What was picked in a form, in that form's words, and what an id points at by its name.
  defp said(path, value, names) when is_binary(value) do
    case path |> Enum.reverse() |> choices() |> List.keyfind(value, 1) do
      {words, _value} -> words
      nil -> named(pointed(path), value, names) || text(value)
    end
  end

  defp said(path, [_one | _more] = values, names) do
    case Enum.any?(values, &(named(pointed(path), &1, names) != nil)) do
      true -> Enum.map_join(values, ", ", &(named(pointed(path), &1, names) || text(&1)))
      false -> text(values)
    end
  end

  defp said(_path, value, _names), do: text(value)

  defp named(kind, value, names) when is_binary(value) do
    case {kind, NamedIds.id(value)} do
      {nil, nil} -> nil
      {nil, _id} -> NamedIds.gone(nil)
      {kind, _id} -> NamedIds.said(kind, value, names)
    end
  end

  defp named(_kind, _value, _names), do: nil

  # By the end of the path, the last name first.
  defp choices(["run_mode" | _in]),
    do: [{gettext("Durable"), "durable"}, {gettext("In memory"), "memory"}]

  defp choices(["on_full", "memory" | _in]), do: MemoryLimitsForm.full_options()

  defp choices(["type", at, "fields" | _in]) when is_integer(at), do: WorkflowInputs.types()
  defp choices(["mode", "sandbox"]), do: sandbox_modes()
  defp choices(["mode"]), do: GroupSetup.choices(:group_modes)
  defp choices(["review"]), do: StepGuard.reviews()
  defp choices(["missed", "settings"]), do: TriggerForm.missed_options()

  defp choices(["timezone", "settings"]),
    do: [{gettext("Same as the site"), SiteClock.same()}]

  defp choices(["verify", "settings"]), do: Webhook.verify_options(false)
  defp choices(["respond", "settings"]), do: Webhook.respond_options()
  defp choices(["own_changes", "settings"]), do: Event.own_changes_options()

  defp choices(["fallback", "settings"]),
    do: Event.fallback_options(:changeset) ++ GroupSetup.choices(:fallbacks)

  defp choices(["fallback" | _in]), do: GroupSetup.choices(:fallbacks)
  defp choices(["kind"]), do: GroupSetup.choices(:pipe_kinds)
  defp choices(_path), do: []

  defp sandbox_modes,
    do: [
      {gettext("As its step type does"), "record"},
      {gettext("Answer with my outcome"), "answer"},
      {gettext("Run it for real"), "run"}
    ]

  @doc """
  What the stored `step` says of itself beside its type (`MishkaAutomation.Workflow.OwnWords`), each
  in words a person reads: "It reaches outside the site".
  """
  @spec own_words(map()) :: [String.t()]
  def own_words(step) do
    for key <- OwnWords.keys(), value = OwnWords.take(step)[key] do
      case key do
        "publishes" -> gettext("It makes something public")
        "risk_class" -> gettext("Its risk class is {$class}", class: own(key, value))
        "effect" -> own(key, value)
      end
    end
  end

  defp own(_key, nothing) when nothing in [nil, ""], do: gettext("As its step type says")
  defp own("effect", "undoable"), do: gettext("It can be undone")
  defp own("effect", "outside"), do: gettext("It reaches outside the site")
  defp own("effect", "permanent"), do: gettext("It cannot be taken back")
  defp own("publishes", public?), do: text(public?)

  defp own("risk_class", key) do
    case Plugins.fetch(:risk_classes, key) do
      {:ok, class} -> class.info().label
      :error -> humanized(key)
    end
  end

  defp own(_key, value), do: text(value)

  defp at(value, []), do: value
  defp at(@hidden, _under), do: @hidden

  defp at(value, [key | rest]) do
    case keyed(value) do
      %{^key => found} -> at(found, rest)
      _none -> nil
    end
  end

  defp text(nil), do: nil
  defp text(true), do: gettext("yes")
  defp text(false), do: gettext("no")
  defp text(value) when is_binary(value), do: Lines.received_text(value)
  defp text(value) when is_integer(value) or is_float(value), do: to_string(value)

  defp text(values) when is_list(values) do
    case Enum.all?(values, &(is_binary(&1) or is_number(&1))) do
      true -> values |> Enum.join(", ") |> Lines.received_text()
      false -> JSON.encode!(values)
    end
  end

  defp text(value), do: JSON.encode!(value)

  # Both cut at the same place, a little before the first letter that differs.
  defp cut(before, now) do
    from = max(first_difference(before || "", now || "") - @lead, 0)
    {cut_from(before, from), cut_from(now, from)}
  end

  defp first_difference(before, now) do
    before
    |> String.graphemes()
    |> Enum.zip(String.graphemes(now))
    |> Enum.find_index(fn {was, is} -> was != is end)
    |> case do
      nil -> min(String.length(before), String.length(now))
      at -> at
    end
  end

  defp cut_from(nil, _from), do: nil

  defp cut_from(text, from) do
    from = if(String.length(text) <= @most, do: 0, else: from)
    kept = String.slice(text, from, @most)

    if(from > 0, do: "…", else: "") <>
      kept <> if(from + @most < String.length(text), do: "…", else: "")
  end

  ## Their labels

  defp labels(kind, %{"type" => type})
       when kind in [:steps_changed, :trigger_changed] and is_binary(type) do
    with {:ok, module} <- Plugins.fetch(plugins(kind), type),
         true <- function_exported?(module, :labels, 0) do
      Map.new(module.labels(), fn {name, label} -> {to_string(name), label} end)
    else
      _none -> %{}
    end
  end

  defp labels(_kind, _item), do: %{}

  defp plugins(:steps_changed), do: :step_types
  defp plugins(:trigger_changed), do: :trigger_types
  defp plugins(_kind), do: nil

  defp label(["settings", name | rest], labels) when is_binary(name),
    do: joined([labels[name] || humanized(name) | Enum.map(rest, &word/1)])

  # What a workflow keeps beside its parts, each said by itself; what an import or an extension put
  # there goes by its own name alone.
  defp label(["metadata", "cards", "answered_by" | _at], _labels),
    do: gettext("Who answers its cards")

  defp label(["metadata", "sandbox_first"], _labels),
    do: gettext("Try it in the sandbox first")

  defp label(["metadata" | path], _labels) do
    name = path |> Enum.reverse() |> Enum.find("", &is_binary/1)
    joined([gettext("Kept with it"), humanized(name)])
  end

  # A limit says itself what it is a limit of.
  defp label(["limits", "memory" | rest], _labels),
    do: joined([gettext("In memory") | Enum.map(rest, &word/1)])

  defp label(["limits", _one | _more] = path, _labels),
    do: path |> tl() |> Enum.map(&word/1) |> joined()

  defp label(["knowledge", _one | _more] = path, _labels),
    do: path |> tl() |> Enum.map(&word/1) |> joined()

  defp label(path, _labels), do: path |> Enum.map(&word/1) |> joined()

  defp joined(words), do: Enum.join(words, " · ")

  defp word(at) when is_integer(at), do: to_string(at)
  defp word("name"), do: gettext("Name")
  defp word("description"), do: gettext("Description")
  defp word("type"), do: gettext("Type")
  defp word("note"), do: gettext("Note")
  defp word("group"), do: gettext("Group")
  defp word("after"), do: gettext("Runs after")
  defp word("settings"), do: gettext("Settings")
  defp word("timeout_seconds"), do: gettext("Time limit (seconds)")
  defp word("max_run_seconds"), do: gettext("Time limit of a run (seconds)")
  defp word("max_steps"), do: gettext("Most step runs in one run")
  defp word("max_cost"), do: gettext("Most one run may spend (US dollars)")
  defp word("max_parallel"), do: gettext("Most branches at once")
  defp word("max_items"), do: gettext("Longest list")
  defp word("max_depth"), do: gettext("Most groups inside each other")
  defp word("max_branches"), do: gettext("Most branches in one run")
  defp word("step_seconds"), do: gettext("Time limit of a step (seconds)")
  defp word("loop_default"), do: gettext("Most rounds of a new loop")
  defp word("group_defaults"), do: gettext("Rules its groups start with")
  defp word("memory"), do: gettext("In memory")
  defp word("on_full"), do: gettext("When it is full")
  defp word("keep_failures"), do: gettext("Failures each server keeps")
  defp word("keep_failure_input"), do: gettext("A kept failure keeps the run's input")
  defp word("sample_every"), do: gettext("Write down one run in")
  defp word("step_events"), do: gettext("Each step sends its own event")
  defp word("reads"), do: gettext("Knowledge it reads")
  defp word("writes"), do: gettext("Knowledge it writes")
  defp word("run_mode"), do: gettext("How it runs")
  defp word("retry"), do: gettext("Tries")
  defp word("max_attempts"), do: gettext("Most tries")
  defp word("backoff_seconds"), do: gettext("Wait between tries (seconds)")
  defp word("sandbox"), do: gettext("In the sandbox")
  defp word("review"), do: gettext("Asks a person")
  defp word("ends_on"), do: gettext("A run may end here")
  defp word("fallback"), do: gettext("If it fails")
  defp word("checks"), do: gettext("Checks")
  defp word("mode"), do: gettext("How its steps run")
  defp word("level"), do: gettext("Level")
  defp word("budget"), do: gettext("Budget")
  defp word("inputs"), do: gettext("What it is started with")
  defp word("label"), do: gettext("Label")
  defp word("required"), do: gettext("Required")
  defp word("default"), do: gettext("Default")
  defp word("options"), do: gettext("Choices")
  defp word("kind"), do: gettext("Kind")
  defp word("fields"), do: gettext("Fields")
  defp word("limits"), do: gettext("Limits")
  defp word("knowledge"), do: gettext("Knowledge")
  defp word("effect"), do: gettext("What it does, said by the step itself")
  defp word("publishes"), do: gettext("Makes something public, said by the step itself")
  defp word("risk_class"), do: gettext("Its risk, said by the step itself")
  defp word("on"), do: gettext("Taken when")
  defp word("condition"), do: gettext("Condition")
  defp word("max_visits"), do: gettext("Most rounds")
  defp word(name), do: humanized(name)

  defp humanized(name), do: Phoenix.Naming.humanize(name)
end
