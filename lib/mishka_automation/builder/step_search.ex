# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.StepSearch do
  @moduledoc """
  What an agent may build a workflow from, found by words (#323, the hub's `workflows.step_types`):
  the step types the workflow's site offers and the ways a workflow starts, each with the fields of
  its settings, so an op of `workflows.apply` (`MishkaAutomation.Builder.AgentOp`) is written once
  and right.

      StepSearch.search("send email approve", 1, %{site_id: site.id, actor: user})

  `step_types` holds ten a page, those the words fit best first (a word that fits few of them
  weighs more), or every one in the Library's order with no words. Each says its `type`, `name` and
  `what` it does, what it `changes`, whether it `waits`, the `outcomes` a pipe may follow besides
  `error`, which of them are `failures` (a failure pipe follows those), its `settings` and what it
  `gives` a later step, read as `{{steps.<id>.output.<name>}}`. `starts` holds the ways to start the
  words fit, or all of them; what a run started with is read as `{{input.<name>}}`. `every` names
  every step type there is with what it does, so nobody has to guess one: a type named in the words
  by its key comes first.

  A field of the settings (`MishkaAutomation.Builder.Typed.setup_keys/1`, what the canvas draws) says
  its `name`, its `label` where that says more, its `kind` where it is no text, whether it is
  `needed`, its `default`, its `help`, its `choices`, the pattern a text or each item of a list
  `fits`, its `most` and `least`, and for a list of rows what each row holds (`list_of`). A choice is
  the value to send, with its words where they say more. A long list of choices, such as the CMS
  tools a step may call or the events a workflow may start on, gives the ones the words fit best and
  how many there are (`choices_in_all`), so nobody takes the few it shows for all. A CMS tool says
  what it needs and what more it takes, a read what its `records_hold`, an event what it `hands` the
  run.

  The settings every step of a model takes and few set, such as `effort`, are named under `also`
  alone; a step type found by its key says them whole.

  An answer fits in what an Agent step reads of one tool (20,000 letters,
  `MishkaAutomation.AI.StepType.Agent.Tools`): the last step types of a page that would not are named
  under `left_out`, to be asked for by their keys.

  Reads no row but what the canvas reads for the same forms (the site's connections and channels).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.{Plugins, StepFamily, StepType, Tools, TriggerType}
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.StepType.{Output, ToolCall}
  alias MishkaAutomation.Triggers.Events
  alias MishkaAutomation.Workflow.Trigger
  alias MishkaCmsCore.Localized

  @page 10
  # Of the 20,000 letters an Agent step reads of an answer, with room for its frame.
  @letters 19_000
  @choices 6
  # Of the CMS events, a key each, and of the first of them the fields they hand on.
  @events 20
  @hands 5
  # The most fields told of the records a read hands on.
  @record_fields 25
  # What every step of a model hands on beside its answer, which no workflow is built from.
  @bookkeeping ~w(model fell_back usage card)
  # What every step of a model takes beside its question, seldom set.
  @seldom ~w(model_id effort max_tokens skills keep notes)
  @starts ~w(schedule webhook event signal manual)

  @typedoc "What a search answers."
  @type found :: %{
          total: non_neg_integer(),
          page: pos_integer(),
          pages: non_neg_integer(),
          step_types: [map()],
          left_out: [String.t()],
          starts: [map()],
          every: [String.t()]
        }

  @doc "The step types and the ways to start that fit `words`, page `page`, for `ctx` (`:site_id`, `:actor`)."
  @spec search(String.t() | nil, pos_integer(), %{site_id: String.t() | nil, actor: map() | nil}) ::
          found()
  def search(text, page, ctx) do
    words = words(text)
    modules = offered(ctx)
    {named, others} = Enum.split_with(modules, &named?(&1, text))
    ranked = named ++ best(others, words, &text(&1, words, ctx))
    total = length(ranked)

    step_types =
      ranked
      |> Enum.slice((page - 1) * @page, @page)
      |> Enum.map(&step_type(&1, &1 in named, words, ctx))

    fitting(step_types, %{
      total: total,
      page: page,
      pages: ceil(total / @page),
      starts: if(page == 1, do: starts(words, ctx), else: []),
      every: Enum.map(modules, &"#{Plugins.key(&1)}: #{&1.info().summary}")
    })
  end

  # The step types of the page that fit in one answer, best first, and the keys of the rest.
  defp fitting(step_types, found) do
    {told, _size} =
      Enum.flat_map_reduce(step_types, size(found), fn step_type, before ->
        size = before + size(step_type)
        if size > @letters, do: {:halt, size}, else: {[step_type], size}
      end)

    left_out = step_types |> Enum.drop(length(told)) |> Enum.map(& &1.type)
    Map.merge(found, %{step_types: told, left_out: left_out})
  end

  defp size(told), do: told |> JSON.encode!() |> byte_size()

  defp words(nil), do: []

  defp words(text), do: text |> tokens() |> Enum.filter(&(String.length(&1) > 2))

  defp named?(_module, nil), do: false

  defp named?(module, text),
    do: Plugins.key(module) in Regex.split(~r/[\s,;]+/, String.downcase(text), trim: true)

  # What the Library offers this person to add: a step the canvas makes itself (a trigger, a pipe) and
  # a script a person without the script permission may not write are not steps to add.
  defp offered(%{site_id: site_id, actor: actor}) do
    writer? = ScriptWriter.writer?(actor)

    site_id
    |> StepType.usable()
    |> Enum.reject(&(StepFamily.made?(&1.info()) or (&1 == StepType.Script and not writer?)))
  end

  # A step that calls a CMS tool fits as well as the best of its tools.
  defp text(ToolCall, words, ctx),
    do:
      ctx
      |> seen()
      |> best(words, &{&1.name, &1.summary})
      |> Enum.take(1)
      |> Enum.map_join(" ", &joined/1)
      |> own(ToolCall)

  defp text(module, _words, _ctx), do: own("", module)

  defp own(more, module) do
    info = module.info()
    asked_by = if function_exported?(module, :asked_by, 0), do: module.asked_by()
    {info.key, Enum.join([info.label, info.summary, Map.get(info, :family), asked_by, more], " ")}
  end

  # What the words fit, best first. A word counts for more the fewer items it fits, so "blog" weighs
  # more than "new", and twice in an item's own key. It fits a text that holds it as a word or the
  # start of one ("post", "posts").
  defp best(items, [], _text), do: items

  defp best(items, words, text) do
    stems = Enum.map(words, &stem/1)

    held =
      for item <- items,
          {key, words} = text.(item),
          key = held(key, stems),
          words = held(words, stems),
          key != [] or words != [],
          do: {item, key, Enum.uniq(key ++ words)}

    seen = held |> Enum.flat_map(&elem(&1, 2)) |> Enum.frequencies()
    weight = fn stem -> :math.log(1 + length(items) / Map.fetch!(seen, stem)) end

    held
    |> Enum.sort_by(
      fn {_item, key, all} -> Enum.sum_by(key ++ all, weight) end,
      :desc
    )
    |> Enum.map(&elem(&1, 0))
  end

  defp held(text, stems) do
    held = tokens(text)
    Enum.filter(stems, fn stem -> Enum.any?(held, &String.starts_with?(&1, stem)) end)
  end

  defp tokens(text),
    do: ~r/[^\p{L}\p{N}]+/u |> Regex.split(String.downcase(text), trim: true) |> Enum.uniq()

  defp stem(word) do
    case String.replace(word, ~r/(ing|es|ed|s)$/u, "") do
      stem when byte_size(stem) > 3 -> stem
      _short -> word
    end
  end

  defp step_type(module, named?, words, ctx) do
    info = module.info()

    settings =
      ctx
      |> Map.merge(%{step_type: module, settings_module: info.settings})
      |> Typed.setup_keys()
      |> fields(info.settings, words, ctx, module)

    # A step found by its key says them all.
    {seldom, settings} = Enum.split_with(settings, &(&1.name in @seldom and not named?))

    %{
      type: info.key,
      name: info.label,
      what: info.summary,
      changes: info.effect,
      waits: info.waits,
      outcomes: info.outcomes ++ own_outcomes(module),
      failures: StepType.failures(info) -- ["error"],
      settings: settings,
      also: Enum.map(seldom, & &1.name),
      gives: gives(module)
    }
    |> Map.reject(fn {_name, value} -> value == [] end)
  end

  # A step such as Classify ends by what its own settings name, never by "ok".
  defp own_outcomes(module) do
    case function_exported?(module, :outcomes_of, 1) do
      true -> [gettext("and one for each its settings name, such as a label's key")]
      false -> []
    end
  end

  # What a tool answers is its own, so its step names none of it.
  defp gives(ToolCall),
    do: [
      %{
        name: "records",
        doc: gettext("Of a tool that reads: its records, each with its fields.")
      },
      %{name: "count", doc: gettext("Of a tool that reads: how many there are.")},
      %{name: "<field>", doc: gettext("Of a tool that changes: each field of the record.")}
    ]

  defp gives(module) do
    own =
      for value <- List.wrap(Output.entries(module)),
          value.name not in @bookkeeping,
          do: Map.take(value, [:name, :doc])

    case function_exported?(module, :outputs_of, 1) do
      true -> own ++ [%{name: "<field>", doc: gettext("Each field its settings name.")}]
      false -> own
    end
  end

  # Every way to start is told, whatever the words: "every Monday" names no word of one.
  defp starts(words, ctx) do
    @starts
    |> Enum.map(&start(&1, words, ctx))
    |> Enum.reject(&is_nil/1)
  end

  defp start(type, words, ctx) do
    case Plugins.fetch(:trigger_types, type) do
      {:ok, module} ->
        info = module.info()
        settings = Trigger.settings_module(type)

        %{
          type: type,
          name: info.label,
          what: info.summary,
          settings:
            ctx
            |> Map.put(:settings_module, settings)
            |> Typed.setup_keys()
            |> fields(settings, words, ctx, module),
          gives: if(function_exported?(module, :gives, 0), do: module.gives(), else: [])
        }

      :error ->
        nil
    end
  end

  # What the canvas draws for the settings, then the lists of rows it draws in a part of their own
  # (a condition's rules, the fields an Extract step reads).
  defp fields(keys, settings, words, ctx, module) do
    metas = metas(settings)
    drawn = MapSet.new(keys, &to_string(&1[:name]))

    Enum.map(keys, &field(&1, metas, words, ctx, module)) ++
      for(
        {name, %{kind: :sub_field} = meta} <- metas,
        not MapSet.member?(drawn, name),
        do: meta |> told() |> Map.put(:name, name)
      )
  end

  defp field(key, metas, words, ctx, module) do
    name = to_string(Keyword.fetch!(key, :name))

    label = Localized.unmark(to_string(key[:label] || name))

    metas
    |> Map.get(name, %{})
    |> told()
    |> Map.merge(%{
      name: name,
      label: if(String.downcase(label) != String.replace(name, "_", " "), do: label),
      kind: kind(key[:type])
    })
    |> Map.merge(choices(key[:options], name, words, ctx, module))
    |> then(&if(key[:required] == true, do: Map.put(&1, :needed, true), else: &1))
    |> Map.reject(fn {_name, value} -> value in [nil, "", [], %{}] end)
  end

  # A text, or one of its choices, is what a field holds unless it says otherwise.
  defp kind(:json), do: "list or map"
  defp kind(type) when type in [:text, :textarea, :select], do: nil
  defp kind(type), do: type

  # What the settings' own shape says of a field: its words, its rule, and the parts of a row.
  defp told(meta) do
    ops = ops(meta)

    %{
      help: meta[:doc],
      default: meta[:default],
      needed: meta[:enforce?] == true || nil,
      choices: ops[:enum],
      fits: ops[:regex],
      most: if(ops[:max_len] in 1..1_000, do: ops[:max_len]),
      least: ops[:min_len],
      list_of: rows(meta)
    }
    |> Map.reject(fn {_name, value} -> value in [nil, "", [], %{}] end)
  end

  defp rows(%{kind: :sub_field} = meta) do
    for {name, inner} <- metas(meta[:child_module] || meta[:sub_module]),
        do: inner |> told() |> Map.delete(:list_of) |> Map.put(:name, name)
  end

  defp rows(_plain), do: nil

  defp ops(%{__derive_ops__: %{validate: validate}}) when is_list(validate) do
    for {name, value} <- Enum.flat_map(validate, &inner/1), into: %{}, do: {name, value}
  end

  defp ops(_no_rule), do: %{}

  # The rule of a list's items is the one that says how to write it; its own length says little.
  defp inner(%{optional: inner}) when is_list(inner), do: Enum.flat_map(inner, &inner/1)
  defp inner(%{each: inner}) when is_list(inner), do: Enum.flat_map(inner, &inner/1)
  defp inner({name, value}), do: [{name, value}]
  defp inner(_check), do: []

  defp metas(nil), do: %{}

  defp metas(settings) do
    # A row's own module has no DSL to read the words of its fields from.
    docs = if Spark.Dsl.is?(settings, GuardedStruct), do: Output.docs(settings), else: %{}

    for %{name: name} = meta <- GuardedStruct.Info.describe(settings).fields, into: %{} do
      {to_string(name), Map.put(meta, :doc, docs[name])}
    end
  end

  # The tool a step calls is one of hundreds: the ones the words fit best, each with what it takes.
  defp choices(_options, "tool", words, ctx, ToolCall) do
    seen = seen(ctx)
    tools = seen |> best(words, &{&1.name, &1.summary}) |> Enum.take(@choices)
    %{choices: Enum.map(tools, &tool(&1, ctx.site_id)), choices_in_all: length(seen)}
  end

  # The CMS events are hundreds too. Of the ones that fit, those an extension described come first,
  # then "any way" ones, since nobody knows which action a screen runs, and the first of all say what
  # they hand the run.
  defp choices([_one | _more] = options, "event", words, _ctx, TriggerType.Event) do
    options = Enum.flat_map(options, &flat/1)

    {first, more} =
      options
      |> best(words, &{&1.value, &1.words})
      |> Enum.take(@events * 2)
      |> Enum.sort_by(&event_rank(&1.value))
      |> Enum.take(@events)
      |> Enum.split(@hands)

    %{
      choices: told_once(first) ++ Enum.map(more, & &1.value),
      choices_in_all: length(options)
    }
  end

  defp choices([_one | _more] = options, _name, words, _ctx, _module) do
    options = options |> Enum.flat_map(&flat/1) |> Enum.reject(&(&1.value in [nil, ""]))

    case length(options) > @choices do
      true ->
        fitting = options |> best(words, &{to_string(&1.value), &1.words}) |> Enum.take(@choices)
        %{choices: Enum.map(fitting, &choice/1), choices_in_all: length(options)}

      false ->
        %{choices: Enum.map(options, &choice/1)}
    end
  end

  defp choices(_none, _name, _words, _ctx, _module), do: %{}

  # The words of a choice are told where they say more than its value does.
  defp choice(%{value: value, words: words} = choice) do
    case tokens(words) -- tokens(to_string(value)) do
      [] -> value
      _more -> choice
    end
  end

  # What the fields of an event hold is told too, once for each kind of record: its "Only when"
  # needs a value, and a guessed one would let nothing through.
  defp told_once(events) do
    {choices, _said} =
      Enum.map_reduce(events, MapSet.new(), fn event, said ->
        choice = hands(event)
        words = if is_map_key(choice, :hands), do: Events.field_words(event.value), else: %{}

        case words == %{} or words in said do
          true -> {choice, said}
          false -> {Map.put(choice, :fields_hold, words), MapSet.put(said, words)}
        end
      end)

    choices
  end

  defp event_rank(event) do
    case Events.fetch(event) do
      {:ok, %{resource: nil, fields: [_one | _more]}} -> 0
      {:ok, %{covers: [^event]}} -> 2
      _any_way -> 1
    end
  end

  defp hands(%{value: value, words: words}) do
    fields = value |> Events.field_paths() |> Enum.reject(&String.contains?(&1, "."))

    %{value: value, words: words |> Localized.unmark() |> String.split(" · ") |> hd()}
    |> Map.merge(if(fields == [], do: %{}, else: %{hands: Enum.take(fields, 25)}))
  end

  # An option is a value, its words and value, or a heading over options of its own.
  defp flat({_heading, [_one | _more] = options}), do: Enum.flat_map(options, &flat/1)
  defp flat({words, value}), do: [%{value: value, words: to_string(words)}]
  defp flat(%{label: words, value: value}), do: [%{value: value, words: to_string(words)}]
  defp flat(value), do: [%{value: value, words: to_string(value)}]

  # The tools of the Library that this person may read of on the site.
  defp seen(ctx) do
    names = ctx.site_id |> Catalog.site_tools(ctx.actor) |> MapSet.new(& &1.name)
    ctx.site_id |> Catalog.library() |> Enum.filter(&MapSet.member?(names, &1.name))
  end

  defp joined(tool), do: "#{tool.name} #{tool.summary}"

  defp tool(tool, site_id) do
    needs = Tools.needed(tool.name, site_id)

    %{
      value: tool.name,
      words: tool.summary,
      changes: Tools.effect(tool),
      needs: needs,
      takes: Enum.map(tool.takes, & &1.name) -- needs
    }
    |> Map.merge(records(tool))
  end

  # What a step reads of each record a read hands on, as `steps.<id>.output.records`.
  defp records(tool) do
    case Tools.records_hold(tool) do
      [] -> %{}
      fields -> %{records_hold: Enum.take(fields, @record_fields)}
    end
  end
end
