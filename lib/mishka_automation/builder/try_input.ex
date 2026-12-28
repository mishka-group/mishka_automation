# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.TryInput do
  @moduledoc """
  What the boxes of "Try the draft in the sandbox" (`MishkaAutomation.Builder.TryDraft`) open with, so
  one press on "Start the try" runs the draft and nobody has to know what an "id" is.

  A try begins at one start, so it is asked for what the steps on that start's line read (`asked/3`),
  and another start picked in the form fills the boxes anew (`picked/2`). Where nobody knows what a call
  brings, as with a webhook, a template's sample stands for the whole call: its steps may read the call
  as one value, and then no path of theirs names what is in it.

  `fill/3` finds a value for each name, from the first of these that has one:

    1. a record of the site, when the start is a CMS event that hands one
       (`MishkaAutomation.Triggers.Events.record/1`): the newest one the person may read, with the
       fields the steps read. The others are offered by title (`records`), and `picked/2` fills the
       boxes from the one picked;
    2. the sample of the template the draft was made from (`MishkaAutomation.Template.sample_of/1`);
    3. what the workflow's last run was started with, less a password or a token
       (`MishkaAutomation.Engine.Lines.hides?/1`);
    4. an example made for the field's type, or for its name. A name that may stay empty gets none.

  A value the draft's own start never hands (`MishkaAutomation.Workflow.Handed`) is filled in like any
  other, and `said/1` says that no run of that start has it.

  It costs one read, a second for the record's fields, and a third only for a name still empty.
  """
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [ref: 1]

  require Ash.Query

  alias Ash.Resource.Info
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Helpers.RunStart
  alias MishkaAutomation.{Run, Schema, Template}
  alias MishkaAutomation.Triggers.Events
  alias MishkaAutomation.Workflow.{Definition, Draft, Handed}
  alias MishkaAutomationWeb.FieldTypes.RunInput

  @records 50
  @titles [:title, :name, :subject, :label, :email, :slug, :number]
  @made [:inserted_at, :created_at]

  @typedoc "Who tries, on which site, which workflow, and the start chosen first."
  @type who :: %{
          required(:site_id) => String.t() | nil,
          optional(:actor) => map() | nil,
          optional(:workflow_id) => String.t() | nil,
          optional(:start_key) => String.t() | nil
        }

  @typedoc """
  The form's `defaults`: its rows, its boxes (`input`) and the values they stand for (`input_given`),
  the records on offer (`{title, id}`, newest first) with the one filled in, where they are read
  (`from`), what filled the boxes (`filled`), whether the draft has no input shape (`free?`, read by
  `MishkaAutomation.Helpers.RunStart.sent/2`), and the values a start of the draft never hands
  (`not_handed`), each start by its name.
  """
  @type filled :: %{
          input_rows: [Schema.input_row()],
          input: %{String.t() => String.t()},
          input_given: map(),
          records: [{String.t(), String.t()}],
          record: String.t() | nil,
          from: map() | nil,
          file_id: String.t() | nil,
          filled: :record | :template | :run | :made | :nothing,
          free?: boolean(),
          not_handed: [{String.t(), [String.t()]}]
        }

  @doc "What the form opens with for `draft`, whose input shape is `shape`, tried by `who`."
  @spec fill(map(), map() | nil, who()) :: filled()
  def fill(draft, shape, who) do
    %{rows: rows, groups: groups, sample: sample} = asked(draft, shape, who[:start_key])
    from = from(draft, rows, groups, who)
    records = records(from, who[:actor])
    {record, handed} = first(records, from, who[:actor])

    {given, filled} =
      Enum.reduce(
        [
          record: fn _missing -> handed end,
          template: fn _missing -> sample end,
          run: &last(who, &1),
          made: &made(shape, groups, &1)
        ],
        {%{}, :nothing},
        &add(&1, &2, rows)
      )

    %{
      input_rows: labelled(rows, from, groups),
      input: Map.new(given, fn {name, value} -> {name, RunStart.boxed(value)} end),
      input_given: given,
      records: records,
      record: record,
      from: from,
      file_id: file(rows, who),
      filled: filled,
      free?: free?(shape),
      not_handed: not_handed(draft)
    }
  end

  @doc """
  What a run of `data` (a draft or a definition, with string keys) that begins at the start `key`, `nil`
  the main one, asks a person for: its `rows`, the names whose inner values the steps read (`groups`,
  `MishkaAutomation.Workflow.Definition.input_groups/1`), and the `sample` of the template it was made
  from. With an input shape the rows are the shape's.
  """
  @spec asked(map(), map() | nil, String.t() | nil) :: %{
          rows: [Schema.input_row()],
          groups: %{String.t() => [String.t()]},
          sample: map()
        }
  def asked(data, shape, key \\ nil) do
    on_line = on_line(data, key)
    groups = Definition.input_groups(on_line)
    sample = Template.sample_of(data)

    %{
      rows: rows(shape, Definition.input_names(on_line), groups, brought(data, key, sample)),
      groups: groups,
      sample: sample
    }
  end

  @doc "Whether an input `shape`, as a draft keeps it, names no value, so a run takes what it is given."
  @spec free?(map() | nil) :: boolean()
  def free?(%{"fields" => [_one | _more]}), do: false
  def free?(_shape), do: true

  defp rows(shape, read, groups, brought) do
    if brought == %{} or not free?(shape) do
      Schema.input_rows(shape, read, groups)
    else
      asked = if read == [], do: [], else: Schema.input_rows(shape, read, groups)

      asked ++
        for {name, value} <- Enum.sort(brought), name not in read, do: RunStart.row(name, value)
    end
  end

  # The sample is of the main start. One that says what it hands, a person or an event brings no more
  # than what the steps read.
  defp brought(data, key, sample) do
    [%{key: main, trigger: trigger} | _others] = Draft.starts(data)
    type = trigger["type"]

    if key in [nil, main] and type not in ["manual", "event"] and
         Handed.names(%{type: type}) == [],
       do: sample,
       else: %{}
  end

  # `data` with no step but those on the line of the start `key`; as it is while it has one start only,
  # or does not build.
  defp on_line(data, key) do
    with [_main, _other | _more] <- Draft.starts(data),
         {:ok, definition} <- built(data) do
      line = Definition.line(definition, key)
      %{"steps" => Enum.filter(Definition.dump(definition)["steps"], &(&1["id"] in line))}
    else
      _one_line -> data
    end
  end

  defp built(%{"edges" => _edges} = definition), do: Definition.builder(definition)
  defp built(draft), do: Draft.definition(draft)

  defp not_handed(draft) do
    case Draft.definition(draft) do
      {:ok, %{triggers: triggers} = definition} ->
        definition
        |> Handed.findings()
        |> Enum.filter(& &1.holds?)
        |> Enum.group_by(& &1.trigger, & &1.reads)
        |> Enum.sort()
        |> Enum.map(fn {n, reads} ->
          {Handed.label(Enum.at(triggers, n - 1)), reads |> Enum.concat() |> Enum.uniq()}
        end)

      {:error, _not_yet} ->
        []
    end
  end

  # The newest file of the site's library, for a name that needs one.
  defp file(rows, who) do
    if Enum.any?(rows, &(&1[:kind] == :file and not is_map_key(&1, :optional?))) do
      MishkaCmsCore.Runtime.Media
      |> Ash.Query.new()
      |> RunInput.files(%{current_user: who[:actor], defaults: %{site_id: who.site_id}})
      |> Ash.Query.select([:id])
      |> Ash.Query.limit(1)
      |> read(who, who[:actor])
      |> Enum.find_value(& &1.id)
    end
  end

  # Each source is asked for the names no source before it had, and only when one is left.
  defp add({source, values}, {given, filled}, rows) do
    case for row <- rows, not is_map_key(given, row.name), do: row do
      [] ->
        {given, filled}

      missing ->
        found = missing |> values.() |> Map.take(Enum.map(missing, & &1.name)) |> known()

        {Map.merge(given, found),
         if(filled == :nothing and found != %{}, do: source, else: filled)}
    end
  end

  defp known(values), do: Map.reject(values, fn {_name, value} -> value in [nil, "", %{}, []] end)

  @doc """
  The form's `on_validate` hook: the record picked in "Take the values from" fills the boxes it has a
  value for, and another start is told to the window that opened the form (`notify` of its `defaults`),
  which fills them for that one. Anything else leaves the params as they are.
  """
  @spec picked(map(), map()) :: map()
  def picked(
        %{"_target" => ["form", "record"], "form" => %{"record" => "" <> id} = form} = params,
        %{defaults: %{from: %{} = from}} = state
      )
      when id != "" do
    boxes = Map.new(handed(id, from, state.current_user), &boxed/1)
    input = Map.merge(form["input"] || %{}, boxes)
    %{params | "form" => Map.put(form, "input", input)}
  end

  def picked(
        %{"_target" => ["form", "start_key"], "form" => %{} = form} = params,
        %{defaults: %{notify: {window, id}}}
      ) do
    Phoenix.LiveView.send_update(window, id: id, started: form)
    params
  end

  def picked(params, _state), do: params

  defp boxed({name, value}), do: {name, RunStart.boxed(value)}

  @doc "What stands under the boxes: where their values come from, and what an empty one means."
  @spec said(map()) :: String.t()
  def said(%{defaults: %{filled: filled, input_rows: rows} = defaults}) do
    empty = if Enum.all?(rows, & &1[:optional?]), do: [], else: [empty_text()]
    Enum.join([from_text(filled) | empty] ++ never_text(defaults[:not_handed] || []), " ")
  end

  def said(_state), do: empty_text()

  defp never_text(starts) do
    for {start, reads} <- starts do
      dgettext(
        "mishka_gervaz",
        "A run started by \"{$start}\" never has {$read}, so it fails there though this try passes.",
        start: start,
        read: Handed.listed(reads)
      )
    end
  end

  defp from_text(:record),
    do: dgettext("mishka_gervaz", "Filled in from the record picked above. Change what you want.")

  defp from_text(:template),
    do: dgettext("mishka_gervaz", "Filled in with the template's sample. Change what you want.")

  defp from_text(:run),
    do:
      dgettext(
        "mishka_gervaz",
        "Filled in with what its last run was started with. Change what you want."
      )

  defp from_text(:made),
    do: dgettext("mishka_gervaz", "Filled in with examples. Change what you want.")

  defp from_text(:nothing),
    do:
      dgettext("mishka_gervaz", "Its steps need nothing from the start, so this may stay empty.")

  defp empty_text,
    do:
      dgettext(
        "mishka_gervaz",
        "A value left empty stops the run at the step that reads it, unless it is optional."
      )

  ## A record of the site

  # When the start the try begins at is an event with a record: what the steps read of that record.
  defp from(draft, rows, groups, %{site_id: site_id} = who) when is_binary(site_id) do
    [main | _others] = starts = Draft.starts(draft)

    with %{"type" => "event", "settings" => %{"event" => event}} <-
           Enum.find(starts, main, &(&1.key == who[:start_key])).trigger,
         {resource, path} <- Events.record(event),
         true <- of_site?(resource) do
      reads(%{resource: resource, path: path, event: event, site_id: site_id}, rows, groups)
    else
      _no_record -> nil
    end
  end

  defp from(_draft, _rows, _groups, _who), do: nil

  defp of_site?(resource), do: Enum.all?([:id, :site_id], &Info.attribute(resource, &1))

  defp reads(%{resource: resource, path: path} = from, rows, groups) do
    names = for row <- rows, do: row.name

    fields =
      case path do
        [] -> names
        [under | _inner] -> if(under in names, do: ["id" | groups[under] || []], else: [])
      end

    known = Map.new(Info.public_attributes(resource), &{to_string(&1.name), &1})

    case for name <- Enum.uniq(fields), %{sensitive?: false} = one <- [known[name]], do: one.name do
      [] -> nil
      fields -> Map.put(from, :fields, fields)
    end
  end

  defp records(nil, _actor), do: []

  defp records(%{resource: resource} = from, actor) do
    title = Enum.find(@titles, &Info.public_attribute(resource, &1))
    at = happened(from)

    from
    |> query(Enum.reject([:id, title], &is_nil/1))
    |> Ash.Query.sort(newest(resource, at))
    |> Ash.Query.limit(@records)
    |> then(&if(at, do: Ash.Query.filter(&1, not is_nil(^ref(at))), else: &1))
    |> read(from, actor)
    |> Enum.map(&{called(&1, title), to_string(&1.id)})
  end

  defp query(%{resource: resource, site_id: site_id}, fields),
    do:
      resource
      |> Ash.Query.new()
      |> Ash.Query.filter(^ref(:site_id) == ^site_id)
      |> Ash.Query.select(fields)

  # What the person may not read, or a resource with no such read, offers nothing.
  defp read(query, %{site_id: site_id}, actor) do
    case Ash.read(query, actor: actor, tenant: site_id) do
      {:ok, %{results: records}} -> records
      {:ok, records} when is_list(records) -> records
      {:error, _refused} -> []
    end
  end

  # When what the event says happened to a record: `published_at` for a post that was published.
  defp happened(%{resource: resource, event: event}) do
    done = event |> String.split(":") |> List.last()

    Enum.find_value(Info.public_attributes(resource), fn %{name: name} ->
      if Atom.to_string(name) == done <> "_at", do: name
    end)
  end

  defp newest(resource, at),
    do: [{at || Enum.find(@made, :id, &Info.attribute(resource, &1)), :desc}]

  defp called(record, title) do
    case title && Map.get(record, title) do
      nil -> to_string(record.id)
      name -> name |> to_string() |> String.slice(0, 120)
    end
  end

  defp first([], _from, _actor), do: {nil, %{}}

  defp first([{_title, id} | _older], from, actor), do: {id, handed(id, from, actor)}

  # The record as the event hands it, with no more than what the steps read.
  defp handed(id, %{path: path, fields: fields} = from, actor) do
    from
    |> query(fields)
    |> Ash.Query.filter(^ref(:id) == ^id)
    |> read(from, actor)
    |> case do
      [record] -> record |> Map.take(fields) |> Events.fields() |> under(path)
      _gone -> %{}
    end
  end

  defp under(values, path),
    do: path |> Enum.reverse() |> Enum.reduce(values, &%{&1 => &2})

  ## What else is known

  defp last(%{workflow_id: workflow_id, site_id: site_id} = who, _missing)
       when is_binary(workflow_id) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow_id)
    |> Ash.Query.select([:id, :input])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> read(%{site_id: site_id}, who[:actor])
    |> case do
      [%{input: %{} = input}] -> Map.reject(input, &Lines.hides?(Map.new([&1])))
      _none -> %{}
    end
  end

  defp last(_who, _missing), do: %{}

  defp made(%{"fields" => fields}, _groups, missing) when is_list(fields) do
    needed = for row <- missing, not is_map_key(row, :optional?), do: row.name
    for %{"name" => name} = field <- fields, name in needed, into: %{}, do: {name, example(field)}
  end

  defp made(_no_shape, groups, missing) do
    for %{name: name} = row <- missing, not is_map_key(row, :optional?), into: %{} do
      case groups do
        %{^name => [_one | _more] = inner} -> {name, Map.new(inner, &{&1, by_name(&1)})}
        %{^name => []} -> {name, [by_name(name)]}
        _one_value -> {name, by_name(name)}
      end
    end
  end

  defp example(%{"type" => "multi_select", "options" => [%{"value" => one} | _]}), do: [one]
  defp example(%{"options" => [%{"value" => value} | _]}), do: value

  defp example(%{"type" => type, "min" => min}) when type in ~w(integer float) and min != nil,
    do: min

  defp example(%{"type" => type}) when type in ~w(integer float), do: 1
  defp example(%{"type" => "boolean"}), do: true
  defp example(%{"type" => "date"}), do: Date.to_iso8601(Date.utc_today())
  defp example(%{"type" => "datetime"}), do: now()
  defp example(%{"type" => "group"} = field), do: inner(field)
  defp example(%{"type" => "list", "fields" => [_ | _]} = field), do: [inner(field)]
  defp example(%{"type" => "list"}), do: [text()]
  defp example(%{"format" => "email"}), do: by_name("email")
  defp example(%{"format" => "url"}), do: by_name("url")
  defp example(%{"format" => "uuid"}), do: by_name("id")
  defp example(%{"format" => "slug"}), do: "example"
  defp example(%{"format" => "hostname"}), do: "example.com"
  defp example(%{"format" => "hex_color"}), do: "#4f4bcc"
  defp example(%{"format" => "file"}), do: nil
  defp example(%{"min" => min}) when is_integer(min), do: String.pad_trailing(text(), min, ".")
  defp example(_text), do: text()

  defp inner(%{"fields" => fields}) when is_list(fields),
    do: for(%{"name" => name} = field <- fields, into: %{}, do: {name, example(field)})

  defp inner(_no_fields), do: %{}

  # An example for a name nobody described, as such names are mostly used.
  defp by_name(name) do
    case name |> String.split("_") |> List.last() do
      "id" -> "00000000-0000-4000-8000-000000000000"
      "email" -> "ana@example.org"
      word when word in ~w(url link address) -> "https://example.com/"
      word when word in ~w(at date since for) -> now()
      word when word in ~w(count number amount total days) -> 1
      _other -> text()
    end
  end

  defp text, do: dgettext("mishka_gervaz", "An example")
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  ## The names in words

  defp labelled(rows, from, groups),
    do: Enum.map(rows, &Map.put_new(&1, :label, label(&1.name, from, groups[&1.name] || [])))

  defp label(name, %{path: [], resource: resource, fields: fields}, _inner) do
    case Enum.any?(fields, &(to_string(&1) == name)) do
      true -> of(resource, words(name))
      false -> capital(name)
    end
  end

  defp label(name, %{path: [name | _], resource: resource}, [_ | _] = inner),
    do: of(resource, Enum.map_join(inner, ", ", &words/1))

  defp label(name, _from, _inner), do: capital(name)

  defp of(resource, field),
    do:
      dgettext("mishka_gervaz", "{$thing}: {$field}",
        thing: resource |> Info.short_name() |> to_string() |> capital(),
        field: field
      )

  defp capital(name), do: name |> words() |> String.capitalize()
  defp words(name), do: String.replace(name, "_", " ")
end
