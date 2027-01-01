# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Extract do
  @moduledoc """
  Extract (`ai.extract`, #259): one call that answers a typed object, sent to
  the model as the provider's output format (`MishkaAutomation.AI.Call.object/2`), never as a
  forced tool.

  Its shape is either the `fields` a person adds in the form (each a `name`, a `kind`, whether it
  is `needed`, a `help` line the model reads, and for a text the `most` letters it may have and
  the `choices` it may be, apart by commas), or
  `shape`, the name of a guarded_struct module
  an extension offers (`shapes/0`), which `Jido.Joi.from/2` (`Jido.Joi.GuardedStruct`) must read:
  a plain struct of text, whole-number and yes-or-no fields. The name is looked up among the
  offered modules, never made into an atom. The answer is checked with guarded_struct:
  the module's `builder/1`, or each field's own derive (`GuardedStruct.Validate.run/2`, the derive
  strings written here, never from a person); a needed text that is blank counts as missing, and
  letters are counted as the database counts them (code points). An answer that does not fit is asked once more,
  with what was wrong as a message; a second one that does not fit takes `invalid`, with its
  `errors` and the `answer` in the output.

  With `heading`, the name of a text field that heads the others (a title beside a text), another
  text that opens with that same line, plain or as a heading, has the line taken off: a model
  repeats a title now and then, whatever its prompt says.

  A step a person sent back with "Ask for changes", whose prompt reads their note
  (`{{steps.<card>.output.note}}`), is asked once more when it answers what it answered before,
  with the note again; blanks do not count as a change. When that changes nothing either, or does
  not fit, it hands on its last answer and its `card` has the chip "The model changed nothing after
  your note.", so the next card says it. It asks at most twice in all, and the round counts as any
  other the person asked for.

  Its output is the object's fields, each by its name, beside `model`, `fell_back`, `usage` and
  `card` (`MishkaAutomation.AI.Step`), so a later step reads `{{steps.<id>.output.<field>}}` and
  a Lua script `input().steps.<id>.output.<field>`. A field may not take one of those names, a
  person's field or a shape's.

  It changes nothing, spends, sends its key and may wait on a slow-down, as Generate
  (`MishkaAutomation.AI.StepType.Generate`) does.
  """

  use MishkaAutomation.StepType,
    key: "ai.extract",
    label: "Extract",
    summary: "Asks a model to read the fields you name out of a text.",
    kind: :ai,
    effect: :none,
    repeat: :keyed,
    waits: true,
    lane: :call,
    family: "ai",
    outcomes: ["ok", "refused", "invalid"],
    failures: ["refused", "invalid"],
    settings: MishkaAutomation.AI.StepType.Extract.Settings

  alias MishkaAutomation.AI.{Call, Picture, Prompt, Step}
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.{Html, Markdown, Plugins, Shapes}
  alias MishkaAutomation.StepType.Helpers

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "LLM, parse, structured output, JSON, fields"

  @longest 20_000
  @reserved ~w(model fell_back usage card errors answer recorded would sample stand_in)
  @kinds %{
    "text" => {%{"type" => "string"}, "validate(string, max_len=20000)"},
    "number" => {%{"type" => "number"}, "validate(number)"},
    "whole_number" => {%{"type" => "integer"}, "validate(integer)"},
    "yes_no" => {%{"type" => "boolean"}, "validate(boolean)"},
    "date" => {%{"type" => "string", "format" => "date"}, "validate(string, date)"},
    "list" =>
      {%{"type" => "array", "items" => %{"type" => "string"}},
       "validate(list, max_len=500, each=[string, max_len=2000])"}
  }

  defmodule Settings do
    @moduledoc """
    What an Extract step asks: the shared settings
    (`MishkaAutomation.AI.StepType.CallFields`), and its shape: the `fields` a person adds, or
    the `shape` module an extension names.
    """
    use GuardedStruct,
      fragments: [
        MishkaAutomation.AI.StepType.CallFields,
        MishkaAutomation.AI.StepType.OwnAgentFields,
        MishkaAutomation.AI.StepType.PictureFields,
        MishkaAutomation.AI.StepType.PromptFields
      ]

    guardedstruct authorized_fields: true do
      sub_field :fields, list(struct()), structs: true, authorized_fields: true do
        field :name, String.t(),
          enforce: true,
          derives: "sanitize(trim) validate(string, max_len=60, regex=^[a-z][a-z0-9_]*$)"

        field :kind, String.t(),
          default: "text",
          derives:
            "sanitize(trim, downcase) validate(enum=String[text::number::whole_number::yes_no::date::list])"

        field :needed, boolean(), default: true, derives: "validate(boolean)"

        field :help, String.t(),
          default: "",
          derives: "sanitize(trim) validate(string, max_len=300)"

        field :most, integer(),
          derives: "validate(optional=[integer, min_len=1, max_len=20000])",
          doc: "The most letters a text may have, for a step after it that takes no longer one."

        field :choices, String.t(),
          derives: "sanitize(trim) validate(optional=[string, max_len=500])",
          doc: "The only answers a text may be, or a list may hold, apart by commas; empty: any."
      end

      field :shape, String.t(),
        derives:
          "sanitize(trim) validate(optional=[string, max_len=200, regex=^[A-Z][A-Za-z0-9_]*(\\.[A-Z][A-Za-z0-9_]*)*$])",
        doc:
          "The name of a guarded_struct module an extension offers (`shapes/0`), instead of the fields."

      field :heading, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=60])",
        doc:
          "The text field whose line no other text of the answer opens with, or is: a needed text that holds only it is asked again."
    end
  end

  defmodule Output do
    @moduledoc "What an Extract step hands on, besides one value per field."
    use GuardedStruct

    guardedstruct do
      field :model, String.t(),
        derives: "validate(optional=[string])",
        doc: "The model that answered."

      field :fell_back, map(),
        derives: "validate(optional=[map])",
        doc: "nil, or the model it fell back from (`from`) and why (`why`)."

      field :usage, map(),
        derives: "validate(optional=[map])",
        doc: "tokens_in, tokens_out, cache_read, cache_write, reasoning and cost (US dollars)."

      field :card, map(),
        derives: "validate(optional=[map])",
        doc: "The chips, evidence and \"Look at it\" a decision card after it shows."

      field :errors, list(String.t()),
        derives: "validate(optional=[list])",
        doc: "On `invalid`: what did not fit, a sentence each."

      field :answer, map(),
        derives: "validate(optional=[map])",
        doc: "On `invalid`: the model's last answer as it wrote it."

      field :refused, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "True when the model refused to answer."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "On `refused`: why, in the provider's words."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "A model of the site."
  def need, do: MishkaAutomation.AI.Template.ModelKey.need()

  @impl MishkaAutomation.StepType
  @doc "What of its last answer did not fit: the fields that are missing or wrong."
  def ended_text("invalid", %{"errors" => [_one | _more] = errors}),
    do: gettext("The model's answer did not fit: {$errors}", errors: Enum.join(errors, " "))

  def ended_text(_outcome, _output), do: nil

  @impl MishkaAutomation.StepType
  @doc "Its fields by name, and what the call cost."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The fields it read, a line each."
  def note_text(output), do: output |> Step.own_values() |> Step.note_lines()

  @impl MishkaAutomation.StepType
  @doc "The fields it reads, or those of the shape it names; unknown for a shape nobody offers."
  def outputs_of(%{"shape" => name}) when is_binary(name) and name != "" do
    case shaped(%{shape: name}) do
      {:ok, {:module, _module, json}} ->
        json |> properties() |> Shapes.to_data() |> Enum.map(&shape_value/1)

      {:error, _sentence} ->
        :unknown
    end
  end

  def outputs_of(settings), do: Helpers.field_values(settings["fields"])

  defp shape_value({name, property}) do
    kind =
      case to_string(property["type"]) do
        type when type in ["integer", "number"] -> "number"
        "boolean" -> "true | false"
        _text -> "text"
      end

    %{name: name, kind: kind, doc: property["description"]}
  end

  @impl MishkaAutomation.StepType
  @doc "Its Prompt in the Builder."
  def setup_form, do: MishkaAutomation.AI.Builder.PromptSetup

  @impl MishkaAutomation.StepType
  @doc "What each of its `fields` must hold."
  def row_words do
    %{
      fields:
        gettext(
          "Each field needs a name of small letters, digits and _ that starts with a letter, at most 60 long. Its help is at most 300. Its most letters are a whole number from 1 to 20,000."
        )
    }
  end

  @impl MishkaAutomation.StepType
  @doc "Its Prompt, Tools, Skills and Checks in the Builder."
  def inspector, do: MishkaAutomationWeb.AI.StepInspector

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do:
      Map.merge(Step.labels(), %{
        fields: gettext("The fields it reads"),
        shape: gettext("Or the shape of an extension"),
        heading: gettext("The field that heads the others")
      })

  @impl MishkaAutomation.StepType
  @doc "A new step asks the Default job, a thousand tokens at most."
  def seed, do: %{"job" => "default", "max_tokens" => 1024}

  @impl MishkaAutomation.StepType
  @doc """
  The fields or the shape, one of them: field names are unique and none is a name its output
  keeps for itself; a shape is one an extension offers (`shapes/0`), a guarded_struct module
  `Jido.Joi` can read, and none of its fields takes a name the output keeps either.
  """
  def check_settings(settings) do
    fields = settings.fields || []
    names = Enum.map(fields, & &1.name)

    cond do
      fields == [] and is_nil(settings.shape) ->
        {:error, gettext("Add the fields it reads, or name the shape of an extension.")}

      fields != [] and is_binary(settings.shape) ->
        {:error, gettext("Give the fields it reads or a shape, not both.")}

      length(Enum.uniq(names)) != length(names) ->
        {:error, gettext("Each field it reads has its own name.")}

      Enum.any?(names, &(&1 in @reserved)) ->
        {:error, gettext("A field may not be named {$names}.", names: Enum.join(@reserved, ", "))}

      true ->
        shape_check(settings)
    end
  end

  defp shape_check(%{shape: name} = settings) when is_binary(name) do
    with {:ok, _shape} <- shaped(settings), do: Picture.check(settings)
  end

  defp shape_check(settings), do: Picture.check(settings)

  @doc """
  The shapes an extract step may name: the guarded_struct modules plugins on
  `"automation:step_types"` add under `shapes`, beside the step types they hand back
  (`MishkaAutomation.Plugins.answer/2`), so an extension offers its shapes with its step types
  and turning its plugin off takes both away:

      def call(%{modules: modules} = data) do
        new_data =
          data
          |> Map.put(:modules, modules ++ [MyExtension.StepType.Invoice])
          |> Map.update(:shapes, [MyExtension.Invoice], &(&1 ++ [MyExtension.Invoice]))

        {:reply, new_data}
      end
  """
  @spec shapes() :: [module()]
  def shapes do
    case Plugins.answer(:step_types, %{shapes: []}) do
      {_types, %{shapes: shapes}} when is_list(shapes) -> Enum.filter(shapes, &is_atom/1)
      _none -> []
    end
  end

  @doc """
  The shape a step with `settings` asks for: `{:ok, {:module, module, json_schema}}` for an
  extension's `shape`, `{:ok, {:fields, fields, json_schema}}` for the fields a person added, or
  `:error` when the shape cannot be read.
  """
  @spec schema(struct()) :: {:ok, {:module | :fields, term(), map()}} | :error
  def schema(%{shape: name} = settings) when is_binary(name) do
    case shaped(settings) do
      {:ok, shape} -> {:ok, shape}
      {:error, _sentence} -> :error
    end
  end

  def schema(%{fields: nil} = settings), do: schema(%{settings | fields: []})

  def schema(%{fields: fields}) do
    properties =
      Map.new(fields, fn field ->
        {json, _derive} = Map.fetch!(@kinds, field.kind)
        {field.name, json |> chosen(field) |> described(help(field))}
      end)

    json = %{
      "type" => "object",
      "properties" => properties,
      "required" => for(%{needed: true, name: name} <- fields, do: name),
      "additionalProperties" => false
    }

    {:ok, {:fields, fields, json}}
  end

  # A provider's typed output takes no `maxLength`, so the model reads the limit in the help and the
  # answer is checked against it here.
  defp help(%{kind: "text", most: most, help: help}) when is_integer(most),
    do: String.trim(help <> " At most #{most} letters.")

  defp help(%{help: help}), do: help

  defp described(json, ""), do: json
  defp described(json, help), do: Map.put(json, "description", help)

  # An extension's shape: found by its name among the offered ones (`shapes/0`), read by
  # `Jido.Joi`, and holding no field named as the output's own; else the sentence that says why.
  defp shaped(%{shape: name}) do
    with {:ok, module} <- offered(name),
         {:ok, json} <- readable(module),
         :ok <- own_names(json) do
      {:ok, {:module, module, json}}
    end
  end

  defp offered(name) do
    case Enum.find(shapes(), &(inspect(&1) == name)) do
      nil -> {:error, gettext("No installed extension offers the shape {$name}.", name: name)}
      module -> {:ok, module}
    end
  end

  defp readable(module) do
    with true <- Code.ensure_loaded?(module) and function_exported?(module, :builder, 1),
         {:ok, read} <- Jido.Joi.from(Jido.Joi.GuardedStruct, module) do
      {:ok, Jido.Joi.to_json_schema(read)}
    else
      _not_a_shape ->
        {:error,
         gettext(
           "The shape is not a guarded_struct module of plain text, whole-number and yes-or-no fields."
         )}
    end
  end

  defp own_names(json) do
    case json
         |> properties()
         |> Map.keys()
         |> Enum.map(&to_string/1)
         |> Enum.filter(&(&1 in @reserved)) do
      [] ->
        :ok

      taken ->
        {:error,
         gettext("A field of the shape may not be named {$names}: the step's output keeps it.",
           names: Enum.join(taken, ", ")
         )}
    end
  end

  defp properties(%{properties: properties}) when is_map(properties), do: properties
  defp properties(%{"properties" => properties}) when is_map(properties), do: properties
  defp properties(_json), do: %{}

  @doc """
  `object` (the model's answer) checked against `schema/1`'s shape: `{:ok, data}` with string
  keys, or `{:error, sentences}`, one for each thing that did not fit.
  """
  @spec checked(map(), {:module | :fields, term(), map()}) ::
          {:ok, map()} | {:error, [String.t()]}
  def checked(object, {:module, module, _json}) do
    case module.builder(object) do
      {:ok, built} -> {:ok, MishkaAutomation.Shapes.to_data(built)}
      {:error, errors} -> {:error, Enum.map(List.wrap(errors), &said/1)}
    end
  end

  def checked(object, {:fields, fields, _json}) do
    fields
    |> Enum.map(&field(&1, Map.get(object, &1.name)))
    |> Enum.split_with(&match?({:ok, _name, _value}, &1))
    |> case do
      {kept, []} ->
        {:ok, for({:ok, name, value} <- kept, not is_nil(value), into: %{}, do: {name, value})}

      {_kept, refused} ->
        {:error, for({:error, sentence} <- refused, do: sentence)}
    end
  end

  defp field(%{needed: true, name: name}, nil), do: {:error, name <> " " <> gettext("is needed.")}
  defp field(%{name: name}, nil), do: {:ok, name, nil}

  defp field(%{name: name, kind: kind} = field, value) do
    {_json, derive} = Map.fetch!(@kinds, kind)

    case GuardedStruct.Validate.run(derive, value) do
      {:ok, checked} -> fitting(field, checked)
      {:error, _errors} -> {:error, name <> " " <> must_be(kind)}
    end
  end

  defp fitting(%{kind: "text", name: name} = field, text) do
    cond do
      field.needed and String.trim(text) == "" ->
        {:error, name <> " " <> gettext("is needed.")}

      is_integer(field.most) and length(String.codepoints(text)) > field.most ->
        {:error, name <> " " <> gettext("must be at most {$most} letters.", most: field.most)}

      text != "" and outside?(text, choices(field)) ->
        {:error, name <> " " <> one_of(choices(field))}

      true ->
        {:ok, name, text}
    end
  end

  defp fitting(%{kind: "list", name: name} = field, values) do
    case choices(field) do
      [_one | _more] = labels when values != [] ->
        if values -- labels == [] and values == Enum.uniq(values),
          do: {:ok, name, values},
          else: {:error, name <> " " <> one_of(labels)}

      _any ->
        {:ok, name, values}
    end
  end

  defp fitting(%{name: name}, value), do: {:ok, name, value}

  defp one_of(labels), do: gettext("must be one of:") <> " " <> Enum.join(labels, ", ") <> "."

  # The only answers a text may be, or a list may hold; none when any text will do.
  defp choices(%{kind: kind} = field) when kind in ["text", "list"],
    do: field |> Map.get(:choices) |> chosen_of()

  defp choices(_no_text), do: []

  defp chosen_of(choices) do
    choices
    |> to_string()
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp outside?(_text, []), do: false
  defp outside?(text, choices), do: text not in choices

  defp chosen(json, field) do
    case {choices(field), json} do
      {[], json} -> json
      {choices, %{"items" => items}} -> %{json | "items" => Map.put(items, "enum", choices)}
      {choices, json} -> Map.put(json, "enum", choices)
    end
  end

  defp must_be("text"), do: gettext("must be a text.")
  defp must_be("number"), do: gettext("must be a number.")
  defp must_be("whole_number"), do: gettext("must be a whole number.")
  defp must_be("yes_no"), do: gettext("must be true or false.")
  defp must_be("date"), do: gettext("must be a date written YYYY-MM-DD.")
  defp must_be("list"), do: gettext("must be a list of texts.")

  defp said(%{field: field, message: message}), do: "#{field}: #{message}"
  defp said(%{message: message}), do: message
  defp said(other), do: inspect(other)

  @impl MishkaAutomation.StepType
  @doc "The prompt as it would be sent, and the shape it asks for."
  def preview(settings, context) do
    {shape, json} =
      case schema(settings) do
        {:ok, {_how, _shape, json} = shape} -> {shape, json}
        :error -> {nil, nil}
      end

    settings
    |> Step.preview(context, Prompt.system(settings, task(shape)))
    |> Map.put("shape", Shapes.to_data(json))
  end

  @impl MishkaAutomation.StepType
  @doc "A like-real object, one sample value for each field, so the steps after it read them."
  def sample(settings, _context) do
    (settings.fields || [])
    |> Map.new(&{&1.name, List.first(choices(&1)) || sample_value(&1.kind)})
    |> Map.merge(%{
      "model" => "sample",
      "fell_back" => nil,
      "usage" => %{"tokens_in" => 0, "tokens_out" => 0, "cost" => nil}
    })
  end

  defp sample_value("text"), do: gettext("sample")
  defp sample_value("number"), do: 1.5
  defp sample_value("whole_number"), do: 1
  defp sample_value("yes_no"), do: true
  defp sample_value("date"), do: Date.to_iso8601(Date.utc_today())
  defp sample_value("list"), do: [gettext("sample")]

  @impl MishkaAutomation.StepType
  @doc "Run it for real calls the model and spends."
  def sandbox_warnings(_settings, context), do: Step.sandbox_warnings(context)

  # The fields are named here too: a provider that holds an answer to its schema may keep the schema
  # from the model, which then writes what it guesses the fields are.
  defp task(shape) do
    asked =
      gettext(
        "Answer with one JSON object of these fields, read out of the user's message. Leave out a field that is not needed when the message does not hold it."
      )

    Enum.join([asked | Enum.map(told(shape), &line/1)], "\n")
  end

  defp told({:fields, fields, json}),
    do:
      for(%{name: name} <- fields, do: {name, json["properties"][name], name in json["required"]})

  defp told({:module, _module, json}) do
    %{"properties" => properties} = json = Shapes.to_data(json)
    needed = json["required"] || []
    for {name, property} <- properties, do: {name, property, name in needed}
  end

  defp told(nil), do: []

  defp line({name, property, needed?}) do
    picks =
      property["enum"] && gettext("One of:") <> " " <> Enum.join(property["enum"], ", ") <> "."

    needed = if needed?, do: gettext("needed"), else: gettext("not needed")

    ["- #{name} (#{property["type"]}, #{needed}):", property["description"], picks]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" ")
  end

  @impl MishkaAutomation.StepType
  @doc "Its run goes on without it, so an own agent's task is stopped."
  defdelegate outside_closed(task_id, site_id), to: MishkaAutomation.Coding.Step.Job, as: :drop

  @impl MishkaAutomation.StepType
  @doc "Which machine has an own agent's task, and the task's page."
  defdelegate outside_told(task_ids, site_id), to: MishkaAutomation.Coding.Step.Job, as: :told

  @impl MishkaAutomation.StepType
  @doc "Its numbers, yes or no answers, dates and the texts and lists that may be only its `choices`."
  def typed(%{"shape" => name}) when is_binary(name) and name != "" do
    case shaped(%{shape: name}) do
      {:ok, {:module, _module, json}} -> json |> properties() |> Shapes.to_data() |> typed_of()
      {:error, _sentence} -> %{}
    end
  end

  def typed(settings) do
    for %{"name" => name} = field <- List.wrap(settings["fields"]), is_binary(name), into: %{} do
      {name, kind(field["kind"] || "text", chosen_of(field["choices"]), field["most"])}
    end
  end

  defp typed_of(properties) do
    for {name, property} <- properties, into: %{} do
      case {property["type"], property["enum"]} do
        {_any, [_one | _more] = labels} -> {name, %{"label" => labels}}
        {"boolean", _none} -> {name, %{"yes_no" => true}}
        {type, _none} when type in ["integer", "number"] -> {name, %{"number" => true}}
        _text -> {name, %{"text" => @longest}}
      end
    end
  end

  defp kind("text", [_one | _more] = labels, _most), do: %{"label" => labels}
  defp kind("list", [_one | _more] = labels, _most), do: %{"labels" => labels}
  defp kind("yes_no", _none, _most), do: %{"yes_no" => true}
  defp kind("date", _none, _most), do: %{"date" => true}
  defp kind(kind, _none, _most) when kind in ["number", "whole_number"], do: %{"number" => true}
  defp kind(_text, _none, most), do: %{"text" => most || @longest}

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with :call <- Step.sandbox(__MODULE__, settings, data, context, "ok"),
         {:ok, {_how, _shape, json} = shape} <- settings |> schema() |> shape(),
         system = Prompt.system(settings, task(shape)),
         request = Step.request(settings, data, context, system, schema: json),
         {:ok, request} <- Picture.put(request, settings, data, context) do
      kept = Step.kept(context)

      judged = fn object ->
        object |> fit(shape, settings.heading) |> changed(sent_back(settings, data, context))
      end

      request
      |> Step.ask(&Call.object/1, kept, [])
      |> read(request, judged, kept, [])
      |> Step.finish(context)
    end
  end

  # The note of the person who sent the run back, when the step's prompt reads it, with what the
  # step answered before; nil in any other round.
  defp sent_back(settings, data, context) do
    steps = data["steps"] || %{}

    with %{"output" => %{} = last} <- steps[context[:step_id]],
         note when is_binary(note) <- Enum.find_value(steps, &note(&1, settings.prompt)) do
      {last, note}
    else
      _first_round -> nil
    end
  end

  defp note({id, %{"outcome" => "changes", "output" => %{"note" => note}}}, prompt)
       when is_binary(note) and is_binary(prompt),
       do:
         if(String.trim(note) != "" and String.contains?(prompt, "steps.#{id}.output.note"),
           do: note
         )

  defp note(_step, _prompt), do: nil

  defp changed({:ok, object}, {last, note}) do
    case fields_of(object) == fields_of(last) do
      true -> {:same, object, note}
      false -> {:ok, object}
    end
  end

  defp changed(fitted, _first_round), do: fitted

  # What an answer says in its fields, a blank one as one left out.
  defp fields_of(output),
    do:
      output
      |> Map.drop(@reserved)
      |> Map.new(fn {name, value} -> {name, level(value)} end)
      |> Map.reject(fn {_name, value} -> value in [nil, ""] end)

  defp level(text) when is_binary(text), do: text |> String.split() |> Enum.join(" ")
  defp level(value), do: value

  defp shape({:ok, shape}), do: {:ok, shape}

  defp shape(:error),
    do: {:error, %{message: gettext("The step's shape can no longer be read."), retryable: false}}

  defp fit(object, shape, heading) do
    with {:ok, data} <- checked(object, shape), do: data |> once(heading) |> whole(shape, heading)
  end

  # A text that is needed holds more than the heading: an answer with none, or with the heading
  # alone in its place, lost what a person is to read, so it is asked again.
  defp whole(data, {:fields, fields, _json}, heading) when is_binary(heading) do
    case for %{kind: "text", needed: true, name: name} <- fields,
             name != heading,
             bare?(data[name], data[heading]),
             do: name do
      [] ->
        {:ok, data}

      names ->
        {:error,
         Enum.map(
           names,
           &(&1 <>
               " " <>
               gettext("holds only the {$heading}: write the whole text.", heading: heading))
         )}
    end
  end

  defp whole(data, _shape, _heading), do: {:ok, data}

  defp bare?(text, line) when is_binary(text) and is_binary(line),
    do: text |> Html.words() |> plain_line() == "" or same?(text, line)

  defp bare?(_text, _line), do: false

  @doc """
  `data` with the line of its field `heading` taken off the start of every other text that opens
  with it, plain or as a heading. A text that only begins like it, or holds nothing else, stays;
  the step asks again for a needed one that holds nothing else.

      iex> once(%{"title" => "New mugs", "text" => "<h1>New mugs</h1><p>In blue.</p>"}, "title")
      %{"title" => "New mugs", "text" => "<p>In blue.</p>"}

      iex> once(%{"title" => "New mugs", "text" => "New mugs in blue"}, "title")
      %{"title" => "New mugs", "text" => "New mugs in blue"}
  """
  @spec once(map(), String.t() | nil) :: map()
  def once(data, heading) do
    case data[heading] do
      line when is_binary(line) and line != "" ->
        Map.new(data, fn {name, value} -> {name, value_once(name, value, heading, line)} end)

      _none ->
        data
    end
  end

  defp value_once(name, value, heading, line) when is_binary(value) and name != heading do
    case opening(value) do
      {first, rest} when rest != "" -> if same?(first, line), do: rest, else: value
      _one_line -> value
    end
  end

  defp value_once(_name, value, _heading, _line), do: value

  # A text's first heading or paragraph, or its first line, and what follows it.
  defp opening(text) do
    with {:ok, page} <- Html.fragment(text),
         [first | rest] <- Enum.drop_while(page, &(LazyHTML.to_html(&1) |> String.trim() == "")),
         [tag] when tag in ~w(h1 h2 h3 h4 h5 h6 p) <- LazyHTML.tag(first) do
      {LazyHTML.text(first), rest |> Enum.map_join(&LazyHTML.to_html/1) |> String.trim_leading()}
    else
      _no_markup -> first_line(String.trim_leading(text))
    end
  end

  # A heading of Markdown may take two lines: its words, and the line under them.
  defp first_line(text) do
    case Markdown.parse(text) do
      {:ok, %{nodes: [%MDEx.Heading{nodes: inside, sourcepos: %{end: {last, _}}} | _rest]}} ->
        words = for %{literal: words} <- %MDEx.Document{nodes: inside}, into: "", do: words
        {words, after_line(text, last)}

      _no_heading ->
        {text |> String.split("\n", parts: 2) |> hd(), after_line(text, 1)}
    end
  end

  defp after_line(text, last),
    do: text |> String.split("\n") |> Enum.drop(last) |> Enum.join("\n") |> String.trim_leading()

  defp same?(first, line) do
    said = first |> Html.words() |> plain_line()
    said in [plain_line(line), line |> Plug.HTML.html_escape() |> plain_line()]
  end

  defp plain_line(text), do: text |> String.split() |> Enum.join(" ") |> String.downcase()

  defp read({:ok, answer}, request, judged, kept, before) do
    answers = before ++ [answer]
    object = Step.object_of(answer)

    case {judged.(object), before} do
      {{:ok, object}, _before} ->
        {:done, "ok", object, answers, answer_card(answers, object)}

      {{:same, object, _note}, [_first]} ->
        unchanged(object, answers)

      {wrong, []} ->
        request
        |> Step.again(object, ask_again(wrong))
        |> Step.ask(&Call.object/1, kept, answers)
        |> read(request, judged, kept, answers)

      {{:error, sentences}, [first]} ->
        case first |> Step.object_of() |> judged.() do
          {:same, last, _note} -> unchanged(last, answers)
          _wrong -> invalid(sentences, object, answers)
        end
    end
  end

  defp read(other, _request, _judged, _kept, _before), do: other

  defp ask_again({:error, sentences}),
    do:
      Enum.join(
        [
          gettext("Your answer did not fit its shape, answer again with the whole object:")
          | sentences
        ],
        " "
      )

  defp ask_again({:same, _object, note}),
    do:
      gettext(
        "Your answer is the same as your last one: nothing changed. Make the change the person asked for, also when it adds what your facts do not hold, and answer again with the whole object. They asked:"
      ) <> "\n\n" <> note

  defp unchanged(object, answers),
    do:
      {:done, "ok", object, answers,
       answer_card(answers, object, [gettext("The model changed nothing after your note.")])}

  defp invalid(sentences, object, answers),
    do:
      {:done, "invalid", %{"errors" => sentences, "answer" => object}, answers,
       answer_card(answers, object)}

  defp answer_card(answers, object, chips \\ []),
    do:
      Step.card(answers, chips, [], %{
        "label" => gettext("What it read"),
        "code" => object |> Lines.received() |> JSON.encode!() |> String.slice(0, 20_000)
      })
end
